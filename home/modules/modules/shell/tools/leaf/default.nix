{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.leaf;
  format = pkgs.formats.toml {};
  leaf = lib.getExe cfg.package;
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
    settings = lib.mkOption {
      inherit (format) type;
      default = {};
      description = "Leaf configuration written as TOML.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [cfg.package];
    xdg.configFile."leaf/config.toml".source = checkedSettings;

    modules.shell.tools = {
      leaf.settings = {
        reader = {
          max_width = lib.mkDefault 100;
          colorful_markdown = lib.mkDefault true;
          hide_link_urls = lib.mkDefault true;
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
