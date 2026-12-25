"""Integration test for the otel-relay Alloy pipeline under a downstream outage."""

from __future__ import annotations

import gzip
import http.server
import json
import re
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path


def pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class ReusableHTTPServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True


class MockOtlpReceiver:
    """Minimal loopback OTLP/HTTP server that records received requests."""

    def __init__(self, port: int) -> None:
        self.port = port
        self.requests: list[tuple[str, bytes]] = []
        self._lock = threading.Lock()
        self._server: ReusableHTTPServer | None = None
        self._thread: threading.Thread | None = None

    def start(self) -> None:
        parent = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self) -> None:  # noqa: N802
                length = int(self.headers.get("Content-Length", "0"))
                body = self.rfile.read(length)
                if self.headers.get("Content-Encoding", "").lower() == "gzip":
                    body = gzip.decompress(body)
                with parent._lock:
                    parent.requests.append((self.path, body))
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(b"{}")

            def log_message(self, format: str, *args: object) -> None:  # noqa: A002
                return

        self._server = ReusableHTTPServer(("127.0.0.1", self.port), Handler)
        self._thread = threading.Thread(target=self._server.serve_forever, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        if self._server is not None:
            self._server.shutdown()
            self._server.server_close()
            self._server = None
        if self._thread is not None:
            self._thread.join(timeout=5)
            self._thread = None

    def count(self, path_suffix: str) -> int:
        with self._lock:
            return sum(1 for path, _ in self.requests if path.endswith(path_suffix))

    def payloads(self, path_suffix: str) -> list[bytes]:
        with self._lock:
            return [body for path, body in self.requests if path.endswith(path_suffix)]


def post_json(url: str, payload: dict[str, object]) -> None:
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=5) as resp:
        if resp.status != 200:
            raise AssertionError(f"Unexpected HTTP {resp.status} from {url}")


def get_text(url: str) -> str:
    with urllib.request.urlopen(url, timeout=5) as resp:
        return resp.read().decode("utf-8")


def wait_until(predicate, timeout_s: float, desc: str) -> None:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.2)
    raise AssertionError(f"Timed out waiting for: {desc}")


def metric_value(metrics_text: str, pattern: str) -> float | None:
    match = re.search(pattern, metrics_text, flags=re.MULTILINE)
    if not match:
        return None
    return float(match.group(1))


def make_trace_payload(trace_id: str, span_name: str) -> dict[str, object]:
    now_ns = str(time.time_ns())
    return {
        "resourceSpans": [
            {
                "resource": {
                    "attributes": [
                        {
                            "key": "service.name",
                            "value": {"stringValue": "otel-relay-test"},
                        }
                    ]
                },
                "scopeSpans": [
                    {
                        "spans": [
                            {
                                "traceId": trace_id,
                                "spanId": "0102030405060708",
                                "name": span_name,
                                "kind": 1,
                                "startTimeUnixNano": now_ns,
                                "endTimeUnixNano": now_ns,
                            }
                        ]
                    }
                ],
            }
        ]
    }


def make_log_payload(body: str) -> dict[str, object]:
    now_ns = str(time.time_ns())
    return {
        "resourceLogs": [
            {
                "resource": {
                    "attributes": [
                        {
                            "key": "service.name",
                            "value": {"stringValue": "otel-relay-test"},
                        }
                    ]
                },
                "scopeLogs": [
                    {
                        "logRecords": [
                            {
                                "timeUnixNano": now_ns,
                                "severityNumber": 9,
                                "body": {"stringValue": body},
                            }
                        ]
                    }
                ],
            }
        ]
    }


def make_metric_payload(value: int) -> dict[str, object]:
    now_ns = str(time.time_ns())
    return {
        "resourceMetrics": [
            {
                "resource": {
                    "attributes": [
                        {
                            "key": "service.name",
                            "value": {"stringValue": "otel-relay-test"},
                        }
                    ]
                },
                "scopeMetrics": [
                    {
                        "metrics": [
                            {
                                "name": "otel_relay_test_counter",
                                "sum": {
                                    "aggregationTemporality": 2,
                                    "isMonotonic": True,
                                    "dataPoints": [
                                        {
                                            "startTimeUnixNano": now_ns,
                                            "timeUnixNano": now_ns,
                                            "asInt": str(value),
                                        }
                                    ],
                                },
                            }
                        ]
                    }
                ],
            }
        ]
    }


