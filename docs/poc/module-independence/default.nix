# Entry point for the non-production module independence PoC.
# Run with:
#   nix develop -c nix eval --impure --json --file docs/poc/module-independence/default.nix \
#     --arg flake 'builtins.getFlake (toString ./.)'
{flake}: let
  harness = import ../../../checks/module-independence-eval.nix {
    inherit flake;
    system = "x86_64-linux";
  };
in {
  # 1. Real compliant repository modules
  repo_tokscale = harness.checkModule {
    name = "repo: ai/tools/tokscale.nix";
    module = ../../../home/modules/modules/ai/tools/tokscale.nix;
    optionPath = ["modules" "ai" "tools" "tokscale"];
  };

  repo_waybar = harness.checkModule {
    name = "repo: desktop/extensions/waybar/default.nix";
    module = ../../../home/modules/modules/desktop/extensions/waybar/default.nix;
    optionPath = ["modules" "desktop" "extensions" "waybar"];
    extraEnableConfig = {
      modules.desktop.extensions.waybar.music.enable = true;
    };
  };

  # 2. Compliant fixture with legitimate explicit dependency (consumer interface)
  fixture_compliant_explicit_dep = harness.checkModule {
    name = "fixture: compliant-explicit-dep.nix";
    module = ./fixtures/compliant-explicit-dep.nix;
    optionPath = ["modules" "poc" "compliant-explicit-dep"];
    explicitDeps = [./fixtures/mock-consumer.nix];
    extraProjection = cfg: {
      consumerKeybindings = builtins.sort builtins.lessThan (
        builtins.attrNames (cfg.modules.poc.consumer.keybindings or {})
      );
    };
  };

  # 3. Deliberately violating fixtures
  fixture_bad_missing_enable_guard = harness.checkModule {
    name = "fixture: bad-missing-enable-guard.nix (expected FAIL)";
    module = ./fixtures/bad-missing-enable-guard.nix;
    optionPath = ["modules" "poc" "bad-missing-enable-guard"];
  };

  fixture_bad_dangling_on_disable = harness.checkModule {
    name = "fixture: bad-dangling-on-disable.nix (expected FAIL)";
    module = ./fixtures/bad-dangling-on-disable.nix;
    optionPath = ["modules" "poc" "bad-dangling-on-disable"];
    extraEnableConfig = {
      modules.poc.bad-dangling-on-disable.helper.enable = true;
    };
  };

  # Note: builtins.tryEval only catches `throw`/`assert`, not missing-attribute
  # errors. Evaluate this attribute directly to observe the hard isolation failure:
  #   nix develop -c nix eval --impure --json --file docs/poc/module-independence/default.nix hardFailureCases.fixture_bad_implicit_file_dep
  hardFailureCases = {
    fixture_bad_implicit_file_dep = harness.checkModule {
      name = "fixture: bad-implicit-file-dep.nix (expected EVAL ERROR)";
      module = ./fixtures/bad-implicit-file-dep.nix;
      optionPath = ["modules" "poc" "bad-implicit-file-dep"];
    };
  };
}
