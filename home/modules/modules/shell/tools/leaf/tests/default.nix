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
  withoutTerminalBrowser = extend {modules.shell.tools.terminal-browser.enable = lib.mkForce false;};
  readerOverride = extend {
    modules.shell.tools.leaf.reader = {
      pdf = "reader";
      html = "reader";
    };
  };
  package = cfg.modules.shell.tools.leaf.finalPackage;
  hasPackage = c: lib.elem c.modules.shell.tools.leaf.finalPackage c.home.packages;
  hasConfig = c: c.xdg.configFile ? "leaf/config.toml";
  hasPlugin = c: c.xdg.configFile ? "rex/plugins/leaf/init.lua";
  skills = c: builtins.filter (lib.hasPrefix "leaf") (lib.attrNames c.modules.ai.registry.skills);
in {
  systems = ["x86_64-linux"];
  assertions = {
    installedOnV = hasPackage cfg && hasConfig cfg && hasPlugin cfg;
    browserModeEnabledOnV =
      cfg.modules.shell.tools.leaf.browserPackage
      == cfg.modules.shell.tools.terminal-browser.package
      && cfg.modules.shell.tools.leaf.settings.reader.pdf == "browser"
      && cfg.modules.shell.tools.leaf.settings.reader.html == "browser"
      && cfg.modules.shell.tools.leaf.finalPackage != cfg.modules.shell.tools.leaf.package;
    disablingTerminalBrowserFallsBackToReader =
      withoutTerminalBrowser.modules.shell.tools.leaf.browserPackage
      == null
      && withoutTerminalBrowser.modules.shell.tools.leaf.settings.reader.pdf == "reader"
      && withoutTerminalBrowser.modules.shell.tools.leaf.settings.reader.html == "reader"
      && withoutTerminalBrowser.modules.shell.tools.leaf.finalPackage == withoutTerminalBrowser.modules.shell.tools.leaf.package;
    readerViewerOptionsOverride =
      readerOverride.modules.shell.tools.leaf.settings.reader.pdf
      == "reader"
      && readerOverride.modules.shell.tools.leaf.settings.reader.html == "reader";
    disableRemovesLeaf =
      !(hasPackage withoutLeaf)
      && !(hasConfig withoutLeaf)
      && !(hasPlugin withoutLeaf)
      && skills withoutLeaf == [];
    disablingLeafPreservesRex =
      withoutLeaf.programs.rex.enable
      && !(withoutLeaf.services.rex.environment ? REX_CONFIG);
    disablingLeafPreservesTerminalBrowser =
      withoutLeaf.modules.shell.tools.terminal-browser.enable
      && lib.elem withoutLeaf.modules.shell.tools.terminal-browser.package withoutLeaf.home.packages;
    leafWorksWithoutRex =
      hasPackage withoutRex
      && hasConfig withoutRex
      && !(hasPlugin withoutRex)
      && !(withoutRex.home.sessionVariables ? REX_CONFIG);
    sharedRexConfig = cfg.services.rex.environment.REX_CONFIG == cfg.home.sessionVariables.REX_CONFIG;
    upstreamSkillsRegistered =
      lib.all (name: lib.elem name (skills cfg)) ["leaf" "leaf-plan" "leaf-review"];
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
      grep -Fqx 'pdf = "browser"' "$leafConfig"
      grep -Fqx 'html = "browser"' "$leafConfig"

      # Wrapped leaf must find terminal-browser even with an empty caller PATH.
      env -i HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
        "${package}/bin/leaf" browser setup | grep -Fq 'Terminal Browser is already installed.'

      # Verify leaf open routes PDF and HTML files to terminal-browser via config.toml.
      mkdir -p "$TMPDIR/stub-bin" "$TMPDIR/docs"
      cat > "$TMPDIR/stub-bin/terminal-browser" <<'EOF'
      #!/bin/sh
      printf '%s\n' "$@"
      EOF
      chmod +x "$TMPDIR/stub-bin/terminal-browser"
      printf '%%PDF-1.4\n' > "$TMPDIR/docs/sample.pdf"
      printf '<html><body>hi</body></html>\n' > "$TMPDIR/docs/sample.html"
      PATH="$TMPDIR/stub-bin:$PATH" leaf open "$TMPDIR/docs/sample.pdf" > "$TMPDIR/pdf.out"
      printf 'open\nfile://%s/docs/sample.pdf\n' "$TMPDIR" | diff -u - "$TMPDIR/pdf.out"
      PATH="$TMPDIR/stub-bin:$PATH" leaf open "$TMPDIR/docs/sample.html" > "$TMPDIR/html.out"
      printf 'open\nfile://%s/docs/sample.html\n' "$TMPDIR" | diff -u - "$TMPDIR/html.out"

      leaf extension list --installed --json | jq -e '
        [ .[] | select(.enabled and .installed) | .id ] |
        contains(["browser", "reader", "git", "diff", "pr", "plan", "board"])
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
          any(.actions[]; .name == "leaf_browser") and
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
