{
  config,
  lib,
  my-packages,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption mkPackageOption types;

  cfg = config.modules.desktop.extensions.switchblade-picker;
  tomlFormat = pkgs.formats.toml {};

  reservedSlugNames = [
    "con"
    "prn"
    "aux"
    "nul"
    "com1"
    "com2"
    "com3"
    "com4"
    "com5"
    "com6"
    "com7"
    "com8"
    "com9"
    "lpt1"
    "lpt2"
    "lpt3"
    "lpt4"
    "lpt5"
    "lpt6"
    "lpt7"
    "lpt8"
    "lpt9"
  ];

  isValidSwitchbladeId = name:
    builtins.stringLength name
    >= 1
    && builtins.stringLength name <= 64
    && builtins.match "[a-z0-9][a-z0-9_-]*" name != null
    && !(builtins.elem name reservedSlugNames);

  pickerSubmodule = types.submodule ({name, ...}: {
    options = {
      title = mkOption {
        type = types.str;
        default = name;
        description = "Display title for this picker command in Switchblade.";
      };
      placeholder = mkOption {
        type = types.str;
        default = "Filter items…";
        description = "Search input placeholder shown while filtering this picker.";
      };
      keywords = mkOption {
        type = types.listOf types.str;
        default = [];
        description = "Search keywords registered on the Switchblade command.";
      };
      listCommand = mkOption {
        type = types.nonEmptyListOf types.str;
        description = ''
          Argv list executed lazily when this picker is queried. Must emit a JSON
          array of item objects (`id`, `title`, optional `subtitle`, `icon`, `tint`,
          `accessory`, `keywords`, `detail`, `action_title`) or `{items: [...]}`.
        '';
      };
      runCommand = mkOption {
        type = types.nonEmptyListOf types.str;
        description = ''
          Argv list executed without a shell when an item returned by `listCommand`
          is chosen. Replaces any `"{id}"` element with the chosen item ID, or
          appends the ID as the final argument.
        '';
      };
      timeout = mkOption {
        type = types.ints.between 1 12;
        default = 8;
        description = ''
          Per-command timeout in seconds (bounded to <= 12s so the helper finishes
          before the plugin's 15s HTTP deadline).
        '';
      };
      niriKeybinding = mkOption {
        type = types.nullOr (types.submodule {
          options = {
            key = mkOption {
              type = types.str;
              description = "Niri keybinding chord (e.g. `Mod+W`).";
            };
            title = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Shortcut overlay title (defaults to the picker title).";
            };
            category = mkOption {
              type = types.str;
              default = "Applications";
              description = "Shortcut overlay category.";
            };
            keywords = mkOption {
              type = types.listOf types.str;
              default = [];
              description = "Shortcut overlay search keywords.";
            };
            repeat = mkOption {
              type = types.bool;
              default = false;
              description = "Whether the Niri binding repeats while held.";
            };
          };
        });
        default = null;
        description = "Optional Niri keybinding that launches this picker command.";
      };
    };
  });

  pluginPkg =
    if cfg.port == 47391
    then cfg.pluginPackage
    else cfg.pluginPackage.override {inherit (cfg) port;};

  pickerNames = builtins.sort builtins.lessThan (builtins.attrNames cfg.pickers);
  invalidPickerNames = builtins.filter (n: !(isValidSwitchbladeId n)) pickerNames;

  niriBindingEntries =
    lib.concatMap (name: let
      picker = cfg.pickers.${name};
      bind = picker.niriKeybinding;
    in
      lib.optional (bind != null) {
        inherit name;
        inherit (bind) key;
        value = {
          title =
            if bind.title != null
            then bind.title
            else picker.title;
          inherit (bind) category keywords;
          props.repeat = bind.repeat;
          action.spawn = [
            (lib.getExe cfg.switchbladePackage)
            "run"
            "ext:${cfg.slug}/${name}"
            "--reveal"
          ];
        };
      })
    pickerNames;

  niriKeyGroups = builtins.groupBy (entry: entry.key) niriBindingEntries;
  duplicateNiriKeys = lib.filterAttrs (_: entries: builtins.length entries > 1) niriKeyGroups;
  niriBindings = lib.listToAttrs (map (entry: lib.nameValuePair entry.key entry.value) niriBindingEntries);

  helperConfig = pkgs.writeText "switchblade-picker-config.json" (builtins.toJSON {
    pickers =
      lib.mapAttrs (_: picker: {
        inherit (picker) title placeholder listCommand runCommand timeout;
      })
      cfg.pickers;
  });

  manifestFile = tomlFormat.generate "switchblade.toml" {
    schema = 2;
    abi = 1;
    inherit (cfg) slug;
    title = "Picker";
    version = "0.1.0";
    icon = "list.bullet";
    tint = "blue";
    wasm = "plugin.wasm";
    capabilities = {
      http = ["http://127.0.0.1:${toString cfg.port}"];
      secrets = true;
      notify = true;
    };
    commands =
      map (name: let
        picker = cfg.pickers.${name};
      in {
        inherit name;
        inherit (picker) title keywords;
        mode = "view";
      })
      pickerNames;
  };
in {
  options.modules.desktop.extensions.switchblade-picker = {
    enable = mkEnableOption "the shared Switchblade picker helper and generic plugin";
    port = mkOption {
      type = types.port;
      default = 47391;
      description = "Loopback TCP port for the socket-activated picker helper.";
    };
    slug = mkOption {
      type = types.strMatching "[a-z0-9][a-z0-9_-]*";
      default = "picker";
      description = "Switchblade extension slug for the generic picker plugin.";
    };
    idleTimeout = mkOption {
      type = types.ints.unsigned;
      default = 60;
      description = "Seconds of inactivity before the socket-activated helper exits (0 disables).";
    };
    switchbladePackage = mkPackageOption my-packages "switchblade" {};
    helperPackage = mkPackageOption my-packages "switchblade-picker-helper" {};
    pluginPackage = mkPackageOption my-packages "switchblade-picker-plugin" {};
    pickers = mkOption {
      type = types.attrsOf pickerSubmodule;
      default = {};
      description = "Pickers registered by provider modules.";
    };
  };

  config = mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isLinux) {
    assertions = [
      {
        assertion = isValidSwitchbladeId cfg.slug;
        message = "modules.desktop.extensions.switchblade-picker.slug '${cfg.slug}' must be 1-64 chars matching [a-z0-9][a-z0-9_-]* and not a reserved device name.";
      }
      {
        assertion = invalidPickerNames == [];
        message = "modules.desktop.extensions.switchblade-picker.pickers contains invalid Switchblade command names: ${lib.concatStringsSep ", " invalidPickerNames}.";
      }
      {
        assertion = duplicateNiriKeys == {};
        message = let
          conflicts =
            lib.mapAttrsToList
            (key: entries: "${key} (${lib.concatStringsSep ", " (map (e: e.name) entries)})")
            duplicateNiriKeys;
        in "modules.desktop.extensions.switchblade-picker.pickers has duplicate Niri keybindings: ${lib.concatStringsSep "; " conflicts}.";
      }
    ];

    systemd.user.sockets.switchblade-picker = {
      Unit.Description = "Switchblade picker helper socket";
      Socket = {
        ListenStream = "127.0.0.1:${toString cfg.port}";
        NoDelay = true;
      };
      Install.WantedBy = ["sockets.target" "default.target"];
    };

    # Socket-activated only: no Install.WantedBy so it stays stopped until queried.
    systemd.user.services.switchblade-picker = {
      Unit = {
        Description = "Switchblade picker helper";
        Requires = ["switchblade-picker.socket"];
        After = ["switchblade-picker.socket"];
        PartOf = ["graphical-session.target"];
      };
      Service = {
        Type = "simple";
        ExecStart = lib.escapeShellArgs [
          (lib.getExe cfg.helperPackage)
          "serve"
          "--config"
          "${helperConfig}"
          "--token-file"
          "%h/.local/share/switchblade-picker/token"
          "--state-file"
          "%h/.local/share/switchblade-picker/state.json"
          "--host"
          "127.0.0.1"
          "--port"
          (toString cfg.port)
          "--idle-timeout"
          (toString cfg.idleTimeout)
        ];
        PrivateTmp = true;
      };
    };

    # Switchblade ignores symlinked extension manifests/WASM and reads private
    # 0600 secret stores under ~/.local/share/switchblade/. Run before
    # reloadSystemd so the restarted daemon reads the updated files.
    home.activation.switchbladePicker = lib.hm.dag.entryBetween ["reloadSystemd"] ["writeBoundary"] (
      if pickerNames != []
      then ''
        run ${lib.escapeShellArg (lib.getExe cfg.helperPackage)} provision-secrets \
          --token-file "$HOME/.local/share/switchblade-picker/token" \
          --secrets-file "$HOME/.local/share/switchblade/plugin-${cfg.slug}.secrets"
        run ${lib.escapeShellArg (lib.getExe cfg.helperPackage)} install-plugin \
          --manifest ${lib.escapeShellArg "${manifestFile}"} \
          --wasm ${lib.escapeShellArg "${pluginPkg}/plugin.wasm"} \
          --dest "$HOME/.config/switchblade/extensions/${cfg.slug}"
      ''
      else ''
        run ${lib.escapeShellArg (lib.getExe cfg.helperPackage)} uninstall-plugin \
          --dest "$HOME/.config/switchblade/extensions/${cfg.slug}" \
          --secrets-file "$HOME/.local/share/switchblade/plugin-${cfg.slug}.secrets"
      ''
    );

    # Switchblade v0.1.39 loads extensions only at startup (no extension-reload
    # command), so restart the daemon whenever the manifest or WASM changes.
    modules.desktop.extensions.switchblade.restartTriggers =
      lib.optionals (pickerNames != []) [
        manifestFile
        "${pluginPkg}/plugin.wasm"
      ];

    modules.desktop.window-managers.niri.keybindings = niriBindings;
  };
}
