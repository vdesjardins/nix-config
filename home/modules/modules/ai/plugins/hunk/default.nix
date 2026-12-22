{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption;
  inherit (lib.types) package;

  cfg = config.modules.ai.plugins.hunk;
  launcher = pkgs.writeShellApplication {
    name = "hunk-split";
    runtimeInputs = [cfg.package pkgs.coreutils pkgs.git pkgs.jq];
    text = builtins.readFile ./hunk-split.sh;
  };
in {
  options.modules.ai.plugins.hunk = {
    enable = mkEnableOption "hunk terminal diff viewer with AI review skill";
    package = mkOption {
      type = package;
      default = inputs.hunk.packages.${pkgs.stdenv.hostPlatform.system}.hunk;
      description = "The hunk package to use.";
    };
  };

  config = mkIf cfg.enable {
    home.packages = [cfg.package launcher];
    modules = {
      ai = {
        registry.skills = {
          hunk-split = {
            layout = "file";
            source = ./SKILL.md;
          };
          hunk-review.source = "${cfg.package}/skills/hunk-review";
        };
        agents.herdr.commands = [
          {
            key = "prefix+alt+h";
            type = "pane";
            command = "${lib.getExe launcher} --in-pane";
          }
        ];
      };
      shell.tools.rex.extraConfig = ''
        rex.action({
          name = "hunk_review", title = "Hunk: Review Current Diff", category = "Hunk",
          run = function(ctx)
            local info = rex.block.call("com.superlogical.terminal", "process", { block_id = ctx.block_id })
            local cwd = assert(info and info.foreground and info.foreground.cwd, "No foreground working directory")
            local _, err = rex.session.new_split({
              anchor_id = ctx.block_id, direction = "horizontal", side = "after", focus = true,
              layout = { block = { flavor = "com.superlogical.terminal.shell", label = "Hunk",
                options = { cwd = cwd, command = { "${lib.getExe launcher}", "--in-pane" } } } },
            })
            if err then error(tostring(err)) end
          end,
        })
      '';
    };

    programs.opencode.settings.permission.bash = {
      "hunk *" = "allow";
    };
  };
}
