{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.networking) hostName;
  keyDir = "/var/lib/harmonia";
  keyPath = "${keyDir}/cache-priv-key.pem";
  # Written by `push-cache-key-init --generate`; absent until that has run.
  pushKeyFile = ./push-cache.pub;
  pushKeys = lib.optional (builtins.pathExists pushKeyFile) (lib.removeSuffix "\n" (builtins.readFile pushKeyFile));
in {
  # The push key can run nothing but the nix daemon, so it needs no touch and
  # leaks little if stolen.
  users.users.admin.openssh.authorizedKeys.keys = map (key: ''restrict,command="nix-daemon --stdio" ${key}'') pushKeys;

  services.harmonia.cache = {
    enable = true;
    signKeyPaths = [keyPath];
    settings = {
      bind = "127.0.0.1:5005";
    };
  };

  services.nginx = {
    enable = true;

    virtualHosts."cache.kube-stack.org" = {
      forceSSL = true;
      enableACME = true;
      acmeRoot = null;

      locations."/" = {
        proxyPass = "http://127.0.0.1:5005";
        extraConfig = ''
          proxy_set_header Host $host;
          proxy_redirect http:// https://;
          proxy_http_version 1.1;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header Upgrade $http_upgrade;
          proxy_set_header Connection $connection_upgrade;
        '';
      };
    };
  };

  system.activationScripts.harmonia-signing-key.text =
    # bash
    ''
      # using nixos-rebuild on remote host with sudo loses $HOME
      export HOME=/root

      mkdir -p ${keyDir}
      chmod 700 ${keyDir}

      if ${pkgs.passage}/bin/passage hosts/${hostName}/harmonia/private-key > ${keyPath}.tmp 2>/dev/null; then
        mv ${keyPath}.tmp ${keyPath}
        chmod 600 ${keyPath}
      else
        rm -f ${keyPath}.tmp
        echo "Warning: passage secret hosts/${hostName}/harmonia/private-key not found; Harmonia will not start until provisioned." >&2
      fi
    '';

  # Keep built closures long enough for other hosts to pull from Harmonia.
  nix.gc.options = lib.mkForce "--delete-older-than 14d";

  systemd.tmpfiles.rules = [
    "d /var/lib/nix-auto-update 0755 admin users -"
    "d /var/lib/nix-auto-update/gcroots 0755 admin users -"
  ];
}
