{ lib, config, pkgs, ... }:
let
  inherit (config.lib.theme) themes default;
  root = "${config.xdg.configHome}/desktop-theme";
  current = "${root}/current";
  files = name: theme:
    let
      c = theme.colors;
      p = theme.palette;
      tokens = c // { flavor = name; };
      path = "desktop-theme/${name}";
    in {
      "${path}/early-init.el".source = pkgs.runCommand "desktop-early-init.el" {
          org = pkgs.writeText "desktop-theme.org" (builtins.replaceStrings
            (map (name: "@${name}@") (builtins.attrNames tokens))
            (builtins.attrValues tokens)
            (builtins.readFile ./emacs.org));
        } ''
          export HOME="$TMPDIR"
          cp "$org" theme.org
          ${lib.getExe pkgs.emacs-pgtk} -Q --batch -l org \
          --eval '(org-babel-tangle-file "theme.org")'
          cp theme.el "$out"
        '';

      "${path}/hyprland.lua".text = ''
        hl.config({
          general = {
            ["col.active_border"] = "rgb(${c.accent})",
            ["col.inactive_border"] = "rgb(${c.border})",
          },
          group = {
            ["col.border_active"] = "rgb(${c.accent})",
            ["col.border_inactive"] = "rgb(${c.border})",
            groupbar = {
              ["col.active"] = "rgb(${c.selected})",
              ["col.inactive"] = "rgb(${c.surface})",
            },
          },
        })
      '';
      "${path}/hyprlock.conf".text = "$desktopAccent = rgb(${c.accent})\n";
      "${path}/rofi.rasi".text = ''
        * {
          bg: #${c.panel};
          bg-alt: #${c.highlight};
          foreground: #${c.onAccent};
          selected: #${c.selected};
          active: #${c.success};
          text-selected: #${c.onSelected};
          text-color: #${c.text};
          border-color: #${c.outline};
          urgent: #${c.destructive};
          surface: #${c.surface};
        }
      '';
      "${path}/kitty.conf".text = ''
        background #${c.background}
        foreground #${c.text}
        cursor_text_color #${c.background}
        active_tab_background #${c.selected}
        active_tab_foreground #${c.onSelected}
        inactive_tab_background #${c.panel}
        inactive_tab_foreground #${c.secondary}
        color0 #${c.background}
        color1 #${p.red}
        color2 #${p.green}
        color3 #${p.yellow}
        color4 #${p.blue}
        color5 #${c.accent}
        color6 #${p.teal}
        color7 #${c.text}
        color9 #${p.red}
        color10 #${p.green}
        color11 #${p.yellow}
        color12 #${p.blue}
        color13 #${c.accent}
        color14 #${p.teal}
        color15 #${c.onSelected}
        selection_background #${c.selected}
        selection_foreground #${c.onSelected}
        cursor #${c.accent}
        active_border_color #${c.focus}
        inactive_border_color #${c.border}
        color8 #${c.muted}
      '';
      "${path}/tmux.conf".text = ''
        set -g status-style "bg=#${c.panel},fg=#${c.secondary}"
        set -g window-status-current-style "bg=#${c.selected},fg=#${c.onSelected},bold"
        set -g message-style "bg=#${c.surface},fg=#${c.accent}"
        set -g pane-border-style "fg=#${c.border}"
        set -g pane-active-border-style "fg=#${c.focus}"
        set -g mode-style "bg=#${c.selected},fg=#${c.onSelected}"
      '';
      "${path}/firefox.css".text = ''
        :root {
          --lwt-accent-color: #${c.background} !important;
          --lwt-text-color: #${c.text} !important;
          --toolbar-bgcolor: #${c.panel} !important;
          --toolbar-color: #${c.text} !important;
          --toolbar-field-background-color: #${c.surface} !important;
          --toolbar-field-color: #${c.text} !important;
          --toolbar-field-focus-background-color: #${c.hover} !important;
          --toolbar-field-focus-color: #${c.onSelected} !important;
          --tab-selected-bgcolor: #${c.selected} !important;
          --tab-selected-textcolor: #${c.onSelected} !important;
          --focus-outline-color: #${c.accent} !important;
        }
      '';
      "${path}/wlogout.css".text = ''
        window { background-color: alpha(#${c.background}, 0.75); }
        button {
          background-color: #${c.panel};
          border-color: #${c.border};
          color: #${c.text};
        }
        button:focus, button:active, button:hover {
          background-color: #${c.selected};
          border-color: #${c.accent};
          color: #${c.onSelected};
        }
      '';
      "${path}/gtk.css".text = ''
        @define-color theme_bg_color #${c.background};
        @define-color theme_fg_color #${c.text};
        @define-color theme_base_color #${c.panel};
        @define-color theme_text_color #${c.text};
        @define-color theme_selected_bg_color #${c.selected};
        @define-color theme_selected_fg_color #${c.onSelected};
        @define-color window_bg_color #${c.background};
        @define-color window_fg_color #${c.text};
        @define-color view_bg_color #${c.panel};
        @define-color view_fg_color #${c.text};
        @define-color headerbar_bg_color #${c.surface};
        @define-color headerbar_fg_color #${c.text};
        @define-color accent_color #${c.accent};
        @define-color accent_bg_color #${c.accent};
        @define-color accent_fg_color #${c.onAccent};
        @define-color warning_color #${c.warning};
        @define-color warning_bg_color #${c.warning};
      '';
    };
in {
  xdg.configFile = lib.mkMerge (lib.mapAttrsToList files themes);

  # Only the selector is mutable. Existing choices survive Home Manager activation.
  home.activation.desktopTheme = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    if [[ ! -e "${current}" && ! -L "${current}" ]]; then
      run ${pkgs.coreutils}/bin/ln -sT ${default} "${current}"
    fi
  '';

  home.file.".emacs.d/early-init.el".text = lib.mkIf config.modules.editors.emacs.enable ''
    (load "${current}/early-init.el" nil t t)
  '';
  stylix.targets.gtk.extraCss = ''@import url("file://${current}/gtk.css");'';
  wayland.windowManager.hyprland.extraConfig = lib.mkAfter ''
    dofile("${current}/hyprland.lua")
  '';
  programs.kitty.extraConfig = lib.mkAfter "include ${current}/kitty.conf";
  home.file.".tmux.conf".text = lib.mkAfter "source-file ${current}/tmux.conf";
  programs.firefox.profiles.${config.home.username} = {
    settings."toolkit.legacyUserProfileCustomizations.stylesheets" = true;
    userChrome = lib.mkBefore ''@import url("file://${current}/firefox.css");'';
  };
  programs.wlogout.style = lib.mkAfter ''@import url("file://${current}/wlogout.css");'';
}
