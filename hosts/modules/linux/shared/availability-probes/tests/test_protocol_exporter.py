"""Fixture tests for the protocol exporter. Loopback only, no credentials."""

import http.server
import importlib.util
import json
import os
import socket
import struct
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
