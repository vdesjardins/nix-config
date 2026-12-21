{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  extend = module: (home.extendModules {modules = [module];}).config;
  withoutLeaf = extend {modules.shell.tools.leaf.enable = lib.mkForce false;};
  withoutRex = extend {modules.shell.tools.rex.enable = lib.mkForce false;};
  package = cfg.modules.shell.tools.leaf.package;
  hasPackage = c: lib.elem package c.home.packages;
  hasConfig = c: c.xdg.configFile ? "leaf/config.toml";
  hasPlugin = c: c.xdg.configFile ? "rex/plugins/leaf/init.lua";
  skills = c: builtins.filter (lib.hasPrefix "leaf") (lib.attrNames c.modules.ai.registry.skills);
in {
  systems = ["x86_64-linux"];
  assertions = {
    installedOnV = hasPackage cfg && hasConfig cfg && hasPlugin cfg;
    disableRemovesLeaf =
      !(hasPackage withoutLeaf)
      && !(hasConfig withoutLeaf)
      && !(hasPlugin withoutLeaf)
      && skills withoutLeaf == [];
    disablingLeafPreservesRex =
      withoutLeaf.programs.rex.enable
      && !(withoutLeaf.services.rex.environment ? REX_CONFIG);
    leafWorksWithoutRex =
      hasPackage withoutRex
      && hasConfig withoutRex
      && !(hasPlugin withoutRex)
      && !(withoutRex.home.sessionVariables ? REX_CONFIG);
    sharedRexConfig = cfg.services.rex.environment.REX_CONFIG == cfg.home.sessionVariables.REX_CONFIG;
    upstreamSkillsRegistered = builtins.length (skills cfg) == 7;
  };

  checks.integration =
    pkgs.runCommand "leaf-integration-check" {
      nativeBuildInputs = [package pkgs.jq cfg.programs.rex.package];
      LEAF_REX = pkgs.writeShellScript "record-rex-reload" ''
        test "$*" = "config reload" || exit 1
        echo reload >> "$HOME/reloads"
      '';
      rexInit = cfg.xdg.configFile."rex/init.lua".source;
      leafConfig = cfg.xdg.configFile."leaf/config.toml".source;
      installedFiles = "${home.activationPackage}/home-files";
    } ''
      export HOME="$TMPDIR/home"
      export XDG_CONFIG_HOME="$HOME/.config"
      export XDG_DATA_HOME="$HOME/.local/share"
      mkdir -p "$XDG_CONFIG_HOME/leaf" "$XDG_DATA_HOME/leaf/readers"
      ln -s "$leafConfig" "$XDG_CONFIG_HOME/leaf/config.toml"
      leaf config check
      leaf extension list --installed --json | jq -e '
        [ .[] | select(.enabled and .installed) | .id ] |
        contains(["reader", "git", "diff", "pr", "plan", "board"])
      '
      for completion in share/zsh/site-functions/_leaf share/fish/vendor_completions.d/leaf.fish share/nushell/vendor/autoload/leaf.nu share/powershell/leaf.Completion.ps1; do
        test -s "${package}/$completion"
      done
      for root in ${lib.escapeShellArgs (map (lib.removePrefix "${cfg.home.homeDirectory}/") (lib.attrValues cfg.modules.ai.registry.roots))}; do
        for skill in ${lib.escapeShellArgs (skills cfg)}; do
          test -L "$installedFiles/$root/$skill" || test -L "$installedFiles/$root/$skill/SKILL.md"
          grep -Fqx "name: $skill" "$installedFiles/$root/$skill/SKILL.md"
        done
      done

      check_idle_palette() {
        rex config check --json | jq -e '
          any(.actions[]; .name == "leaf_open") and
          all(.actions[]; .name != "leaf_ask")
        '
      }

      ln -s "$rexInit" readonly.lua
      export REX_CONFIG="$PWD/readonly.lua"
      check_idle_palette
      echo document > "$XDG_DATA_HOME/leaf/readers/$$"
      leaf ui dither > /dev/null 2> stderr
      test ! -s stderr
      test ! -e "$HOME/reloads"
      grep -qx -- '-- leaf palette state: idle' "$REX_CONFIG"

      install -m 600 "$rexInit" writable.lua
      export REX_CONFIG="$PWD/writable.lua"
      leaf ui classic > /dev/null 2> stderr
      test ! -s stderr
      grep -q '^-- leaf palette state: document' "$REX_CONFIG"
      rex config check --json | jq -e '
        any(.actions[]; .title == "Leaf: Ask Agent About Selection")
      '
      rm "$XDG_DATA_HOME/leaf/readers/$$"
      leaf ui dither > /dev/null 2> stderr
      test ! -s stderr
      grep -q '^-- leaf palette state: idle' "$REX_CONFIG"
      check_idle_palette
      test "$(wc -l < "$HOME/reloads")" -eq 2
      touch "$out"
    '';
}
