{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.networking) hostName;
  keyDir = "/var/lib/harmonia";
  keyPath = "${keyDir}/cache-priv-key.pem";

  # Public halves of each builder's keys. Removing a builder revokes it.
  uploaders.v = {
    ssh = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMrXsKn5CScFHDpJO6KeByma/qyzNFIhavwzhCrQfqOr cache-upload";
    signing = "cache-upload-v:zUoM4655uddEz9kdFFoYzs80L1haGBG5Usq+kN4/Ico=";
  };
in {
  users.groups.cache-upload = {};
  users.users.cache-upload = {
    isSystemUser = true;
    group = "cache-upload";
    shell = pkgs.bashInteractive;
    openssh.authorizedKeys.keys = map (builder: "restrict ${builder.ssh}") (lib.attrValues uploaders);
  };

  nix.settings.extra-trusted-public-keys = map (builder: builder.signing) (lib.attrValues uploaders);

  services = {
    openssh.extraConfig = lib.mkAfter ''
      Match User cache-upload
        AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u
        AuthenticationMethods publickey
        DisableForwarding yes
        PermitTTY no
        PermitUserRC no
        ForceCommand ${config.nix.package}/bin/nix-daemon --stdio
      Match all
    '';

    harmonia.cache = {
      enable = true;
      signKeyPaths = [keyPath];
      settings = {
        bind = "127.0.0.1:5005";
      };
    };

    nginx = {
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
  };

  system.activationScripts.harmonia-signing-key.text =
    # bash
    ''
      # using nixos-rebuild on remote host with sudo loses $HOME
      export HOME=/root

      mkdir -p ${keyDir}
      chmod 700 ${keyDir}

      umask 077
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
