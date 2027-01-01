{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption mkOption;
  inherit (lib.types) package str;
  inherit (lib.strings) concatStringsSep;
  inherit (lib.meta) getExe;

  cfg = config.modules.desktop.extensions.rofi;
in {
  options.modules.desktop.extensions.rofi = {
    enable = mkEnableOption "rofi";

    terminal = mkOption {
      type = str;
      default = getExe pkgs.ghostty;
    };

    package = mkOption {
      type = package;
      default = pkgs.rofi;
    };

    font = mkOption {
      type = str;
    };
  };

  config = mkIf cfg.enable (let
    # WAITING(nixpkgs): restore rofi-file-browser once https://github.com/NixOS/nixpkgs/issues/298539 is fixed
    plugins = [
      # pkgs.rofi-file-browser
      pkgs.rofi-menugen
      pkgs.rofi-power-menu
      pkgs.rofimoji
      (pkgs.rofi-calc.override {
        inherit (pkgs) rofi-unwrapped;
      })
    ];
  in {
    programs.rofi = {
      inherit (cfg) enable package;
      inherit plugins;

      theme = import ./theme.nix {
        inherit (config.lib.formats.rasi) mkLiteral;
      };

      settings = {
        inherit (cfg) font terminal;

        async-pre-read = "50";
        click-to-exit = true;
        combi-modi = "drun,ssh,run,window";

        display-combi = "⭐ All";
        display-ssh = "🐡 SSH";

        display-run = "   Exec ";
        display-drun = "   Run ";
        display-emoji = "   Emoji ";
        display-window = " 﩯 Window ";
        display-power-menu = "  Power Menu ";

        drun-display-format = " <b>{name}</b>  <small>{comment}</small>";

        drun-match-fields = "name,exec,comment,categories,generic";

        drun-show-actions = true;
        markup-rows = true;
        matching = "fuzzy";

        modi = concatStringsSep "," [
          "drun"
          "combi"
          "calc"
          "emoji:${pkgs.rofimoji}/bin/rofimoji"
          "filebrowser"
          "recursivebrowser"
          "keys"
          "run"
          "ssh"
          "window"
          "powermenu:${getExe pkgs.rofi-power-menu}"
          "systemd:${getExe pkgs.rofi-systemd}"
        ];

        no-lazy-grab = true;
        only-match = true;
        padding = "8";
        parse-hosts = true;
        parse-known-hosts = true;
        scroll-method = 1;
        show-icons = true;
        sort = true;
        tokenize = true;
        window-format = "'  {c}    {t}'";
      };
    };

    home.packages = with pkgs; [
      rofi-systemd
      rofimoji
      (makeDesktopItem {
        name = "Rofi-calc";
        desktopName = "Rofi: Calculator";
        icon = "calc";
        exec = "rofi -show calc";
        categories = ["Development"];
      })
      (makeDesktopItem {
        name = "Rofi-files";
        desktopName = "Rofi: Filebrowser";
        icon = "system-file-manager";
        exec = "rofi -show filebrowser";
      })
      (makeDesktopItem {
        name = "Rofi-recursive-files";
        desktopName = "Rofi: Recursive Filebrowser";
        icon = "system-file-manager";
        exec = "rofi -show recursivebrowser";
      })
      (makeDesktopItem {
        name = "Rofi-emojis";
        desktopName = "Rofi: emoji";
        icon = "face-smile";
        exec = "rofimoji";
      })
      (makeDesktopItem {
        name = "Rofi-systemd";
        desktopName = "Rofi: systemd";
        icon = "service";
        exec = "rofi-systemd";
      })
    ];

    modules.desktop.window-managers.niri.keybindings = let
      rofi = config.programs.rofi.finalPackage;
    in {
      "Mod+Space" = {
        title = "Launch Application";
        category = "Applications";
        keywords = ["launcher" "drun" "rofi" "apps"];
        action.spawn = [
          "${rofi}/bin/rofi"
          "-show"
          "drun"
          "-matching"
          "fuzzy"
        ];
      };
      "Mod+W" = {
        title = "Show Windows";
        category = "Navigation";
        keywords = ["window" "switcher" "rofi"];
        action.spawn = [
          "${rofi}/bin/rofi"
          "-show"
          "window"
          "-matching"
          "fuzzy"
        ];
      };
    };

    modules.desktop.window-managers.hyprland.keybindings = let
      rofi = config.programs.rofi.finalPackage;
    in {
      "SUPER + SHIFT + C" = lib.mkDefault {
        title = "Clipboard History";
        category = "Applications";
        keywords = ["clipboard" "cliphist" "paste" "history"];
        exec = "${pkgs.cliphist}/bin/cliphist list | ${rofi}/bin/rofi -dmenu | ${pkgs.cliphist}/bin/cliphist decode | wl-copy";
      };
      "SUPER + SPACE" = {
        title = "Launch Application";
        category = "Applications";
        keywords = ["launcher" "drun" "rofi" "apps"];
        exec = "${rofi}/bin/rofi -show drun -matching fuzzy";
      };
      "SUPER + X" = {
        title = "Run Command";
        category = "Applications";
        keywords = ["run" "command" "rofi"];
        exec = "${rofi}/bin/rofi -show run -matching fuzzy";
      };
      "SUPER + W" = {
        title = "Show Windows";
        category = "Navigation";
        keywords = ["window" "switcher" "rofi"];
        exec = "${rofi}/bin/rofi -show window -matching fuzzy";
      };
      "SUPER + C" = {
        title = "SSH Connections";
        category = "Applications";
        keywords = ["ssh" "remote" "rofi"];
        exec = "${rofi}/bin/rofi -show ssh -matching fuzzy";
      };
      "SUPER + M" = lib.mkDefault {
        title = "Show Windows";
        category = "Navigation";
        keywords = ["window" "switcher" "rofi"];
        exec = "${rofi}/bin/rofi -show window -matching fuzzy";
      };
      "SUPER + SHIFT + O" = {
        title = "Combi Launcher";
        category = "Applications";
        keywords = ["combi" "launcher" "rofi"];
        exec = "${rofi}/bin/rofi -show combi";
      };
    };

    wayland.windowManager = {
      sway = {
        config = let
          swayCfg = config.wayland.windowManager.sway.config;
          rofi = config.programs.rofi.finalPackage;
        in {
          menu = "${rofi}/bin/rofi -show drun -matching fuzzy";

          keybindings = lib.mkOptionDefault {
            "${swayCfg.modifier}+x" = "exec ${rofi}/bin/rofi -show run -matching fuzzy";
            "${swayCfg.modifier}+w" = "exec ${rofi}/bin/rofi -show window -matching fuzzy";
            "${swayCfg.modifier}+c" = "exec ${rofi}/bin/rofi -show ssh -matching fuzzy";
            "${swayCfg.modifier}+m" = "exec ${rofi}/bin/rofi -show window -matching fuzzy";
            "${swayCfg.modifier}+Shift+o" = "exec ${rofi}/bin/rofi -show combi";

            "${swayCfg.modifier}+comma" = "exec echo \"\" | ${rofi}/bin/rofi -dmenu -p 'New workspace name' | xargs -r swaymsg rename workspace to";
            "${swayCfg.modifier}+period" = "exec echo \"\" | ${rofi}/bin/rofi -dmenu -p 'New window name' | xargs -r swaymsg rename window to";
          };
        };
      };
    };
  });
}
