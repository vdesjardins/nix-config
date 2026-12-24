{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (config.networking) hostName;

  secretDir = "/var/lib/snmp-exporter";
  envFile = "${secretDir}/env";
  runtimeConfig = "/run/snmp-exporter/config.yml";
  cfg = config.services.prometheus.exporters.snmp;

  communityVars = {
    trendnet_switch_v2 = "SNMP_COMMUNITY_TRENDNET_SWITCH_V2";
    omada_eap_v2 = "SNMP_COMMUNITY_OMADA_EAP_V2";
    ucg_v2 = "SNMP_COMMUNITY_UCG_V2";
  };

  auths = lib.mapAttrs (_: var: {community = "\${${var}}";}) communityVars;

  renderConfig = pkgs.writeShellApplication {
    name = "snmp-exporter-render-config";
    runtimeInputs = [pkgs.yq-go];
    text = builtins.readFile ./snmp-exporter-render-config.sh;
  };

  defaultSnmpConfig = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/prometheus/snmp_exporter/1242b20f9e2050f4d3011818ad3cd0f9d195b78e/snmp.yml";
    sha256 = "sha256-4mfQYSmLH/WAw4M30XZt4P6AkWEIYoN8VU6Hz958yUc=";
  };

  ucdSystemModule = {
    walk = [
      "1.3.6.1.4.1.2021.4.5"
      "1.3.6.1.4.1.2021.4.6"
      "1.3.6.1.4.1.2021.4.14"
      "1.3.6.1.4.1.2021.4.15"
      "1.3.6.1.4.1.2021.10.1.5"
      "1.3.6.1.4.1.2021.11.7"
      "1.3.6.1.4.1.2021.11.8"
      "1.3.6.1.4.1.2021.11.9"
      "1.3.6.1.4.1.2021.11.10"
      "1.3.6.1.4.1.2021.11.11"
    ];
    metrics = [
      {
        name = "ucdMemoryTotalKiB";
        oid = "1.3.6.1.4.1.2021.4.5";
        type = "gauge";
        help = "Total physical memory in KiB reported by the gateway.";
      }
      {
        name = "ucdMemoryAvailableKiB";
        oid = "1.3.6.1.4.1.2021.4.6";
        type = "gauge";
        help = "Available physical memory in KiB reported by the gateway.";
      }
      {
        name = "ucdMemoryBufferKiB";
        oid = "1.3.6.1.4.1.2021.4.14";
        type = "gauge";
        help = "Buffered memory in KiB reported by the gateway.";
      }
      {
        name = "ucdMemoryCachedKiB";
        oid = "1.3.6.1.4.1.2021.4.15";
        type = "gauge";
        help = "Cached memory in KiB reported by the gateway.";
      }
      {
        name = "ucdLoadAverage";
        oid = "1.3.6.1.4.1.2021.10.1.5";
        type = "gauge";
        help = "Load average multiplied by 100 for the 1, 5, and 15 minute intervals.";
        indexes = [
          {
            labelname = "loadIndex";
            type = "gauge";
          }
        ];
      }
      {
        name = "ucdInterruptsPerSecond";
        oid = "1.3.6.1.4.1.2021.11.7";
        type = "gauge";
        help = "Current hardware interrupts per second.";
      }
      {
        name = "ucdContextSwitchesPerSecond";
        oid = "1.3.6.1.4.1.2021.11.8";
        type = "gauge";
        help = "Current context switches per second.";
      }
      {
        name = "ucdCpuUserPercent";
        oid = "1.3.6.1.4.1.2021.11.9";
        type = "gauge";
        help = "CPU time spent in user space as a percentage.";
      }
      {
        name = "ucdCpuSystemPercent";
        oid = "1.3.6.1.4.1.2021.11.10";
        type = "gauge";
        help = "CPU time spent in the kernel as a percentage.";
      }
      {
        name = "ucdCpuIdlePercent";
        oid = "1.3.6.1.4.1.2021.11.11";
        type = "gauge";
        help = "Idle CPU time as a percentage.";
      }
    ];
  };

  generatedConfig = {
    inherit auths;
    modules.ucd_system = ucdSystemModule;
  };
  generatedConfigJson = builtins.toJSON generatedConfig;

  snmpConfig = pkgs.runCommand "snmp-config" {} ''
    ${pkgs.yq-go}/bin/yq eval \
      '. * ${generatedConfigJson}' \
      ${defaultSnmpConfig} > $out
  '';
