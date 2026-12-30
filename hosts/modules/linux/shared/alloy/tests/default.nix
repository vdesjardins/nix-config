{
  flake,
  pkgs,
  system,
  ...
}: let
  cfg =
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = {inputs = flake.inputs // {self = flake;};};
      modules = [
        ../default.nix
        {
          system.stateVersion = "24.11";
          networking.hostName = "falcon";
          fileSystems."/" = {
            device = "/dev/null";
            fsType = "ext4";
          };
          boot.loader.grub.enable = false;
        }
      ];
    }).config;

  falcon = flake.nixosConfigurations.falcon.config;
  configText = builtins.readFile ../config/config.alloy;
  omadaBlock = builtins.elemAt (builtins.split "loki.source.syslog \"receiver_omada\"" configText) 2;
  omadaListeners = builtins.elemAt (builtins.split "loki.source.syslog \"receiver_unifi\"" omadaBlock) 0;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    falcon-backends-loopback = with falcon.services;
      victoriametrics.listenAddress
      == "127.0.0.1:8428"
      && victorialogs.listenAddress == "127.0.0.1:9428"
      && prometheus.exporters.snmp.listenAddress == "127.0.0.1";
    falcon-proxy-upstreams = let
      vhosts = falcon.services.nginx.virtualHosts;
    in
      vhosts."metrics.kube-stack.org".locations."/".proxyPass
      == "http://127.0.0.1:8428/"
      && vhosts."logs.kube-stack.org".locations."/".proxyPass == "http://127.0.0.1:9428/";
    falcon-filter-lifecycle =
      falcon.networking.nftables.enable
      && !falcon.networking.nftables.flushRuleset
      && builtins.all (name: let
        unit = falcon.systemd.services.${name};
      in
        builtins.elem "nftables.service" unit.bindsTo
        && builtins.elem "nftables.service" unit.after) ["alloy" "victoriatraces"];
    experimental-stability-enabled = builtins.elem "--stability.level=experimental" cfg.services.alloy.extraFlags;
    omada-listeners-use-raw = builtins.length (builtins.split "syslog_format = \"raw\"" omadaListeners) == 5;
    omada-listeners-not-strict-rfc = builtins.match ".*rfc(3164|5424).*" (builtins.replaceStrings ["\n"] [" "] omadaListeners) == null;
  };

  checks = {
    unifi-udp-ingest =
      pkgs.runCommand "alloy-unifi-udp-ingest" {
        nativeBuildInputs = [pkgs.grafana-alloy pkgs.victorialogs pkgs.curl pkgs.bash pkgs.coreutils pkgs.jq];
      } ''
        bash ${./unifi-ingest.sh} ${../config}
        touch $out
      '';

    # The pinned NixOS nftables module syntax-checks this derivation at build time.
    falcon-ingress-rules = pkgs.runCommand "falcon-ingress-rules" {} ''
      cp ${pkgs.lib.last (pkgs.lib.splitString " " (builtins.elemAt falcon.systemd.services.nftables.serviceConfig.ExecStart 1))} $out
    '';

    omada-udp-ingest =
      pkgs.runCommand "alloy-omada-udp-ingest" {
        nativeBuildInputs = [pkgs.grafana-alloy pkgs.curl pkgs.bash pkgs.coreutils];
      } ''
        alloy run --stability.level=experimental --disable-reporting \
          --storage.path=$TMPDIR/data --server.http.listen-addr=127.0.0.1:12399 \
          ${../config} > alloy.log 2>&1 &
        pid=$!
        trap 'kill $pid 2>/dev/null || true' EXIT
        for _ in $(seq 1 30); do
          curl -sf 127.0.0.1:12399/-/ready >/dev/null && break
          sleep 1
        done
        # Shape observed from the Omada controller on falcon (nix-mm6.16).
        printf '%s' '<142>1 2026-12-22 17:43:05 home-Default - - - [ap:ap-west:24-2F-D0-7B-D7-B4] WAN2 link up' \
          > /dev/udp/127.0.0.1/10516
        sleep 3
        metrics=$(curl -sf 127.0.0.1:12399/metrics)
        echo "$metrics" | grep -E '^loki_source_syslog_entries_total' | grep -v ' 0$' \
          || { echo "no syslog entry ingested"; cat alloy.log; exit 1; }
        if echo "$metrics" | grep -E '^loki_source_syslog_parsing_errors_total' | grep -v ' 0$'; then
          echo "syslog parse errors"; cat alloy.log; exit 1
        fi
        touch $out
      '';
  };
}
