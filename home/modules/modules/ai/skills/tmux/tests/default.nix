{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evaluate = enable: peers:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs.my-packages = flake.packages.${system};
      modules =
        [
          ../.
          {
            home = {
              username = "test";
              homeDirectory = "/home/test";
              stateVersion = "24.11";
            };
            modules.ai.skills.tmux = {inherit enable;};
          }
        ]
        ++ peers;
    }).config;
  codex = [{options.modules.ai.agents.codex.enable = lib.mkEnableOption "test recipient";} {modules.ai.agents.codex.enable = true;}];
  alone = evaluate true [];
  composed = evaluate true codex;
  disabled = evaluate false codex;
  target = ".agents/skills/tmux";
in {
  systems = ["x86_64-linux"];
  assertions = {
    absent-recipient = !(builtins.hasAttr target alone.home.file) && alone.home.file ? ".pi/agent/skills/tmux";
    only-requested-recipient = builtins.hasAttr target composed.home.file && !(composed.home.file ? ".claude/skills/tmux");
    disabled-removes-files = !(builtins.hasAttr target disabled.home.file) && !(disabled.home.file ? ".pi/agent/skills/tmux");
  };
  checks.installed-skill = pkgs.runCommand "tmux-installed-skill" {} ''
    mkdir -p "$out/.agents/skills"
    ln -s ${composed.home.file.${target}.source} "$out/${target}"
    grep -Eq '^name: tmux$' "$out/${target}/SKILL.md"
  '';
}
