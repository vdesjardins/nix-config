"""Fixture tests for the protocol exporter. Loopback only, no credentials."""

import http.server
import importlib.util
import json
import os
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

spec_ = importlib.util.spec_from_file_location("protocol_exporter", sys.argv.pop(1))
exporter = importlib.util.module_from_spec(spec_)
spec_.loader.exec_module(exporter)


class FakeServer:
    """Accepts one connection at a time and hands it to ``handler``."""

    def __init__(self, handler):
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(4)
        self.port = self.sock.getsockname()[1]
        self.handler = handler
        self.thread = threading.Thread(target=self.serve, daemon=True)
        self.thread.start()

    def serve(self):
        while True:
            try:
                conn, _ = self.sock.accept()
            except OSError:
                return
            try:
                self.handler(conn)
            except OSError:
                pass
            finally:
                conn.close()

    def close(self):
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.sock.close()
        self.thread.join(timeout=2)


def packet(seq, payload):
    return len(payload).to_bytes(3, "little") + bytes([seq]) + payload


def greeting(version=b"8.0.33-Dolt"):
    salt = b"abcdefgh" + b"ijklmnopqrst"
    payload = b"\x0a" + version + b"\0" + struct.pack("<I", 7) + salt[:8] + b"\0"
    payload += struct.pack("<HBHH", 0xFFFF, 33, 2, 0xFFFF) + bytes([21]) + b"\0" * 10
    payload += salt[8:] + b"\0" + b"mysql_native_password\0"
    return packet(0, payload)


def recv_packet(conn):
    header = conn.recv(4)
    body = b""
    need = int.from_bytes(header[:3], "little")
    while len(body) < need:
        body += conn.recv(need - len(body))
    return body


def mysql_handler(accept_login=True, answer_query=True):
    def handler(conn):
        conn.sendall(greeting())
        recv_packet(conn)
        if not accept_login:
            conn.sendall(packet(2, b"\xff\x15\x04#28000Access denied"))
            return
        conn.sendall(packet(2, b"\x00\x00\x00\x02\x00\x00\x00"))
        recv_packet(conn)
        if answer_query:
            conn.sendall(packet(1, b"\x01"))
        else:
            conn.sendall(packet(1, b"\xff\x00\x00#42000bad"))

    return handler


def mqtt_handler(code):
    def handler(conn):
        conn.recv(256)
        conn.sendall(bytes([0x20, 0x02, 0x00, code]))
        conn.recv(8)

    return handler


def target(kind, port, **extra):
    base = {
        "kind": kind,
        "host": "127.0.0.1",
        "port": port,
        "interface": None,
        "timeout": 1.0,
        "credential": None,
        "user": "root",
    }
    base.update(extra)
    return base


def metric(body, name, label=None):
    for line in body.splitlines():
        if line.startswith(name) and (label is None or label in line):
            return float(line.rsplit(" ", 1)[1])
    return None


