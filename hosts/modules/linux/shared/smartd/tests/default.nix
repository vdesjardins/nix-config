{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evalHost = extra:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        ../default.nix
        ({
            system.stateVersion = "24.11";
            networking.hostName = "test-host";
            fileSystems."/" = {
              device = "/dev/null";
              fsType = "ext4";
            };
            boot.loader.grub.enable = false;
          }
          // extra)
      ];
    }).config;

  disabledCfg = evalHost {modules.smartd.enable = false;};
  enabledCfg = evalHost {modules.smartd.enable = true;};
  headlessPassageCfg = evalHost {
    modules.smartd = {
      enable = true;
      desktopNotify = false;
      discordWebhookPassageEntry = "hosts/home-server/smartd/discord-webhook";
    };
  };

  workstation = flake.nixosConfigurations.v.config;
  falcon = flake.nixosConfigurations.falcon.config;
  smartScrape = lib.findFirst (job: job.job_name == "smartctl") null falcon.services.victoriametrics.prometheusConfig.scrape_configs;

  smartdNotifyTest = pkgs.writeShellApplication {
    name = "smartd-notify-test";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      dbus
      gnused
      inetutils
      jq
      util-linux
    ];
    text = builtins.readFile ../smartd-notify.sh;
  };
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    disabled-leaves-smartd-off = !disabledCfg.services.smartd.enable;
    disabled-leaves-systembus-notify-off = !disabledCfg.services.systembus-notify.enable;

    metrics-are-opt-in =
      !disabledCfg.services.prometheus.exporters.smartctl.enable
      && !enabledCfg.services.prometheus.exporters.smartctl.enable
      && !(enabledCfg.services.alloy.extraConfigFiles ? smartd);

    workstation-ships-smart-through-alloy =
      workstation.services.alloy.enable
      && workstation.services.alloy.extraConfigFiles ? smartd;

    metric-hosts-leave-discord-to-grafana = lib.all (host:
      host.modules.smartd.discordWebhookPassageEntry
      == null
      && host.modules.smartd.discordWebhookEnvFile == null
      && !(host.system.activationScripts ? smartd-secrets)) [workstation falcon];

    falcon-provisions-grafana-smart-alerts =
      lib.any (group: group.name == "smartd") falcon.services.grafana.provision.alerting.rules.settings.groups;

    exporters-are-loopback-only = lib.all (host: let
      exporter = host.services.prometheus.exporters.smartctl;
    in
      exporter.enable && exporter.listenAddress == "127.0.0.1" && exporter.port == 9633) [workstation falcon];

    falcon-scrapes-smart-with-stable-labels-and-allowlist =
      (builtins.head smartScrape.static_configs).labels.host
      == "falcon"
      && (builtins.head smartScrape.static_configs).targets == ["127.0.0.1:9633"]
      && (builtins.head smartScrape.metric_relabel_configs).action == "keep"
      && builtins.match (builtins.head smartScrape.metric_relabel_configs).regex "smartctl_device" == null;

    enabled-turns-on-smartd = enabledCfg.services.smartd.enable;
    enabled-uses-autodetect-and-never-quit =
      enabledCfg.services.smartd.autodetect
      && builtins.elem "-q" enabledCfg.services.smartd.extraOptions
      && builtins.elem "never" enabledCfg.services.smartd.extraOptions;
    enabled-persists-state-directory =
      enabledCfg.systemd.services.smartd.serviceConfig.StateDirectory
      == "smartd"
      && lib.hasInfix "-s /var/lib/smartd/smartd." enabledCfg.systemd.services.smartd.serviceConfig.ExecStart;
    enabled-configures-daily-exec-and-schedule =
      lib.hasInfix "-M daily -M exec " enabledCfg.services.smartd.defaults.monitored
      && lib.hasInfix "-s (S/../.././02|L/../../7/04)" enabledCfg.services.smartd.defaults.monitored;
    enabled-enables-systembus-notify-by-default =
      enabledCfg.services.systembus-notify.enable;
    enabled-wires-systembus-notify-to-graphical-session =
      builtins.elem "graphical-session.target" enabledCfg.systemd.user.services.systembus-notify.wantedBy;
    enabled-without-passage-leaves-no-secret-script =
      !(enabledCfg.system.activationScripts ? smartd-secrets);

    desktop-notify-can-be-disabled = !headlessPassageCfg.services.systembus-notify.enable;
    passage-entry-provisions-discord-secret =
      headlessPassageCfg.system.activationScripts ? smartd-secrets
      && lib.hasInfix "hosts/home-server/smartd/discord-webhook" headlessPassageCfg.system.activationScripts.smartd-secrets.text;
  };

  checks.smartd-alloy-pipeline =
    pkgs.runCommand "test-smartd-alloy-pipeline" {
      nativeBuildInputs = [pkgs.grafana-alloy pkgs.victoriametrics pkgs.python3 pkgs.curl pkgs.jq];
      ALLOY_CONFIG = workstation.services.alloy.configPath;
    } ''
      bash ${./alloy-probe.sh}
      touch "$out"
    '';

  checks.smartd-notify-runtime = pkgs.runCommand "test-smartd-notify" {} ''
    set -euo pipefail

    work="$(mktemp -d)"
    stubs="$work/stubs"
    out_log="$work/calls.log"
    mkdir -p "$stubs"

    cat <<'EOF' > "$stubs/logger"
    #!${pkgs.runtimeShell}
    printf 'LOGGER:%s\n' "$*" >> "$TEST_LOG"
    EOF

    cat <<'EOF' > "$stubs/wall"
    #!${pkgs.runtimeShell}
    printf 'WALL:%s\n' "$(cat)" >> "$TEST_LOG"
    EOF

    cat <<'EOF' > "$stubs/dbus-send"
    #!${pkgs.runtimeShell}
    printf 'DBUS:%s\n' "$*" >> "$TEST_LOG"
    EOF

    cat <<'EOF' > "$stubs/curl"
    #!${pkgs.runtimeShell}
    printf 'CURL:%s\n' "$*" >> "$TEST_LOG"
    EOF

    chmod +x "$stubs"/*

    # Case 1: All sinks enabled with a valid Discord webhook env file.
    cat <<'EOF' > "$work/discord.env"
    DISCORD_WEBHOOK="https://discord.example/api/webhooks/123/abc"
    EOF

    TEST_LOG="$out_log" \
    SMARTD_HOSTNAME="v" \
    SMARTD_DEVICESTRING="/dev/nvme0" \
    SMARTD_FAILTYPE="Health" \
    SMARTD_SUBJECT="SMART error (Health) detected on host: v" \
    SMARTD_MESSAGE="NVM subsystem reliability has been degraded" \
    SMARTD_FULLMESSAGE="Full SMART report" \
    SMARTD_NOTIFY_WALL="1" \
    SMARTD_NOTIFY_DBUS="1" \
    SMARTD_DISCORD_WEBHOOK_ENV_FILE="$work/discord.env" \
    SMARTD_LOGGER_BIN="$stubs/logger" \
    SMARTD_WALL_BIN="$stubs/wall" \
    SMARTD_DBUS_SEND_BIN="$stubs/dbus-send" \
    SMARTD_CURL_BIN="$stubs/curl" \
      "${lib.getExe smartdNotifyTest}"

    grep -q 'LOGGER:.*host=v device=/dev/nvme0 type=Health' "$out_log"
    grep -q 'WALL:Problem detected with disk: /dev/nvme0' "$out_log"
    grep -q 'DBUS:.*SMART alert on v: /dev/nvme0' "$out_log"
    grep -q 'CURL:.*https://discord.example/api/webhooks/123/abc' "$out_log"

    # Case 2: Wall and D-Bus disabled, missing env file -> only logger fires and exits 0.
    : > "$out_log"
    TEST_LOG="$out_log" \
    SMARTD_HOSTNAME="home-server" \
    SMARTD_DEVICESTRING="/dev/sda" \
    SMARTD_FAILTYPE="Temp" \
    SMARTD_MESSAGE="Temperature critical" \
    SMARTD_NOTIFY_WALL="0" \
    SMARTD_NOTIFY_DBUS="0" \
    SMARTD_DISCORD_WEBHOOK_ENV_FILE="$work/missing.env" \
    SMARTD_LOGGER_BIN="$stubs/logger" \
    SMARTD_WALL_BIN="$stubs/wall" \
    SMARTD_DBUS_SEND_BIN="$stubs/dbus-send" \
    SMARTD_CURL_BIN="$stubs/curl" \
      "${lib.getExe smartdNotifyTest}"

    grep -q 'LOGGER:.*host=home-server device=/dev/sda type=Temp' "$out_log"
    ! grep -q '^WALL:' "$out_log"
    ! grep -q '^DBUS:' "$out_log"
    ! grep -q '^CURL:' "$out_log"

    # Case 3: Failing dbus-send and curl log warnings without aborting or leaking webhook URLs.
    cat <<'EOF' > "$stubs/dbus-send-fail"
    #!${pkgs.runtimeShell}
    echo "Failed to open connection to system bus" >&2
    exit 1
    EOF

    cat <<'EOF' > "$stubs/curl-fail"
    #!${pkgs.runtimeShell}
    echo "curl: (22) The requested URL returned error: 500" >&2
    exit 22
    EOF

    chmod +x "$stubs/dbus-send-fail" "$stubs/curl-fail"

    : > "$out_log"
    TEST_LOG="$out_log" \
    SMARTD_HOSTNAME="v" \
    SMARTD_DEVICESTRING="/dev/nvme0" \
    SMARTD_FAILTYPE="Health" \
    SMARTD_MESSAGE="NVM subsystem reliability has been degraded" \
    SMARTD_NOTIFY_WALL="0" \
    SMARTD_NOTIFY_DBUS="1" \
    SMARTD_DISCORD_WEBHOOK_ENV_FILE="$work/discord.env" \
    SMARTD_LOGGER_BIN="$stubs/logger" \
    SMARTD_WALL_BIN="$stubs/wall" \
    SMARTD_DBUS_SEND_BIN="$stubs/dbus-send-fail" \
    SMARTD_CURL_BIN="$stubs/curl-fail" \
      "${lib.getExe smartdNotifyTest}"

    grep -q 'LOGGER:-t smartd-alert -p daemon.warning dbus-send desktop notification failed for /dev/nvme0 (rc=1): Failed to open connection to system bus' "$out_log"
    grep -q 'LOGGER:-t smartd-alert -p daemon.warning Discord webhook notification failed for /dev/nvme0 (rc=22)' "$out_log"
    ! grep -q 'discord.example/api/webhooks/123/abc' "$out_log"

    touch "$out"
  '';
}
