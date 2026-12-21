{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  withoutZaly = extend {modules.ai.agents.zaly.enable = lib.mkForce false;};

  evalStandalone = extra:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        my-packages = flake.packages.${system};
        inherit (flake) inputs;
      };
      modules = [
        ../.
        ../../../registry
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = "24.11";
          };
        }
        extra
      ];
    }).config;

  # A directory skill whose SKILL.md is itself a link, and a single-file skill.
  skillsStandalone = evalStandalone {
    modules.ai = {
      agents.zaly.enable = true;
      registry.skills = {
        linked-dir.source = pkgs.linkFarm "linked-dir" {
          "SKILL.md" = pkgs.writeText "linked-dir.md" "---\nname: linked-dir\ndescription: fixture\n---\n";
        };
        single-file = {
          layout = "file";
          source = pkgs.writeText "single-file.md" "---\nname: single-file\ndescription: fixture\n---\n";
        };
      };
    };
  };
  disabledStandalone = evalStandalone {};
  enabledStandalone = evalStandalone {
    modules.ai.agents.zaly.enable = true;
  };
  configuredStandalone = evalStandalone {
    modules.ai.agents.zaly = {
      enable = true;
      settings = {
        reasoning = "high";
        ui.theme = "tokyonight-moon";
      };
      models.ollama = {
        name = "Ollama";
        api = "openai";
        baseUrl = "http://127.0.0.1:11434/v1";
      };
      mcpServers = {
        demo = {
          type = "stdio";
          command = "demo-mcp";
          args = ["--stdio"];
          enabled = true;
        };
        disabled-demo = {
          type = "stdio";
          command = "disabled-mcp";
          args = [];
          enabled = false;
        };
      };
    };
  };

  hasPkg = name: c: lib.any (p: (p.pname or p.name or "") == name) c.home.packages;
  zalyPkg = cfg.modules.ai.agents.zaly.package;