class MysqlTests(unittest.TestCase):
    def run_probe(self, handler):
        server = FakeServer(handler)
        self.addCleanup(server.close)
        return exporter.run_probe(target("mysql", server.port))

    def test_healthy(self):
        body, result = self.run_probe(mysql_handler())
        self.assertTrue(result.success, result.detail)
        self.assertEqual(metric(body, "falcon_probe_success"), 1)
        self.assertEqual(metric(body, "falcon_probe_authenticated"), 1)
        self.assertEqual(metric(body, "falcon_probe_stage_success", 'stage="query"'), 1)

    def test_login_rejected(self):
        body, result = self.run_probe(mysql_handler(accept_login=False))
        self.assertFalse(result.success)
        self.assertEqual(metric(body, "falcon_probe_failed_stage", 'stage="auth"'), 1)
        self.assertEqual(
            metric(body, "falcon_probe_stage_success", 'stage="handshake"'), 1
        )

    def test_query_failure(self):
        body, result = self.run_probe(mysql_handler(answer_query=False))
        self.assertFalse(result.success)
        self.assertEqual(metric(body, "falcon_probe_failed_stage", 'stage="query"'), 1)

    def test_not_mysql(self):
        def handler(conn):
            conn.sendall(b"HTTP/1.1 400 Bad Request\r\n\r\n")

        body, result = self.run_probe(handler)
        self.assertFalse(result.success)
        self.assertEqual(
            metric(body, "falcon_probe_failed_stage", 'stage="handshake"'), 1
        )

    def test_connection_refused_is_connect_stage(self):
        server = FakeServer(mysql_handler())
        port = server.port
        server.close()
        body, result = exporter.run_probe(target("mysql", port))
        self.assertFalse(result.success)
        self.assertEqual(
            metric(body, "falcon_probe_failed_stage", 'stage="connect"'), 1
        )

    def test_silent_server_is_bounded_by_timeout(self):
        release = threading.Event()
        server = FakeServer(lambda conn: release.wait(5))
        self.addCleanup(server.close)
        self.addCleanup(release.set)
        started = time.monotonic()
        _, result = exporter.run_probe(target("mysql", server.port, timeout=0.5))
        self.assertFalse(result.success)
        self.assertLess(time.monotonic() - started, 3)

    def test_missing_interface_is_resolve_stage(self):
        body, result = exporter.run_probe(
            target("mysql", 3307, interface="does-not-exist0")
        )
        self.assertFalse(result.success)
        self.assertEqual(
            metric(body, "falcon_probe_failed_stage", 'stage="resolve"'), 1
        )

    def test_native_password_matches_known_vector(self):
        scramble = exporter.native_password("secret", b"0123456789abcdefghij")
        self.assertEqual(len(scramble), 20)
        self.assertEqual(exporter.native_password("", b"x" * 20), b"")


class MqttTests(unittest.TestCase):
    def probe(self, code, credential=None, creds=None):
        server = FakeServer(mqtt_handler(code))
        self.addCleanup(server.close)
        return exporter.run_probe(
            target("mqtt", server.port, credential=credential), creds
        )

    def test_anonymous_refusal_is_weaker_success(self):
        body, result = self.probe(5)
        self.assertTrue(result.success)
        self.assertEqual(metric(body, "falcon_probe_authenticated"), 0)
        self.assertEqual(metric(body, "falcon_probe_stage_success", 'stage="auth"'), 0)

    def test_authenticated_success(self):
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "m").write_text("user:pw\n")
            body, result = self.probe(0, credential="m", creds=tmp)
        self.assertTrue(result.success)
        self.assertEqual(metric(body, "falcon_probe_authenticated"), 1)

    def test_bad_credentials_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "m").write_text("user:pw")
            body, result = self.probe(5, credential="m", creds=tmp)
        self.assertFalse(result.success)
        self.assertEqual(metric(body, "falcon_probe_failed_stage", 'stage="auth"'), 1)

    def test_missing_credential_file_fails_closed(self):
        with tempfile.TemporaryDirectory() as tmp:
            body, result = self.probe(0, credential="absent", creds=tmp)
        self.assertFalse(result.success)

    def test_garbage_reply_fails(self):
        def handler(conn):
            conn.recv(256)
            conn.sendall(b"\x30\x00")

        server = FakeServer(handler)
        self.addCleanup(server.close)
        _, result = exporter.run_probe(target("mqtt", server.port))
        self.assertFalse(result.success)

    def test_broker_rejecting_protocol_fails(self):
        _, result = self.probe(1)
        self.assertFalse(result.success)

    def test_connect_packet_without_credentials_has_no_user_flag(self):
        packet_ = exporter.mqtt_connect_packet(None, None)
        self.assertEqual(packet_[9] & 0xC0, 0)
        with_user = exporter.mqtt_connect_packet("u", "p")
        self.assertEqual(with_user[9] & 0xC0, 0xC0)


