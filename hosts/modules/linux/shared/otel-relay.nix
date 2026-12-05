{pkgs, ...}: let
  alloyConfig = pkgs.writeTextDir "config.alloy" ''
    logging {
      level  = "warn"
      format = "logfmt"
    }

    otelcol.receiver.otlp "local" {
      http {
        endpoint = "127.0.0.1:4318"
      }

      output {
        metrics = [otelcol.processor.batch.relay.input]
        logs    = [otelcol.processor.batch.relay.input]
      }
    }

    otelcol.processor.batch "relay" {
      output {
        metrics = [otelcol.exporter.otlphttp.metrics.input]
        logs    = [otelcol.exporter.otlphttp.logs.input]
      }
    }

    otelcol.exporter.otlphttp "metrics" {
      client {
        endpoint = "https://metrics.kube-stack.org/opentelemetry"
      }

      sending_queue {
        enabled    = true
        queue_size = 5000
      }

      retry_on_failure {
        enabled          = true
        initial_interval = "5s"
        max_interval     = "60s"
        max_elapsed_time = "1h"
      }
    }

    otelcol.exporter.otlphttp "logs" {
      client {
        endpoint = "https://logs.kube-stack.org/insert/opentelemetry"
      }

      sending_queue {
        enabled    = true
        queue_size = 5000
      }

      retry_on_failure {
        enabled          = true
        initial_interval = "5s"
        max_interval     = "60s"
        max_elapsed_time = "1h"
      }
    }
  '';
in {
  services.alloy = {
    enable = true;
    configPath = alloyConfig;
    extraFlags = [
      "--server.http.listen-addr=127.0.0.1:12346"
      "--disable-reporting"
    ];
  };
}
