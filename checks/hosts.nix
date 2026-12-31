{ pkgs, nixosConfigurations, username, cache, source, site }:

let
  inherit (pkgs) lib;
  inherit (builtins) elem;
  desktopCache = builtins.head (lib.splitString "?" (lib.removePrefix "https://" cache.url));
  opens = rules: port:
    elem port rules.allowedTCPPorts
    || lib.any (range: range.from <= port && port <= range.to) rules.allowedTCPPortRanges;

  checkHost = name: stateVersion: specific:
    let
      c = nixosConfigurations.${name}.config;
      home = c.home-manager.users.${username};
      ssh = c.services.openssh.settings;
      grub = c.boot.loader.grub;
      firewall = c.networking.firewall;
      services = c.systemd.services;
      starts = unit: (services.${unit}.enable or false) && elem "multi-user.target" services.${unit}.wantedBy;
      tests = {
        identity = c.networking.hostName == name && c.users.users.${username}.isNormalUser
          && home.home.username == username && home.home.homeDirectory == "/home/${username}";
        state-version = c.system.stateVersion == stateVersion && home.home.stateVersion == "25.05";
        efi = grub.enable && grub.efiSupport && c.fileSystems."/boot".fsType == "vfat";
        network = c.networking.networkmanager.enable && firewall.enable
          && c.services.tailscale.enable && services.tailscaled.enable
          && !(elem "tailscale0" firewall.trustedInterfaces);
        ssh = c.services.openssh.enable && services.sshd.enable && opens firewall 22
          && elem 22 c.services.openssh.ports && ssh.PermitRootLogin == "no"
          && !ssh.PasswordAuthentication
          && (!ssh.KbdInteractiveAuthentication || (ssh.UsePAM && !c.security.pam.services.sshd.unixAuth));
        privileges = c.security.sudo.wheelNeedsPassword
          && lib.all (user: user == "root") c.nix.settings.trusted-users;
        manual-updates = !c.system.autoUpgrade.enable && !(services ? comin)
          && !(services ? comin-acceptance) && !(c.systemd.timers ? comin-acceptance);
      } // specific { inherit c home grub firewall ssh starts; };
      failed = builtins.attrNames (lib.filterAttrs (_: ok: !ok) tests);
    in
    if failed != [] then
      throw "${name} failed checks: ${lib.concatStringsSep ", " failed}"
    else
      # Force NixOS and Home Manager evaluation without building the system closure.
      builtins.seq c.system.build.toplevel.drvPath
        (pkgs.writeTextFile {
          name = "${name}-checks";
          text = lib.concatLines (builtins.attrNames tests);
          checkPhase = lib.optionalString (name == "desktop") ''
            bash ${./honk-route.sh} ${../scripts/honk-route.sh}
            ${pkgs.python3}/bin/python3 -IB ${source}/checks/honk-rules.py -v
          '';
        });
in
{
  desktop = checkHost "desktop" "25.05" ({ c, home, starts, ... }: {
    session = c.services.greetd.enable && home.wayland.windowManager.hyprland.enable
      && c.stylix.enable && c.modules.theme.enable;
    logout-icons = home.programs.wlogout.enable &&
      home.home.file.".config/wlogout/icons".source == "${home.programs.wlogout.package}/share/wlogout/icons";
    graphics = c.drivers.nvidia.enable && c.hardware.nvidia.powerManagement.enable;
    codex-screenshot = lib.hasInfix "--disable-features=WaylandWpColorManagerV1"
      home.xdg.configFile."codex-desktop/electron-flags.conf".text;
    exit-node = elem "--advertise-exit-node" c.services.tailscale.extraSetFlags
      && elem "--accept-dns=false" c.services.tailscale.extraSetFlags
      && !home.modules.desktop.hyprland.suspendOnIdle && starts "honk-core";
    honk-retry = let honk = c.systemd.services.honk-core; in
      honk.serviceConfig.Restart == "on-failure"
      && honk.serviceConfig.RestartSec == "5s"
      && honk.serviceConfig.TimeoutStartSec == "60s"
      && honk.unitConfig.StartLimitIntervalSec == 0;
    ai-box-discovery = let
      enabled = (site.desktop.aiBoxDiscoverySources or [ ]) != [ ];
      fw = c.networking.firewall;
    in (lib.hasInfix "ai-box-discovery-firewall" fw.extraCommands == enabled)
      && (lib.hasInfix "ai-box-discovery-firewall" fw.extraStopCommands == enabled)
      && !(elem 39755 fw.allowedUDPPorts);
    laptop-ssh = let peer = home.programs.ssh.settings."laptop mylaptop".data; in
      home.programs.ssh.enable && peer.hostname == "laptop" && peer.user == username
      && peer.strictHostKeyChecking == "yes" && !peer.updateHostKeys
      && lib.hasSuffix "/bin/tailscale nc laptop %p" peer.proxyCommand;
  });

  laptop = checkHost "laptop" "26.11" ({ c, grub, firewall, ssh, starts, ... }: {
    session = c.services.displayManager.sddm.enable && c.services.desktopManager.plasma6.enable;
    dual-boot = c.boot.initrd.luks.devices ? cryptroot && grub.copyKernels
      && grub.configurationLimit >= 2 && c.boot.loader.timeout > 0
      && lib.hasInfix "chainloader /EFI/Microsoft/Boot/bootmgfw.efi" grub.extraEntries;
    ssh-key = (ssh.PubkeyAuthentication or false) && !ssh.KbdInteractiveAuthentication
      && c.users.users.${username}.openssh.authorizedKeys.keys != [];
    cache-trust = !lib.any (lib.hasInfix desktopCache)
      (c.nix.settings.substituters ++ c.nix.settings.trusted-public-keys);
    exit-failover = starts "tailscale-exit-failover";
    media = c.services.jellyfin.enable && c.services.samba.enable
      && c.systemd.services.jellyfin.enable && c.systemd.services.samba-smbd.enable
      && (c.services.samba.settings.Media."guest ok" or null) == "no";
    media-ports = !opens firewall 445 && !opens firewall 8096
      && lib.all (iface: iface == "lo") firewall.trustedInterfaces
      && firewall.interfaces ? tailscale0
      && lib.all (iface:
        let rules = firewall.interfaces.${iface}; in
        !opens rules 445 && opens rules 8096 == (iface == "tailscale0")
      ) (builtins.attrNames firewall.interfaces);
    no-ai-box-discovery = !lib.hasInfix "ai-box-discovery-firewall" firewall.extraCommands
      && !lib.hasInfix "ai-box-discovery-firewall" firewall.extraStopCommands;
    media-hooks = !c.networking.nftables.enable
      && lib.hasInfix "laptop-media-firewall" firewall.extraCommands
      && lib.hasInfix "--dports 445,8096 -j DROP" firewall.extraCommands
      && lib.all (type: lib.any (hook:
        hook.type == type && lib.hasInfix "laptop-media-firewall" (toString hook.source)
      ) c.networking.networkmanager.dispatcherScripts) [ "pre-up" "pre-down" "basic" ];
  });
}
