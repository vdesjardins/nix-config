{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.mcp.rea;

  # The registry carries environment variable names only, so engine paths are
  # baked into the command. JAVA_HOME is forced because a project shell's older
  # JDK would make Ghidra fail.
  wrapped = pkgs.symlinkJoin {
    name = "rea-${cfg.package.version}";
    paths = [cfg.package];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      for bin in rea rea-agents; do
        wrapProgram "$out/bin/$bin" \
          --suffix PATH : ${lib.makeBinPath [pkgs.procps]} \
          ${lib.optionalString cfg.ghidra.enable ''
        --set-default GHIDRA_INSTALL_DIR ${cfg.ghidra.package}/lib/ghidra \
        --set JAVA_HOME ${cfg.ghidra.jdk.home}
      ''}
      done
    '';
    meta.mainProgram = "rea";
  };

  # SkillSpector cannot parse this inline JSON and blocks the whole skill, so
  # spell it the way the skill writes its other parameters.
  skill = pkgs.runCommand "rea-skill-${cfg.package.version}" {} ''
    cp -r ${cfg.package}/lib/node_modules/rea-agents/skills/reverse-engineer-anything "$out"
    chmod -R u+w "$out"
    substituteInPlace "$out/SKILL.md" "$out/references/connection-and-recovery.md" \
      --replace-fail '{"detail": "complete"}' 'detail: "complete"'
    substituteInPlace "$out/references/native-and-artifacts.md" \
      --replace-fail $'{"detail":\n"complete"}' $'detail:\n"complete"'
  '';
in {
  options.modules.ai.mcp.rea = {
    enable = mkEnableOption "REA reverse-engineering CLI and MCP server";

    package = mkOption {
      type = types.package;
      default = pkgs.rea;
      description = "The REA package to wrap.";
    };

    ghidra = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Provide Ghidra to REA as the engine that disassembles and decompiles
          native binaries. REA also accepts Hopper, IDA or Kuna, which this
          module does not install.
        '';
      };
      package = mkOption {
        type = types.package;
        default = pkgs.ghidra;
        description = "The Ghidra package REA drives.";
      };
      jdk = mkOption {
        type = types.package;
        default = pkgs.jdk25;
        description = "The JDK for Ghidra, a Java application; 12.2 needs a full JDK 25 or newer.";
      };
    };

    skills.enable = mkEnableOption "the reverse-engineer-anything agent skill shipped with REA";
  };

  config = mkIf cfg.enable {
    home.packages = [wrapped];

    modules.ai.registry = {
      mcpServers.rea = {
        command = lib.getExe wrapped;
        args = ["mcp"];
        # About 270 tools (400 KB of schemas): keep them away from clients that
        # are not known to load MCP tools lazily.
        agents = lib.genAttrs ["nixvim" "opencode" "zaly"] (_: {enabled = false;});
      };
      skills = mkIf cfg.skills.enable {
        reverse-engineer-anything.source = "${skill}";
      };
    };
  };
}
