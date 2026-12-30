{pkgs, ...}: {
  programs.nixvim.plugins.project-nvim = {
    enable = true;

    # WAITING(project.nvim): drop atomic-history patch once DrKJeff16/project.nvim writes history atomically and handles empty/corrupt JSON without throwing in read_history/write_history
    package = pkgs.vimPlugins.project-nvim.overrideAttrs (old: {
      patches = (old.patches or []) ++ [./project-nvim-atomic-history.patch];
    });
  };
}