def rewrite_config(
    raw: str,
    *,
    otlp_port: int,
    metrics_port: int,
    traces_port: int,
    logs_port: int,
    queue_root: Path,
) -> str:
    cfg = raw
    replacements = [
        ('endpoint = "127.0.0.1:4318"', f'endpoint = "127.0.0.1:{otlp_port}"'),
        (
            'endpoint = "https://metrics.kube-stack.org/opentelemetry"',
            f'endpoint = "http://127.0.0.1:{metrics_port}/opentelemetry"',
        ),
        (
            'endpoint = "http://falcon.cerberus-pollux.ts.net:10428/insert/opentelemetry"',
            f'endpoint = "http://127.0.0.1:{traces_port}/insert/opentelemetry"',
        ),
        (
            'endpoint = "https://logs.kube-stack.org/insert/opentelemetry"',
            f'endpoint = "http://127.0.0.1:{logs_port}/insert/opentelemetry"',
        ),
        ("/var/lib/alloy/queue", str(queue_root)),
        # Speed up batching and retry backoff for the test while preserving pipeline topology.
        ('timeout             = "5s"', 'timeout             = "500ms"'),
        ('initial_interval = "5s"', 'initial_interval = "500ms"'),
        ('max_interval     = "60s"', 'max_interval     = "2s"'),
        ('timeout  = "10s"', 'timeout  = "2s"'),
    ]
    for old, new in replacements:
        if old not in cfg:
            raise AssertionError(f"Expected config fragment not found: {old!r}")
        cfg = cfg.replace(old, new)
    return cfg


