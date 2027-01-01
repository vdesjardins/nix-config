{
  config,
  lib,
  my-packages,
  ...
}: {
  options.modules.shell.tools.opentunnel.enable = lib.mkEnableOption "the OpenTunnel CLI (installation only)";

  config = lib.mkIf config.modules.shell.tools.opentunnel.enable {
    home.packages = [my-packages.opentunnel];
  };
}
