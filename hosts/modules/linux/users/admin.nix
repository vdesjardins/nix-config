{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.networking) hostName;

  secretDir = "/var/lib/user-secrets";
  passwordFile = "${secretDir}/admin-password-hash";
  passageEntry = "hosts/${hostName}/users/admin/password-hash";
in {
  users.users.admin = {
    isNormalUser = true;
    home = "/home/admin";
    description = "admin user";
    createHome = true;
    shell = "${pkgs.zsh}/bin/zsh";
    group = "admin";
    extraGroups = ["wheel"];
    hashedPasswordFile = passwordFile;
    openssh.authorizedKeys.keys = [
      "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBGEcAQHWUu856GH30Mzf3RuudwYxduwpK/07v4a2YIloCgqR1rU08neMkgv+X7QPpn5OxUHxUrOp4AHcofSQ8Bs= YubiKey #8623089 PIV Slot 9a"
    ];
  };

  users.groups.admin = {};

  system.activationScripts.user-admin-password = {
    text = ''
      # nixos-rebuild over sudo loses $HOME, which passage needs.
      export HOME=/root
      install -d -m 700 -o root -g root ${lib.escapeShellArg secretDir}

      hash="$(${pkgs.passage}/bin/passage ${lib.escapeShellArg passageEntry} 2>/dev/null || true)"
      if [ -n "$hash" ]; then
        tmp=${lib.escapeShellArg "${passwordFile}.tmp"}
        printf '%s\n' "$hash" > "$tmp"
        chown root:root "$tmp"
        chmod 400 "$tmp"
        if [ ! -f ${lib.escapeShellArg passwordFile} ] || ! ${pkgs.diffutils}/bin/cmp -s "$tmp" ${lib.escapeShellArg passwordFile}; then
          mv -f "$tmp" ${lib.escapeShellArg passwordFile}
        else
          rm -f "$tmp"
        fi
      else
        echo "Warning: passage secret ${passageEntry} not found; admin password login disabled until provisioned." >&2
      fi
      unset hash
    '';
  };

  system.activationScripts.users.deps = ["user-admin-password"];
}
