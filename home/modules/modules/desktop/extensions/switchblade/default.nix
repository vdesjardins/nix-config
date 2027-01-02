{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkDefault mkEnableOption mkIf mkOption mkPackageOption types;

  cfg = config.modules.desktop.extensions.switchblade;

  setCommand = key: value:
    lib.escapeShellArgs [
      (lib.getExe cfg.package)
      "config"
      "set"
      key
      (
        if lib.isBool value
        then lib.boolToString value
        else toString value
      )
    ];

  clipboardUrl = "switchblade://mode/clipboard";
in {
  options.modules.desktop.extensions.switchblade = {
    enable = mkEnableOption "the Switchblade launcher";
    package = mkPackageOption my-packages "switchblade" {};
    settings = mkOption {
      type = types.attrsOf (types.oneOf [types.bool types.int types.str]);
      default = {};
      example = {"clipboard.enabled" = false;};
      description = "Keys of `switchblade config list`, reapplied on each service start.";
    };
    clipboardHistory.enable = mkEnableOption ''
      Switchblade clipboard history: record copies and take over the Niri and
      Hyprland clipboard keys
    '';
    restartTriggers = mkOption {
      type = types.listOf (types.either types.package types.str);
      default = [];
      description = ''
        Paths or strings forwarded to `switchblade.service`'s
        `Unit.X-Restart-Triggers` so Home Manager restarts the daemon when
        installed extensions or other out-of-unit inputs change.
      '';
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [cfg.package];

    # Offered beside the rofi entries until parity is accepted.
    xdg.desktopEntries = {
      switchblade-calculator = {
        name = "Switchblade: Calculator";
        icon = "calc";
        exec = "${lib.getExe cfg.package} switchblade://mode/root";
        categories = ["Development"];
      };
      switchblade-emoji = {
        name = "Switchblade: Emoji";
        icon = "face-smile";
        exec = "${lib.getExe cfg.package} switchblade://mode/emoji";
      };
    };

    systemd.user.services.switchblade = {
      Unit = {
        Description = "Switchblade launcher";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
        X-Restart-Triggers =
          lib.unique (builtins.sort builtins.lessThan (map (trigger: "${trigger}") cfg.restartTriggers));
      };
      Service = {
        # Ensure loopback plugin requests (which carry bearer tokens) never traverse http_proxy/ALL_PROXY.
        Environment = [
          "NO_PROXY=127.0.0.1,localhost,::1"
          "no_proxy=127.0.0.1,localhost,::1"
        ];
        ExecStartPre = lib.mapAttrsToList setCommand cfg.settings;
        ExecStart = "${lib.getExe cfg.package} --background";
        Restart = "on-failure";
        RestartSec = 2;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    modules.desktop = {
      # Always written: turning history off must also stop recording.
      extensions.switchblade.settings."clipboard.enabled" =
        mkDefault cfg.clipboardHistory.enable;

      window-managers = {
        # `Mod+Shift+C` outranks the `mkDefault` rofi picker on the same key.
        niri.keybindings = {
          "Mod+Shift+C" = mkIf cfg.clipboardHistory.enable {
            title = "Clipboard History";
            category = "System & Overlays";
            keywords = ["switchblade" "paste" "copy"];
            action.spawn = [(lib.getExe cfg.package) clipboardUrl];
          };

          # Niri has no GlobalShortcuts portal, so the built-in hotkey never fires.
          "Mod+Alt+Space" = {
            title = "Toggle Switchblade";
            category = "Applications";
            keywords = ["launcher" "switchblade" "clipboard" "calculator"];
            props.repeat = false;
            action.spawn = [(lib.getExe cfg.package) "--toggle"];
          };

          "Mod+Alt+F" = {
            title = "Search Files (Switchblade)";
            category = "Applications";
            keywords = ["files" "search" "switchblade"];
            props.repeat = false;
            action.spawn = [(lib.getExe cfg.package) "switchblade://command/search_files"];
          };
        };

        hyprland.keybindings."SUPER + SHIFT + C" = mkIf cfg.clipboardHistory.enable {
          title = "Clipboard History";
          category = "Applications";
          keywords = ["switchblade" "clipboard" "paste" "history"];
          exec = "${lib.getExe cfg.package} ${clipboardUrl}";
        };
      };
    };
  };
}
