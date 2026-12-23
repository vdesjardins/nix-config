{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) getExe mkEnableOption mkIf mkOption types;

  cfg = config.modules.ai.mcp.knowledge-base;

  normalizeFolder = f: lib.removeSuffix "/" (lib.removePrefix "/" f);

  badFolder = f: let
    segments = lib.splitString "/" f;
  in
    f
    == ""
    || lib.hasPrefix "/" f
    || lib.hasSuffix "/" f
    || lib.any (s: s == "" || s == "." || s == ".." || lib.hasPrefix "." s) segments;

  overlaps = a: b:
    a == b || lib.hasPrefix "${b}/" a || lib.hasPrefix "${a}/" b;

  scopeConfig = pkgs.writeText "knowledge-base-mcp-config.json" (builtins.toJSON {
    inherit (cfg) vaultPath allowedFolders privateFolders allowDirectWrites;
  });

  knowledgeBaseMcpPackage = pkgs.writeShellApplication {
    name = "knowledge-base-mcp";
    runtimeInputs = [pkgs.python3];
    text = ''
      export KB_MCP_CONFIG="''${KB_MCP_CONFIG:-${scopeConfig}}"
      exec ${getExe pkgs.python3} ${./knowledge_base_mcp.py} "$@"
    '';
  };

  command = getExe cfg.package;
in {
  options.modules.ai.mcp.knowledge-base = {
    enable = mkEnableOption "read-only, folder-scoped knowledge base MCP server";

    vaultPath = mkOption {
      type = types.str;
      default = "${config.home.homeDirectory}/Documents/Obsidian/main";
      description = ''
        Absolute path to the local Markdown vault directory. Defaults to the
        standard Obsidian vault path without coupling to the Obsidian module.
      '';
    };

    allowedFolders = mkOption {
      type = types.listOf types.str;
      default = ["notes"];
      description = ''
        Explicitly approved vault-relative folders exposed read-only to AI
        agents and indexed for search. Everything outside this list is denied.
      '';
    };

    privateFolders = mkOption {
      type = types.listOf types.str;
      default = ["journal"];
      description = ''
        Vault-relative folders kept strictly private and excluded from agent
        access and search indexes. Must not overlap `allowedFolders`.
      '';
    };

    allowDirectWrites = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Allow coding agents to directly create and edit Markdown notes under
        `allowedFolders` on disk. Advertises `writable_paths` via `kb_scope`
        and adds `allowedFolders` to `sandbox-runtime`'s writable paths while
        keeping `privateFolders` denied.
      '';
    };

    skills.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Install the `knowledge-base` agent skill documenting scope, search, and citation conventions.";
    };

    package = mkOption {
      type = types.package;
      default = knowledgeBaseMcpPackage;
      description = "The knowledge-base-mcp CLI and stdio MCP server package.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.allowedFolders != [];
        message = "modules.ai.mcp.knowledge-base.allowedFolders must contain at least one folder.";
      }
      {
        assertion = !(lib.any badFolder cfg.allowedFolders);
        message = "modules.ai.mcp.knowledge-base.allowedFolders must be clean non-hidden vault-relative paths without leading/trailing slashes or `..`.";
      }
      {
        assertion = !(lib.any badFolder cfg.privateFolders);
        message = "modules.ai.mcp.knowledge-base.privateFolders must be clean non-hidden vault-relative paths without leading/trailing slashes or `..`.";
      }
      {
        assertion = !(lib.any (a: lib.any (p: overlaps (normalizeFolder a) (normalizeFolder p)) cfg.privateFolders) cfg.allowedFolders);
        message = "modules.ai.mcp.knowledge-base.allowedFolders must not overlap privateFolders.";
      }
    ];

    home.packages = [cfg.package];

    modules.ai = {
      tools.sandbox-runtime.filesystem = {
        allowWrite = mkIf cfg.allowDirectWrites (map (f: "${cfg.vaultPath}/${f}") cfg.allowedFolders);
        denyRead = map (f: "${cfg.vaultPath}/${f}") cfg.privateFolders;
        denyWrite = map (f: "${cfg.vaultPath}/${f}") cfg.privateFolders;
      };

      registry = {
        mcpServers.knowledge-base = {
          inherit command;
          args = ["mcp"];
        };

        skills.knowledge-base = mkIf cfg.skills.enable {
          layout = "file";
          source = ./SKILL.md;
        };
      };
    };
  };
}
