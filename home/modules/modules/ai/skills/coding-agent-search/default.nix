{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkIf;

  cfg = config.modules.ai.skills.coding-agent-search;

  cassSource = cfg.package.src;
in {
  options.modules.ai.skills.coding-agent-search = {
    enable = mkEnableOption "coding-agent-search skill";
    package = lib.mkOption {
      type = lib.types.package;
      description = "Caller-supplied coding-agent-search package whose source contains SKILL.md.";
    };
  };

  config = mkIf cfg.enable {
    # Install the package
    home.packages = [cfg.package];

    modules.ai.registry.skills.coding-agent-search = {
      layout = "file";
      source = "${cassSource}/SKILL.md";
    };
  };
}
