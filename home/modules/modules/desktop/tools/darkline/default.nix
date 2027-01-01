{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkBefore mkEnableOption mkIf mkOption types;

  cfg = config.modules.desktop.tools.darkline;

  # Upstream's BUNDLE_ID (apps/desktop/src/brand.rs), which names the installed
  # desktop entry; packaging/ly.anoma.Darkline.desktop is not what the package
  # installs.
  desktopEntry = "anomaly.darkline.desktop";
in {
  options.modules.desktop.tools.darkline = {
    enable = mkEnableOption "Darkline PDF reader and editor";

    package = mkOption {
      type = types.package;
      default = inputs.darkline.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "inputs.darkline.packages.\${system}.default";
      description = "Darkline package; provides the app and the `darkline` CLI.";
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    home.packages = [cfg.package];

    modules.ai.registry.mcpServers.darkline = {
      command = lib.getExe' cfg.package "darkline";
      args = ["mcp"];
    };

    # Ordered first rather than forced, so another viewer's default stays as the
    # fallback when both are enabled.
    xdg.mimeApps.defaultApplications."application/pdf" = mkBefore [desktopEntry];
  };
}
