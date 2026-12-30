{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.networking) hostName;

  secretDir = "/var/lib/mosquitto";
  pwFile = "${secretDir}/pwfile";
  passageEntry = "hosts/${hostName}/mosquitto/pwfile";
  # UID/GID of the mosquitto user inside docker.io/eclipse-mosquitto.
  mosquittoUid = 1883;

  aclFile = "${secretDir}/aclfile";
  # Health-check account: authenticates, but the ACL grants it no topic.
  monitorUser = "falcon-probe";
  monitorDir = "/var/lib/mosquitto-monitor";
  monitorCredential = "${monitorDir}/credential";
  monitorPassageEntry = "hosts/${hostName}/mosquitto/monitor-password";

  configFile = pkgs.writeTextFile {
    name = "mosquitto.conf";
    text = ''
      allow_anonymous false
      listener 1883
      listener 9001
      protocol websockets
      persistence true
      password_file /mosquitto/config/pwfile
      acl_file /mosquitto/config/aclfile
      persistence_file mosquitto.db
      persistence_location /mosquitto/data/
    '';
  };
in {
  virtualisation.oci-containers.containers.mosquitto = {
    # renovate: datasource=docker depName=docker.io/eclipse-mosquitto
    image = "docker.io/eclipse-mosquitto:2.0.23";

    ports = [
      "1883:1883"
      "9001:9001"
    ];
    volumes = [
      "${configFile}:/mosquitto/config/mosquitto.conf:ro"
      "${pwFile}:/mosquitto/config/pwfile:ro"
      "${aclFile}:/mosquitto/config/aclfile:ro"
    ];
  };

  system.activationScripts.mosquitto-secrets = {
    text = ''
      # nixos-rebuild over sudo loses $HOME, which passage needs.
      export HOME=/root
      install -d -m 700 -o ${toString mosquittoUid} -g ${toString mosquittoUid} ${lib.escapeShellArg secretDir}

      pwfile_content="$(${pkgs.passage}/bin/passage ${lib.escapeShellArg passageEntry} 2>/dev/null || true)"
      tmp=${lib.escapeShellArg "${pwFile}.tmp"}
      if [ -n "$pwfile_content" ]; then
        printf '%s\n' "$pwfile_content" > "$tmp"
      else
        echo "Warning: passage secret ${passageEntry} not found; Mosquitto authentication will reject clients until provisioned." >&2
        if [ -f ${lib.escapeShellArg pwFile} ]; then
          cat ${lib.escapeShellArg pwFile} > "$tmp"
        else
          : > "$tmp"
        fi
      fi
      unset pwfile_content

      # An ACL file denies whatever it does not grant, so every account but the
      # monitor one keeps the full access it had without an ACL.
      acl_tmp=${lib.escapeShellArg "${aclFile}.tmp"}
      while IFS=: read -r user _; do
        if [ -n "$user" ] && [ "$user" != ${lib.escapeShellArg monitorUser} ]; then
          printf 'user %s\ntopic readwrite #\ntopic read $SYS/#\n' "$user"
        fi
      done < "$tmp" > "$acl_tmp"

      # The ACL goes first so a restart triggered by the pwfile sees both.
      for target in ${lib.escapeShellArg aclFile} ${lib.escapeShellArg pwFile}; do
        chown ${toString mosquittoUid}:${toString mosquittoUid} "$target.tmp"
        chmod 400 "$target.tmp"
        if [ ! -f "$target" ] || ! ${pkgs.diffutils}/bin/cmp -s "$target.tmp" "$target"; then
          mv -f "$target.tmp" "$target"
        else
          rm -f "$target.tmp"
        fi
      done

      # The file must exist even unprovisioned: a consumer loading it with
      # LoadCredential does not start without it.
      install -d -m 700 -o 0 -g 0 ${lib.escapeShellArg monitorDir}
      monitor_password="$(${pkgs.passage}/bin/passage ${lib.escapeShellArg monitorPassageEntry} 2>/dev/null || true)"
      tmp=${lib.escapeShellArg "${monitorCredential}.tmp"}
      if [ -n "$monitor_password" ]; then
        (umask 077; printf '%s:%s\n' ${lib.escapeShellArg monitorUser} "''${monitor_password%%$'\n'*}" > "$tmp")
      else
        echo "Warning: passage secret ${monitorPassageEntry} not found; the MQTT monitoring login will fail until provisioned." >&2
        if [ ! -f ${lib.escapeShellArg monitorCredential} ]; then
          (umask 077; : > "$tmp")
        fi
      fi
      unset monitor_password
      if [ -f "$tmp" ]; then
        chmod 400 "$tmp"
        if [ ! -f ${lib.escapeShellArg monitorCredential} ] || ! ${pkgs.diffutils}/bin/cmp -s "$tmp" ${lib.escapeShellArg monitorCredential}; then
          mv -f "$tmp" ${lib.escapeShellArg monitorCredential}
        else
          rm -f "$tmp"
        fi
      fi
    '';
  };

  # Bind-mounted files keep the old inode across atomic renames, so restart the
  # container when the password or ACL file changes.
  systemd.paths.mosquitto-secrets = {
    wantedBy = ["multi-user.target"];
    pathConfig.PathChanged = [pwFile aclFile];
  };
  systemd.services.mosquitto-secrets = {
    description = "Restart Mosquitto after password or ACL file changed";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${config.systemd.package}/bin/systemctl try-restart podman-mosquitto.service";
    };
  };
}
