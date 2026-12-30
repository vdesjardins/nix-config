{
  config,
  inputs,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.shell.tools.rex;
  quickSelect = import ../../../../../../lib/quick-select.nix {inherit lib;};

  defaultInitLua = ''
    -- Equivalent Ctrl-Space bindings migrated from tmux / herdr-app.
    rex.bind("ctrl+space>d", "client.window.close")
    rex.bind("ctrl+space>u", "client.window.new")
    rex.bind("ctrl+space>b", "client.focus_history.reverse", { scope = "session" })
    rex.bind("ctrl+space>shift+b", "client.focus_history.reverse", { scope = "tab" })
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
    rex.bind("ctrl+space>[", "pane.copy_mode")
    rex.bind("shift+pageup", "client.scroll.page_up")
    rex.bind("shift+pagedown", "client.scroll.page_down")
    rex.bind("ctrl+space>h", "pane.focus.left")
    rex.bind("ctrl+space>j", "pane.focus.down")
    rex.bind("ctrl+space>k", "pane.focus.up")
    rex.bind("ctrl+space>l", "pane.focus.right")
    rex.bind("ctrl+h", "pane.focus.left")
    rex.bind("ctrl+j", "pane.focus.down")
    rex.bind("ctrl+k", "pane.focus.up")
    rex.bind("ctrl+l", "pane.focus.right")
    rex.bind("alt+h", "pane.resize", { direction = "left", amount = 1 })
    rex.bind("alt+j", "pane.resize", { direction = "down", amount = 1 })
    rex.bind("alt+k", "pane.resize", { direction = "up", amount = 1 })
    rex.bind("alt+l", "pane.resize", { direction = "right", amount = 1 })
    rex.bind("alt+shift+h", "pane.resize", { direction = "left", amount = 5 })
    rex.bind("alt+shift+j", "pane.resize", { direction = "down", amount = 5 })
    rex.bind("alt+shift+k", "pane.resize", { direction = "up", amount = 5 })
    rex.bind("alt+shift+l", "pane.resize", { direction = "right", amount = 5 })
    rex.bind("ctrl+alt+h", "pane.move.left")
    rex.bind("ctrl+alt+j", "pane.move.down")
    rex.bind("ctrl+alt+k", "pane.move.up")
    rex.bind("ctrl+alt+l", "pane.move.right")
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

  writableConfigPath = "${config.xdg.stateHome}/rex/home-manager-init.lua";
  useWritableConfig = cfg.writableConfig && initLua != null;
  runtimeConfigSource =
    if builtins.isPath initLua || lib.isStorePath initLua
    then initLua
    else pkgs.writeText "rex-init.lua" initLua;
  initLua =
    if cfg.extraConfig == ""
    then cfg.config
    else
      lib.concatStringsSep "\n" [
        (
          if cfg.config == null
          then ""
          else if builtins.isPath cfg.config || lib.isStorePath cfg.config
          then "dofile(${builtins.toJSON (toString cfg.config)})"
          else cfg.config
        )
        cfg.extraConfig
      ];
  reloadConfigPath =
    if useWritableConfig
    then writableConfigPath
    else "${config.xdg.configHome}/rex/init.lua";
  reloadConfigId = toString runtimeConfigSource;
  closeEmptySessions = pkgs.stdenv.hostPlatform.isLinux && cfg.server.enable && cfg.closeEmptySessions.enable;

  # rex.service starts as a systemd user unit. With lingering enabled, it can
  # start before a login shell or desktop session imports Home Manager's
  # session variables. Non-shell panes, such as `rex split --shell=none` or
  # Lua command actions, inherit the service environment instead of sourcing
  # hm-session-vars.sh. Forward EDITOR and VISUAL from home.sessionVariables.
  forwardedSessionVars =
    lib.mapAttrs (_: value: lib.mkDefault (toString value)) (
      lib.filterAttrs (
        name: value:
          lib.elem name ["EDITOR" "VISUAL"]
          && value != null
          && toString value != ""
      )
      config.home.sessionVariables
    );

  quickSelectLua = pkgs.replaceVars ./quick-select.lua {
    python = lib.getExe pkgs.python3;
    script = "${./quick_select.py}";
    rex = lib.getExe cfg.package;
    patterns = "${pkgs.writeText "quick-select-patterns.json" (builtins.toJSON cfg.quickSelect.patterns)}";
  };

  paneMoveLua = pkgs.replaceVars ./pane-move.lua {
    sleep = lib.getExe' pkgs.coreutils "sleep";
  };
  hostsLua = lib.concatStrings (lib.mapAttrsToList (label: endpoints: ''
      rex.host({ label = ${builtins.toJSON label}, endpoints = { ${lib.concatMapStringsSep ", " builtins.toJSON endpoints} } })
    '')
    cfg.hosts);

  posixRexBinInit = ''
    if [ -n "$REX_BIN_DIR" ]; then
      export PATH="$REX_BIN_DIR:$PATH"
    fi
  '';

  darwinTailscaleArgs = lib.optionals cfg.server.tailscale.enable (
    [
      "--tailscale"
      "--tailscale-hostname"
      cfg.server.tailscale.hostname
    ]
    ++ lib.optionals (cfg.server.tailscale.controlUrl != null) [
      "--tailscale-control-url"
      cfg.server.tailscale.controlUrl
    ]
    ++ lib.optional cfg.server.tailscale.allowTailnetMembers "--tailscale-allow-tailnet-members"
    ++ lib.optionals (cfg.server.tailscale.authKeyFile != null) [
      "--tailscale-auth-key-file"
      (toString cfg.server.tailscale.authKeyFile)
    ]
    ++ lib.concatMap (tag: ["--tailscale-advertise-tag" tag]) cfg.server.tailscale.advertiseTags
  );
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
        default = pkgs.stdenv.hostPlatform.isLinux || pkgs.stdenv.hostPlatform.isDarwin;
        description = "Run the personal Rex server as a systemd user service on Linux or a launchd login agent on macOS";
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
          description = "Optional runtime file path containing a Tailscale auth key (loaded via systemd LoadCredential on Linux or passed to --tailscale-auth-key-file on macOS)";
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

    extraConfig = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Lua appended to the Rex configuration.";
    };

    hosts = lib.mkOption {
      type = lib.types.attrsOf (lib.types.nonEmptyListOf lib.types.str);
      default = {};
      example = {studio = ["ssh://me@studio"];};
      description = "Other Rex servers by label, each with its endpoints in the order to try them.";
    };

    pluginFiles = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = {};
      description = "Plugin files installed relative to the Rex plugins directory.";
    };

    quickSelect = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Bind Ctrl+Space f to label matches on the pane and copy one by its hint";
      };

      patterns = lib.mkOption {
        type = lib.types.listOf quickSelect.quickSelectPatternType;
        default = quickSelect.quickSelectPatterns;
        description = "Regular expressions whose matches get a hint";
      };
    };

    paneEdgeMove.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Let Ctrl+Alt+hjkl insert a pane into the neighbouring column or row instead of swapping across it, and give a pane the whole window edge when no pane lies on that side";
    };

    writableConfig = lib.mkEnableOption "a writable runtime copy of the generated Rex configuration";

    config = lib.mkOption {
      type = lib.types.nullOr (lib.types.either lib.types.lines lib.types.path);
      default = defaultInitLua;
      description = "Rex Lua configuration written to ~/.config/rex/init.lua";
    };

    beadLabels = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = pkgs.stdenv.hostPlatform.isLinux;
        description = "Label Rex sessions whose label matches a Beads issue ID as '<id> · <title>'";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    modules.shell.tools.rex.extraConfig = lib.mkMerge [
      (lib.mkIf cfg.quickSelect.enable ''
        dofile(${builtins.toJSON "${quickSelectLua}"})
      '')
      (lib.mkIf cfg.paneEdgeMove.enable ''
        dofile(${builtins.toJSON "${paneMoveLua}"})
      '')
      (lib.mkIf (cfg.hosts != {}) hostsLua)
    ];

    xdg.configFile =
      lib.mapAttrs' (
        name: source: lib.nameValuePair "rex/plugins/${name}" {inherit source;}
      )
      cfg.pluginFiles;
    home = {
      packages = [completions];
      sessionVariables = lib.mkIf useWritableConfig {REX_CONFIG = writableConfigPath;};
      activation.rexRuntimeConfig = lib.hm.dag.entryBetween ["reloadSystemd"] ["linkGeneration"] (
        if useWritableConfig
        then ''
          target=${lib.escapeShellArg writableConfigPath}
          run mkdir -p -- "$(dirname -- "$target")"
          if [[ ! -v DRY_RUN ]]; then
            (
              temp="$(mktemp "$target.XXXXXX")"
              trap 'rm -f -- "$temp"' EXIT
              install -m 600 -- ${runtimeConfigSource} "$temp"
              mv -fT -- "$temp" "$target"
            )
          fi
        ''
        else ''
          run rm -f -- ${lib.escapeShellArg writableConfigPath}
        ''
      );
    };

    # Skipped without a server, so a switch never starts or restarts one.
    home.activation.rexReloadConfig = lib.mkIf (initLua != null) (
      lib.hm.dag.entryAfter ["writeBoundary" "rexRuntimeConfig" "reloadSystemd"] ''
        PATH=${lib.makeBinPath [pkgs.coreutils]}:$PATH \
        REX_BIN=${lib.escapeShellArg (lib.getExe cfg.package)} \
        REX_CONFIG=${lib.escapeShellArg reloadConfigPath} \
        CONFIG_ID=${lib.escapeShellArg reloadConfigId} \
        STATE_FILE=${lib.escapeShellArg "${config.xdg.stateHome}/rex/reloaded-config"} \
          ${lib.getExe pkgs.bash} ${./reload-config.sh}
      ''
    );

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
      # Home Manager's sd-switch only starts units wanted by an active target,
      # and keeps rex.service running, so rex.service alone never starts this.
      Install.WantedBy = ["rex.service" "default.target"];
    };

    programs = {
      rex = {
        enable = true;
        inherit (cfg) package sshGuard;
        config =
          if useWritableConfig
          then runtimeConfigSource
          else initLua;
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

    assertions = lib.mkIf (cfg.server.enable && pkgs.stdenv.hostPlatform.isDarwin) [
      {
        assertion = cfg.server.tailscale.controlUrl != null -> cfg.server.tailscale.enable;
        message = "modules.shell.tools.rex.server.tailscale.controlUrl needs server.tailscale.enable = true.";
      }
      {
        assertion = cfg.server.tailscale.allowTailnetMembers -> cfg.server.tailscale.enable;
        message = "modules.shell.tools.rex.server.tailscale.allowTailnetMembers needs server.tailscale.enable = true.";
      }
      {
        assertion = cfg.server.tailscale.authKeyFile != null -> cfg.server.tailscale.enable;
        message = "modules.shell.tools.rex.server.tailscale.authKeyFile needs server.tailscale.enable = true.";
      }
      {
        assertion = cfg.server.tailscale.advertiseTags != [] -> cfg.server.tailscale.enable;
        message = "modules.shell.tools.rex.server.tailscale.advertiseTags needs server.tailscale.enable = true.";
      }
      {
        assertion = cfg.server.tailscale.advertiseTags != [] -> cfg.server.tailscale.allowTailnetMembers;
        message = "modules.shell.tools.rex.server.tailscale.advertiseTags needs server.tailscale.allowTailnetMembers = true.";
      }
    ];

    launchd.agents.rex = lib.mkIf (cfg.server.enable && pkgs.stdenv.hostPlatform.isDarwin) {
      enable = true;
      config = {
        ProgramArguments =
          [(lib.getExe cfg.package) "server" "run" "--socket-mode" "0600"]
          ++ darwinTailscaleArgs;
        EnvironmentVariables =
          forwardedSessionVars
          // lib.optionalAttrs useWritableConfig {REX_CONFIG = writableConfigPath;}
          // {PATH = "${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/usr/bin:/bin:/usr/sbin:/sbin";};
        KeepAlive = true;
      };
    };

    services.rex = lib.mkIf (cfg.server.enable && pkgs.stdenv.hostPlatform.isLinux) {
      enable = true;
      inherit (cfg) package;
      environment = lib.mkMerge [
        forwardedSessionVars
        (lib.mkIf useWritableConfig {REX_CONFIG = writableConfigPath;})
      ];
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

    # Rex ignores `rex.on` handlers in init.lua (including 1.1.0-preview.1:
    # "Handlers in init.lua run from a later version of Rex"), so keep
    # `rex do --all` alive as a user service tied to rex.service.
    systemd.user.services.rex-bead-labels =
      lib.mkIf (
        cfg.server.enable && cfg.beadLabels.enable && pkgs.stdenv.hostPlatform.isLinux
      ) {
        Unit = {
          Description = "Label Rex sessions with Beads ID and title";
          After = ["rex.service"];
          PartOf = ["rex.service"];
          # The watcher exits whenever the server goes away, and must keep retrying.
          StartLimitIntervalSec = 0;
        };
        Service = {
          ExecStart = lib.concatStringsSep " " [
            (lib.getExe cfg.package)
            "--autostart=false"
            "do"
            "${./bead-session-labels.lua}"
            "--all"
            "bd=${lib.getExe pkgs.beads}"
          ];
          Restart = "always";
          RestartSec = "5s";
        };
        # default.target for the same reason as rex-close-empty-sessions.
        Install.WantedBy = ["rex.service" "default.target"];
      };
  };
}
