{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (lib.options) mkEnableOption;
  inherit (config.modules.home) configDirectory;
  inherit (config.lib.file) mkOutOfStoreSymlink;

  cfg = config.modules.shell.tools.ssh;
in {
  options.modules.shell.tools.ssh = {
    enable = mkEnableOption "secure shell";
  };

  config = mkIf cfg.enable {
    # Let nixos-rebuild honor ~/.ssh/config ControlMaster settings instead of overriding them.
    home.sessionVariables.NIXOS_REBUILD_SSH_DEFAULT_OPTS = "";

    programs.ssh = {
      inherit (cfg) enable;

      enableDefaultConfig = false;

      extraOptionOverrides = {
        Include = "local/*_config";
      };

      settings."*" = {
        ControlMaster = "auto";
        ControlPersist = "5m";
        ControlPath = "~/.ssh/controlmasters/%r@%h:%p";

        # ssh records newly accepted keys in the first, mutable file only; the
        # second pins hosts that automation reaches non-interactively.
        UserKnownHostsFile = "${
          mkOutOfStoreSymlink "${configDirectory}/shell/tools/ssh/config/known_hosts"
        } ${./pinned_known_hosts}";
      };
    };
  };
}
