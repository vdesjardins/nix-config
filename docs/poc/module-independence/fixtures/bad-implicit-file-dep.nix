{
  config,
  lib,
  ...
}: let
  cfg = config.modules.poc.bad-implicit-file-dep;
in {
  options.modules.poc.bad-implicit-file-dep = {
    enable = lib.mkEnableOption "violating fixture: implicit generated-file dependency";
  };

  # VIOLATION: reads another feature's generated xdg.configFile as a source of truth.
  config = lib.mkIf cfg.enable {
    xdg.configFile."poc-derived/copy.conf".text =
      config.xdg.configFile."other-feature/config.toml".text;
  };
}
