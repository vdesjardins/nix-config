{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.ai.tools.crit;

  skills = [
    "crit"
    "crit-cli"
    "crit-story"
  ];

  skillsPackage = pkgs.runCommand "crit-skills-${cfg.package.version or "0"}" {} ''
    mkdir -p "$out/skills"
    src="${cfg.package.src}"
    if [ -d "$src/integrations/claude-code/skills" ]; then
      skills_root="$src/integrations/claude-code/skills"
    else
      tmpdir="$(mktemp -d)"
      tar -xf "$src" -C "$tmpdir"
      skills_root="$(find "$tmpdir" -maxdepth 4 -type d -path '*/integrations/claude-code/skills' | head -n 1)"
    fi
    for skill in ${lib.concatStringsSep " " skills}; do
      cp -r "$skills_root/$skill" "$out/skills/$skill"
    done
  '';

  setOpenCmd = pkgs.writeShellApplication {
    name = "crit-set-open-cmd";
    runtimeInputs = [pkgs.coreutils pkgs.jq];
    text = builtins.readFile ./set-open-cmd.sh;
  };

  # A fixed name lets activation recognise the open_cmd it wrote earlier.
  openCmd = lib.optionalString (cfg.openCommand != null) (pkgs.writeShellScript "crit-open-cmd" ''
    exec ${lib.escapeShellArg cfg.openCommand} "$@"
  '');
in {
  options.modules.ai.tools.crit = {
    enable = mkEnableOption "crit - local-first review tool for coding-agent plans, diffs, and web pages";

    package = mkOption {
      type = types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.crit;
      description = "The crit package from the pinned llm-agents input.";
    };

    openCommand = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Executable that opens a review URL, given as its only argument. When it
        exits non-zero, or is null, crit uses the platform default browser.
      '';
    };

    skills.enable = mkEnableOption "crit agent skills (crit, crit-cli, crit-story) for all enabled coding agents";
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package];

    # crit writes to its own config file, so merge the one key into it.
    home.activation.critOpenCommand = lib.hm.dag.entryAfter ["writeBoundary"] ''
      run ${lib.getExe setOpenCmd} ${lib.escapeShellArgs [
        openCmd
        "${config.xdg.configHome}/crit/config.json"
        "${config.home.homeDirectory}/.crit.config.json"
      ]}
    '';

    modules.ai.registry.skills = mkIf cfg.skills.enable (
      lib.genAttrs skills (skill: {
        source = "${skillsPackage}/skills/${skill}";
      })
    );
  };
}
