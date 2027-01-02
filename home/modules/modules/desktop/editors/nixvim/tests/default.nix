{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evaluate = modules:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules =
        [
          flake.inputs.nixvim.homeModules.nixvim
          {
            home = {
              username = "test";
              homeDirectory = "/home/test";
              stateVersion = "24.11";
            };
          }
        ]
        ++ modules;
    }).config;
  baseline = evaluate [];
  disabled = evaluate [../.];
  enabled = evaluate [../. {modules.desktop.editors.nixvim.enable = true;}];
  tmuxConf = enabled.programs.tmux.extraConfig;
  packageNames = cfg: map lib.getName cfg.home.packages;
in {
  systems = ["x86_64-linux"];
  assertions = {
    disabled-packages = packageNames disabled == packageNames baseline;
    disabled-home-files = builtins.attrNames disabled.home.file == builtins.attrNames baseline.home.file;
    enabled-dictionary = enabled.home.file ? ".config/dictionaries/english-words.txt";
    enabled-matchup-query = enabled.xdg.configFile ? "nvim/queries/nix/matchup.scm";
    enabled-shell-tools = builtins.elem "shellharden" (packageNames enabled);
    enabled-tmux-backend = lib.hasInfix "smart-splits-backend-tmux" tmuxConf && lib.hasInfix "smart-splits.tmux" tmuxConf;
    disabled-tmux-untouched = !(lib.hasInfix "smart-splits" disabled.programs.tmux.extraConfig);
    enabled-fine-resize-step =
      enabled.programs.nixvim.plugins.smart-splits.settings.resize.amount
      == 1
      && lib.hasInfix "@smart-splits_resize_step_size 1" tmuxConf;
    enabled-backend-selected =
      enabled.programs.nixvim.plugins.smart-splits.settings.mux.backend
      == ["smart-splits-backend-tmux" "smart-splits-backend-rex"];
    enabled-warn-if-unusable-off = enabled.programs.nixvim.plugins.smart-splits.settings.mux.warn_if_unusable == false;
    enabled-clipboard-wl-copy = enabled.programs.nixvim.clipboard.providers.wl-copy.enable;
    enabled-clipboard-osc52-config = lib.hasInfix "vim.ui.clipboard.osc52" enabled.programs.nixvim.extraConfigLuaPre;
    enabled-project-nvim-patched =
      enabled.programs.nixvim.plugins.project-nvim.enable
      && (enabled.programs.nixvim.plugins.project-nvim.package.patches or []) != [];
  };
  checks = {
    smart-splits-tmux = pkgs.runCommand "smart-splits-tmux" {nativeBuildInputs = [pkgs.python3];} ''
      python3 -I ${./smart-splits-tmux.py} ${pkgs.tmux}/bin/tmux ${pkgs.neovim}/bin/nvim \
        ${pkgs.vimPlugins.smart-splits-nvim} \
        ${flake.packages.${system}.vimPlugins-smart-splits-backend-tmux} \
        ${flake.packages.${system}.vimPlugins-smart-splits-backend-rex} \
        ${pkgs.writeText "smart-splits-tmux.conf" tmuxConf} \
        ${pkgs.writeText "smart-splits-settings.json" (builtins.toJSON enabled.programs.nixvim.plugins.smart-splits.settings)}
      touch $out
    '';
    clipboard-osc52 = pkgs.runCommand "clipboard-osc52" {nativeBuildInputs = [pkgs.python3];} ''
      python3 -I ${./clipboard-osc52.py} ${pkgs.neovim}/bin/nvim ${../clipboard.lua}
      touch $out
    '';
    project-history = pkgs.runCommand "project-history" {nativeBuildInputs = [pkgs.python3];} ''
      python3 -I ${./project-history.py} ${pkgs.neovim}/bin/nvim ${enabled.programs.nixvim.plugins.project-nvim.package}
      touch $out
    '';
  };
}
