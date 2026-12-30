"""Protocol-aware availability exporter.

Serves ``/probe?target=<key>`` for targets declared in a JSON config file that
Nix generates. Scrape requests only name a target, never an address, so the
exporter cannot be used to reach arbitrary hosts. Every probe is bounded by the
target's timeout and reports ``falcon_probe_success`` plus the stage reached,
so a dependency failure (``resolve``) is distinguishable from a backend
failure (``connect``, ``handshake``, ``auth``, ``query``).
"""

import argparse
import fcntl
import hashlib
import http.client
import json
import os
import socket
import ssl
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SIOCGIFADDR = 0x8915
MYSQL_CAPS = 0x1 | 0x200 | 0x8000 | 0x80000  # long password, 4.1, secure, plugin
MQTT_BAD_CREDENTIALS = (4, 5)
FRIGATE_RECORD_DIR = "/media/frigate/recordings"
FRIGATE_CACHE_DIR = "/tmp/cache"
# Frigate hashes each login with 600k PBKDF2 rounds, so sessions are reused.
FRIGATE_TOKENS = {}


class ProbeError(Exception):
    def __init__(self, stage, message):
        super().__init__(message)
        self.stage = stage


class Result:
    """Collects probe metrics; ``stage`` records the last stage that passed."""

    def __init__(self, stages):
        self.stages = stages
        self.passed = {}
        self.failed_stage = None
        self.extra = []
        self.authenticated = 0
        self.detail = ""

    def ok(self, stage):
        self.passed[stage] = 1

    def fail(self, stage, detail):
        self.failed_stage = stage
        self.detail = detail

    @property
    def success(self):
        return self.failed_stage is None


def read_credential(name, credentials_dir):
    base = credentials_dir or os.environ.get("CREDENTIALS_DIRECTORY")
    if not name or not base:
        return None
    path = Path(base) / name
    try:
        return path.read_text(encoding="utf-8").rstrip("\r\n")
    except OSError as exc:
        raise ProbeError(
            "credential", f"cannot read credential: {exc.strerror}"
        ) from exc


def interface_ipv4(interface):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        request = struct.pack("256s", interface.encode()[:15])
        try:
            packed = fcntl.ioctl(sock.fileno(), SIOCGIFADDR, request)
        except OSError as exc:
            raise ProbeError(
                "resolve", f"no IPv4 on {interface}: {exc.strerror}"
            ) from exc
    return socket.inet_ntoa(packed[20:24])


def resolve_host(spec):
    if spec.get("interface"):
        return interface_ipv4(spec["interface"])
    return spec["host"]


def connect(host, spec, timeout):
    try:
        return socket.create_connection((host, spec["port"]), timeout=timeout)
    except OSError as exc:
        raise ProbeError("connect", f"connect failed: {exc.strerror or exc}") from exc


def read_exact(sock, size, stage):
    chunks = []
    remaining = size
    while remaining:
        try:
            data = sock.recv(remaining)
        except OSError as exc:
            raise ProbeError(stage, f"read failed: {exc}") from exc
        if not data:
            raise ProbeError(stage, "connection closed")
        chunks.append(data)
        remaining -= len(data)
    return b"".join(chunks)


def mysql_packet(sock, stage):
    header = read_exact(sock, 4, stage)
    length = int.from_bytes(header[:3], "little")
    return header[3], read_exact(sock, length, stage)


def parse_mysql_greeting(payload):
    if not payload or payload[0] != 10:
        raise ProbeError("handshake", "not a MySQL protocol v10 greeting")
    end = payload.index(b"\0", 1)
    version = payload[1:end].decode("latin-1")
    pos = end + 1 + 4
    salt = payload[pos : pos + 8]
    pos += 8 + 1 + 2 + 1 + 2 + 2
    auth_len = payload[pos]
    pos += 1 + 10
    salt += payload[pos : pos + max(13, auth_len - 8) - 1]
    return version, salt


