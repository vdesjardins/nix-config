# Falcon's explicit probe registrations (nix-mm6.7). Service ids and tiers come
# from docs/FALCON_MONITORING.md. Each service is probed on two layers so a
# failing nginx/DNS/TLS path is distinguishable from a failing backend:
#   proxy   public https vhost, certificate verified, expiry from the same probe
#   backend loopback or tailnet endpoint, nothing newly exposed
{
  config,
  lib,
  pkgs,
  ...
}: let
  probes = config.modules.availabilityProbes;
  frigateCredential = "/var/lib/falcon-probes/frigate";
  frigateEntry = "hosts/${config.networking.hostName}/frigate/probe-user";
  domain = "kube-stack.org";
  vhost = name: "https://${name}.${domain}";

  proxy = {
    service,
    host,
    path ? "/",
    tier,
    bodyRegex ? null,
  }: {
    "${service}-proxy" = {
      inherit service tier bodyRegex;
      kind = "http";
      layer = "proxy";
      url = "${vhost host}${path}";
    };
  };

  backend = {
    service,
    url,
    tier,
    bodyRegex ? null,
    selfSigned ? false,
  }: {
    "${service}-backend" = {
      inherit service tier bodyRegex;
      kind = "http";
      layer = "backend";
      inherit url;
      loopbackSelfSigned = selfSigned;
    };
  };
  frigateStats = probes.enable && probes.targets.frigate-stats.enable;
in {
  system.activationScripts.frigate-probe-credential = lib.mkIf frigateStats {
    text = ''
      # nixos-rebuild over sudo loses $HOME, which passage needs.
      HOME=/root PATH=$PATH:${pkgs.diffutils}/bin ${pkgs.bash}/bin/bash ${./provision-credential.sh} \
        ${pkgs.passage}/bin/passage ${lib.escapeShellArg frigateEntry} ${frigateCredential}
    '';
  };

  modules.availabilityProbes = {
    frigate = {
      streams = ["doorbell" "doorbell-sub" "backyard" "backyard-sub"];
      cameras = ["doorbell" "backyard"];
    };

    targets = lib.mkMerge [
      (proxy {
        service = "grafana";
        host = "grafana";
        path = "/api/health";
        tier = "C2";
        bodyRegex = ''"database":\s*"ok"'';
      })
      (backend {
        service = "grafana";
        url = "http://127.0.0.1:3000/api/health";
        tier = "C2";
        bodyRegex = ''"database":\s*"ok"'';
      })

      (proxy {
        service = "ha";
        host = "home-assistant";
        tier = "C1";
        bodyRegex = "Home Assistant";
      })
      (backend {
        service = "ha";
        url = "http://127.0.0.1:8123/";
        tier = "C1";
        bodyRegex = "Home Assistant";
      })

      (proxy {
        service = "frigate";
        host = "frigate";
        tier = "C1";
        bodyRegex = "Frigate";
      })
      # go2rtc serves the unauthenticated stream API on the already-published
      # port 1984; Frigate's own API sits behind login on 8971.
      (backend {
        service = "frigate";
        url = "http://127.0.0.1:1984/api";
        tier = "C1";
      })

      (proxy {
        service = "vm";
        host = "metrics";
        path = "/health";
        tier = "C1";
        bodyRegex = "OK";
      })
      (backend {
        service = "vm";
        url = "http://127.0.0.1:8428/health";
        tier = "C1";
        bodyRegex = "OK";
      })

      (proxy {
        service = "vl";
        host = "logs";
        path = "/health";
        tier = "C1";
        bodyRegex = "OK";
      })
      (backend {
        service = "vl";
        url = "http://127.0.0.1:9428/health";
        tier = "C1";
        bodyRegex = "OK";
      })

      (backend {
        service = "vt";
        url = "http://127.0.0.1:10428/health";
        tier = "C2";
        bodyRegex = "OK";
      })

      (proxy {
        service = "dagu";
        host = "dagu";
        tier = "C1";
        bodyRegex = "Dagu";
      })
      (backend {
        service = "dagu";
        url = "http://127.0.0.1:8091/api/v1/metrics";
        tier = "C1";
        bodyRegex = "dagu_";
      })

      (proxy {
        service = "harmonia";
        host = "cache";
        path = "/nix-cache-info";
        tier = "C2";
        bodyRegex = "StoreDir: /nix/store";
      })
      (backend {
        service = "harmonia";
        url = "http://127.0.0.1:5005/nix-cache-info";
        tier = "C2";
        bodyRegex = "StoreDir: /nix/store";
      })

      (proxy {
        service = "omada";
        host = "omada";
        tier = "C2";
      })
      (backend {
        service = "omada";
        url = "https://127.0.0.1:8043/";
        tier = "C2";
        selfSigned = true;
      })

      (proxy {
        service = "ittools";
        host = "it-tools";
        tier = "C3";
        bodyRegex = "IT Tools";
      })
      (backend {
        service = "ittools";
        url = "http://127.0.0.1:9000/";
        tier = "C3";
        bodyRegex = "IT Tools";
      })

      (backend {
        service = "alloy";
        url = "http://127.0.0.1:12346/-/ready";
        tier = "C1";
        bodyRegex = "ready";
      })

      (backend {
        service = "esphome";
        url = "http://127.0.0.1:6052/devices";
        tier = "C2";
        bodyRegex = "epaper-panel";
      })

      {
        ssh-backend = {
          service = "ssh";
          kind = "tcp";
          tier = "C1";
          address = "127.0.0.1:22";
          bodyRegex = "^SSH-2\\.0-";
        };
        dns-resolver = {
          service = "network";
          kind = "dns";
          layer = "dns";
          tier = "C1";
          address = "127.0.0.53:53";
          dnsName = "cache.${domain}";
        };
        # Dolt authenticates root with an empty password and binds only to the
        # tailnet address, so no secret is needed and the address is looked up
        # from the interface at probe time.
        dolt-backend = {
          service = "dolt";
          kind = "mysql";
          tier = "C1";
          interface = "tailscale0";
          port = 3307;
        };
        # Logs in as the topic-less monitoring account that mosquitto.nix
        # provisions.
        mqtt-backend = {
          service = "mqtt";
          kind = "mqtt";
          tier = "C1";
          address = "127.0.0.1";
          port = 1883;
          credentialFile = "/var/lib/mosquitto-monitor/credential";
        };
        frigate-streams = {
          service = "frigate";
          kind = "frigate";
          layer = "backend";
          tier = "C1";
        };
        frigate-stats = {
          service = "frigate";
          kind = "frigate-api";
          layer = "backend";
          tier = "C1";
          credentialFile = frigateCredential;
        };
      }
    ];
  };
}
