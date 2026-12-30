{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.modules.availabilityProbes;
  ifaces = import ../grafana/lib/interfaces.nix;
  yaml = pkgs.formats.yaml {};

  enabledTargets = lib.filterAttrs (_: t: t.enable) cfg.targets;
  ofKind = kinds: lib.filterAttrs (_: t: lib.elem t.kind kinds) enabledTargets;
  blackboxKinds = ["http" "tcp" "dns"];
  protocolKinds = ["mysql" "mqtt" "frigate" "frigate-api"];
  credentialTargets = lib.filterAttrs (_: t: t.credentialFile != null) (ofKind protocolKinds);

  isLoopback = url: let
    host = lib.head (builtins.match "[a-z]+://([^/:]+).*" url ++ [""]);
  in
    lib.elem host ["127.0.0.1" "localhost" "[::1]"];

  timeoutStr = t: "${toString t.timeout}s";

  blackboxModule = _: t:
    if t.kind == "http"
    then {
      prober = "http";
      timeout = timeoutStr t;
      http =
        {
          method = "GET";
          valid_status_codes = t.expectStatus;
          follow_redirects = false;
          fail_if_not_ssl = lib.hasPrefix "https://" t.url;
          preferred_ip_protocol = "ip4";
          tls_config.insecure_skip_verify = t.loopbackSelfSigned;
        }
        // lib.optionalAttrs (t.bodyRegex != null) {
          fail_if_body_not_matches_regexp = [t.bodyRegex];
        };
    }
    else if t.kind == "tcp"
    then {
      prober = "tcp";
      timeout = timeoutStr t;
      tcp =
        {preferred_ip_protocol = "ip4";}
        // lib.optionalAttrs (t.bodyRegex != null) {
          query_response = [{expect = t.bodyRegex;}];
        };
    }
    else {
      prober = "dns";
      timeout = timeoutStr t;
      dns = {
        query_name = t.dnsName;
        query_type = "A";
        valid_rcodes = ["NOERROR"];
        preferred_ip_protocol = "ip4";
        validate_answer_rrs.fail_if_none_matches_regexp = [".+"];
      };
    };

  blackboxConfig = yaml.generate "blackbox.yml" {
    modules = lib.mapAttrs blackboxModule (ofKind blackboxKinds);
  };

  protocolSpec = key: t:
    {
      inherit (t) kind timeout port interface user;
      host = t.address;
      credential =
        if t.credentialFile == null
        then null
        else key;
    }
    // lib.optionalAttrs (t.kind == "frigate") {
      go2rtc_url = cfg.frigate.go2rtcUrl;
      inherit (cfg.frigate) streams cameras;
      recordings_dir = cfg.frigate.recordingsDir;
    }
    // lib.optionalAttrs (t.kind == "frigate-api") {
      api_url = cfg.frigate.apiUrl;
      inherit (cfg.frigate) cameras;
      min_camera_fps = cfg.frigate.minCameraFps;
      max_inference_ms = cfg.frigate.maxInferenceMs;
      max_detection_seconds = 10;
      max_stats_age_seconds = 120;
      min_recordings_free_mib = cfg.frigate.minRecordingsFreeMiB;
      min_cache_free_ratio = 0.1;
    };

  protocolConfig = pkgs.writeText "protocol-exporter.json" (builtins.toJSON {
    targets = lib.mapAttrs protocolSpec (ofKind protocolKinds);
  });

  exporter = pkgs.writers.writePython3Bin "falcon-protocol-exporter" {
    flakeIgnore = ["E501" "E203" "W503"];
  } (builtins.readFile ./protocol_exporter.py);

  blackboxAddress = "127.0.0.1:${toString cfg.blackbox.port}";
  protocolAddress = "127.0.0.1:${toString cfg.protocol.port}";

  scrapeJob = {
    name,
    exporterAddress,
    path,
    targets,
    paramFor,
    targetAddress,
    relabel,
  }:
    lib.optional (targets != {}) {
      job_name = name;
      scrape_interval = cfg.scrapeInterval;
      scrape_timeout = "${toString cfg.scrapeTimeout}s";
      metrics_path = path;
      static_configs =
        lib.mapAttrsToList (key: t: {
          targets = [(targetAddress key t)];
          labels = ifaces.targetLabels {
            inherit (t) service;
            type = "probe";
            extra =
              t.labels
              // {
                probe = key;
                inherit (t) layer kind tier;
              }
              // paramFor key;
          };
        })
        targets;
      relabel_configs =
        relabel
        ++ [
          {
            target_label = "__address__";
            replacement = exporterAddress;
          }
        ];
    };

  blackboxJob = name: kinds:
    scrapeJob {
      inherit name;
      exporterAddress = blackboxAddress;
      path = "/probe";
      targets = ofKind kinds;
      paramFor = key: {__param_module = key;};
      targetAddress = _: t:
        if t.kind == "http"
        then t.url
        else t.address;
      relabel = [
        {
          source_labels = ["__address__"];
          target_label = "__param_target";
        }
      ];
    };

  protocolJob = scrapeJob {
    name = "probe-protocol";
    exporterAddress = protocolAddress;
    path = "/probe";
    targets = ofKind protocolKinds;
    paramFor = key: {__param_target = key;};
    targetAddress = key: _: key;
    relabel = [];
  };

  targetModule = _: {
    options = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether this target is probed. Disabling removes its scrape entry and exporter module.";
      };
      service = lib.mkOption {
        type = lib.types.str;
        description = "Lowercase SVC-* identifier without prefix (FALCON_MONITORING.md).";
      };
      kind = lib.mkOption {
        type = lib.types.enum (blackboxKinds ++ protocolKinds);
        description = "Probe type. http/tcp/dns use Blackbox Exporter; mysql/mqtt/frigate/frigate-api use the protocol exporter.";
      };
      layer = lib.mkOption {
        type = lib.types.enum ["proxy" "backend" "dns" "dependency"];
        default = "backend";
        description = "proxy probes the public nginx vhost with TLS verification; backend probes the service on loopback, so the two together separate proxy failures from backend failures.";
      };
      tier = lib.mkOption {
        type = lib.types.enum (builtins.attrNames ifaces.tierSeverity);
        default = "C2";
      };
      url = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "HTTP(S) URL for kind=http.";
      };
      address = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "host:port for tcp/dns; host only for mysql/mqtt (port is separate).";
      };
      port = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        default = null;
      };
      interface = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Use this network interface's IPv4 address as the host (for services bound only to the tailnet).";
      };
      user = lib.mkOption {
        type = lib.types.str;
        default = "root";
        description = "Database user. Not a secret.";
      };
      expectStatus = lib.mkOption {
        type = lib.types.listOf lib.types.int;
        default = [200];
        description = "Accepted HTTP status codes. Redirects are not followed, so 3xx fails unless listed.";
      };
      bodyRegex = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Response body (http) or banner (tcp) must match; proves the application, not just a listener, answered.";
      };
      dnsName = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Name resolved by the resolver in `address` for kind=dns.";
      };
      loopbackSelfSigned = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Skip certificate verification. Only for loopback backends with a self-signed certificate; the proxy layer still verifies.";
      };
      credentialFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Runtime path of a secret file, passed with systemd LoadCredential. Must not be a Nix store path.";
      };
      timeout = lib.mkOption {
        type = lib.types.ints.between 1 30;
        default = 5;
        description = "Seconds before the probe is aborted and reported failed.";
      };
      labels = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
      };
    };
  };

  hostOf = url: lib.head (builtins.match "https://([^/:]+).*" url ++ [""]);
  vhosts = builtins.attrNames config.services.nginx.virtualHosts;
  bad = pred: lib.filterAttrs (_: pred) enabledTargets;
  names = attrs: lib.concatStringsSep ", " (builtins.attrNames attrs);
