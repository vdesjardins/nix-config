{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evalHost = extraModules: extraConfig:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules =
        [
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
            // extraConfig)
        ]
        ++ extraModules;
    }).config;

  disabled = evalHost [] {};
  enabled = evalHost [] {
    modules.hostMetrics = {
      enable = true;
      systemdUnits = ["nginx.service" "podman-frigate.service"];
    };
  };
  noUnits = evalHost [] {modules.hostMetrics.enable = true;};

  # An unrelated feature that owns a scrape job must be unaffected by the module.
  neighbour = {
    services.victoriametrics.prometheusConfig.scrape_configs = [{job_name = "other";}];
  };
  both = evalHost [neighbour] {modules.hostMetrics.enable = true;};
  neighbourOnly = evalHost [neighbour] {};

  jobs = cfg: map (j: j.job_name) (cfg.services.victoriametrics.prometheusConfig.scrape_configs or []);
  nodeJob = lib.findFirst (j: j.job_name == "node") null enabled.services.victoriametrics.prometheusConfig.scrape_configs;
  nodeLabels = (builtins.head nodeJob.static_configs).labels;
  execStart = enabled.systemd.services.prometheus-node-exporter.serviceConfig.ExecStart;
  execStartNoUnits = noUnits.systemd.services.prometheus-node-exporter.serviceConfig.ExecStart;

  falcon = flake.nixosConfigurations.falcon.config;
  falconJobs = jobs falcon;
  falconNode = enabled.services.prometheus.exporters.node;

  # Runtime behaviour of the generated scrape relabeling for cAdvisor series.
  cadvisorJob = lib.findFirst (j: j.job_name == "cadvisor") null falcon.services.victoriametrics.prometheusConfig.scrape_configs;
in {
  systems = ["x86_64-linux"];

  assertions = {
    disabled-leaves-exporter-and-scrape-off =
      !disabled.services.prometheus.exporters.node.enable && !(lib.elem "node" (jobs disabled));

    enabled-binds-loopback-only =
      falconNode.listenAddress == "127.0.0.1" && !falconNode.openFirewall;

    enabled-scrapes-node-with-contract-labels =
      nodeLabels.instance == "falcon" && nodeLabels.host == "falcon" && nodeLabels.service == "host";

    systemd-collector-limited-to-listed-units =
      lib.hasInfix "--collector.systemd " execStart
      && lib.hasInfix "--collector.systemd.unit-include=^(nginx\\.service|podman-frigate\\.service)$$" execStart;

    systemd-collector-off-without-units =
      !(lib.hasInfix "--collector.systemd" execStartNoUnits);

    filesystem-limited-to-persistent-mounts =
      lib.hasInfix "--collector.filesystem.mount-points-include=^(/|/boot)$$" execStart;

    enable-is-independent-of-other-scrape-jobs =
      lib.sort lib.lessThan (jobs both) == ["node" "other"] && jobs neighbourOnly == ["other"];

    falcon-scrapes-node-and-keeps-existing-jobs =
      lib.all (j: lib.elem j falconJobs) ["node" "dagu" "victorialogs" "cadvisor"];

    cadvisor-keeps-container-name-and-drops-slash-duplicates =
      (lib.elemAt cadvisorJob.metric_relabel_configs 0).action
      == "drop"
      && (lib.elemAt cadvisorJob.metric_relabel_configs 1).source_labels == ["name" "id"];
  };

  checks.cadvisor-name-relabel = let
    # VictoriaMetrics applies the same Prometheus relabel semantics: verify
    # the generated rules with vmagent against a fixture scrape target.
    scrape = pkgs.writeText "scrape.yml" (builtins.toJSON {
      scrape_configs = [
        (cadvisorJob
          // {
            static_configs = [{targets = ["127.0.0.1:18080"];}];
          })
      ];
    });
  in
    pkgs.runCommand "cadvisor-name-relabel"
    {
      nativeBuildInputs = [pkgs.victoriametrics pkgs.python3 pkgs.curl pkgs.jq];
    }
    ''
      mkdir -p srv && cd srv
      cat > metrics <<'M'
      container_last_seen{id="/machine.slice/libpod-abc.scope",image="img",name="frigate"} 1
      container_last_seen{id="/machine.slice/libpod-abc.scope/",image="img",name="frigate"} 1
      container_last_seen{id="/system.slice/nginx.service",image="",name=""} 1
      M
      python3 -m http.server 18080 --bind 127.0.0.1 >/dev/null 2>&1 &
      srv=$!
      mkdir -p $TMPDIR/vm
      victoria-metrics -storageDataPath=$TMPDIR/vm -httpListenAddr=127.0.0.1:18428 \
        -promscrape.config=${scrape} -promscrape.config.strictParse=false \
        -loggerLevel=WARN >vm.log 2>&1 &
      vm=$!
      trap 'status=$?; [ $status -eq 0 ] || cat vm.log; kill $srv $vm' EXIT
      for _ in $(seq 60); do
        n=$(curl -s 'http://127.0.0.1:18428/api/v1/query?query=count(container_last_seen)' | jq -r '.data.result[0].value[1] // 0' || true)
        [ "$n" = 2 ] && break
        sleep 1
      done
      curl -s 'http://127.0.0.1:18428/api/v1/query?query=container_last_seen' | jq -r '.data.result[].metric.name' | sort > names
      printf '%s\n' /system.slice/nginx.service frigate | sort > expected
      diff names expected
      touch $out
    '';

  checks.node-exporter-flags = let
    exporter = enabled.services.prometheus.exporters.node;
    flags = lib.escapeShellArgs (
      [
        "--web.listen-address=127.0.0.1:19100"
        "--collector.disable-defaults"
      ]
      ++ map (c: "--collector.${c}") ["loadavg" "meminfo" "stat" "vmstat" "filesystem"]
      ++ map (lib.replaceStrings ["$$"] ["$"]) exporter.extraFlags
    );
  in
    pkgs.runCommand "node-exporter-flags"
    {nativeBuildInputs = [pkgs.prometheus-node-exporter pkgs.curl];}
    ''
      node_exporter ${flags} >exporter.log 2>&1 &
      pid=$!
      trap 'status=$?; [ $status -eq 0 ] || cat exporter.log; kill $pid' EXIT
      for _ in $(seq 30); do
        curl -sf http://127.0.0.1:19100/metrics >metrics && break
        sleep 1
      done
      # Collectors the alerts depend on, besides systemd (needs the system bus).
      for m in node_load1 node_boot_time_seconds node_vmstat_oom_kill \
        node_memory_MemAvailable_bytes; do
        grep -q "^$m" metrics || { echo "missing $m"; exit 1; }
      done
      # Mount filter is applied: only the listed mount points are exported.
      ! grep '^node_filesystem_size_bytes' metrics | grep -vE 'mountpoint="(/|/boot)"'
      touch $out
    '';
}
