{pkgs, ...}: let
  auths = {
    trendnet_switch_v2 = {community = "PUBLIC";};
    omada_eap_v2 = {community = "public-0123456789";};
    ucg_v2 = {community = "ucg_v2";};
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
  };
}
