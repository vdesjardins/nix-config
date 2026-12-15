{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.poc.bad-dangling-on-disable;
in {
  options.modules.poc.bad-dangling-on-disable = {
    enable = lib.mkEnableOption "violating fixture: dangling unit on disable";
    helper.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Sub-feature that forgets to gate on parent cfg.enable.";
    };
  };

  # VIOLATION: helper service is gated only on cfg.helper.enable, not cfg.enable.
  # When a user enables both and later disables the parent module, the unit lingers.
  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      home.packages = [pkgs.hello];
    })
    (lib.mkIf cfg.helper.enable {
      systemd.user.services.poc-dangling-helper = {
        Unit.Description = "Dangling helper service";
        Service.ExecStart = lib.getExe pkgs.hello;
      };
    })
  ];
}