def native_password(password, salt):
    if not password:
        return b""
    stage1 = hashlib.sha1(password.encode()).digest()
    stage2 = hashlib.sha1(stage1).digest()
    mix = hashlib.sha1(salt + stage2).digest()
    return bytes(a ^ b for a, b in zip(stage1, mix, strict=True))


def probe_mysql(spec, result, credentials_dir):
    password = read_credential(spec.get("credential"), credentials_dir) or ""
    host = resolve_host(spec)
    result.ok("resolve")
    with connect(host, spec, spec["timeout"]) as sock:
        sock.settimeout(spec["timeout"])
        result.ok("connect")
        _, payload = mysql_packet(sock, "handshake")
        version, salt = parse_mysql_greeting(payload)
        result.ok("handshake")
        scramble = native_password(password, salt)
        body = struct.pack("<IIB", MYSQL_CAPS, 1 << 24, 33) + b"\0" * 23
        body += spec["user"].encode() + b"\0"
        body += bytes([len(scramble)]) + scramble
        body += b"mysql_native_password\0"
        sock.sendall(len(body).to_bytes(3, "little") + b"\x01" + body)
        _, reply = mysql_packet(sock, "auth")
        if not reply or reply[0] != 0:
            raise ProbeError("auth", "login rejected or unsupported auth switch")
        result.ok("auth")
        result.authenticated = 1
        query = b"\x03SELECT 1"
        sock.sendall(len(query).to_bytes(3, "little") + b"\x00" + query)
        _, reply = mysql_packet(sock, "query")
        if not reply or reply[0] != 1:
            raise ProbeError("query", "SELECT 1 did not return a result set")
        result.ok("query")
        sock.sendall(b"\x01\x00\x00\x00\x01")
    result.detail = f"version {version}"


def mqtt_connect_packet(username, password):
    flags = 0x02
    payload = b"\x00\x0cfalcon-probe"
    if username is not None:
        flags |= 0xC0
        payload += struct.pack(">H", len(username)) + username.encode()
        payload += struct.pack(">H", len(password)) + password.encode()
    variable = b"\x00\x04MQTT\x04" + bytes([flags]) + b"\x00\x0a"
    remaining = variable + payload
    return b"\x10" + bytes([len(remaining)]) + remaining


def probe_mqtt(spec, result, credentials_dir):
    secret = read_credential(spec.get("credential"), credentials_dir)
    username = password = None
    if secret is not None:
        username, _, password = secret.partition(":")
    host = resolve_host(spec)
    result.ok("resolve")
    with connect(host, spec, spec["timeout"]) as sock:
        sock.settimeout(spec["timeout"])
        result.ok("connect")
        sock.sendall(mqtt_connect_packet(username, password))
        header = read_exact(sock, 2, "handshake")
        body = read_exact(sock, header[1], "handshake") if header[1] else b""
        if header[0] != 0x20 or len(body) != 2:
            raise ProbeError("handshake", "reply is not a CONNACK")
        result.ok("handshake")
        code = body[1]
        if code == 0:
            result.ok("auth")
            result.authenticated = 1
        elif username is None and code in MQTT_BAD_CREDENTIALS:
            # Anonymous access is disabled by design, so the broker's own
            # CONNACK refusal proves it is running and enforcing auth. The
            # authenticated gauge stays 0 to mark the weaker check.
            result.detail = "broker refused anonymous connect as configured"
        else:
            raise ProbeError("auth", f"CONNACK return code {code}")
        sock.sendall(b"\xe0\x00")


def http_get_json(url, timeout):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as response:
            return json.load(response)
    except (urllib.error.URLError, OSError, ValueError) as exc:
        raise ProbeError("connect", f"go2rtc request failed: {exc}") from exc


