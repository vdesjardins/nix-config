{
  flake,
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
          ../../../registry
          ../.
          {
            home = {
              username = "test";
              homeDirectory =
                if pkgs.stdenv.hostPlatform.isDarwin
                then "/Users/test"
                else "/home/test";
              stateVersion = "24.11";
            };
            modules.ai.skills.tmux = {inherit enable;};
          }
        ]
        ++ peers;
    }).config;
  codex = [
    {
      modules.ai.registry.targets.codex = {
        base = "home";
        root = ".agents/skills";
      };
    }
  ];
  piAndOpenCode = [
    {
      modules.ai.registry.targets.pi = {
        base = "home";
        root = ".pi/agent/skills";
      };
      modules.ai.registry.targets.opencode = {
        base = "xdgConfig";
        root = "opencode/skills";
      };
    }
  ];
  alone = evaluate true [];
  composed = evaluate true codex;
  piOpenCode = evaluate true piAndOpenCode;
  disabled = evaluate false codex;
  target = ".agents/skills/tmux";
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions = {
    absent-recipient = !(builtins.hasAttr target alone.home.file) && !(alone.home.file ? ".pi/agent/skills/tmux") && !(alone.xdg.configFile ? "opencode/skills/tmux");
    only-requested-recipient = builtins.hasAttr target composed.home.file && !(composed.home.file ? ".claude/skills/tmux");
    nested-source-for-all-agents =
      piOpenCode.home.file.".pi/agent/skills/tmux".source
      == composed.home.file.${target}.source
      && piOpenCode.xdg.configFile."opencode/skills/tmux".source == composed.home.file.${target}.source;
    disabled-removes-files = !(builtins.hasAttr target disabled.home.file) && !(disabled.home.file ? ".pi/agent/skills/tmux");
  };
  checks.installed-skill = pkgs.runCommand "tmux-installed-skill" {} ''
    mkdir -p "$out/.agents/skills" "$out/.pi/agent/skills" "$out/.config/opencode/skills"
    ln -s ${composed.home.file.${target}.source} "$out/${target}"
    ln -s ${piOpenCode.home.file.".pi/agent/skills/tmux".source} "$out/.pi/agent/skills/tmux"
    ln -s ${piOpenCode.xdg.configFile."opencode/skills/tmux".source} "$out/.config/opencode/skills/tmux"
    grep -Eq '^name: tmux$' "$out/${target}/SKILL.md"
    grep -Eq '^name: tmux$' "$out/.pi/agent/skills/tmux/SKILL.md"
    grep -Eq '^name: tmux$' "$out/.config/opencode/skills/tmux/SKILL.md"
  '';
}
