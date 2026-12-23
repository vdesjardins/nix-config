{
  flake,
  pkgs,
  system,
  lib,
}: let
  homeName =
    if system == "aarch64-darwin"
    then "inf10906@FCV4TW0H2P"
    else "vince@v";
  home = flake.homeConfigurations.${homeName};
  extend = settings: (home.extendModules {modules = [settings];}).config;

  cfg = extend {
    modules.ai = {
      tools.sandbox-runtime.enable = lib.mkForce true;
      agents = lib.genAttrs ["pi" "claude-code" "codex" "antigravity" "opencode" "zaly"] (_: {
        enable = lib.mkForce true;
      });
    };
  };
  disabled = extend {
    modules.ai.mcp.knowledge-base.enable = lib.mkForce false;
  };
  noSkill = extend {
    modules.ai.mcp.knowledge-base.skills.enable = lib.mkForce false;
  };
  noDirectWrites = extend {
    modules.ai.mcp.knowledge-base.allowDirectWrites = lib.mkForce false;
  };
  overlapCfg = extend {
    modules.ai.mcp.knowledge-base.allowedFolders = lib.mkForce ["notes" "journal"];
  };
  traversalCfg = extend {
    modules.ai.mcp.knowledge-base.allowedFolders = lib.mkForce ["../secret"];
  };
  hiddenCfg = extend {
    modules.ai.mcp.knowledge-base.allowedFolders = lib.mkForce [".obsidian"];
  };

  entries = c: {
    pi = c.modules.ai.agents.pi.mcpServers;
    claude = c.modules.ai.agents.claude-code.mcpServers;
    codex = c.modules.ai.agents.codex.mcpServers;
    antigravity = c.modules.ai.agents.antigravity.mcpServers;
    opencode = c.programs.opencode.settings.mcp.servers or {};
    zaly = c.modules.ai.agents.zaly.mcpServers;
    nixvim = c.modules.desktop.editors.nixvim.ai.mcpServers;
  };
  servers = entries cfg;
  absent = c: lib.all (server: !(server ? knowledge-base)) (lib.attrValues (entries c));
  hasPackage = c: builtins.any (p: (p.pname or p.name or "") == "knowledge-base-mcp") c.home.packages;
  hasFailedAssertion = c: !(builtins.tryEval (builtins.deepSeq c.assertions true)).success;
  command = lib.getExe cfg.modules.ai.mcp.knowledge-base.package;
  vaultPath = cfg.modules.ai.mcp.knowledge-base.vaultPath;
  notesDir = "${vaultPath}/notes";
  journalDir = "${vaultPath}/journal";
  srtFs = c: c.modules.ai.tools.sandbox-runtime.filesystem;
  srtJson = c: builtins.fromJSON c.home.file.".srt-settings.json".text;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];

  assertions = {
    roleEnabled = cfg.modules.ai.mcp.knowledge-base.enable;
    defaultScopeIsNotesOnly =
      cfg.modules.ai.mcp.knowledge-base.allowedFolders
      == ["notes"]
      && cfg.modules.ai.mcp.knowledge-base.privateFolders == ["journal"]
      && cfg.modules.ai.mcp.knowledge-base.allowDirectWrites;
    sandboxAllowsNotesAndDeniesJournal =
      builtins.elem "." (srtJson cfg).filesystem.allowWrite
      && builtins.elem notesDir (srtJson cfg).filesystem.allowWrite
      && builtins.elem journalDir (srtJson cfg).filesystem.denyRead
      && builtins.elem journalDir (srtJson cfg).filesystem.denyWrite;
    disablingDirectWritesRemovesSandboxWrite =
      !(builtins.elem notesDir (srtFs noDirectWrites).allowWrite)
      && builtins.elem journalDir (srtFs noDirectWrites).denyRead
      && builtins.elem journalDir (srtFs noDirectWrites).denyWrite;
    disablingModuleRemovesSandboxRules =
      !(builtins.elem notesDir (srtFs disabled).allowWrite)
      && !(builtins.elem journalDir (srtFs disabled).denyRead)
      && !(builtins.elem journalDir (srtFs disabled).denyWrite);
    packageInstalled = hasPackage cfg;
    skillRegistered = cfg.modules.ai.registry.skills ? knowledge-base;
    allAgentsWired = lib.all (server: server ? knowledge-base) (lib.attrValues servers);
    commonStdioCommand = lib.all (name: servers.${name}.knowledge-base.command == command && servers.${name}.knowledge-base.args == ["mcp"]) ["pi" "claude" "codex" "antigravity" "zaly" "nixvim"];
    openCodeV2Schema =
      servers.opencode.knowledge-base.command
      == [command "mcp"]
      && servers.opencode.knowledge-base.type == "local"
      && !servers.opencode.knowledge-base.disabled;
    nativeEnableFlags =
      servers.pi.knowledge-base.enabled
      && servers.claude.knowledge-base.enabled
      && servers.codex.knowledge-base.enabled
      && !servers.antigravity.knowledge-base.disabled
      && servers.zaly.knowledge-base.enabled;
    nativeTransportTypes = servers.claude.knowledge-base.type == "stdio" && servers.zaly.knowledge-base.type == "stdio";
    moduleDisablesCleanly =
      absent disabled
      && !(hasPackage disabled)
      && !(disabled.modules.ai.registry.skills ? knowledge-base);
    skillsDisableIndependently =
      !(noSkill.modules.ai.registry.skills ? knowledge-base)
      && (hasPackage noSkill);
    unrelatedServerSurvives = disabled.modules.ai.agents.pi.mcpServers ? context7;
    rejectsOverlappingScope = hasFailedAssertion overlapCfg;
    rejectsTraversalFolder = hasFailedAssertion traversalCfg;
    rejectsHiddenFolder = hasFailedAssertion hiddenCfg;
  };

  checks.mcp =
    pkgs.runCommand "knowledge-base-mcp-tests" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      python3 ${./test_knowledge_base_mcp.py} ${command}
      touch $out
    '';
}
