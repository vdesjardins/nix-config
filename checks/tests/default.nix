{
  flake,
  pkgs,
  system,
  lib,
  ...
}: let
  runner = import ../module-tests.nix {inherit lib;};
  nixfTidyHook = import ../nixf-tidy.nix {inherit lib pkgs;};
  moduleIndependenceHook = import ../module-independence.nix {inherit pkgs;};
  run = flake:
    runner.mkChecks {
      root = ./fixtures;
      inherit flake pkgs system;
    };
  isolated = module: settings:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {inherit (flake) inputs;};
      modules = [
        module
        settings
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
        }
      ];
    }).config;
  modulesRoot = ../../home/modules/modules;
  compositor = name:
    isolated (modulesRoot + "/desktop/window-managers/${name}") {
      modules.desktop.window-managers.${name} = {
        enable = true;
        wallpapersPath = "/wallpapers";
      };
    };
  valid = run {};
  rejects = flake: !(builtins.tryEval (builtins.deepSeq (run flake)."module-basic-assertions".drvPath true)).success;
in {
  assertions =
    (import ./independence {inherit flake system lib;})
    // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      isolatedZoxide = let
        cfg = isolated (modulesRoot + "/shell/zoxide") {
          modules.shell.zoxide.enable = true;
          programs.zsh.enable = true;
        };
      in
        cfg.programs.zoxide.enableZshIntegration && !cfg.programs.zoxide.enableNushellIntegration;
      isolatedNiri = (compositor "niri").wayland.windowManager.niri.settings.binds ? "Mod+H";
      isolatedHyprland = (compositor "hyprland").wayland.windowManager.hyprland.settings.bind != [];
      isolatedNixvim = let
        cfg = isolated (modulesRoot + "/desktop/editors/nixvim") {
          imports = [flake.homeModules.nixvim (modulesRoot + "/ai/registry")];
          modules.desktop.editors.nixvim.enable = true;
        };
      in
        cfg.xdg.mimeApps.defaultApplications."text/csv" == ["nvim.desktop"] && !(cfg.xdg.desktopEntries ? nvim-csv);
    }
    // {
      isolationBatchesCoverEveryCheckExactlyOnce = let
        keys = lib.concatLists (flake.lib.isolationGroups system);
      in
        builtins.sort builtins.lessThan keys
        == builtins.attrNames (flake.lib.isolationResults system)
        && lib.all (key: builtins.hasAttr key flake.checks.${system}) keys;
      discoversOnlyEntrypoints = map (suite: suite.relative) (runner.discover ./fixtures) == ["basic" "skipped"];
      registersAssertions = builtins.hasAttr "module-basic-assertions" valid;
      registersScriptChecks = builtins.hasAttr "module-basic-check-script" valid;
      skipsUnsupportedSystems = !(builtins.hasAttr "module-skipped-assertions" valid);
      hasAggregate = builtins.hasAttr "module-tests" valid;
      rejectsFailedAssertions = rejects {failFixture = true;};
      rejectsNonBooleanAssertions = rejects {badType = true;};
      nixfTidyHookEnabled = nixfTidyHook.enable && nixfTidyHook.name == "nixf-tidy";
      moduleIndependenceHookEnabled =
        moduleIndependenceHook.enable && moduleIndependenceHook.name == "module-independence";
    };
  checks = {
    fixture-script = valid.module-basic-check-script;
    nixf-tidy-hook = pkgs.runCommand "nixf-tidy-hook-test" {} ''
      cat > clean.nix <<'EOF'
      {x}: toString x
      EOF
      ${nixfTidyHook.entry} clean.nix

      cat > prelude-prefix.nix <<'EOF'
      {x}: builtins.toString x
      EOF
      if ${nixfTidyHook.entry} prelude-prefix.nix 2> prelude.err; then
        echo "Expected nixf-tidy hook to fail on prelude builtins. prefix" >&2
        exit 1
      fi
      grep -q "sema-primop-removed-prefix" prelude.err

      cat > unused-let.nix <<'EOF'
      let unused = 1; in 2
      EOF
      if ${nixfTidyHook.entry} unused-let.nix 2> unused.err; then
        echo "Expected nixf-tidy hook to fail on unused let binding" >&2
        exit 1
      fi
      grep -q "sema-unused-def-let" unused.err

      touch "$out"
    '';
    module-independence-hook = pkgs.runCommand "module-independence-hook-test" {} ''
      mkdir -p home/modules/modules/shell/demo
      cat > home/modules/modules/shell/demo/default.nix <<'EOF'
      {config, lib, ...}: let
        cfg = config.modules.shell.demo;
        homeDir = config.modules.home.configDirectory;
        agents = config.modules.ai.agents;
      in {
        options.modules.shell.demo.enable = lib.mkEnableOption "demo";
        config = lib.mkIf cfg.enable {
          programs.demo.enable = config.programs.zsh.enable && homeDir != "" && agents != {};
        };
      }
      EOF
      ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/default.nix

      cat > home/modules/modules/shell/demo/bad-generated-file.nix <<'EOF'
      {config, ...}: {
        a = config.xdg.configFile."foo".text;
        b = config.home.file.".bar".source;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/bad-generated-file.nix 2> gen.err; then
        echo "Expected module-independence hook to fail on generated file reads" >&2
        exit 1
      fi
      grep -q ":2: \[IMPLICIT_GENERATED_FILE_READ\]" gen.err
      grep -q ":3: \[IMPLICIT_GENERATED_FILE_READ\]" gen.err

      cat > home/modules/modules/shell/demo/bad-cross-module.nix <<'EOF'
      {config, ...}: {
        enableZsh = config.modules.shell.zsh.enable;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/bad-cross-module.nix 2> cross.err; then
        echo "Expected module-independence hook to fail on undeclared cross-module read" >&2
        exit 1
      fi
      grep -q ":2: \[CROSS_MODULE_CONFIG_READ\]" cross.err

      mkdir -p home/modules/modules/ai/tools
      cat > home/modules/modules/ai/tools/skillspector.nix <<'EOF'
      {config, ...}: {
        files = config.home.file;
      }
      EOF
      ${moduleIndependenceHook.entry} home/modules/modules/ai/tools/skillspector.nix

      if ${moduleIndependenceHook.entry} --no-grandfather home/modules/modules/ai/tools/skillspector.nix 2> nogf.err; then
        echo "Expected --no-grandfather to flag grandfathered violation" >&2
        exit 1
      fi
      grep -q ":2: \[IMPLICIT_GENERATED_FILE_READ\]" nogf.err

      cat > home/modules/modules/ai/tools/skillspector.nix <<'EOF'
      {config, ...}: {
        files = config.home.file;
        badNewRead = config.modules.desktop.terminal.ghostty.enable;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/ai/tools/skillspector.nix 2> newviol.err; then
        echo "Expected new non-grandfathered read in grandfathered file to fail" >&2
        exit 1
      fi
      grep -q ":3: \[CROSS_MODULE_CONFIG_READ\]" newviol.err

      # Finding 1: grandfather count limit & descendant rejection
      cat > home/modules/modules/ai/tools/skillspector.nix <<'EOF'
      {config, ...}: {
        first = config.home.file;
        second = config.home.file;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/ai/tools/skillspector.nix 2> count.err; then
        echo "Expected second occurrence of grandfathered read to fail" >&2
        exit 1
      fi
      grep -q ":3: \[IMPLICIT_GENERATED_FILE_READ\]" count.err

      mkdir -p home/modules/modules/ai/tools
      cat > home/modules/modules/ai/tools/skillspector.nix <<'EOF'
      {config, ...}: {
        bad = config.xdg.configFile."unrelated".text;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/ai/tools/skillspector.nix 2> skill.err; then
        echo "Expected unused xdg.configFile allowance in skillspector to fail" >&2
        exit 1
      fi
      grep -q ":2: \[IMPLICIT_GENERATED_FILE_READ\]" skill.err

      # Finding 2: unrelated local attrset cannot grant sibling namespace ownership
      cat > home/modules/modules/shell/demo/local-options.nix <<'EOF'
      {config, ...}: let
        unused = { options.modules.other = {}; };
      in {
        x = config.modules.other.foo;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/local-options.nix 2> localopt.err; then
        echo "Expected unrelated local options.modules.* attrset not to grant ownership" >&2
        exit 1
      fi
      grep -q ":4: \[CROSS_MODULE_CONFIG_READ\]" localopt.err

      # Finding 3: equivalent static Nix reads (parens, ?, inherit, let-alias)
      cat > home/modules/modules/shell/demo/indirect.nix <<'EOF'
      {config, ...}: let
        m = config.modules;
        inherit (config.home) file;
      in {
        a = (config.xdg).configFile;
        b = config ? home.file;
        c = m.other.enable;
        d = file;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/indirect.nix 2> indirect.err; then
        echo "Expected indirect static Nix reads to fail" >&2
        exit 1
      fi
      grep -q ":3: \[IMPLICIT_GENERATED_FILE_READ\]" indirect.err
      grep -q ":5: \[IMPLICIT_GENERATED_FILE_READ\]" indirect.err
      grep -q ":6: \[IMPLICIT_GENERATED_FILE_READ\]" indirect.err
      grep -q ":7: \[CROSS_MODULE_CONFIG_READ\]" indirect.err

      # Finding 4: component boundaries & dynamic segments
      cat > home/modules/modules/shell/demo/boundaries.nix <<'EOF'
      {config, ...}: {
        a = config.modules.''${"other"}.home.foo;
        b = config.modules."ai.agents".private;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/boundaries.nix 2> bound.err; then
        echo "Expected dynamic/dotted component boundary tricks to fail" >&2
        exit 1
      fi
      grep -q ":2: \[CROSS_MODULE_CONFIG_READ\]" bound.err
      grep -q ":3: \[CROSS_MODULE_CONFIG_READ\]" bound.err

      # Finding 5: shared AI interface allows registry & <provider>.enable, rejects provider settings
      cat > home/modules/modules/shell/demo/ai-ok.nix <<'EOF'
      {config, ...}: {
        a = config.modules.ai.agents;
        b = config.modules.ai.agents.claude-code.enable;
      }
      EOF
      ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/ai-ok.nix

      cat > home/modules/modules/shell/demo/ai-bad.nix <<'EOF'
      {config, ...}: {
        a = config.modules.ai.agents.claude-code.settings;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/ai-bad.nix 2> aibad.err; then
        echo "Expected provider-private AI agent setting read to fail" >&2
        exit 1
      fi
      grep -q ":2: \[CROSS_MODULE_CONFIG_READ\]" aibad.err

      cat > home/modules/modules/shell/demo/registry-ok.nix <<'EOF'
      {config, ...}: {
        r = config.modules.ai.registry.roots or {};
      }
      EOF
      ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/registry-ok.nix

      cat > home/modules/modules/shell/demo/registry-bad.nix <<'EOF'
      {config, ...}: {
        t = config.modules.ai.registry.targets;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/registry-bad.nix 2> regbad.err; then
        echo "Expected non-consumer registry target read to fail" >&2
        exit 1
      fi
      grep -q ":2: \[CROSS_MODULE_CONFIG_READ\]" regbad.err

      cat > home/modules/modules/shell/demo/mcp-ok.nix <<'EOF'
      {config, ...}: {
        r = config.modules.ai.registry.resolveMcp "demo";
      }
      EOF
      ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/mcp-ok.nix

      cat > home/modules/modules/shell/demo/mcp-bad.nix <<'EOF'
      {config, ...}: {
        s = config.modules.ai.registry.mcpServers;
      }
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/mcp-bad.nix 2> mcpbad.err; then
        echo "Expected non-consumer MCP registry server read to fail" >&2
        exit 1
      fi
      grep -q ":2: \[CROSS_MODULE_CONFIG_READ\]" mcpbad.err

      # Finding 6: fail closed on unknown namespace and symlinks
      cat > outside.nix <<'EOF'
      {config, ...}: { x = config.modules.shell.zsh.enable; }
      EOF
      if ${moduleIndependenceHook.entry} outside.nix 2> outside.err; then
        echo "Expected file outside modules root without --namespace to fail closed" >&2
        exit 1
      fi
      grep -q "\[UNKNOWN_NAMESPACE\]" outside.err

      ln -s bad-cross-module.nix home/modules/modules/shell/demo/symlink.nix
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/symlink.nix 2> symlink.err; then
        echo "Expected symlinked module file to fail closed" >&2
        exit 1
      fi
      grep -q "\[UNSUPPORTED_SYMLINK\]" symlink.err

      # Finding 7: shadowed `config` does not cause false positives
      cat > home/modules/modules/shell/demo/shadow.nix <<'EOF'
      {config, ...}: let
        localVal = let config = { home.file = 1; }; in config.home.file;
        fn = { config }: config.home.file;
      in {
        inherit localVal fn;
      }
      EOF
      ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/shadow.nix

      # Finding 8: malformed Nix file fails closed with PARSE_ERROR
      cat > home/modules/modules/shell/demo/broken.nix <<'EOF'
      {config, ...}: {
      EOF
      if ${moduleIndependenceHook.entry} home/modules/modules/shell/demo/broken.nix 2> parse.err; then
        echo "Expected malformed Nix file to fail with PARSE_ERROR" >&2
        exit 1
      fi
      grep -q "\[PARSE_ERROR\]" parse.err

      # Finding 9: literal `::` filename is not split as a namespace directive
      cat > 'home/modules/modules/shell/demo/a::modules.other.nix' <<'EOF'
      {config, ...}: {
        x = config.modules.other.foo;
      }
      EOF
      if ${moduleIndependenceHook.entry} 'home/modules/modules/shell/demo/a::modules.other.nix' 2> colon.err; then
        echo "Expected literal :: filename not to override namespace" >&2
        exit 1
      fi
      grep -q ":2: \[CROSS_MODULE_CONFIG_READ\]" colon.err

      touch "$out"
    '';
  };
}
