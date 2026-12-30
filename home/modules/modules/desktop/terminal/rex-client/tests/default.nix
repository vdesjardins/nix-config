{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  mac = flake.homeConfigurations."vince@dev-mac";
  extend = settings: (mac.extendModules {modules = [settings];}).config;
  disabled = extend {modules.desktop.terminal.rex-client.enable = lib.mkForce false;};
  installsApp = c: builtins.any (p: lib.getName p == "rex-app") c.home.packages;
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "rex-client";
    module = ../default.nix;
    optionPath = ["modules" "desktop" "terminal" "rex-client"];
  };
  initLua = c: c.modules.shell.tools.rex.extraConfig;
  rexPackage =
    if system == "aarch64-darwin"
    then mac.config.programs.rex.package
    else flake.homeConfigurations."vince@v".config.programs.rex.package;
in {
  # On Linux the harness verifies the module is inert; on Darwin it verifies
  # enable/disable independence where Rex.app is actually installed.
  systems = ["x86_64-linux" "aarch64-darwin"];

  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    devMacInstallsApp = installsApp mac.config;
    disablingRemovesApp = !(installsApp disabled);
    declaresHosts = lib.all (label: lib.hasInfix "rex.host({ label = \"${label}\"" (initLua mac.config)) ["v" "falcon"];
    noHostsNoLua = !(lib.hasInfix "rex.host(" (initLua (extend {modules.shell.tools.rex.hosts = lib.mkForce {};})));
  };

  checks.rexHostsConfig = let
    # Without the context, the macOS-only paths elsewhere in the config are not
    # built here; the host lines name none.
    hostLines = builtins.filter (lib.hasPrefix "rex.host(") (lib.splitString "\n" (builtins.unsafeDiscardStringContext (initLua mac.config)));
    initLuaFile = pkgs.writeText "rex-hosts.lua" (lib.concatLines hostLines);
  in
    pkgs.runCommand "rex-hosts-config-check" {} ''
      export HOME="$TMPDIR"
      ${lib.getExe rexPackage} \
        config check --autostart=false ${initLuaFile} | tee report
      # Rex drops a bad host with a warning and still exits 0.
      test "$(grep -c '^rex.host(' ${initLuaFile})" = 2
      ! grep -E '^(warning|error) ' report
      touch "$out"
    '';
}
