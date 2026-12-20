{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.rex;

  defaultInitLua = ''
    -- Equivalent Ctrl-Space bindings migrated from tmux / herdr-app.
    rex.bind("ctrl+space>d", "client.window.close")
    rex.bind("ctrl+space>u", "client.window.new")
    rex.bind("ctrl+space>w", "client.palette.toggle")
    rex.bind("ctrl+space>t", "client.sidebar.toggle")
    rex.bind("ctrl+space>shift+s", "client.palette.toggle")
    rex.bind("ctrl+space>c", "client.tab.new")
    rex.bind("ctrl+space>,", "client.tab.rename")
    rex.bind("ctrl+space>p", "client.tab.previous")
    rex.bind("ctrl+space>n", "client.tab.next")
    rex.bind("ctrl+space>shift+7", "client.tab.close")
    rex.bind("ctrl+space>shift+p", "pane.rename")
    rex.bind("ctrl+space>z", "pane.zoom")
    rex.bind("ctrl+space>[", "pane.copy_mode.enter")
    rex.bind("ctrl+space>h", "pane.focus.left")
    rex.bind("ctrl+space>j", "pane.focus.down")
    rex.bind("ctrl+space>k", "pane.focus.up")
    rex.bind("ctrl+space>l", "pane.focus.right")
    rex.bind("ctrl+h", "pane.focus.left")
    rex.bind("ctrl+j", "pane.focus.down")
    rex.bind("ctrl+k", "pane.focus.up")
    rex.bind("ctrl+l", "pane.focus.right")
    rex.bind("alt+h", "pane.resize", { direction = "left", amount = 5 })
    rex.bind("alt+j", "pane.resize", { direction = "down", amount = 5 })
    rex.bind("alt+k", "pane.resize", { direction = "up", amount = 5 })
    rex.bind("alt+l", "pane.resize", { direction = "right", amount = 5 })
    rex.bind("ctrl+space>v", "pane.split", { direction = "right" })
    rex.bind("ctrl+space>s", "pane.split", { direction = "down" })
    for i = 1, 9 do
      rex.bind("ctrl+space>" .. tostring(i), "client.tab.goto", { index = i })
    end

    -- Modal pane resize submode matching tmux's prefix+Z RESIZE table.
    rex.mode("resize", { exclusive = true })
    rex.bind("ctrl+space>shift+z", "client.mode.enter", { name = "resize" })
    rex.bind("resize/escape", "client.mode.exit")
    rex.bind("resize/h", "pane.resize", { direction = "left", amount = 5 })
    rex.bind("resize/j", "pane.resize", { direction = "down", amount = 5 })
    rex.bind("resize/k", "pane.resize", { direction = "up", amount = 5 })
    rex.bind("resize/l", "pane.resize", { direction = "right", amount = 5 })
    rex.bind("resize/shift+h", "pane.resize", { direction = "left", amount = 15 })
    rex.bind("resize/shift+j", "pane.resize", { direction = "down", amount = 15 })
    rex.bind("resize/shift+k", "pane.resize", { direction = "up", amount = 15 })
    rex.bind("resize/shift+l", "pane.resize", { direction = "right", amount = 15 })
  '';

  completions = pkgs.runCommand "rex-completions" {nativeBuildInputs = [pkgs.installShellFiles];} ''
    rex=${lib.getExe cfg.package}
    installShellCompletion --cmd rex \
      --bash <("$rex" completion bash) \
      --zsh <("$rex" completion zsh) \
      --fish <("$rex" completion fish)
    mkdir -p "$out/share/rex"
    "$rex" completion nu > "$out/share/rex/completion.nu"
  '';

  nushellCompletion = pkgs.replaceVars ./completion.nu {
    rexCompletion = "${completions}/share/rex/completion.nu";
  };

  closeEmptySessions = pkgs.stdenv.hostPlatform.isLinux && cfg.server.enable && cfg.closeEmptySessions.enable;

  posixRexBinInit = ''
    if [ -n "$REX_BIN_DIR" ]; then
      export PATH="$REX_BIN_DIR:$PATH"
    fi
  '';
in {
  imports = [
    inputs.rex.homeManagerModules.default
    ./agents.nix
  ];

  options.modules.shell.tools.rex = {
    enable = lib.mkEnableOption "Rex terminal multiplexer and personal server";

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex;
      description = "Rex package from the pinned upstream flake";
    };

    server = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = pkgs.stdenv.hostPlatform.isLinux;
        description = "Run the personal Rex server as a systemd user service on Linux";
      };

      tailscale = {
        enable = lib.mkEnableOption "remote access to the personal Rex server through its embedded Tailscale node";

        hostname = lib.mkOption {
          type = lib.types.str;
          default = "rex";
          example = "rex-v";
          description = "Tailscale machine name used by the embedded Rex node";
        };

        controlUrl = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Optional custom Tailscale control server URL";
        };

        allowTailnetMembers = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Allow other tailnet members permitted by Tailscale ACLs to connect";
        };

        authKeyFile = lib.mkOption {
          type = lib.types.nullOr (lib.types.either lib.types.path lib.types.str);
          default = null;
          description = "Optional runtime file path containing a Tailscale auth key (loaded via systemd LoadCredential)";
        };

        advertiseTags = lib.mkOption {
          type = lib.types.listOf (lib.types.strMatching "tag:[A-Za-z][A-Za-z0-9-]*");
          default = [];
          description = "Tailscale tags requested during initial node enrollment";
        };
      };
    };

    closeEmptySessions = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Close a session once it has no window or block left, through a user service that requires server.enable on Linux";
      };

      graceSeconds = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2;
        description = "How long a session must go unchanged before it is checked and closed";
      };
    };

    sshGuard = lib.mkOption {
      type = lib.types.bool;
      default = config.programs.ssh.enable;
      description = "Install Rex's SSH terminfo guard via programs.ssh.includes when programs.ssh is enabled";
    };

    config = lib.mkOption {
      type = lib.types.nullOr (lib.types.either lib.types.lines lib.types.path);
      default = defaultInitLua;
      description = "Rex Lua configuration written to ~/.config/rex/init.lua";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [completions];

    systemd.user.services.rex-close-empty-sessions = lib.mkIf closeEmptySessions {
      Unit = {
        Description = "Close Rex sessions that have no windows left";
        After = ["rex.service"];
        PartOf = ["rex.service"];
        # The watcher exits whenever the server goes away, and must keep retrying.
        StartLimitIntervalSec = 0;
      };
      Service = {
        ExecStart = "${lib.getExe cfg.package} --autostart=false do ${./close-empty-sessions.lua} --all grace=${toString cfg.closeEmptySessions.graceSeconds}";
        Restart = "always";
        RestartSec = "5s";
      };
      Install.WantedBy = ["rex.service"];
    };

    programs = {
      rex = {
        enable = true;
        inherit (cfg) package sshGuard config;
      };

      # NixOS and nix-darwin reset PATH on shell startup; prepend REX_BIN_DIR
      # in interactive shells only so non-Rex shells do not get an empty entry.
      bash.initExtra = lib.mkIf config.programs.bash.enable posixRexBinInit;
      zsh.initContent = lib.mkIf config.programs.zsh.enable posixRexBinInit;
      fish.interactiveShellInit = lib.mkIf config.programs.fish.enable ''
        if set -q REX_BIN_DIR; and test -n "$REX_BIN_DIR"
          fish_add_path --prepend "$REX_BIN_DIR"
        end
      '';
      nushell.extraEnv = lib.mkIf config.programs.nushell.enable ''
        if ("REX_BIN_DIR" in $env) and ($env.REX_BIN_DIR | is-not-empty) {
          $env.PATH = ($env.PATH | prepend $env.REX_BIN_DIR)
        }
      '';
      # After other modules have set the external completer this one wraps.
      nushell.extraConfig = lib.mkAfter "source ${nushellCompletion}";
    };

    services.rex = lib.mkIf (cfg.server.enable && pkgs.stdenv.hostPlatform.isLinux) {
      enable = true;
      inherit (cfg) package;
      tailscale = {
        inherit
          (cfg.server.tailscale)
          enable
          hostname
          controlUrl
          allowTailnetMembers
          authKeyFile
          advertiseTags
          ;
      };
    };
  };
}
