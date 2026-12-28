{config, lib, pkgs, site, ...}: let
  inherit (import ../../packages/tsubasa.nix {inherit pkgs;}) client;
  mkClient = {name, service, endpoint, port}: let
    password = config.age.secrets.${service};
    settings = pkgs.writeText "yamabiko.toml" ''
      exits = ["${endpoint}:15300"]
      socks-listen = "127.0.0.1:${toString port}"
      transport = "udp"
      paths = 4
      [streams]
      tcp = true
      udp = true
      [fec]
      enabled = true
      [obfs]
      enabled = true
    '';
  in {
    description = "Yamabiko local SOCKS5 for ${name}";
    wantedBy = ["multi-user.target"];
    wants = ["network-online.target"];
    after = ["network-online.target"];
    restartTriggers = [password.file];
    script = ''
      set -eu
      TSUBASA_PASSWORD=$(cat "$CREDENTIALS_DIRECTORY/password")
      export TSUBASA_PASSWORD
      exec ${lib.getExe client} -config ${settings}
    '';
    serviceConfig = {
      LoadCredential = "password:${password.path}";
      DynamicUser = true;
      CapabilityBoundingSet = "";
      NoNewPrivileges = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      PrivateDevices = true;
      PrivateTmp = true;
      Restart = "always";
      RestartSec = 5;
    };
  };
in {
  age.secrets.yamabiko.file = site.file "nixos-desktop/age/yamabiko/tsubasa.age";
  age.secrets.yamabiko-oracle.file = site.file "nixos-desktop/age/yamabiko-oracle/tsubasa.age";
  systemd.services.yamabiko = mkClient {
    name = "RackNerd";
    service = "yamabiko";
    endpoint = "racknerd=${site.ssh.racknerd}";
    port = 10808;
  };
  systemd.services.yamabiko-oracle = mkClient {
    name = "Oracle";
    service = "yamabiko-oracle";
    endpoint = "oracle=${site.ssh.oracle}";
    port = 10809;
  };
}
