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

  configFile = pkgs.writeTextFile {
    name = "mosquitto.conf";
    text = ''
      allow_anonymous false
      listener 1883
      listener 9001
      protocol websockets
      persistence true
      password_file /mosquitto/config/pwfile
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
    ];
  };

  system.activationScripts.mosquitto-secrets = {
    text = ''
      # nixos-rebuild over sudo loses $HOME, which passage needs.
      export HOME=/root
      install -d -m 700 -o ${toString mosquittoUid} -g ${toString mosquittoUid} ${lib.escapeShellArg secretDir}

      pwfile_content="$(${pkgs.passage}/bin/passage ${lib.escapeShellArg passageEntry} 2>/dev/null || true)"
      if [ -n "$pwfile_content" ]; then
        tmp=${lib.escapeShellArg "${pwFile}.tmp"}
        printf '%s\n' "$pwfile_content" > "$tmp"
        chown ${toString mosquittoUid}:${toString mosquittoUid} "$tmp"
        chmod 400 "$tmp"
        if [ ! -f ${lib.escapeShellArg pwFile} ] || ! ${pkgs.diffutils}/bin/cmp -s "$tmp" ${lib.escapeShellArg pwFile}; then
          mv -f "$tmp" ${lib.escapeShellArg pwFile}
        else
          rm -f "$tmp"
        fi
      else
        echo "Warning: passage secret ${passageEntry} not found; Mosquitto authentication will reject clients until provisioned." >&2
        if [ ! -f ${lib.escapeShellArg pwFile} ]; then
          : > ${lib.escapeShellArg pwFile}
          chown ${toString mosquittoUid}:${toString mosquittoUid} ${lib.escapeShellArg pwFile}
          chmod 400 ${lib.escapeShellArg pwFile}
        fi
      fi
      unset pwfile_content
    '';
  };

  # Bind-mounted files keep the old inode across atomic renames, so restart the
  # container when the password file changes.
  systemd.paths.mosquitto-secrets = {
    wantedBy = ["multi-user.target"];
    pathConfig.PathChanged = pwFile;
  };
  systemd.services.mosquitto-secrets = {
    description = "Restart Mosquitto after password file changed";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${config.systemd.package}/bin/systemctl try-restart podman-mosquitto.service";
    };
  };
}
