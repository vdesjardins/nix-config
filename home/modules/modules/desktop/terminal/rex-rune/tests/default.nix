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

  settingsOverrideCfg =
    (home.extendModules {
      modules = [
        {
          modules.desktop.terminal.rex-rune.settings.interface.focus_follows_mouse = false;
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
    disabledOverridesRunRemoval = lib.hasInfix "\"unset\":[[\"interface\",\"focus_follows_mouse\"]" overridesDisabledCfg.home.activation.rexRuneWorkspace.data;
    settingsReachActivation = lib.hasInfix "\"dark_chrome_theme\":\"ghostty:TokyoNight Night\"" cfg.home.activation.rexRuneWorkspace.data;
    settingsOverrideShorthand = lib.hasInfix "\"focus_follows_mouse\":false" settingsOverrideCfg.home.activation.rexRuneWorkspace.data;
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
      manifest=state/nix-managed.json
      merge() {
        python3 ${../merge-workspace.py} config/workspace.json "$manifest" "$1"
      }
      none='{"set":{},"unset":[]}'
      focus='{"set":{"interface":{"focus_follows_mouse":true}},"unset":[]}'
      unfocus='{"set":{},"unset":[["interface","focus_follows_mouse"]]}'

      merge "$none"
      test ! -e config
      test ! -e state
      merge "$focus"
      jq -e '.interface.focus_follows_mouse == true' config/workspace.json
      jq -e '. == [["interface","focus_follows_mouse"]]' "$manifest"

      echo '{"theme":"dark","sessions":{"a":1},"interface":{"fade_inactive_panes":true},"custom":[1,2]}' > config/workspace.json
      cp config/workspace.json original.json
      chmod 640 config/workspace.json
      merge "$focus"
      jq -e --slurpfile original original.json '
        .interface.focus_follows_mouse == true and
        (del(.interface.focus_follows_mouse) == $original[0])
      ' config/workspace.json
      test "$(stat -c %a config/workspace.json)" = 640
      cp config/workspace.json enabled.json
      merge "$focus"
      cmp enabled.json config/workspace.json
      merge "$unfocus"
      jq -e --slurpfile original original.json '. == $original[0]' config/workspace.json

      # Arbitrary settings deep-merge, keep state, and are removed once dropped.
      settings='{"set":{"match_system_appearance":true,"dark_chrome_theme":"ghostty:X","terminal":{"copy_on_selection":true},"font_fallbacks":["A","B"]},"unset":[["font_family"]]}'
      echo '{"font_family":"Old","terminal":{"cursor_style":"bar"},"sessions":{"a":1},"window_size":[1,2]}' > config/workspace.json
      jq 'del(.font_family)' config/workspace.json > original.json
      merge "$settings"
      jq -e --slurpfile original original.json '
        .terminal == {"cursor_style":"bar","copy_on_selection":true} and
        .match_system_appearance == true and
        .font_fallbacks == ["A","B"] and
        .sessions == $original[0].sessions and
        .window_size == $original[0].window_size and
        (has("font_family") | not)
      ' config/workspace.json
      jq -e 'length == 4' "$manifest"
      merge '{"set":{"terminal":{"copy_on_selection":true}},"unset":[]}'
      jq -e '
        .terminal == {"cursor_style":"bar","copy_on_selection":true} and
        (has("match_system_appearance") or has("dark_chrome_theme") or has("font_fallbacks") | not)
      ' config/workspace.json
      merge "$none"
      jq -e --slurpfile original original.json '
        (.terminal == {"cursor_style":"bar"}) and (del(.terminal) == ($original[0] | del(.terminal)))
      ' config/workspace.json
      test ! -e "$manifest"
      test -s "${cfg.xdg.configFile.${palette}.source}"

      echo '{"interface":[]}' > config/workspace.json
      cp config/workspace.json invalid.json
      if merge "$focus"; then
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
