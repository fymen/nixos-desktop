{ lib, fetchurl, runCommand, writeShellScript, writeText, closureInfo, bash, coreutils, findutils
, gawk, gnugrep, gnused, gitMinimal, codex, nix, cacert, bubblewrap, ripgrep
, python3, jq, diffutils, which, just }:

let
  version = "0.0.3";
  binary = fetchurl {
    url = "https://github.com/openai/symphony/releases/download/v${version}/symphony-v${version}-linux_x86_64";
    hash = "sha256-6jWgSlSm03wMr+PxldqHHkdhSowFdluQ27TKwy4UNe4=";
  };
  tools = [
    bash coreutils findutils gawk gnugrep gnused gitMinimal codex nix ripgrep
    python3 jq diffutils which bubblewrap just
  ];
  path = lib.makeBinPath tools;
  runtime = closureInfo { rootPaths = tools ++ [ cacert ]; };
  name = "nixos-desktop-clean-symphony";

  # The app server needs its login and ~/.codex/tmp helpers. Keep its
  # credentials and conversation history out of model-initiated reads.
  requirements = writeText "worker-requirements.toml" ''
    [permissions.filesystem]
    deny_read = [
      "~/.codex/auth.json", "~/.codex/sessions", "~/.codex/archived_sessions",
      "~/.codex/history.jsonl", "~/.codex/*.sqlite*", "~/.codex/log",
    ]
  '';

  reviewSchema = writeText "review-schema.json" (builtins.toJSON {
    type = "object";
    properties = {
      verdict = { type = "string"; enum = [ "pass" "rework" "decision" ]; };
      summary.type = "string";
    };
    required = [ "verdict" "summary" ];
    additionalProperties = false;
  });

  mkSandbox = review: writeShellScript "symphony-sandbox" ''
    set -euo pipefail
    [[ $HOME == "$(${coreutils}/bin/realpath -e -- "$HOME")" ]]
    [[ $CODEX_HOME == "$HOME/.codex" && -d $CODEX_HOME && ! -L $CODEX_HOME ]]
    [[ $PWD == "$(pwd -P)" && ''${PWD%/*} == "$HOME/workspaces" ]]
    [[ ''${PWD##*/} =~ ^GH-[0-9]+$ && -d .git && ! -L .git ]]

    # Only the pinned tool closure is visible, even when the host store
    # contains private site inputs. Never inherit environment credentials.
    unset GITHUB_TOKEN GH_TOKEN
    mounts=()
    while IFS= read -r dep; do
      mounts+=(--ro-bind "$dep" "$dep")
    done < ${runtime}/store-paths

    exec ${bubblewrap}/bin/bwrap --die-with-parent --new-session \
      --unshare-pid --unshare-ipc --unshare-uts --hostname worker --clearenv \
      --proc /proc --dev /dev --tmpfs /tmp --tmpfs /nix/store \
      "''${mounts[@]}" --remount-ro /nix/store \
      --symlink ${bash}/bin/sh /bin/sh --symlink ${bash}/bin/bash /bin/bash \
      --symlink ${coreutils}/bin/env /usr/bin/env \
      --ro-bind /etc/resolv.conf /etc/resolv.conf \
      --ro-bind ${requirements} /etc/codex/requirements.toml \
      --setenv PATH ${path} --setenv SHELL ${bash}/bin/bash \
      --setenv SSL_CERT_FILE ${cacert}/etc/ssl/certs/ca-bundle.crt \
      --setenv HOME /home/worker --setenv CODEX_HOME /home/worker/.codex \
      --bind "$CODEX_HOME" /home/worker/.codex \
      ${if review then ''
        --ro-bind "$REVIEW_TREE" /review --chdir /review \
        --ro-bind ${writeText "empty-review-config.toml" ""} /home/worker/.codex/config.toml -- "$@"
      '' else ''
        --bind "$PWD" "$PWD" --ro-bind "$PWD/.git" "$PWD/.git" --chdir "$PWD" -- "$@"
      ''}
  '';

  sandbox = mkSandbox false;
  reviewSandbox = mkSandbox true;
  agent = role: model: isolation: writeShellScript "symphony-${role}" ''
    exec ${python3}/bin/python3 -I ${../scripts/symphony_usage.py} ${role} ${reviewSchema} \
      ${isolation} ${codex}/bin/codex -c 'model="${model}"' \
      -c 'model_reasoning_effort="medium"' app-server
  '';
  reviewer = agent "reviewer" "gpt-6.3-astra" reviewSandbox;
  worker = agent "developer" "gpt-6.2-sol" sandbox;

  readyCheck = writeShellScript "symphony-ready" ''
    export SYMPHONY_REVIEWER=${reviewer}
    exec ${python3}/bin/python3 -I ${../scripts/symphony_ready.py}
  '';

  start = writeShellScript "start-symphony" ''
    set -eu
    export CODEX_HOME="$HOME/.codex" SYMPHONY_PATH="$PATH" SYMPHONY_WORKER=${worker}
    export SYMPHONY_READY_CHECK=${readyCheck}
    export SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt
    export GIT_TERMINAL_PROMPT=0 GIT_CONFIG_NOSYSTEM=1
    codex login status || exit 78
    [[ -f "$1" && ! -L "$1" && "$(stat -c %a "$1")" == 600 ]] || exit 78
    GITHUB_TOKEN=$(<"$1")
    [[ "$GITHUB_TOKEN" == github_pat_* ]] || exit 78
    export GITHUB_TOKEN
    exec "$2/bin/symphony" --i-understand-that-this-will-be-running-without-the-usual-guardrails \
      --logs-root "$HOME/logs" "$2/share/symphony/WORKFLOW.md"
  '';
in
runCommand "openai-symphony-${version}" {
  passthru = { inherit sandbox worker readyCheck reviewSandbox reviewer; };
  meta.mainProgram = "symphony";
} ''
  install -Dm755 ${binary} "$out/bin/symphony"
  install -Dm444 ${../WORKFLOW.md} "$out/share/symphony/WORKFLOW.md"
  mkdir -p "$out/share/systemd/user"
  cat > "$out/share/systemd/user/${name}.service" <<EOF
  [Unit]
  Description=OpenAI Symphony for fymen/nixos-desktop
  ConditionPathExists=%h/.config/${name}/github-token
  ConditionPathExists=%S/${name}/.codex/auth.json

  [Service]
  Type=exec
  StateDirectory=${name}
  StateDirectoryMode=0700
  CacheDirectory=${name}
  CacheDirectoryMode=0700
  WorkingDirectory=%S/${name}
  UMask=0077
  NoNewPrivileges=yes
  ExecStart=${coreutils}/bin/env -i HOME=%S/${name} PATH=${path} LANG=C.UTF-8 SYMPHONY_INSTALL_DIR=%C/${name} "ERL_FLAGS=+S 2:2" ${start} %h/.config/${name}/github-token $out
  Restart=on-failure
  RestartPreventExitStatus=78
  RestartSec=10

  [Install]
  WantedBy=default.target
  EOF
''
