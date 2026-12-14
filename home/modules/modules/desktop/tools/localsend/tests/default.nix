{flake, ...}: let
  enabledConfig = flake.homeConfigurations."vince@v".config;
  disabledConfig =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [
        {
          modules.desktop.tools.localsend.enable = false;
        }
      ];
    }).config;

  nixosVConfig = flake.nixosConfigurations.v.config;
  nixosFalconConfig = flake.nixosConfigurations.falcon.config;

  hasLocalSendPackage = cfg:
    builtins.any (pkg: (pkg.pname or pkg.name or "") == "localsend") cfg.home.packages;
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabled-by-default-on-vince-v = enabledConfig.modules.desktop.tools.localsend.enable;
    enabled-installs-localsend = hasLocalSendPackage enabledConfig;
    disabled-removes-localsend = !(hasLocalSendPackage disabledConfig);

    nixos-v-enables-localsend = nixosVConfig.programs.localsend.enable;
    nixos-v-opens-tcp-53317 = builtins.elem 53317 nixosVConfig.networking.firewall.allowedTCPPorts;
    nixos-v-opens-udp-53317 = builtins.elem 53317 nixosVConfig.networking.firewall.allowedUDPPorts;
    nixos-falcon-disables-localsend = !nixosFalconConfig.programs.localsend.enable;
  };
}
