{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;

  inherit (import ../../../../../../lib/skill-source.nix {inherit lib;}) mkSkillSource patchSkillScripts;

  cfg = config.modules.ai.skills.dispatch;

  skillSource = patchSkillScripts {
    inherit pkgs;
    name = "skill-dispatch";
    source = mkSkillSource {
      path = ./.;
      name = "skill-dispatch-src";
    };
  };

  dispatchLs = pkgs.runCommand "dispatch-ls" {} ''
    mkdir -p "$out/bin"
    ln -s "${skillSource}/scripts/dispatch_ls.py" "$out/bin/dispatch-ls"
  '';
in {
  options.modules.ai.skills.dispatch = {
    enable = mkEnableOption "dispatch skill for AI assistants";
  };

  config = mkIf cfg.enable {
    home.packages = [dispatchLs];

    modules.ai.registry.skills.dispatch = {
      source = skillSource;
      recursive = true;
    };
  };
}