in {
  options.modules.availabilityProbes = {
    enable = lib.mkEnableOption "application-aware availability probes scraped by VictoriaMetrics";
    scrapeInterval = lib.mkOption {
      type = lib.types.str;
      default = "30s";
    };
    scrapeTimeout = lib.mkOption {
      type = lib.types.ints.between 2 60;
      default = 12;
      description = "Seconds. Must exceed every target timeout.";
    };
    blackbox.port = lib.mkOption {
      type = lib.types.port;
      default = 9115;
      description = "Loopback port of Blackbox Exporter.";
    };
    protocol.port = lib.mkOption {
      type = lib.types.port;
      default = 9118;
      description = "Loopback port of the protocol exporter.";
    };
    frigate = {
      go2rtcUrl = lib.mkOption {
        type = lib.types.str;
        default = "http://127.0.0.1:1984";
      };
      streams = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "go2rtc streams that must have a producer and a consumer.";
      };
      cameras = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Cameras checked by frigate-api targets; frigate targets report their newest recording age.";
      };
      recordingsDir = lib.mkOption {
        type = lib.types.str;
        default = "/data/frigate/data/recordings";
      };
      apiUrl = lib.mkOption {
        type = lib.types.str;
        default = "https://127.0.0.1:8971";
        description = "Authenticated Frigate endpoint for frigate-api targets. Loopback https only: its certificate is not verified.";
      };
      minCameraFps = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1;
        description = "A camera whose capture or processing FPS is lower is degraded.";
      };
      maxInferenceMs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 100;
        description = "Detector inference time above this fails the probe.";
      };
      minRecordingsFreeMiB = lib.mkOption {
        type = lib.types.ints.unsigned;
        default = 5120;
        description = "Free space below this on the recordings filesystem fails the probe.";
      };
    };
    targets = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule targetModule);
      default = {};
      description = "Explicitly registered probe targets, keyed by a stable unique name.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = bad (t: t.kind == "http" && t.url == null) == {};
        message = "availabilityProbes: http targets need `url`: ${names (bad (t: t.kind == "http" && t.url == null))}";
      }
      {
        assertion = bad (t: t.loopbackSelfSigned && !(t.kind == "http" && t.url != null && isLoopback t.url)) == {};
        message = "availabilityProbes: loopbackSelfSigned is only allowed for loopback http URLs: ${names (bad (t: t.loopbackSelfSigned && !(t.kind == "http" && t.url != null && isLoopback t.url)))}";
      }
      {
        assertion = bad (t: t.kind == "http" && t.layer == "proxy" && t.url != null && !(lib.hasPrefix "https://" t.url && lib.elem (hostOf t.url) vhosts)) == {};
        message = "availabilityProbes: proxy targets must use https and a declared nginx virtual host: ${names (bad (t: t.kind == "http" && t.layer == "proxy" && t.url != null && !(lib.hasPrefix "https://" t.url && lib.elem (hostOf t.url) vhosts)))}";
      }
      {
        assertion = bad (t: lib.elem t.kind ["tcp" "dns"] && t.address == null) == {};
        message = "availabilityProbes: tcp/dns targets need `address`: ${names (bad (t: lib.elem t.kind ["tcp" "dns"] && t.address == null))}";
      }
      {
        assertion = bad (t: t.kind == "dns" && t.dnsName == null) == {};
        message = "availabilityProbes: dns targets need `dnsName`: ${names (bad (t: t.kind == "dns" && t.dnsName == null))}";
      }
      {
        assertion = bad (t: lib.elem t.kind ["mysql" "mqtt"] && (t.port == null || (t.address == null && t.interface == null))) == {};
        message = "availabilityProbes: mysql/mqtt targets need `port` and `address` or `interface`: ${names (bad (t: lib.elem t.kind ["mysql" "mqtt"] && (t.port == null || (t.address == null && t.interface == null))))}";
      }
      {
        assertion = bad (t: t.kind == "frigate-api" && t.credentialFile == null) == {};
        message = "availabilityProbes: frigate-api targets need `credentialFile`: ${names (bad (t: t.kind == "frigate-api" && t.credentialFile == null))}";
      }
      {
        assertion = ofKind ["frigate-api"] == {} || cfg.frigate.cameras != [];
        message = "availabilityProbes: frigate-api targets need `frigate.cameras`";
      }
      {
        assertion = ofKind ["frigate-api"] == {} || (lib.hasPrefix "https://" cfg.frigate.apiUrl && isLoopback cfg.frigate.apiUrl);
        message = "availabilityProbes: frigate.apiUrl must be a loopback https URL";
      }
      {
        assertion = bad (t: t.credentialFile != null && lib.hasPrefix builtins.storeDir t.credentialFile) == {};
        message = "availabilityProbes: credentialFile must be a runtime path outside the Nix store: ${names (bad (t: t.credentialFile != null && lib.hasPrefix builtins.storeDir t.credentialFile))}";
      }
      {
        assertion = bad (t: t.timeout >= cfg.scrapeTimeout) == {};
        message = "availabilityProbes: target timeout must be below scrapeTimeout (${toString cfg.scrapeTimeout}s): ${names (bad (t: t.timeout >= cfg.scrapeTimeout))}";
      }
      {
        assertion = lib.length (builtins.attrNames cfg.targets) == lib.length (lib.unique (map (t: lib.concatStringsSep "/" ([t.service t.layer t.kind] ++ map toString (lib.filter (x: x != null) [t.url t.address t.interface t.port]))) (builtins.attrValues cfg.targets)));
        message = "availabilityProbes: duplicate target (same service, layer, kind and endpoint)";
      }
    ];

    services.prometheus.exporters.blackbox = {
      enable = true;
      listenAddress = "127.0.0.1";
      inherit (cfg.blackbox) port;
      configFile = blackboxConfig;
    };

    systemd = {
      services.falcon-protocol-exporter = lib.mkIf (ofKind protocolKinds != {}) {
        description = "Protocol-aware availability probes (MySQL, MQTT, Frigate)";
        wantedBy = ["multi-user.target"];
        after = ["network.target"];
        serviceConfig = {
          ExecStart = "${lib.getExe exporter} --config ${protocolConfig} --listen 127.0.0.1 --port ${toString cfg.protocol.port}";
          Restart = "on-failure";
          RestartSec = "5s";
          DynamicUser = true;
          LoadCredential = lib.mapAttrsToList (key: t: "${key}:${t.credentialFile}") credentialTargets;
          NoNewPrivileges = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ProtectKernelTunables = true;
          ProtectControlGroups = true;
          RestrictAddressFamilies = ["AF_INET" "AF_INET6"];
          CapabilityBoundingSet = "";
          SystemCallArchitectures = "native";
          ReadOnlyPaths = ["-${cfg.frigate.recordingsDir}"];
        };
      };

      # LoadCredential reads the files only at start.
      paths.falcon-protocol-exporter-credentials = lib.mkIf (credentialTargets != {}) {
        wantedBy = ["multi-user.target"];
        pathConfig.PathChanged = lib.mapAttrsToList (_: t: t.credentialFile) credentialTargets;
      };
      services.falcon-protocol-exporter-credentials = lib.mkIf (credentialTargets != {}) {
        description = "Restart the protocol exporter after a credential changed";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${config.systemd.package}/bin/systemctl try-restart falcon-protocol-exporter.service";
        };
      };
    };

    services.victoriametrics.prometheusConfig.scrape_configs =
      blackboxJob "probe-http" ["http"]
      ++ blackboxJob "probe-tcp" ["tcp"]
      ++ blackboxJob "probe-dns" ["dns"]
      ++ protocolJob;
  };
}
