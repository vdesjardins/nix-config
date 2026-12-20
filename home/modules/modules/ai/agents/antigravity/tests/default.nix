{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  disabled = (home.extendModules {modules = [{modules.ai.agents.antigravity.enable = lib.mkForce false;}];}).config;
in {
  systems = ["x86_64-linux"];
  assertions = {
    globalHooksMergedOnActivation = cfg.home.activation ? antigravityGlobalHooks;
    disablingRemovesMerge = !(disabled.home.activation ? antigravityGlobalHooks);
  };
  checks = {
    hookMerge = pkgs.runCommand "antigravity-hook-merge" {nativeBuildInputs = [pkgs.jq];} ''
      merge() {
        bash ${../merge-hooks.sh} jq "$1" config/hooks.json config/state.json
      }
      echo '{}' >none.json
      echo '{"rex":{"SessionStart":[]}}' >rex.json

      merge none.json
      test ! -e config

      mkdir config
      echo '{"other":{"Stop":[]}}' >config/hooks.json
      merge rex.json
      merge rex.json
      jq -e 'keys == ["other", "rex"]' config/hooks.json
      merge none.json
      jq -e 'keys == ["other"]' config/hooks.json
      test ! -e config/state.json

      echo 'not json' >config/hooks.json
      ! merge rex.json
      grep -qx 'not json' config/hooks.json
      test "$(ls config)" = hooks.json
      touch "$out"
    '';
  };
}
