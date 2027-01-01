{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.desktop.video.isocast;
in {
  options.modules.desktop.video.isocast = {
    enable = mkEnableOption "Isocast screen and camera recorder";

    package = mkOption {
      type = types.package;
      default = my-packages.isocast;
      defaultText = lib.literalExpression "my-packages.isocast";
      description = "Isocast package to install.";
    };

    mcp.enable = mkEnableOption "the Isocast MCP server for AI agents, which lets them record and stream";
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [cfg.package];

    modules.ai.registry.mcpServers = mkIf cfg.mcp.enable {
      isocast = {
        command = lib.getExe cfg.package;
        args = ["mcp"];
        # The engine's socket and the screen-sharing portal come from the
        # session; some agents start servers with an empty environment.
        env = ["DBUS_SESSION_BUS_ADDRESS" "WAYLAND_DISPLAY" "XDG_RUNTIME_DIR"];
      };
    };
  };
}
