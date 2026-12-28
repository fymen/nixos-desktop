"""Local integration check. No GitHub access, real login or model turn."""

import json
import os
from pathlib import Path
import subprocess as sp
from tempfile import TemporaryDirectory


def build(target):
    return Path(sp.check_output([
        "nix", "build", "--offline", "--no-update-lock-file", "--no-link",
        "--print-out-paths", ".#symphony" + target,
    ], text=True).strip())


def check_thread(worker, cwd, env):
    # Exercise the real app server. Even its background model refresh is offline.
    with sp.Popen(
        ["unshare", "--user", "--map-root-user", "--net", "timeout", "45", worker],
        cwd=cwd, env=env, stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.DEVNULL, text=True,
    ) as proc:
        def send(method, params=None, number=None):
            msg = {"jsonrpc": "2.0", "method": method}
            if params is not None:
                msg["params"] = params
            if number:
                msg["id"] = number
            print(json.dumps(msg), file=proc.stdin, flush=True)
            if number:
                for line in proc.stdout:
                    reply = json.loads(line)
                    if reply.get("id") == number:
                        if "error" in reply:
                            raise RuntimeError(reply["error"])
                        return reply["result"]
                raise RuntimeError(f"App Server exited before {method} completed")

        send("initialize", {
            "clientInfo": {"name": "isolation_probe", "version": "1.0.0"},
            "capabilities": {"experimentalApi": True},
        }, 1)
        send("initialized")
        result = send("thread/start", {
            "cwd": str(cwd), "ephemeral": True, "sandbox": "workspace-write",
            "approvalPolicy": {"granular": {
                "sandbox_approval": False, "rules": False, "mcp_elicitations": False,
                "request_permissions": False, "skill_approval": False,
            }},
        }, 2)
        policy = result["sandbox"]
        if policy["type"] != "workspaceWrite" or policy["networkAccess"] or policy["writableRoots"]:
            raise RuntimeError("unexpected thread policy")


def check(home):
    sandbox, worker = build(".sandbox"), build(".worker")
    # A known file in the host store outside the worker's tool closure.
    marker = build("") / "share/symphony/WORKFLOW.md"
    marker.stat()
    state = home / ".codex"
    (state / "sessions").mkdir(parents=True)
    (state / "sessions/test").write_text("synthetic")
    (state / "auth.json").write_text("{}")
    env = dict(PATH=os.environ["PATH"], HOME=str(home), CODEX_HOME=str(state),
               GITHUB_TOKEN="synthetic", GH_TOKEN="synthetic", SECRET_TEST="synthetic")
    workspace = home / "workspaces/GH-1"
    workspace.mkdir(parents=True)
    sp.run(["git", "init", "-q", "-b", "main"], cwd=workspace, env=env, check=True)
    sibling = workspace.parent / "GH-2"
    sibling.mkdir()
    (sibling / "private").touch()
    (sibling / ".git").symlink_to(workspace / ".git")
    invalid = workspace.parent / "GH-invalid"
    (invalid / ".git").mkdir(parents=True)
    for path in [sibling, invalid]:
        if sp.run([sandbox, "true"], env=env, cwd=path).returncode == 0:
            raise RuntimeError(f"accepted invalid workspace {path.name}")

    sp.run([sandbox, "bash", "-euc", """
        test -z "${GITHUB_TOKEN+x}${GH_TOKEN+x}${SECRET_TEST+x}"
        test ! -e "$1"
        test ! -e ../GH-2/private
        test ! -e /nix/var/nix/daemon-socket/socket
        test ! -e /etc/nix/nix.conf
        test ! -w /nix/store
        test ! -w .git
        git status --short
        nix-instantiate --store dummy:// --parse -E '{}' >/dev/null
        /usr/bin/env bash -c 'touch editable'
        test -r "$CODEX_HOME/auth.json"
        test -r "$CODEX_HOME/sessions/test"
    """, "probe", marker], env=env, cwd=workspace, check=True)
    review_tree = home / "snapshot"
    review_tree.mkdir()
    (review_tree / "marker").touch()
    sp.run([build(".reviewSandbox"), "bash", "-euc", """
        test "$PWD" = /review
        test -f marker && test ! -w marker
        test ! -w /review
        test ! -e "$1"
        test -z "${GITHUB_TOKEN+x}${GH_TOKEN+x}${SECRET_TEST+x}"
        test -r /review-schema.json
        just --version
        codex exec --ignore-user-config --ephemeral --sandbox read-only \
          --output-schema /review-schema.json --help >/dev/null
    """, "probe", workspace], env=dict(env, REVIEW_TREE=str(review_tree)), cwd=workspace, check=True)
    (workspace / "editable").stat()
    sp.run([sandbox, "codex", "sandbox", "-P", ":workspace", "--include-managed-config",
            "--", "bash", "-euc", """
        if cat "$CODEX_HOME/auth.json" >/dev/null 2>&1 ||
           cat "$CODEX_HOME/sessions/test" >/dev/null 2>&1; then exit 1; fi
        test ! -w .git
        touch nested
        test "$(awk 'NR > 2 {print $1}' /proc/net/dev)" = lo:
    """], env=env, cwd=workspace, check=True)
    (workspace / "nested").stat()
    check_thread(worker, workspace, env)


if __name__ == "__main__":
    with TemporaryDirectory() as temp:
        check(Path(temp).resolve())
    print("Symphony sandbox and offline thread/start passed")