in {
  services.prometheus.exporters.snmp = {
    enable = true;
    listenAddress = "127.0.0.1";
    configurationPath = snmpConfig;
    environmentFile = envFile;
  };

  system.activationScripts.snmp-exporter-secrets = {
    text = ''
      # nixos-rebuild over sudo loses $HOME, which passage needs.
      export HOME=/root
      install -d -m 700 -o root -g root ${lib.escapeShellArg secretDir}

      read_entry() {
        local var="$1" entry="$2"
        local val
        val="$(${pkgs.passage}/bin/passage "$entry" 2>/dev/null || true)"
        if [ -z "$val" ]; then
          val="$(${pkgs.gnused}/bin/sed -n "s/^$var=//p" ${lib.escapeShellArg envFile} 2>/dev/null || true)"
          if [ -n "$val" ]; then
            echo "Warning: passage secret $entry not found; keeping the previous value." >&2
          else
            echo "Warning: passage secret $entry not found; the SNMP exporter will not start until provisioned." >&2
          fi
        fi
        printf '%s' "$val"
      }

      tmp=${lib.escapeShellArg "${envFile}.tmp"}
      {
        printf 'SNMP_COMMUNITY_TRENDNET_SWITCH_V2=%s\n' "$(read_entry SNMP_COMMUNITY_TRENDNET_SWITCH_V2 ${lib.escapeShellArg "hosts/${hostName}/snmp-exporter/trendnet-switch-v2"})"
        printf 'SNMP_COMMUNITY_OMADA_EAP_V2=%s\n' "$(read_entry SNMP_COMMUNITY_OMADA_EAP_V2 ${lib.escapeShellArg "hosts/${hostName}/snmp-exporter/omada-eap-v2"})"
        printf 'SNMP_COMMUNITY_UCG_V2=%s\n' "$(read_entry SNMP_COMMUNITY_UCG_V2 ${lib.escapeShellArg "hosts/${hostName}/snmp-exporter/ucg-v2"})"
      } > "$tmp"
      chown root:root "$tmp"
      chmod 600 "$tmp"

      if [ ! -f ${lib.escapeShellArg envFile} ] || ! ${pkgs.diffutils}/bin/cmp -s "$tmp" ${lib.escapeShellArg envFile}; then
        mv -f "$tmp" ${lib.escapeShellArg envFile}
      else
        rm -f "$tmp"
      fi
    '';
  };

  systemd = {
    services.prometheus-snmp-exporter.serviceConfig = {
      RuntimeDirectory = "snmp-exporter";
      RuntimeDirectoryMode = "0700";
      ExecStartPre = lib.escapeShellArgs (
        [(lib.getExe renderConfig) cfg.configurationPath runtimeConfig]
        ++ lib.mapAttrsToList (auth: var: "${auth}=${var}") communityVars
      );
      ExecStart = lib.mkForce (lib.escapeShellArgs ([
          "${pkgs.prometheus-snmp-exporter}/bin/snmp_exporter"
          "--config.file=${runtimeConfig}"
          "--log.format=${cfg.logFormat}"
          "--log.level=${cfg.logLevel}"
          "--web.listen-address=${cfg.listenAddress}:${toString cfg.port}"
        ]
        ++ cfg.extraFlags));
    };

    paths.snmp-exporter-secrets = {
      wantedBy = ["multi-user.target"];
      pathConfig.PathChanged = envFile;
    };
    # restart, not try-restart: a missing secret leaves the exporter failed.
    services.snmp-exporter-secrets = {
      description = "Restart Prometheus SNMP exporter after credentials changed";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${config.systemd.package}/bin/systemctl restart prometheus-snmp-exporter.service";
      };
    };
  };
}
