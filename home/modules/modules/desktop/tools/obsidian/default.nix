{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf mkOption mapAttrs mapAttrsToList concatStringsSep escapeShellArg;
  inherit (lib.options) mkEnableOption;
  inherit (lib.types) anything attrsOf listOf str submodule;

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
    };
  };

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
          settings.app = vault.settings;
        })
        cfg.vaults;
    };

    # Upstream declares config files only; it does not create empty folders.
    home.activation.obsidianVaultFolders = lib.hm.dag.entryAfter ["writeBoundary"] (
      concatStringsSep "\n" (mapAttrsToList (_: mkFolders) cfg.vaults)
    );
  };
}