def main() -> int:
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <alloy-bin> <config.alloy>", file=sys.stderr)
        return 2

    alloy_bin = sys.argv[1]
    config_src = Path(sys.argv[2]).read_text(encoding="utf-8")

    otlp_port = pick_free_port()
    http_port = pick_free_port()
    metrics_port = pick_free_port()
    traces_port = pick_free_port()
    logs_port = pick_free_port()

    metrics_srv = MockOtlpReceiver(metrics_port)
    traces_srv = MockOtlpReceiver(traces_port)
    logs_srv = MockOtlpReceiver(logs_port)

    metrics_srv.start()
    traces_srv.start()
    logs_srv.start()

    with tempfile.TemporaryDirectory(prefix="otel-relay-test-") as tmp:
        tmp_path = Path(tmp)
        queue_root = tmp_path / "queue"
        storage_path = tmp_path / "alloy-data"
        cfg_file = tmp_path / "config.alloy"
        log_file = tmp_path / "alloy.log"

        cfg_file.write_text(
            rewrite_config(
                config_src,
                otlp_port=otlp_port,
                metrics_port=metrics_port,
                traces_port=traces_port,
                logs_port=logs_port,
                queue_root=queue_root,
            ),
            encoding="utf-8",
        )

        with log_file.open("wb") as log_out:
            proc = subprocess.Popen(
                [
                    alloy_bin,
                    "run",
                    str(cfg_file),
                    f"--server.http.listen-addr=127.0.0.1:{http_port}",
                    f"--storage.path={storage_path}",
                    "--disable-reporting",
                    "--stability.level=public-preview",
                ],
                stdout=log_out,
                stderr=subprocess.STDOUT,
            )

            try:
                metrics_url = f"http://127.0.0.1:{http_port}/metrics"
                otlp_base = f"http://127.0.0.1:{otlp_port}"

                wait_until(
                    lambda: _is_ready(f"http://127.0.0.1:{http_port}/-/ready"),
                    timeout_s=20,
                    desc="Alloy readiness endpoint",
                )

                # Phase 1: Normal delivery for metrics, logs, and traces.
                post_json(f"{otlp_base}/v1/metrics", make_metric_payload(1))
                post_json(f"{otlp_base}/v1/logs", make_log_payload("baseline-log"))
                post_json(
                    f"{otlp_base}/v1/traces",
                    make_trace_payload(
                        "10000000000000000000000000000001", "baseline-span"
                    ),
                )

                wait_until(
                    lambda: (
                        metrics_srv.count("/v1/metrics") >= 1
                        and logs_srv.count("/v1/logs") >= 1
                        and traces_srv.count("/v1/traces") >= 1
                    ),
                    timeout_s=15,
                    desc="baseline delivery of metrics, logs, and traces",
                )

                assert any(
                    b"host.name" in p for p in traces_srv.payloads("/v1/traces")
                ), "Expected resourcedetection to attach host.name to trace payloads"

                # Phase 2: Deliberate falcon (traces) outage.
                traces_srv.stop()

                outage_traces = [
                    f"200000000000000000000000000000{i:02d}" for i in range(1, 7)
                ]
                for idx, tid in enumerate(outage_traces):
                    post_json(
                        f"{otlp_base}/v1/traces",
                        make_trace_payload(tid, f"outage-span-{idx}"),
                    )

                # Metrics and logs must remain unaffected while traces are down.
                post_json(f"{otlp_base}/v1/metrics", make_metric_payload(2))
                post_json(f"{otlp_base}/v1/logs", make_log_payload("during-outage-log"))

                wait_until(
                    lambda: (
                        metrics_srv.count("/v1/metrics") >= 2
                        and logs_srv.count("/v1/logs") >= 2
                    ),
                    timeout_s=15,
                    desc="metrics and logs delivery during traces outage",
                )

                # Allow at least one batch flush + retry attempt while traces endpoint is down.
                time.sleep(2.5)

                # Verify persistent queue directory was initialized on disk.
                trace_queue_files = list((queue_root / "traces").glob("*"))
                assert trace_queue_files, (
                    "Expected persistent queue files under queue/traces"
                )

                # Verify bounded memory use via Alloy's own runtime metrics.
                metrics_text = get_text(metrics_url)
                heap_alloc = metric_value(
                    metrics_text, r"^go_memstats_alloc_bytes\s+([0-9.e+]+)$"
                )
                assert heap_alloc is not None and heap_alloc < 256 * 1024 * 1024, (
                    f"Heap allocation exceeded 256MiB bound: {heap_alloc}"
                )

                # Verify log noise is bounded during the outage.
                log_lines = [
                    line
                    for line in log_file.read_text(
                        encoding="utf-8", errors="replace"
                    ).splitlines()
                    if line.strip()
                ]
                assert len(log_lines) < 30, (
                    f"Excessive outage log noise ({len(log_lines)} lines)"
                )

                # Phase 3: Falcon returns; buffered and new traces must be delivered.
                traces_srv.start()
                post_json(
                    f"{otlp_base}/v1/traces",
                    make_trace_payload(
                        "30000000000000000000000000000001", "recovery-span"
                    ),
                )

                wait_until(
                    lambda: _all_traces_delivered(
                        traces_srv, ["outage-span-0", "recovery-span"]
                    ),
                    timeout_s=20,
                    desc="buffered outage traces and new recovery trace to arrive",
                )

                wait_until(
                    lambda: (
                        metric_value(
                            get_text(metrics_url),
                            r'^otelcol_exporter_queue_size\{[^}]*component_id="otelcol\.exporter\.otlphttp\.traces"[^}]*data_type="traces"[^}]*\}\s+([0-9.e+]+)$',
                        )
                        == 0.0
                    ),
                    timeout_s=15,
                    desc="traces sending queue to drain back to 0",
                )

                # Phase 4: Clean shutdown within TimeoutStopSec.
                t0 = time.monotonic()
                proc.send_signal(signal.SIGTERM)
                rc = proc.wait(timeout=15)
                elapsed = time.monotonic() - t0
                assert rc == 0, f"Expected clean SIGTERM exit (0), got {rc}"
                assert elapsed < 10.0, f"Shutdown took too long: {elapsed:.2f}s"

            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=5)
                metrics_srv.stop()
                traces_srv.stop()
                logs_srv.stop()

    print("PASS: otel-relay outage & recovery test succeeded")
    return 0


def _is_ready(url: str) -> bool:
    try:
        with urllib.request.urlopen(url, timeout=1) as resp:
            return resp.status == 200
    except (urllib.error.URLError, OSError):
        return False


def _all_traces_delivered(srv: MockOtlpReceiver, expected_markers: list[str]) -> bool:
    combined = b"".join(srv.payloads("/v1/traces"))
    return all(marker.encode("utf-8") in combined for marker in expected_markers)


if __name__ == "__main__":
    raise SystemExit(main())
