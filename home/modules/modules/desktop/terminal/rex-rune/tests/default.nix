{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  disabledCfg =
    (home.extendModules {
      modules = [
        {
          modules.desktop.terminal.rex-rune.enable = lib.mkForce false;
        }
      ];
    }).config;

  overridesDisabledCfg =
    (home.extendModules {
      modules = [
        {
          modules.desktop.terminal.rex-rune = {
            focusFollowsMouse = lib.mkForce false;
            font = lib.mkForce null;
            fontFallbacks = lib.mkForce null;
            theme = lib.mkForce null;
          };
        }
      ];
    }).config;

  hasRexRunePackage = config:
    builtins.any (pkg: (pkg.pname or pkg.name or "") == "rex-rune") config.home.packages;

  hasRuneXdgConfig = config:
    builtins.any (name: name == "rex-rune" || lib.hasPrefix "rex-rune/" name) (builtins.attrNames config.xdg.configFile);

  rune = cfg.modules.desktop.terminal.rex-rune;
  ghostty = cfg.modules.desktop.terminal.ghostty;
  pkg = rune.package;
  palette = "ghostty/themes/${rune.theme}";
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabledOnVinceV = cfg.modules.desktop.terminal.rex-rune.enable;
    installsRexRunePackage = hasRexRunePackage cfg;
    usesNixReleaseChannel = (pkg.REX_RUNE_CHANNEL or null) == "nix";
    enablesFocusOnVinceV = cfg.modules.desktop.terminal.rex-rune.focusFollowsMouse;
    appearanceMatchesRole = rune.font == ghostty.font && rune.theme == ghostty.theme;
    installsPalette = cfg.xdg.configFile ? ${palette};
    disabledOverridesKeepRune = hasRexRunePackage overridesDisabledCfg;
    disabledOverridesRemovePalette = !(overridesDisabledCfg.xdg.configFile ? ${palette});
    disabledOverridesRunRemoval = lib.hasInfix " false " overridesDisabledCfg.home.activation.rexRuneWorkspace.data;
    disablingRuneRemovesPalette = !(disabledCfg.xdg.configFile ? ${palette});
    disablingRuneRemovesActivation = !(disabledCfg.home.activation ? rexRuneWorkspace);
    leavesWorkspaceOwnedByRune = !(hasRuneXdgConfig cfg);
    keepsRexServerLuaExtensionPoint = cfg.xdg.configFile ? "rex/init.lua";
    disablingRemovesRexRune = !disabledCfg.modules.desktop.terminal.rex-rune.enable && !(hasRexRunePackage disabledCfg);
    disablingKeepsRexServer = disabledCfg.modules.shell.tools.rex.enable && disabledCfg.programs.rex.enable;
  };

  checks.rexRuneWorkspaceMerge =
    pkgs.runCommand "rex-rune-workspace-merge-check" {
      nativeBuildInputs = [pkgs.python3 pkgs.jq];
    } ''
      unset_appearance='{"font_family":null,"font_fallbacks":null,"terminal_theme":null}'
      desired_appearance='{"font_family":"Fira Code","font_fallbacks":["FiraCode Nerd Font Mono"],"terminal_theme":"named:TokyoNight Night"}'
      merge() {
        python3 ${../merge-workspace.py} config/workspace.json "$1" "''${2:-$unset_appearance}"
      }

      merge false
      test ! -e config
      merge true
      jq -e '.interface.focus_follows_mouse == true' config/workspace.json

      echo '{"theme":"dark","interface":{"fade_inactive_panes":true},"custom":[1,2]}' > config/workspace.json
      cp config/workspace.json original.json
      chmod 640 config/workspace.json
      merge true
      jq -e --slurpfile original original.json '
        .interface.focus_follows_mouse == true and
        (del(.interface.focus_follows_mouse) == $original[0])
      ' config/workspace.json
      test "$(stat -c %a config/workspace.json)" = 640
      cp config/workspace.json enabled.json
      merge true
      cmp enabled.json config/workspace.json
      merge false
      jq -e --slurpfile original original.json '. == $original[0]' config/workspace.json

      echo '{"font_family":"Old","terminal_theme":"follow_chrome","chrome_theme":"midnight","font_size":11,"terminal":{"font":{"style":"regular","spacing":1}}}' > config/workspace.json
      jq 'del(.font_family, .terminal_theme)' config/workspace.json > original.json
      merge false "$desired_appearance"
      jq -e --argjson desired "$desired_appearance" --slurpfile original original.json '
        . == ($original[0] + $desired)
      ' config/workspace.json
      merge false
      jq -e --slurpfile original original.json '. == $original[0]' config/workspace.json
      test -s "${cfg.xdg.configFile.${palette}.source}"

      echo '{"interface":[]}' > config/workspace.json
      cp config/workspace.json invalid.json
      if merge true; then
        exit 1
      fi
      cmp invalid.json config/workspace.json
      touch "$out"
    '';

  checks.rexRuneBinaryAndDesktop = pkgs.runCommand "rex-rune-binary-and-desktop-check" {} ''
    ${lib.getExe pkg} --version | grep -q '^rex-rune '
    test -x ${pkg}/bin/rex-probe
    test -f ${pkg}/share/applications/dev.shuv.rex-rune.desktop
    grep -q "^Exec=${pkg}/bin/rex-rune" ${pkg}/share/applications/dev.shuv.rex-rune.desktop
    touch "$out"
  '';
}
