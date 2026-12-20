{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf mkOption mapAttrs mapAttrsToList concatStringsSep escapeShellArg;
  inherit (lib.options) mkEnableOption;
  inherit (lib.types) anything attrsOf bool listOf str submodule;

  cfg = config.modules.desktop.tools.obsidian;

  badFolder = f: lib.hasPrefix "/" f || builtins.elem ".." (lib.splitString "/" f);
  badTarget = t: lib.hasPrefix "/" t || builtins.elem ".." (lib.splitString "/" t);

  vaultModule = {name, ...}: {
    options = {
      target = mkOption {
        type = str;
        default = "Documents/Obsidian/${name}";
        description = ''
          Vault directory relative to `$HOME`. Notes live here and are never
          managed by Nix, so keep it outside this repository.
        '';
      };
      folders = mkOption {
        type = listOf str;
        default = ["journal" "notes" "attachments"];
        description = "Vault-relative folders created when missing.";
      };
      settings = mkOption {
        type = attrsOf anything;
        default = {
          useMarkdownLinks = true;
          newLinkFormat = "relative";
          alwaysUpdateLinks = true;
          newFileLocation = "folder";
          newFileFolderPath = "notes";
          attachmentFolderPath = "attachments";
        };
        description = "Contents of the vault's `.obsidian/app.json`.";
      };
      dailyNotes = {
        folder = mkOption {
          type = str;
          default = "journal";
          description = "Vault-relative folder for daily notes.";
        };
        format = mkOption {
          type = str;
          default = "YYYY-MM-DD";
          description = ''
            Moment.js file name format. The default matches the names the
            Logseq import produces, so imported days are reused, not duplicated.
          '';
        };
        template = mkOption {
          type = str;
          default = "templates/daily";
          description = "Vault-relative template path, without the `.md` extension.";
        };
        templateText = mkOption {
          type = str;
          default = "- \n";
          description = ''
            Body of new daily notes. An empty bullet keeps the outline-style
            capture of Logseq journals.
          '';
        };
        openOnStartup = mkOption {
          type = bool;
          default = true;
          description = "Open today's note, creating it when missing, when the vault opens.";
        };
      };
    };
  };

  # Setting corePlugins replaces upstream's list, so restate Obsidian's defaults.
  defaultCorePlugins = [
    "file-explorer"
    "global-search"
    "switcher"
    "graph"
    "backlink"
    "canvas"
    "outgoing-link"
    "tag-pane"
    "properties"
    "page-preview"
    "note-composer"
    "command-palette"
    "slash-command"
    "editor-status"
    "bookmarks"
    "outline"
    "word-count"
    "file-recovery"
  ];

  mkFolders = vault:
    concatStringsSep "\n" (map (f: "mkdir -p ${escapeShellArg "${config.home.homeDirectory}/${vault.target}/${f}"}") vault.folders);
in {
  options.modules.desktop.tools.obsidian = {
    enable = mkEnableOption "Obsidian";
    vaults = mkOption {
      type = attrsOf (submodule vaultModule);
      default = {};
      description = "Portable Markdown vaults, declared through `programs.obsidian`.";
    };
  };

  config = mkIf cfg.enable {
    assertions = lib.concatLists (mapAttrsToList (name: vault: [
        {
          assertion = !badTarget vault.target;
          message = "modules.desktop.tools.obsidian.vaults.${name}.target must be relative to HOME.";
        }
        {
          assertion = !(badFolder vault.dailyNotes.folder || badFolder vault.dailyNotes.template);
          message = "modules.desktop.tools.obsidian.vaults.${name}.dailyNotes paths must stay inside the vault.";
        }
        {
          assertion = !(builtins.any badFolder vault.folders);
          message = "modules.desktop.tools.obsidian.vaults.${name}.folders must stay inside the vault.";
        }
      ])
      cfg.vaults);

    programs.obsidian = {
      enable = true;
      vaults =
        mapAttrs (_: vault: {
          inherit (vault) target;
          settings = {
            app = vault.settings;
            corePlugins =
              defaultCorePlugins
              ++ [
                {
                  name = "daily-notes";
                  settings = {
                    inherit (vault.dailyNotes) folder format template;
                    autorun = vault.dailyNotes.openOnStartup;
                  };
                }
                {
                  name = "templates";
                  settings.folder = dirOf vault.dailyNotes.template;
                }
              ];
          };
        })
        cfg.vaults;
    };

    # extraFiles are rooted in `.obsidian/`, which Obsidian does not index as notes.
    home.file =
      lib.mapAttrs' (_: vault:
        lib.nameValuePair "${vault.target}/${vault.dailyNotes.template}.md" {
          text = vault.dailyNotes.templateText;
        })
      cfg.vaults;

    # Upstream declares config files only; it does not create empty folders.
    home.activation.obsidianVaultFolders = lib.hm.dag.entryAfter ["writeBoundary"] (
      concatStringsSep "\n" (mapAttrsToList (_: mkFolders) cfg.vaults)
    );
  };
}
