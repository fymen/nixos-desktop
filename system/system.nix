{
  pkgs,
  lib,
  site,
  ...
}: {
  users.defaultUserShell = pkgs.bashInteractive;
  programs.zsh.enable = false;

  nix = {
    settings.substituters = [
      "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store?priority=10"
      site.cache.url
    ];
    settings.trusted-public-keys = [
      site.cache.key
    ];
    # settings.substituters = [ "https://mirror.nju.edu.cn/nix-channels/store" ];
    settings.experimental-features = ["nix-command" "flakes"];
    settings.auto-optimise-store = true;

    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 7d";
    };
  };
}
