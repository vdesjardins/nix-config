{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.leaf;
  format = pkgs.formats.toml {};
  wrappedPackage =
    if cfg.browserPackage == null
    then cfg.package
    else
      pkgs.symlinkJoin {
        name = "${cfg.package.name}-with-browser";
        paths = [cfg.package];
        nativeBuildInputs = [pkgs.makeBinaryWrapper];
        # Keep the target basename `leaf` so Rex's foreground process check matches.
        postBuild = ''
          rm "$out/bin/leaf"
          makeWrapper ${lib.getExe cfg.package} "$out/bin/leaf" \
            --suffix PATH : ${lib.makeBinPath [cfg.browserPackage]}
        '';
        meta.mainProgram = "leaf";
      };
  leaf = lib.getExe cfg.finalPackage;
  plugin = "${inputs.leaf}/lua/leaf/init.lua";
  settings = format.generate "leaf-config.toml" cfg.settings;
  checkedSettings = pkgs.runCommand "leaf-checked-config.toml" {} ''
    export HOME="$TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    mkdir -p "$XDG_CONFIG_HOME/leaf"
    cp ${settings} "$XDG_CONFIG_HOME/leaf/config.toml"
    ${leaf} config check
    cp ${settings} "$out"
  '';
in {
  options.modules.shell.tools.leaf = {
    enable = lib.mkEnableOption "Leaf terminal reader and review tools";
    package = lib.mkOption {
      type = lib.types.package;
      description = "Leaf package from the pinned upstream flake.";
      default = inputs.leaf.packages.${pkgs.stdenv.hostPlatform.system}.leaf;
      defaultText = lib.literalExpression "inputs.leaf.packages.${pkgs.stdenv.hostPlatform.system}.leaf";
    };
    finalPackage = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = wrappedPackage;
      defaultText = lib.literalMD "the configured `package`, wrapped with `browserPackage` on `PATH` when set";
      description = "Final Leaf package installed into the environment.";
    };
    browserPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = "Browser package (such as `terminal-browser`) appended to `leaf`'s `PATH`.";
    };
    reader = {
      pdf = lib.mkOption {
        type = lib.types.enum ["reader" "browser"];
        default =
          if cfg.browserPackage != null
          then "browser"
          else "reader";
        defaultText = lib.literalExpression ''if config.modules.shell.tools.leaf.browserPackage != null then "browser" else "reader"'';
        description = "Viewer used when opening PDF files (`[reader] pdf`).";
      };
      html = lib.mkOption {
        type = lib.types.enum ["reader" "browser"];
        default =
          if cfg.browserPackage != null
          then "browser"
          else "reader";
        defaultText = lib.literalExpression ''if config.modules.shell.tools.leaf.browserPackage != null then "browser" else "reader"'';
        description = "Viewer used when opening HTML files (`[reader] html`).";
      };
    };
    settings = lib.mkOption {
      inherit (format) type;
      default = {};
      description = "Leaf configuration written as TOML.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [cfg.finalPackage];
    xdg.configFile."leaf/config.toml".source = checkedSettings;

    modules.shell.tools = {
      leaf.settings = {
        reader = {
          max_width = lib.mkDefault 100;
          colorful_markdown = lib.mkDefault true;
          hide_link_urls = lib.mkDefault true;
          pdf = lib.mkDefault cfg.reader.pdf;
          html = lib.mkDefault cfg.reader.html;
        };
        diff.auto_refresh = lib.mkDefault true;
        plan.scrolloff = lib.mkDefault 3;
      };
      rex = {
        pluginFiles."leaf/init.lua" = plugin;
        writableConfig = true;
        extraConfig = ''
          dofile("${plugin}").setup({ bin = { "${leaf}" } })
          -- leaf palette state: idle
        '';
      };
    };

    modules.ai.registry.skills = lib.genAttrs [
      "leaf"
      "leaf-config"
      "leaf-design"
      "leaf-extensions"
      "leaf-plan"
      "leaf-review"
      "leaf-sim"
    ] (name: {source = "${inputs.leaf}/skills/${name}";});
  };
}