in {
  systems = ["x86_64-linux"];
  assertions = {
    disabledByDefault =
      !disabledStandalone.modules.ai.agents.zaly.enable
      && !(hasPkg "zaly" disabledStandalone)
      && !(disabledStandalone.xdg.configFile ? "zaly/nix-config.json")
      && !(disabledStandalone.xdg.configFile ? "zaly/models.json")
      && !(disabledStandalone.modules.ai.registry.roots ? zaly)
      && !(disabledStandalone.home.activation ? zalySettings);

    enabledInstallsPackageAndSandboxDeps =
      hasPkg "zaly" enabledStandalone
      && hasPkg "bubblewrap" enabledStandalone
      && hasPkg "socat" enabledStandalone
      && enabledStandalone.xdg.configFile ? "zaly/nix-config.json"
      && !(enabledStandalone.xdg.configFile ? "zaly/models.json")
      && enabledStandalone.modules.ai.registry.roots.zaly == "/home/test/.config/zaly/skills"
      && enabledStandalone.home.activation ? zalySettings;

    modelsOptionWritesFileOnlyWhenSet =
      configuredStandalone.xdg.configFile ? "zaly/models.json";

    noCredentialsInStoreConfig =
      !(configuredStandalone.xdg.configFile ? "zaly/auth.json")
      && !(configuredStandalone.xdg.configFile ? "zaly/mcp-auth.json")
      && !(configuredStandalone.home.file ? ".local/state/zaly/auth.json");

    enabledInFullHome =
      cfg.modules.ai.agents.zaly.enable
      && hasPkg "zaly" cfg
      && cfg.modules.ai.registry.roots ? zaly;

    disablingZalyRemovesContributions =
      !(hasPkg "zaly" withoutZaly)
      && !(withoutZaly.xdg.configFile ? "zaly/nix-config.json")
      && !(withoutZaly.modules.ai.registry.roots ? zaly)
      && !(withoutZaly.home.activation ? zalySettings)
      && withoutZaly.modules.ai.registry.roots ? pi;
  };

  checks = {
    mergeConfig = pkgs.runCommand "zaly-merge-config-test" {nativeBuildInputs = [pkgs.python3];} ''
      python3 - ${../merge-config.py} ${configuredStandalone.xdg.configFile."zaly/nix-config.json".source} <<'PY'
      import json
      import os
      import subprocess
      import sys
      import tempfile
      from pathlib import Path

      script, nix_config = Path(sys.argv[1]), Path(sys.argv[2])

      rendered = json.loads(nix_config.read_text())
      assert rendered["reasoning"] == "high"
      assert rendered["ui"]["theme"] == "tokyonight-moon"
      assert rendered["mcp"]["demo"]["command"] == "demo-mcp"
      assert "enabled" not in rendered["mcp"]["demo"]
      assert "enabled" not in rendered["mcp"]["disabled-demo"]
      assert rendered["resources"]["."]["mcp"]["servers"] == ["!disabled-demo"]

      with tempfile.TemporaryDirectory() as tmp:
          root = Path(tmp)
          empty_src = root / "empty.json"
          empty_src.write_text("{}\n")
          dest = root / "zaly" / "config.json"
          manifest = root / "zaly" / ".nix-managed.json"

          # Empty desired with no manifest is a clean no-op.
          subprocess.run([sys.executable, str(script), str(empty_src), str(dest), str(manifest)], check=True)
          assert not dest.exists()
          assert not manifest.exists()

          # Pre-existing symlinked config with user keys must be atomically replaced,
          # preserving unmanaged keys.
          dest.parent.mkdir(parents=True)
          target = root / "ro-config.json"
          target.write_text(json.dumps({"trust": "always", "ui": {"images": False}}))
          os.symlink(target, dest)

          subprocess.run([sys.executable, str(script), str(nix_config), str(dest), str(manifest)], check=True)
          assert not dest.is_symlink()
          merged = json.loads(dest.read_text())
          assert merged["trust"] == "always"
          assert merged["ui"]["images"] is False
          assert merged["ui"]["theme"] == "tokyonight-moon"
          assert merged["reasoning"] == "high"
          assert merged["mcp"]["demo"]["type"] == "stdio"

          # Removing Nix-managed keys cleans them up while keeping user keys intact.
          subprocess.run([sys.executable, str(script), str(empty_src), str(dest), str(manifest)], check=True)
          cleaned = json.loads(dest.read_text())
          assert cleaned["trust"] == "always"
          assert cleaned["ui"] == {"images": False}
          assert "reasoning" not in cleaned
          assert "mcp" not in cleaned
      PY
      touch "$out"
    '';

    discoversInstalledSkills = pkgs.runCommand "zaly-skill-discovery-test" {nativeBuildInputs = [pkgs.nodejs];} ''
      export HOME="$PWD/home"
      mkdir -p "$HOME/.config"
      ln -s ${skillsStandalone.home-files}/.config/zaly "$HOME/.config/zaly"
      node ${./discover-skills.mjs} ${zalyPkg}/lib/node_modules/@zaly/cli/node_modules/@zaly > found
      for name in linked-dir single-file; do
        grep -qx "$HOME/.config/zaly/skills/$name/SKILL.md" found
      done
      touch "$out"
    '';

    binaryVersion = pkgs.runCommand "zaly-binary-version-test" {} ''
      export HOME="$PWD/home"
      mkdir -p "$HOME"
      version="$(${lib.getExe zalyPkg} --version)"
      test "$version" = "${zalyPkg.version}"
      touch "$out"
    '';

    renderedMcpConfigValidates = pkgs.runCommand "zaly-rendered-mcp-config-test" {nativeBuildInputs = [pkgs.python3];} ''
      export ZALY_ROOT="$PWD/zaly-root"
      mkdir -p "$ZALY_ROOT/config"
      cp ${cfg.xdg.configFile."zaly/nix-config.json".source} "$ZALY_ROOT/config/config.json"

      python3 - "$ZALY_ROOT/config/config.json" <<'PY'
      import json
      import sys

      data = json.load(open(sys.argv[1]))
      mcp = data["mcp"]
      for name in ("browse", "context7", "fff", "git", "github", "grafana", "grep-app", "kubernetes", "memory_service", "sequential-thinking"):
          assert name in mcp, f"missing MCP server {name}"
          assert "enabled" not in mcp[name], f"leaked enabled field in {name}"
      disabled = set(data["resources"]["."]["mcp"]["servers"])
      assert "!context7" in disabled
      assert "!browse" not in disabled
      assert "!fff" not in disabled
      assert "!grep-app" not in disabled
      assert "!memory_service" not in disabled
      assert "!sequential-thinking" not in disabled
      PY

      output="$(${lib.getExe zalyPkg} --print-config 2>&1)"
      if printf '%s' "$output" | grep -qi "invalid"; then
        printf '%s\n' "$output"
        exit 1
      fi
      touch "$out"
    '';
  };
}
