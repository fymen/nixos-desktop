{ config, lib, username, ... }:
let
  cfg = config.modules.theme;
  palettes.macchiato = import ./macchiato.nix;
  palettes.latte = import ./latte.nix;
  mkTheme = name: palette:
    let
      accent = palette.${cfg.accent};
      ramp = import ./oklch.nix { inherit lib accent; };
      colors = import ./semantic.nix { inherit palette ramp accent; light = name == "latte"; };
      scheme = import ./base16.nix {
        inherit palette colors;
        name = "Catppuccin ${name} ${cfg.accent}";
        slug = "catppuccin-${name}-${cfg.accent}";
      };
    in { inherit palette ramp colors scheme; };
  themes = lib.mapAttrs mkTheme palettes;
in {
  options.modules.theme = {
    enable = lib.mkEnableOption "shared desktop colors for Stylix and Home Manager";
    palette = lib.mkOption {
      type = lib.types.enum (builtins.attrNames palettes);
      default = "macchiato";
      description = "Source palette for desktop colors.";
    };
    accent = lib.mkOption {
      type = lib.types.enum [ "mauve" "blue" "teal" "peach" "pink" ];
      default = "mauve";
      description = "Accent used to derive the OKLCH surface and interaction colors.";
    };
  };

  config = lib.mkIf cfg.enable {
    stylix.base16Scheme = themes.${cfg.palette}.scheme;
    stylix.polarity = if cfg.palette == "latte" then "light" else "dark";
    # Install the same style in XDG_DATA_HOME without rebuilding GtkSourceView
    # and its reverse dependencies (e.g. Inkscape) for every accent change.
    stylix.targets.gtksourceview.enable = false;
    home-manager.users.${username} = {
      stylix.targets.gtksourceview.enable = true;
      lib.theme = themes.${cfg.palette} // { inherit themes; default = cfg.palette; };
      imports = [ ./home.nix ];
    };
  };
}
