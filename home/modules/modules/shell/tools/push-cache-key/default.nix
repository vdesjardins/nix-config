{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (lib.options) mkEnableOption;

  cfg = config.modules.shell.tools.push-cache-key;

  mkInit = {
    keyFile,
    passageEntry,
    passage,
  }:
    pkgs.writeShellApplication {
      name = "push-cache-key-init";
      runtimeInputs = [pkgs.coreutils pkgs.openssh];
      text = ''
        export PASSAGE_AGE=${lib.getExe pkgs.rage}
        export KEY_FILE=${lib.escapeShellArg keyFile}
        export PASSAGE_ENTRY=${lib.escapeShellArg passageEntry}
        export PASSAGE=${lib.getExe passage}
        ${builtins.readFile ./key-init.sh}
      '';
    };
  init = mkInit {
    inherit (cfg) keyFile passageEntry;
    passage = cfg.passagePackage;
  };

  signingInit = pkgs.writeShellApplication {
    name = "push-cache-signing-key-init";
    runtimeInputs = [pkgs.coreutils pkgs.nix];
    text = ''
      export PASSAGE_AGE=${lib.getExe pkgs.rage}
      export KEY_FILE=${lib.escapeShellArg cfg.signingKey.file}
      export KEY_NAME=${lib.escapeShellArg cfg.signingKey.name}
      export PASSAGE_ENTRY=${lib.escapeShellArg cfg.signingKey.passageEntry}
      export PASSAGE=${lib.getExe cfg.passagePackage}
      ${builtins.readFile ./signing-key-init.sh}
    '';
  };
in {
  options.modules.shell.tools.push-cache-key = {
    enable = mkEnableOption "the dedicated SSH key push-cache uses to copy to the cache host";
    keyFile = mkOption {
      type = types.str;
      default = "${config.home.homeDirectory}/.ssh/cache-upload_ed25519";
      description = "Where push-cache looks for the key; keep it equal to its default";
    };
    passagePackage = lib.mkPackageOption pkgs "passage" {};
    passageEntry = mkOption {
      type = types.str;
      default = "hosts/falcon/push-cache/upload-ssh-key";
      description = "Passage entry holding the private key";
    };
    signingKey = {
      name = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "cache-upload-builder";
        description = "Nix key name of this builder's signing key, unique per builder; null provisions none";
      };
      file = mkOption {
        type = types.str;
        default = "${config.home.homeDirectory}/.config/push-cache/signing-key";
        description = "Where push-cache looks for the signing key; keep it equal to its default";
      };
      passageEntry = mkOption {
        type = types.str;
        default = "hosts/falcon/push-cache/signing-keys/${toString cfg.signingKey.name}";
        defaultText = lib.literalExpression ''"hosts/falcon/push-cache/signing-keys/<name>"'';
        description = "Passage entry holding the signing key";
      };
    };
  };

  config = mkIf cfg.enable {
    home = {
      packages = [init] ++ lib.optional (cfg.signingKey.name != null) signingInit;

      activation.push-cache-key = lib.hm.dag.entryAfter ["writeBoundary"] ''
        if ! run ${lib.getExe init}; then
          warnEcho "push-cache key not installed; see push-cache-key-init --generate"
        fi
      '';

      activation.push-cache-signing-key = mkIf (cfg.signingKey.name != null) (lib.hm.dag.entryAfter ["writeBoundary"] ''
        if ! run ${lib.getExe signingInit}; then
          warnEcho "push-cache signing key not installed; see push-cache-signing-key-init"
        fi
      '');
    };

    modules.shell.tools.automation-ssh.identities.cache-upload.keyFile = cfg.keyFile;
  };
}
