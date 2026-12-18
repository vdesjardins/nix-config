# Evaluate with nix build --impure --file from the repository root.
{
  desktop ? "niri",
  nixpkgs,
}: let
  inherit (nixpkgs) lib;
  system = lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      (
        {
          pkgs,
          modulesPath,
          ...
        }: {
          imports = [(modulesPath + "/virtualisation/qemu-vm.nix")];
          networking.hostName = "placement-${desktop}";
          virtualisation = {
            cores = 4;
            memorySize = 4096;
            diskSize = 4096;
            useNixStoreImage = true;
            sharedDirectories = lib.mkForce {};
            qemu.networkingOptions = lib.mkForce ["-nic none"];
            qemu.options = [
              "-vga none -device virtio-vga${lib.optionalString (desktop == "niri") "-gl"},max_outputs=2,xres=1280,yres=800"
              (
                if desktop == "niri"
                then "-display egl-headless"
                else "-display none"
              )
              "-serial stdio -monitor none"
            ];
          };
          boot.kernelParams = [
            "video=Virtual-1:1280x800@60e"
            "video=Virtual-2:1280x800@60e"
            "console=ttyS0"
          ];
          programs.niri.enable = desktop == "niri";
          programs.hyprland.enable = desktop == "hyprland";
          services.greetd = {
            enable = true;
            settings.default_session = {
              user = "tester";
              command =
                if desktop == "niri"
                then "${pkgs.niri}/bin/niri-session"
                else "${pkgs.hyprland}/bin/start-hyprland";
            };
          };
          users.users.tester = {
            isNormalUser = true;
            initialPassword = "fixture";
          };
          environment.systemPackages = with pkgs; [firefox foot grim jq];
          environment.etc = lib.genAttrs (map (n: "placement/${n}.html") ["A" "B" "C" "D" "A2" "B2" "C2" "D2"]) (path: {
            text = let label = lib.removeSuffix ".html" (baseNameOf path); in "<!doctype html><title>${label}</title><h1>${label}</h1>";
          });
          system.stateVersion = "26.05";
        }
      )
    ];
  };
in
  assert builtins.elem desktop ["niri" "hyprland"];
    system.config.system.build.vm
