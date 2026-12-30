# Only desktop's wired AI Box station; no real site values in this repository.
{ config, lib, pkgs, site, ... }:
let
  sources = site.desktop.aiBoxDiscoverySources or [ ];
  wired = site.desktop.wired;
  firewall = pkgs.writeShellScript "ai-box-discovery-firewall" ''
    export PATH=${lib.makeBinPath [ pkgs.iptables pkgs.ipset ]}
    exec ${pkgs.bash}/bin/bash ${../../scripts/ai-box-discovery.sh} "$@"
  '';
in
lib.mkIf (sources != [ ]) {
  assertions = [
    {
      assertion = !config.networking.nftables.enable && config.networking.firewall.enable;
      message = "AI Box discovery requires the existing enabled iptables firewall.";
    }
    {
      assertion = builtins.match "[a-zA-Z0-9_.:-]{1,15}" wired != null
        && lib.all (source: builtins.match "([0-9]{1,3}\\.){3}[0-9]{1,3}/([1-9]|[12][0-9]|3[0-2])" source != null) sources;
      message = "AI Box discovery requires an exact interface and non-default IPv4 CIDRs.";
    }
  ];
  networking.firewall = {
    # A failed optional hook must not disable the original NixOS firewall.
    extraCommands = ''
      if ! ${firewall} start ${lib.escapeShellArgs ([ wired ] ++ sources)}; then
        echo "AI Box discovery remains closed: firewall hook failed" >&2
      fi
    '';
    extraStopCommands = ''
      if ! ${firewall} stop; then
        echo "AI Box discovery cleanup failed" >&2
      fi
    '';
  };
}
