{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.roles.ops.virtualization;
in {
  options.roles.ops.virtualization.enable = lib.mkEnableOption "virtualization tools";

  config = lib.mkIf cfg.enable {
    home.packages = [pkgs.qemu] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [pkgs.OVMF];
  };
}
