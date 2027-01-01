{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  helper = flake.outPath + "/checks/module-independence-eval.nix";
  harness = import helper {inherit flake system;};

  result = harness.checkModule {
    name = "darkline";
    module = ../default.nix;
    optionPath = ["modules" "desktop" "tools" "darkline"];
    explicitDeps = [../../../../ai/registry];
    extraProjection = cfg: {
      defaultApplications = builtins.attrNames cfg.xdg.mimeApps.defaultApplications;
      mcpServers = builtins.attrNames cfg.modules.ai.registry.mcpServers;
    };
  };

  # Upstream names the desktop entry after this constant; reading it catches a
  # rename on update without compiling the application.
  bundleId =
    builtins.head (builtins.match ".*\npub const BUNDLE_ID: &str = \"([^\"]*)\";.*"
      (builtins.readFile "${flake.inputs.darkline}/apps/desktop/src/brand.rs"));
  desktopEntry = "${bundleId}.desktop";

  fixture = pkgs.writeTextDir "share/applications/${desktopEntry}" ''
    [Desktop Entry]
    Type=Application
    Name=Darkline
    Exec=${pkgs.coreutils}/bin/true %F
    MimeType=application/pdf;
  '';
  zathuraFixture = pkgs.writeTextDir "share/applications/org.pwmt.zathura.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=Zathura
    Exec=${pkgs.coreutils}/bin/true %U
    MimeType=application/pdf;
  '';

  mk = modules:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs lib;
      extraSpecialArgs = {inherit (flake) inputs;};
      modules =
        modules
        ++ [
          ../../../../ai/registry
          {
            home = {
              username = "test";
              homeDirectory = "/home/test";
              stateVersion = "24.11";
            };
            xdg.mimeApps.enable = true;
          }
        ];
    }).config;

  zathura = {
    modules.desktop.tools.zathura = {
      enable = true;
      font = "monospace 10";
    };
  };
  darkline = {
    modules.desktop.tools.darkline = {
      enable = true;
      package = fixture;
    };
  };

  both = mk [../default.nix ../../zathura zathura darkline];
  # Import order must not decide which viewer wins.
  reversed = mk [../../zathura ../default.nix zathura darkline];
  disabled = mk [../default.nix ../../zathura zathura];

  pdfDefaults = cfg: cfg.xdg.mimeApps.defaultApplications."application/pdf";
  expected = [desktopEntry "org.pwmt.zathura.desktop"];

  resolves = name: cfg: expectedEntry:
    pkgs.runCommand "darkline-mime-${name}" {nativeBuildInputs = [pkgs.xdg-utils];} ''
      export HOME=$TMPDIR
      export XDG_CONFIG_HOME=$TMPDIR/config
      export XDG_DATA_DIRS=${zathuraFixture}/share:${fixture}/share
      mkdir -p "$XDG_CONFIG_HOME"
      cp ${cfg.xdg.configFile."mimeapps.list".source} "$XDG_CONFIG_HOME/mimeapps.list"
      actual=$(xdg-mime query default application/pdf)
      if [ "$actual" != ${lib.escapeShellArg expectedEntry} ]; then
        echo "application/pdf resolved to '$actual', expected ${expectedEntry}" >&2
        exit 1
      fi
      touch "$out"
    '';
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions =
    {
      independent = result.ok || throw (builtins.toJSON result);
      installsPackage = builtins.elem fixture both.home.packages;
      darklineFirst = pdfDefaults both == expected;
      orderIndependent = pdfDefaults reversed == expected;
      registersMcpServer = let
        server = both.modules.ai.registry.resolveMcp "any-agent";
      in
        server.darkline.enabled
        && server.darkline.command == "${fixture}/bin/darkline"
        && server.darkline.args == ["mcp"];
      disabledUnregistersMcpServer = !(disabled.modules.ai.registry.mcpServers ? darkline);
      onlyClaimsPdf =
        builtins.attrNames both.xdg.mimeApps.defaultApplications == ["application/pdf"];
      disabledLeavesZathura =
        pdfDefaults disabled == ["org.pwmt.zathura.desktop"]
        && !(builtins.elem fixture disabled.home.packages);
    }
    // lib.optionalAttrs (system == "x86_64-linux") {
      vinceVDefaultsToDarkline = let
        cfg = flake.homeConfigurations."vince@v".config;
      in
        cfg.modules.desktop.tools.darkline.enable
        && builtins.head (pdfDefaults cfg) == desktopEntry;
    };

  checks = {
    enabled-resolves = resolves "enabled" both desktopEntry;
    disabled-resolves = resolves "disabled" disabled "org.pwmt.zathura.desktop";
  };
}
