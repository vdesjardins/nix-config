{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.ai.tools.hex;
in {
  imports = [inputs.hex.homeManagerModules.hex];

  options.modules.ai.tools.hex = {
    enable = lib.mkEnableOption "Hex local voice dictation";
    autostart = lib.mkEnableOption "Hex startup with the graphical session";
  };

  config = lib.mkIf cfg.enable {
    programs.hex = {
      enable = true;
      inherit (cfg) autostart;
      # Upstream checkPhase fails because model.rs tests include_str! an iOS
      # script omitted from the Nix package source.
      # WAITING(hex): re-enable checks once the package source includes that script.
      package = inputs.hex.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs {
        doCheck = false;
      };
      settings = {
        paste_with_shift = true;
        release_microphone_while_idle = true;
        "meetings.enabled" = true;
      };
    };

    # Niri's portal backend does not implement GlobalShortcuts. Invoke Hex's
    # service API directly instead; a toggle does not need a key-release bind.
    modules.desktop.window-managers.niri.keybindings."Alt+Space" = {
      title = "Toggle Hex Dictation";
      category = "AI & Dictation";
      keywords = ["dictation" "voice" "speech" "hex" "mic"];
      props = {
        repeat = false;
        allow-inhibiting = false;
      };
      action.spawn = [
        "${pkgs.writeShellScript "hex-dictation-toggle" ''
          exec ${lib.getExe' pkgs.systemd "systemd-cat"} --identifier=hex-shortcut \
            ${lib.getExe config.programs.hex.package} dictation toggle --json
        ''}"
      ];
    };
  };
}
