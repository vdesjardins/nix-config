{
  config,
  lib,
  my-packages,
  ...
}: let
  tmuxBackend = my-packages.vimPlugins-smart-splits-backend-tmux;
  rexBackend = my-packages.vimPlugins-smart-splits-backend-rex;
in {
  # The backend only binds the fine step, so the coarse keys are bound here with
  # the same Neovim passthrough.
  programs.tmux.extraConfig = lib.mkIf config.modules.desktop.editors.nixvim.enable ''
    set-option -g @smart-splits_resize_step_size 1
    run-shell ${tmuxBackend}/smart-splits.tmux
    bind-key -n M-H if-shell -F '#{@pane-is-vim}' 'send-keys M-H' 'resize-pane -L 5'
    bind-key -n M-J if-shell -F '#{@pane-is-vim}' 'send-keys M-J' 'resize-pane -D 5'
    bind-key -n M-K if-shell -F '#{@pane-is-vim}' 'send-keys M-K' 'resize-pane -U 5'
    bind-key -n M-L if-shell -F '#{@pane-is-vim}' 'send-keys M-L' 'resize-pane -R 5'
  '';

  programs.nixvim = {
    extraPlugins = [
      tmuxBackend
      rexBackend
    ];

    plugins.smart-splits = {
      enable = true;
      settings = {
        mux = {
          backend = [
            "smart-splits-backend-tmux"
            "smart-splits-backend-rex"
          ];
          # Neovim is also used outside tmux/Rex (e.g. Ghostty); silence the
          # expected "no backend detected" warning while keeping backend errors.
          warn_if_unusable = false;
        };
        resize.amount = 1;
      };
    };

    keymaps = [
      # resizing splits
      #-- these keymaps will also accept a range;
      #-- for example `10<A-h>` will `resize_left` by `(10 * config.default_amount)`
      {
        mode = "n";
        key = "<A-h>";
        action.__raw = ''require("smart-splits").resize_left'';
        options.desc = "Resize Buffer Left";
      }
      {
        mode = "n";
        key = "<A-j>";
        action.__raw = ''require("smart-splits").resize_down'';
        options.desc = "Resize Buffer Down";
      }
      {
        mode = "n";
        key = "<A-k>";
        action.__raw = ''require("smart-splits").resize_up'';
        options.desc = "Resize Buffer Up";
      }
      {
        mode = "n";
        key = "<A-l>";
        action.__raw = ''require("smart-splits").resize_right'';
        options.desc = "Resize Buffer Right";
      }
      {
        mode = "n";
        key = "<A-H>";
        action.__raw = ''function() require("smart-splits").resize_left(5) end'';
        options.desc = "Resize Buffer Left (coarse)";
      }
      {
        mode = "n";
        key = "<A-J>";
        action.__raw = ''function() require("smart-splits").resize_down(5) end'';
        options.desc = "Resize Buffer Down (coarse)";
      }
      {
        mode = "n";
        key = "<A-K>";
        action.__raw = ''function() require("smart-splits").resize_up(5) end'';
        options.desc = "Resize Buffer Up (coarse)";
      }
      {
        mode = "n";
        key = "<A-L>";
        action.__raw = ''function() require("smart-splits").resize_right(5) end'';
        options.desc = "Resize Buffer Right (coarse)";
      }

      # moving between splits
      {
        mode = "n";
        key = "<C-h>";
        action.__raw = ''require("smart-splits").move_cursor_left'';
        options.desc = "Move Cursor Left";
      }
      {
        mode = "n";
        key = "<C-j>";
        action.__raw = ''require("smart-splits").move_cursor_down'';
        options.desc = "Move Cursor Down";
      }
      {
        mode = "n";
        key = "<C-k>";
        action.__raw = ''require("smart-splits").move_cursor_up'';
        options.desc = "Move Cursor Up";
      }
      {
        mode = "n";
        key = "<C-l>";
        action.__raw = ''require("smart-splits").move_cursor_right'';
        options.desc = "Move Cursor Right";
      }

      # swapping buffers between windows
      {
        mode = "n";
        key = "<leader>Bh";
        action.__raw = ''require("smart-splits").swap_buf_left'';
        options.desc = "Swap Buffer Left";
      }
      {
        mode = "n";
        key = "<leader>Bj";
        action.__raw = ''require("smart-splits").swap_buf_down'';
        options.desc = "Swap Buffer Down";
      }
      {
        mode = "n";
        key = "<leader>Bk";
        action.__raw = ''require("smart-splits").swap_buf_up'';
        options.desc = "Swap Buffer Up";
      }
      {
        mode = "n";
        key = "<leader>Bl";
        action.__raw = ''require("smart-splits").swap_buf_right'';
        options.desc = "Swap Buffer Right";
      }
    ];
  };
}