def newest_recording_age(root, camera, now):
    """Age in seconds of the newest segment for a camera, or None.

    Informational only: the pinned config keeps recordings in motion mode, so
    a quiet camera legitimately has no fresh segment.
    """
    newest = None
    try:
        for day in sorted(Path(root).iterdir(), reverse=True)[:2]:
            for hour in sorted(day.iterdir(), reverse=True)[:2]:
                cam = hour / camera
                if not cam.is_dir():
                    continue
                for seg in cam.iterdir():
                    mtime = seg.stat().st_mtime
                    if newest is None or mtime > newest:
                        newest = mtime
            if newest is not None:
                break
    except OSError:
        return None
    return None if newest is None else max(0.0, now - newest)


def probe_frigate(spec, result, credentials_dir):
    result.ok("resolve")
    streams = http_get_json(
        spec["go2rtc_url"].rstrip("/") + "/api/streams", spec["timeout"]
    )
    result.ok("connect")
    unhealthy = []
    for name in spec["streams"]:
        info = streams.get(name) or {}
        producers = len(info.get("producers") or [])
        consumers = len(info.get("consumers") or [])
        result.extra.append(
            ("falcon_frigate_go2rtc_stream_producers", {"stream": name}, producers)
        )
        result.extra.append(
            ("falcon_frigate_go2rtc_stream_consumers", {"stream": name}, consumers)
        )
        if producers < 1 or consumers < 1:
            unhealthy.append(name)
    now = time.time()
    for camera in spec["cameras"]:
        age = newest_recording_age(spec["recordings_dir"], camera, now)
        found = 0 if age is None else 1
        result.extra.append(
            ("falcon_frigate_recording_found", {"camera": camera}, found)
        )
        if age is not None:
            result.extra.append(
                ("falcon_frigate_recording_newest_age_seconds", {"camera": camera}, age)
            )
    if unhealthy:
        raise ProbeError(
            "streams", "streams without producer or consumer: " + ",".join(unhealthy)
        )
    result.ok("streams")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def frigate_opener():
    # 8971 serves a self-signed certificate. Nix only allows a loopback URL
    # here, and redirects are refused so the token cannot leave it.
    context = ssl.create_default_context()
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    return urllib.request.build_opener(
        urllib.request.ProxyHandler({}),
        urllib.request.HTTPSHandler(context=context),
        NoRedirect,
    )


