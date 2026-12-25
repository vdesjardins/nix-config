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
  };

  config = mkIf cfg.enable {
    home.packages = [init];

    systemd.user.services.cache-upload-agent = mkIf pkgs.stdenv.hostPlatform.isLinux {
      Unit.Description = "SSH agent for binary cache uploads";
      Service = {
        ExecStart = "${lib.getExe' pkgs.openssh "ssh-agent"} -D -a %t/cache-upload-agent/agent.sock";
        RuntimeDirectory = "cache-upload-agent";
        RuntimeDirectoryMode = "0700";
        RestrictAddressFamilies = "AF_UNIX";
        NoNewPrivileges = true;
      };
      Install.WantedBy = ["default.target"];
    };

    home.activation.push-cache-key = lib.hm.dag.entryAfter ["writeBoundary"] ''
      if ! run ${lib.getExe init}; then
        warnEcho "push-cache key not installed; see push-cache-key-init --generate"
      fi
    '';
  };
}
