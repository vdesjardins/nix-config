{
  flake,
  pkgs,
  system,
  ...
}: {
  checks.protocol-and-unit =
    pkgs.runCommand "smart-splits-backend-rex-unit" {
      nativeBuildInputs = [pkgs.neovim];
    } ''
      HOME=$(mktemp -d) \
      XDG_STATE_HOME=$(mktemp -d) \
      SMART_SPLITS_CORE=${pkgs.vimPlugins.smart-splits-nvim} \
      SMART_SPLITS_TMUX=${flake.packages.${system}.vimPlugins-smart-splits-backend-tmux} \
      SMART_SPLITS_REX=${flake.packages.${system}.vimPlugins-smart-splits-backend-rex} \
        nvim --headless -u NONE -l ${./protocol_and_unit.lua}
      touch $out
    '';
}
