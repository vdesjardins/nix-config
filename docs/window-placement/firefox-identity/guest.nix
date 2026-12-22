# Two-output Niri guest for the Firefox window identity trial; see run.py.
{flake}: let
  inherit (flake.inputs.nixpkgs) lib;
  packages = flake.packages.x86_64-linux;
  restore = packages.desktop-session-restore;
  extension = packages.desktop-session-restore-firefox-extension;
  system = lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      (
        {
          pkgs,
          modulesPath,
          ...
        }: let
          autt = pkgs.fetchurl {
            url = "https://addons.mozilla.org/firefox/downloads/file/4270678/add_url_to_window_title-2.2.2resigned1.xpi";
            sha256 = "sha256-qFCYQ3kn0jNuOt13GpwzHZkSsxDXvaZnsTH0oAWtaW4=";
          };
          pages = pkgs.runCommand "identity-pages" {} ''
            mkdir $out
            for label in A A2 B B2 Shared; do
              echo "<!doctype html><title>$label</title><h1>$label</h1>" > $out/$label.html
            done
            for phase in saved restart reboot control; do
              for id in $(seq 1 80); do
                echo "<!doctype html><title>probe</title>" > $out/probe-$phase-$id.html
              done
            done
          '';
          # Built the way Home Manager builds it: policies live in the wrapper.
          firefox = pkgs.firefox.override {
            nativeMessagingHosts = [restore];
            extraPolicies.ExtensionSettings = {
              ${extension.addonId} = install "file://${extension}/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}/${extension.addonId}.xpi";
              "autt@ericgoldman.name" = install "file://${autt}";
            };
          };
          install = url: {
            installation_mode = "normal_installed";
            install_url = url;
          };
        in {
          imports = [(modulesPath + "/virtualisation/qemu-vm.nix")];
          networking.hostName = "identity";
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
            extraGroups = ["wheel"];
            initialPassword = "fixture";
          };
          security.sudo.wheelNeedsPassword = false;
          systemd.services.pages = {
            wantedBy = ["multi-user.target"];
            serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8000 --bind 127.0.0.1 --directory ${pages}";
          };
          systemd.user.services.session-restore = {
            wantedBy = ["graphical-session.target"];
            partOf = ["graphical-session.target"];
            after = ["graphical-session.target"];
            environment.PATH = lib.mkForce "/run/current-system/sw/bin";
            serviceConfig.ExecStart = "${restore}/bin/desktop-session-restore --config /etc/session-restore.json -v daemon";
            # Apps the daemon launches share its cgroup and must outlive it.
            serviceConfig.KillMode = "process";
          };
          environment.etc = {
            "session-restore.json".text = builtins.toJSON {
              firefoxIdentity = true;
              launchTimeoutSeconds = 40;
            };
            "identity-probe.py".source = ./probe.py;
          };
          environment.systemPackages = [
            firefox
            pkgs.foot
            restore
            (pkgs.python3.withPackages (p: [p.lz4]))
          ];
          system.stateVersion = "26.05";
        }
      )
    ];
  };
in
  system.config.system.build.vm
