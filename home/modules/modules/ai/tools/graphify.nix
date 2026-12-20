{
  config,
  lib,
  my-packages,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools.graphify;

  # skill.md is installed by setuptools into the package's site-packages
  skillMd = "${my-packages.graphify}/${my-packages.graphify.pythonModule.sitePackages}/graphify/skill.md";
in {
  options.modules.ai.tools.graphify = {
    enable = mkEnableOption "graphify - Claude Code skill to turn code/docs into queryable knowledge graph";
  };

  config = mkIf cfg.enable {
    # Install the graphify CLI (buildPythonPackage wraps entry points under bin/)
    home.packages = [my-packages.graphify];

    modules.ai.registry.skills.graphify = {
      layout = "file";
      source = skillMd;
    };
  };
}