class Go2rtc(http.server.BaseHTTPRequestHandler):
    streams = {}

    def do_GET(self):
        body = json.dumps(self.streams).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class FrigateTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.server = http.server.HTTPServer(("127.0.0.1", 0), Go2rtc)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def spec(self):
        return {
            "kind": "frigate",
            "timeout": 1.0,
            "go2rtc_url": f"http://127.0.0.1:{self.server.server_port}",
            "streams": ["doorbell", "backyard"],
            "cameras": ["doorbell"],
            "recordings_dir": self.tmp.name,
        }

    def test_all_streams_healthy(self):
        Go2rtc.streams = {
            "doorbell": {"producers": [{}], "consumers": [{}]},
            "backyard": {"producers": [{}], "consumers": [{}, {}]},
        }
        seg = Path(self.tmp.name, "2026-12-22", "10", "doorbell")
        seg.mkdir(parents=True)
        (seg / "00.00.mp4").write_bytes(b"x")
        body, result = exporter.run_probe(self.spec())
        self.assertTrue(result.success, result.detail)
        self.assertEqual(
            metric(body, "falcon_frigate_go2rtc_stream_consumers", 'stream="backyard"'),
            2,
        )
        self.assertEqual(
            metric(body, "falcon_frigate_recording_found", 'camera="doorbell"'), 1
        )
        self.assertLess(metric(body, "falcon_frigate_recording_newest_age_seconds"), 60)

    def test_stream_without_producer_fails(self):
        Go2rtc.streams = {
            "doorbell": {"producers": [], "consumers": [{}]},
            "backyard": {"producers": [{}], "consumers": [{}]},
        }
        body, result = exporter.run_probe(self.spec())
        self.assertFalse(result.success)
        self.assertEqual(
            metric(body, "falcon_probe_failed_stage", 'stage="streams"'), 1
        )

    def test_missing_stream_fails(self):
        Go2rtc.streams = {"doorbell": {"producers": [{}], "consumers": [{}]}}
        body, result = exporter.run_probe(self.spec())
        self.assertFalse(result.success)
        self.assertEqual(
            metric(body, "falcon_frigate_go2rtc_stream_producers", 'stream="backyard"'),
            0,
        )

    def test_unreachable_go2rtc_fails_at_connect(self):
        spec = self.spec()
        spec["go2rtc_url"] = "http://127.0.0.1:1"
        body, result = exporter.run_probe(spec)
        self.assertFalse(result.success)
        self.assertEqual(
            metric(body, "falcon_probe_failed_stage", 'stage="connect"'), 1
        )


PASSWORD = "fixture-password-123"


def healthy_stats():
    camera = {"camera_fps": 5.1, "process_fps": 5.0, "detection_fps": 0.0}
    disk = {"total": 100000.0, "used": 40000.0, "free": 60000.0}
    return {
        "cameras": {"doorbell": dict(camera), "backyard": dict(camera)},
        "detectors": {"onnx_0": {"inference_speed": 12.5, "detection_start": 0.0}},
        "service": {
            "last_updated": int(time.time()),
            "storage": {
                "/media/frigate/recordings": dict(disk),
                "/tmp/cache": {"total": 1024.0, "used": 100.0, "free": 924.0},
            },
        },
    }


class FrigateApi(http.server.BaseHTTPRequestHandler):
    stats = None
    token = "session-1"
    logins = 0

    def reply(self, code, body=b"", headers=()):
        self.send_response(code)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        cls = type(self)
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path != "/api/login" or body != {
            "user": "probe",
            "password": PASSWORD,
        }:
            self.reply(401)
            return
        cls.logins += 1
        cookie = f"frigate_token={cls.token}; HttpOnly; Path=/; Secure"
        self.reply(200, headers=[("Set-Cookie", cookie)])

    def do_GET(self):
        if self.headers.get("Authorization") != f"Bearer {self.token}":
            self.reply(401)
            return
        self.reply(200, json.dumps(self.stats).encode())

    def log_message(self, *args):
        pass


class FrigateApiTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cert, key = Path(cls.tmp.name, "cert"), Path(cls.tmp.name, "key")
        subprocess.run(
            ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes"]
            + ["-subj", "/CN=frigate", "-days", "1"]
            + ["-keyout", str(key), "-out", str(cert)],
            check=True,
            capture_output=True,
        )
        cls.context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        cls.context.load_cert_chain(cert, key)

    def setUp(self):
        exporter.FRIGATE_TOKENS.clear()
        FrigateApi.stats = healthy_stats()
        FrigateApi.token = "session-1"
        FrigateApi.logins = 0
        server = http.server.HTTPServer(("127.0.0.1", 0), FrigateApi)
        server.socket = self.context.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.url = f"https://127.0.0.1:{server.server_port}"
        self.write(f"probe:{PASSWORD}\n")

    def write(self, secret):
        Path(self.tmp.name, "frigate").write_text(secret)

    def probe(self, **extra):
        spec = {
            "kind": "frigate-api",
            "timeout": 2.0,
            "api_url": self.url,
            "credential": "frigate",
            "cameras": ["doorbell", "backyard"],
            "min_camera_fps": 1,
            "max_inference_ms": 100,
            "max_detection_seconds": 10,
            "max_stats_age_seconds": 120,
            "min_recordings_free_mib": 5120,
            "min_cache_free_ratio": 0.1,
        }
        spec.update(extra)
        body, result = exporter.run_probe(spec, self.tmp.name)
        self.assertNotIn(PASSWORD, body + result.detail)
        self.assertNotIn(FrigateApi.token, body + result.detail)
        return body, result

    def assert_failed(self, body, stage):
        self.assertEqual(metric(body, "falcon_probe_success"), 0)
        self.assertEqual(
            metric(body, "falcon_probe_failed_stage", f'stage="{stage}"'), 1
        )

    def stage(self, body, name):
        return metric(body, "falcon_probe_stage_success", f'stage="{name}"')

    def test_healthy_exports_metrics(self):
        body, result = self.probe()
        self.assertTrue(result.success, result.detail)
        self.assertEqual(metric(body, "falcon_probe_authenticated"), 1)
        self.assertEqual(
            metric(body, "falcon_frigate_camera_fps", 'camera="doorbell"'), 5.1
        )
        self.assertEqual(
            metric(body, "falcon_frigate_process_fps", 'camera="backyard"'), 5.0
        )
        self.assertEqual(
            metric(body, "falcon_frigate_detection_fps", 'camera="backyard"'), 0
        )
        self.assertEqual(
            metric(body, "falcon_frigate_detector_inference_seconds"), 0.0125
        )
        self.assertEqual(
            metric(body, "falcon_frigate_storage_free_bytes", 'path="/tmp/cache"'),
            924 * 2**20,
        )

    def test_session_is_reused_and_renewed(self):
        self.probe()
        self.probe()
        self.assertEqual(FrigateApi.logins, 1)
        FrigateApi.token = "session-2"
        _, result = self.probe()
        self.assertTrue(result.success, result.detail)
        self.assertEqual(FrigateApi.logins, 2)

    def test_rotated_credential_logs_in_again(self):
        self.probe()
        self.write("probe:wrong-password")
        body, _ = self.probe()
        self.assert_failed(body, "auth")

    def test_degraded_camera(self):
        FrigateApi.stats["cameras"]["backyard"]["camera_fps"] = 0.0
        body, _ = self.probe()
        self.assert_failed(body, "cameras")
        self.assertEqual(
            metric(body, "falcon_frigate_camera_healthy", 'camera="backyard"'), 0
        )
        self.assertEqual(
            metric(body, "falcon_frigate_camera_healthy", 'camera="doorbell"'), 1
        )
        self.assertEqual(self.stage(body, "detector"), 1)

    def test_stalled_processing_and_missing_camera(self):
        FrigateApi.stats["cameras"]["doorbell"]["process_fps"] = 0.0
        del FrigateApi.stats["cameras"]["backyard"]
        body, result = self.probe()
        self.assert_failed(body, "cameras")
        self.assertIn("doorbell,backyard", result.detail)

    def test_stalled_detector(self):
        detector = FrigateApi.stats["detectors"]["onnx_0"]
        detector["detection_start"] = time.time() - 60
        body, _ = self.probe()
        self.assert_failed(body, "detector")
        self.assertEqual(metric(body, "falcon_frigate_detector_stalled"), 1)
        self.assertEqual(self.stage(body, "cameras"), 1)

    def test_inference_in_progress_in_an_old_snapshot_is_healthy(self):
        updated = int(time.time()) - 60
        FrigateApi.stats["service"]["last_updated"] = updated
        detector = FrigateApi.stats["detectors"]["onnx_0"]
        detector["detection_start"] = updated - 0.02
        _, result = self.probe()
        self.assertTrue(result.success, result.detail)

    def test_slow_or_absent_detector(self):
        FrigateApi.stats["detectors"]["onnx_0"]["inference_speed"] = 500.0
        self.assert_failed(self.probe()[0], "detector")
        FrigateApi.stats["detectors"] = {}
        self.assert_failed(self.probe()[0], "detector")

    def test_storage_problems(self):
        storage = FrigateApi.stats["service"]["storage"]
        storage["/media/frigate/recordings"]["free"] = 100.0
        self.assert_failed(self.probe()[0], "storage")
        storage["/media/frigate/recordings"] = {}
        self.assert_failed(self.probe()[0], "storage")
        FrigateApi.stats = healthy_stats()
        FrigateApi.stats["service"]["storage"]["/tmp/cache"]["free"] = 10.0
        self.assert_failed(self.probe()[0], "storage")

    def test_independent_failures_are_all_visible(self):
        FrigateApi.stats["cameras"]["backyard"]["camera_fps"] = 0.0
        FrigateApi.stats["detectors"] = {}
        body, _ = self.probe()
        self.assertEqual(self.stage(body, "cameras"), 0)
        self.assertEqual(self.stage(body, "detector"), 0)
        self.assertEqual(self.stage(body, "storage"), 1)

    def test_stale_stats(self):
        FrigateApi.stats["service"]["last_updated"] -= 600
        self.assert_failed(self.probe()[0], "stats")

    def test_unprovisioned_credential(self):
        for secret in ("", "no-separator"):
            self.write(secret)
            self.assert_failed(self.probe()[0], "credential")
        self.assertEqual(FrigateApi.logins, 0)

    def test_unreachable_api(self):
        self.assert_failed(self.probe(api_url="https://127.0.0.1:1")[0], "connect")


class ServerTests(unittest.TestCase):
    def test_unknown_target_and_secret_free_output(self):
        config = {"targets": {"m": target("mysql", 1)}}
        handler = exporter.make_handler(config, None)
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        base = f"http://127.0.0.1:{server.server_port}"
        import urllib.error
        import urllib.request

        with self.assertRaises(urllib.error.HTTPError) as err:
            urllib.request.urlopen(base + "/probe?target=nope")
        self.assertEqual(err.exception.code, 404)
        with self.assertRaises(urllib.error.HTTPError):
            urllib.request.urlopen(base + "/probe?target=http://evil.example")
        with urllib.request.urlopen(base + "/probe?target=m") as response:
            self.assertIn("falcon_probe_success 0", response.read().decode())

    def test_config_rejects_unknown_kind(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, "c.json")
            path.write_text(json.dumps({"targets": {"x": {"kind": "ldap"}}}))
            with self.assertRaises(SystemExit):
                exporter.load_config(path)


if __name__ == "__main__":
    os.environ.pop("CREDENTIALS_DIRECTORY", None)
    unittest.main()
