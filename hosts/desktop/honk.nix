{ pkgs, site, ... }:
let
  honk = import ../../packages/honk-core.nix { inherit pkgs; };
  checkRoute = pkgs.writeShellScript "honk-route" (builtins.readFile ../../scripts/honk-route.sh);
  rules = pkgs.writeShellScriptBin "honk-rules" ''
    export PYTHONPATH=${pkgs.runCommand "honk-rule-tools" {} ''
      mkdir -p "$out"
      cp ${../../scripts/honk_dns.py} "$out/honk_dns.py"
      cp ${../../scripts/honk_rules.py} "$out/honk_rules.py"
    ''}
    exec ${pkgs.python3}/bin/python3 -sPB -m honk_rules "$@"
  '';
  # On Linux Tailscale forwards peer DNS to the first resolver it sees.
  exitResolv = pkgs.writeText "tailscaled-resolv.conf" "nameserver 127.0.0.1\n";
in
{
  environment.systemPackages = [ honk rules ];

  # Keep accept-dns=false. Only tailscaled sees this file, so Honk can
  # bootstrap its own upstreams using the original host resolver.
  systemd.services.tailscaled.serviceConfig.BindReadOnlyPaths = [
    "${exitResolv}:/etc/resolv.conf"
  ];

  # Doona owns the entry file. Never publish repository snapshots on switch.
  # Keep wan_interface set to site.desktop.wired and lan_interface: tailscale0 in Doona's config.dae.
  systemd.services.honk-core = {
    description = "Honk transparent proxy for desktop and Tailscale exit traffic";
    wantedBy = [ "multi-user.target" ];
    # Honk retries binding tailscale0 if it appears late or is recreated.
    # Keep local proxying available even if tailscaled fails to start.
    after = [ "tailscaled.service" ];
    # Keep retrying after prolonged route loss, even with a tighter manager limit.
    unitConfig.StartLimitIntervalSec = 0;
    path = [ pkgs.iproute2 pkgs.nftables pkgs.util-linux pkgs.kmod pkgs.procps ];
    # The listener stays in the entry file, including on older generations.
    preStart = ''
      # Fail this attempt promptly and let RestartSec schedule the next probe.
      ${checkRoute} ${pkgs.lib.escapeShellArg site.desktop.wired} || {
        echo "Waiting for the wired IPv4 default route" >&2
        exit 1
      }
      ${pkgs.python3}/bin/python3 -I ${../../scripts/honk_dns.py} /var/lib/honk/config.dae
    '';
    serviceConfig = {
      Type = "notify";
      StateDirectory = "honk";
      StateDirectoryMode = "0700";
      WorkingDirectory = "/var/lib/honk";
      UMask = "0077";
      ProtectHome = true;
      PrivateTmp = true;
      ExecStart = "${pkgs.lib.getExe honk} --config /var/lib/honk/config.dae --data-dir /var/lib/honk --disable-timestamp";
      ExecReload = "${pkgs.lib.getExe honk} reload";
      Restart = "on-failure";
      RestartSec = "5s";
      TimeoutStartSec = "60s";
      TimeoutStopSec = "30s";
      LimitNOFILE = 1048576;
      LimitMEMLOCK = "infinity";
    };
  };
}
