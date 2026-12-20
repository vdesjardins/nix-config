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

  hasRexRunePackage = config:
    builtins.any (pkg: (pkg.pname or pkg.name or "") == "rex-rune") config.home.packages;

  hasRuneXdgConfig = config:
    builtins.any (name: name == "rex-rune" || lib.hasPrefix "rex-rune/" name) (builtins.attrNames config.xdg.configFile);

  pkg = cfg.modules.desktop.terminal.rex-rune.package;
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabledOnVinceV = cfg.modules.desktop.terminal.rex-rune.enable;
    installsRexRunePackage = hasRexRunePackage cfg;
    usesNixReleaseChannel = (pkg.REX_RUNE_CHANNEL or null) == "nix";
    leavesRuneConfigAtDefaults = !(hasRuneXdgConfig cfg);
    keepsRexServerLuaExtensionPoint = cfg.xdg.configFile ? "rex/init.lua";
    disablingRemovesRexRune = !disabledCfg.modules.desktop.terminal.rex-rune.enable && !(hasRexRunePackage disabledCfg);
    disablingKeepsRexServer = disabledCfg.modules.shell.tools.rex.enable && disabledCfg.programs.rex.enable;
  };

  checks.rexRuneBinaryAndDesktop = pkgs.runCommand "rex-rune-binary-and-desktop-check" {} ''
    ${lib.getExe pkg} --version | grep -q '^rex-rune '
    test -x ${pkg}/bin/rex-probe
    test -f ${pkg}/share/applications/dev.shuv.rex-rune.desktop
    grep -q "^Exec=${pkg}/bin/rex-rune" ${pkg}/share/applications/dev.shuv.rex-rune.desktop
    touch "$out"
  '';
}
