# Two-output Niri guest that runs scenario.py once and powers off.
# Needs KVM and a DRM render node, so it cannot run as a sandboxed flake check.
{nixpkgs}: let
  inherit (nixpkgs) lib;
  workspaces = output: names:
    lib.concatMapStrings (n: ''
      workspace "${n}" { open-on-output "${output}"; }
    '')
    names;
in
  (lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      ({
        pkgs,
        modulesPath,
        ...
      }: {
        imports = [(modulesPath + "/virtualisation/qemu-vm.nix")];
        networking.hostName = "session-restore-niri";
        virtualisation = {
          cores = 4;
          memorySize = 4096;
          diskSize = 4096;
          useNixStoreImage = true;
          sharedDirectories = lib.mkForce {};
          qemu.networkingOptions = lib.mkForce ["-nic none"];
          qemu.options = [
            "-vga none -device virtio-vga-gl,max_outputs=2,xres=1280,yres=800"
            "-display egl-headless"
            "-serial stdio -monitor none"
          ];
        };
        boot.kernelParams = [
          "video=Virtual-1:1280x800@60e"
          "video=Virtual-2:1280x800@60e"
          "console=ttyS0"
        ];
        systemd.services."serial-getty@ttyS0".enable = false;
        programs.niri.enable = true;
        services.greetd = {
          enable = true;
          settings.default_session = {
            user = "tester";
            command = "${pkgs.niri}/bin/niri-session";
          };
        };
        users.users.tester = {
          isNormalUser = true;
          extraGroups = ["wheel" "dialout"];
        };
        security.sudo.wheelNeedsPassword = false;
        environment.systemPackages = [pkgs.foot];
        environment.etc."niri/config.kdl".text = ''
          output "Virtual-1" { position x=0 y=0; }
          output "Virtual-2" { position x=1280 y=0; transform "90"; }
          ${workspaces "Virtual-1" ["1" "scratchpad" "2" "3" "4" "5" "6"]}
          ${workspaces "Virtual-2" ["7" "8" "9" "10"]}
          spawn-sh-at-startup "sleep 3; PYTHONPATH=${../..} ${pkgs.python3}/bin/python3 ${./scenario.py} 2>&1 | sudo tee /dev/ttyS0; sudo systemctl poweroff --force --force"
        '';
        system.stateVersion = "26.05";
      })
    ];
  })
  .config.system.build.vm
