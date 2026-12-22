{
  flake,
  lib,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  keys = home.config.modules.ai.agents.herdr.settings.keys;
in {
  systems = ["x86_64-linux"];
  assertions = {
    ctrlAltHjklSwapsPanes =
      keys.swap_pane_left
      == "ctrl+alt+h"
      && keys.swap_pane_down == "ctrl+alt+j"
      && keys.swap_pane_up == "ctrl+alt+k"
      && keys.swap_pane_right == "ctrl+alt+l";
    resizeModeKept = lib.hasAttr "resize_mode" keys;
  };
}