def frigate_login(opener, base, secret, timeout):
    user, _, password = secret.partition(":")
    if not user or not password:
        raise ProbeError("credential", "credential is not user:password")
    request = urllib.request.Request(
        base + "/api/login",
        data=json.dumps({"user": user, "password": password}).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        with opener.open(request, timeout=timeout) as response:
            cookies = response.headers.get_all("Set-Cookie") or []
    except urllib.error.HTTPError as exc:
        exc.close()
        raise ProbeError("auth", f"login rejected: HTTP {exc.code}") from exc
    except (OSError, http.client.HTTPException) as exc:
        raise ProbeError("connect", f"login request failed: {exc}") from exc
    for cookie in cookies:
        name, _, value = cookie.split(";", 1)[0].partition("=")
        if name.strip() == "frigate_token" and value:
            return value
    raise ProbeError("auth", "login returned no session token")


def frigate_stats(spec, secret):
    opener = frigate_opener()
    base = spec["api_url"].rstrip("/")
    cached = FRIGATE_TOKENS.get(base)
    token = cached[1] if cached and cached[0] == secret else None
    while True:
        fresh = token is None
        if fresh:
            token = frigate_login(opener, base, secret, spec["timeout"])
            FRIGATE_TOKENS[base] = (secret, token)
        request = urllib.request.Request(
            base + "/api/stats", headers={"Authorization": f"Bearer {token}"}
        )
        try:
            with opener.open(request, timeout=spec["timeout"]) as response:
                return json.load(response)
        except urllib.error.HTTPError as exc:
            exc.close()
            if exc.code != 401:
                raise ProbeError("stats", f"stats request: HTTP {exc.code}") from exc
            FRIGATE_TOKENS.pop(base, None)
            if fresh:
                raise ProbeError("auth", "session token rejected") from exc
            token = None
        except (OSError, http.client.HTTPException) as exc:
            raise ProbeError("connect", f"stats request failed: {exc}") from exc
        except ValueError as exc:
            raise ProbeError("stats", "stats reply is not JSON") from exc


def number(mapping, key):
    value = mapping.get(key)
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return value


def check_cameras(spec, stats, result):
    degraded = []
    for camera in spec["cameras"]:
        info = (stats.get("cameras") or {}).get(camera) or {}
        values = {
            key: number(info, key)
            for key in ("camera_fps", "detection_fps", "process_fps")
        }
        for key, value in values.items():
            if value is not None:
                result.extra.append(
                    (f"falcon_frigate_{key}", {"camera": camera}, value)
                )
        # detection_fps is legitimately zero while a scene is still.
        healthy = all(
            values[key] is not None and values[key] >= spec["min_camera_fps"]
            for key in ("camera_fps", "process_fps")
        )
        result.extra.append(
            ("falcon_frigate_camera_healthy", {"camera": camera}, int(healthy))
        )
        if not healthy:
            degraded.append(camera)
    return "degraded cameras: " + ",".join(degraded) if degraded else None


def check_detectors(spec, stats, result, snapshot_time):
    detectors = stats.get("detectors") or {}
    if not detectors:
        return "no detector reported"
    stalled = []
    for name, info in detectors.items():
        speed = number(info, "inference_speed")
        started = number(info, "detection_start")
        bad = (
            speed is None
            or started is None
            or speed > spec["max_inference_ms"]
            # Against the snapshot, not the clock: a cached snapshot that caught
            # an inference in progress would otherwise look stalled.
            or (started > 0 and snapshot_time - started > spec["max_detection_seconds"])
        )
        if speed is not None:
            result.extra.append(
                (
                    "falcon_frigate_detector_inference_seconds",
                    {"detector": name},
                    speed / 1000,
                )
            )
        result.extra.append(
            ("falcon_frigate_detector_stalled", {"detector": name}, int(bad))
        )
        if bad:
            stalled.append(name)
    return "stalled or slow detectors: " + ",".join(stalled) if stalled else None


def check_storage(spec, stats, result):
    storage = (stats.get("service") or {}).get("storage") or {}
    problems = []
    for path in (FRIGATE_RECORD_DIR, FRIGATE_CACHE_DIR):
        info = storage.get(path) or {}
        total, free = number(info, "total"), number(info, "free")
        if total is None or free is None or total <= 0:
            problems.append(f"{path} unavailable")
            continue
        for key, value in (("total", total), ("free", free)):
            result.extra.append(
                (
                    f"falcon_frigate_storage_{key}_bytes",
                    {"path": path},
                    int(value * 2**20),
                )
            )
        if path == FRIGATE_RECORD_DIR and free < spec["min_recordings_free_mib"]:
            problems.append(f"{path} nearly full")
        if path == FRIGATE_CACHE_DIR and free / total < spec["min_cache_free_ratio"]:
            problems.append(f"{path} nearly full")
    return ", ".join(problems) or None


def probe_frigate_api(spec, result, credentials_dir):
    secret = read_credential(spec.get("credential"), credentials_dir)
    if not secret:
        raise ProbeError("credential", "credential is empty or not configured")
    result.ok("credential")
    stats = frigate_stats(spec, secret)
    result.ok("connect")
    result.ok("auth")
    result.authenticated = 1
    if not isinstance(stats, dict):
        raise ProbeError("stats", "stats reply is not an object")
    now = time.time()
    updated = number(stats.get("service") or {}, "last_updated")
    if updated is None:
        raise ProbeError("stats", "stats have no update time")
    result.extra.append(("falcon_frigate_stats_age_seconds", {}, now - updated))
    if now - updated > spec["max_stats_age_seconds"]:
        raise ProbeError("stats", "stats are stale")
    result.ok("stats")
    # Every check runs so that one failure does not hide another's metrics.
    failures = []
    for stage, problem in (
        ("cameras", check_cameras(spec, stats, result)),
        ("detector", check_detectors(spec, stats, result, updated)),
        ("storage", check_storage(spec, stats, result)),
    ):
        if problem:
            failures.append((stage, problem))
        else:
            result.ok(stage)
    if failures:
        raise ProbeError(failures[0][0], "; ".join(p for _, p in failures))


PROBES = {
    "mysql": (probe_mysql, ["resolve", "connect", "handshake", "auth", "query"]),
    "mqtt": (probe_mqtt, ["resolve", "connect", "handshake", "auth"]),
    "frigate": (probe_frigate, ["resolve", "connect", "streams"]),
    "frigate-api": (
        probe_frigate_api,
        [
            "credential",
            "connect",
            "auth",
            "stats",
            "cameras",
            "detector",
            "storage",
        ],
    ),
}


def escape(value):
    return str(value).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ")


def fmt(name, labels, value):
    if labels:
        body = ",".join(f'{k}="{escape(v)}"' for k, v in sorted(labels.items()))
        return f"{name}{{{body}}} {value}"
    return f"{name} {value}"


def run_probe(spec, credentials_dir=None):
    probe, stages = PROBES[spec["kind"]]
    result = Result(stages)
    started = time.monotonic()
    try:
        probe(spec, result, credentials_dir)
    except ProbeError as exc:
        result.fail(exc.stage, str(exc))
    except (OSError, ValueError, IndexError, struct.error) as exc:
        result.fail(
            next((s for s in stages if s not in result.passed), stages[-1]), str(exc)
        )
    duration = time.monotonic() - started
    lines = [
        "# TYPE falcon_probe_success gauge",
        fmt("falcon_probe_success", {}, int(result.success)),
        fmt("falcon_probe_duration_seconds", {}, f"{duration:.6f}"),
        fmt("falcon_probe_authenticated", {}, result.authenticated),
    ]
    for stage in stages:
        lines.append(
            fmt(
                "falcon_probe_stage_success",
                {"stage": stage},
                result.passed.get(stage, 0),
            )
        )
    if result.failed_stage:
        lines.append(
            fmt("falcon_probe_failed_stage", {"stage": result.failed_stage}, 1)
        )
    for name, labels, value in result.extra:
        lines.append(fmt(name, labels, value))
    return "\n".join(lines) + "\n", result


def load_config(path):
    config = json.loads(Path(path).read_text(encoding="utf-8"))
    for key, spec in config["targets"].items():
        if spec["kind"] not in PROBES:
            raise SystemExit(f"target {key}: unknown kind {spec['kind']}")
    return config


def make_handler(config, credentials_dir):
    class Handler(BaseHTTPRequestHandler):
        def reply(self, code, body, ctype="text/plain; version=0.0.4"):
            data = body.encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            url = urllib.parse.urlparse(self.path)
            if url.path == "/health":
                self.reply(200, "ok\n")
            elif url.path == "/metrics":
                self.reply(
                    200,
                    fmt("falcon_protocol_exporter_targets", {}, len(config["targets"]))
                    + "\n",
                )
            elif url.path == "/probe":
                key = urllib.parse.parse_qs(url.query).get("target", [""])[0]
                spec = config["targets"].get(key)
                if spec is None:
                    self.reply(404, "unknown target\n")
                    return
                body, _ = run_probe(spec, credentials_dir)
                self.reply(200, body)
            else:
                self.reply(404, "not found\n")

        def log_message(self, fmt_, *args):
            sys.stderr.write(f"{self.address_string()} {fmt_ % args}\n")

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True)
    parser.add_argument("--listen", default="127.0.0.1")
    parser.add_argument("--port", type=int, required=True)
    args = parser.parse_args()
    config = load_config(args.config)
    handler = make_handler(config, os.environ.get("CREDENTIALS_DIRECTORY"))
    ThreadingHTTPServer((args.listen, args.port), handler).serve_forever()


if __name__ == "__main__":
    main()
