#!/usr/bin/env python3
"""Runtime and security regression tests for switchblade-picker-helper."""

from __future__ import annotations

import http.client
import json
import os
import socket
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def send_raw_request(
    host: str,
    port: int,
    method: str,
    path: str,
    headers: dict[str, str],
    body: bytes = b"",
) -> tuple[int, dict[str, object]]:
    conn = http.client.HTTPConnection(host, port, timeout=5)
    try:
        conn.putrequest(method, path, skip_host=True, skip_accept_encoding=True)
        for key, value in headers.items():
            conn.putheader(key, value)
        if body:
            conn.putheader("Content-Length", str(len(body)))
        conn.endheaders()
        if body:
            conn.send(body)
        resp = conn.getresponse()
        raw = resp.read()
        return resp.status, json.loads(raw.decode("utf-8"))
    finally:
        conn.close()


def send_wire_bytes(host: str, port: int, payload: bytes) -> int:
    with socket.create_connection((host, port), timeout=5) as sock:
        sock.sendall(payload)
        sock.shutdown(socket.SHUT_WR)
        resp = sock.recv(4096).decode("utf-8", errors="replace")
        first = resp.splitlines()[0] if resp else ""
        return int(first.split()[1])


def wait_for_ready(ready_file: Path, proc: subprocess.Popen[str]) -> tuple[str, int]:
    deadline = time.monotonic() + 10.0
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            stderr = proc.stderr.read() if proc.stderr else ""
            raise RuntimeError(f"helper exited early ({proc.returncode}): {stderr}")
        if ready_file.exists() and ready_file.stat().st_size > 0:
            data = json.loads(ready_file.read_text(encoding="utf-8"))
            return str(data["host"]), int(data["port"])
        time.sleep(0.05)
    raise RuntimeError("timed out waiting for helper ready file")


def run_tests(helper_bin: str) -> None:
    with tempfile.TemporaryDirectory(prefix="sb-picker-test.") as tmp:
        root = Path(tmp)
        markers = root / "markers"
        markers.mkdir()

        alpha_list_script = root / "alpha_list.py"
        alpha_list_script.write_text(
            f"""#!{sys.executable}
import json, os, sys
from pathlib import Path
if Path({str(markers / "fail_alpha")!r}).exists():
    sys.exit(1)
Path({str(markers / "alpha_list")!r}).write_text(json.dumps({{
    "listen_fds": os.environ.get("LISTEN_FDS"),
    "listen_pid": os.environ.get("LISTEN_PID"),
}}))
print(json.dumps([
    {{"id": "win-1", "title": "Terminal", "subtitle": "foot"}},
    {{"id": "bad;touch {markers / "pwn"}", "title": "Metachar ID"}},
    {{"id": "a\\u202eb", "title": "Bidi ID"}},
    {{"id": "ab", "title": "Plain ID"}},
]))
""",
            encoding="utf-8",
        )
        alpha_list_script.chmod(0o755)

        alpha_run_script = root / "alpha_run.py"
        alpha_run_script.write_text(
            f"""#!{sys.executable}
import json, sys
from pathlib import Path
Path({str(markers / "alpha_run")!r}).write_text(json.dumps(sys.argv[1:]))
""",
            encoding="utf-8",
        )
        alpha_run_script.chmod(0o755)

        beta_list_script = root / "beta_list.py"
        beta_list_script.write_text(
            f"""#!{sys.executable}
import json, os
from pathlib import Path
# Verify fd 3 (inherited systemd socket) was closed on exec.
fd3_open = True
try:
    os.fstat(3)
except OSError:
    fd3_open = False
Path({str(markers / "beta_list")!r}).write_text(json.dumps({{
    "fd3_open": fd3_open,
    "listen_fds": os.environ.get("LISTEN_FDS"),
}}))
print(json.dumps([{{"id": "b1", "title": "Beta"}}]))
""",
            encoding="utf-8",
        )
        beta_list_script.chmod(0o755)

        beta_run_script = root / "beta_run.py"
        beta_run_script.write_text(
            f"""#!{sys.executable}
import sys
from pathlib import Path
Path({str(markers / "beta_run")!r}).write_text(" ".join(sys.argv[1:]))
""",
            encoding="utf-8",
        )
        beta_run_script.chmod(0o755)

        # Provider that exits immediately while leaving a sleeping descendant holding stdout open.
        linger_script = root / "linger_list.py"
        linger_script.write_text(
            f"""#!{sys.executable}
import subprocess, sys
subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
print("[]", flush=True)
""",
            encoding="utf-8",
        )
        linger_script.chmod(0o755)

        token_file = root / "token"
        secrets_file = root / "plugin-picker.secrets"
        state_file = root / "state.json"
        subprocess.run(
            [
                helper_bin,
                "provision-secrets",
                "--token-file",
                str(token_file),
                "--secrets-file",
                str(secrets_file),
            ],
            check=True,
        )
        assert stat.S_IMODE(token_file.stat().st_mode) == 0o600
        assert stat.S_IMODE(secrets_file.stat().st_mode) == 0o600
        token = token_file.read_text(encoding="utf-8").strip()
        assert len(token) == 64

        config_file = root / "config.json"
        config_file.write_text(
            json.dumps(
                {
                    "pickers": {
                        "alpha": {
                            "title": "Alpha",
                            "placeholder": "Filter alpha…",
                            "listCommand": [str(alpha_list_script)],
                            "runCommand": [str(alpha_run_script), "--id", "{id}"],
                            "timeout": 5,
                        },
                        "beta": {
                            "title": "Beta",
                            "placeholder": "Filter beta…",
                            "listCommand": [str(beta_list_script)],
                            "runCommand": [str(beta_run_script)],
                            "timeout": 5,
                        },
                        "linger": {
                            "title": "Linger",
                            "placeholder": "Filter…",
                            "listCommand": [str(linger_script)],
                            "runCommand": [str(beta_run_script)],
                            "timeout": 1,
                        },
                    }
                }
            ),
            encoding="utf-8",
        )

        ready_file = root / "ready.json"
        proc = subprocess.Popen(
            [
                helper_bin,
                "serve",
                "--config",
                str(config_file),
                "--token-file",
                str(token_file),
                "--state-file",
                str(state_file),
                "--host",
                "127.0.0.1",
                "--port",
                "0",
                "--idle-timeout",
                "0",
                "--ready-file",
                str(ready_file),
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            host, port = wait_for_ready(ready_file, proc)
            valid_host = f"{host}:{port}"
            valid_auth = {"Host": valid_host, "Authorization": f"Bearer {token}"}

            # 1. Lazy: no provider command has run on startup.
            assert not (markers / "alpha_list").exists()
            assert not (markers / "beta_list").exists()

            # 2. Auth: missing/wrong token rejected (401).
            status, _ = send_raw_request(
                host, port, "GET", "/pickers/alpha/items", {"Host": valid_host}
            )
            assert status == 401
            status, _ = send_raw_request(
                host,
                port,
                "GET",
                "/pickers/alpha/items",
                {"Host": valid_host, "Authorization": "Bearer wrong-token"},
            )
            assert status == 401

            # 3. Auth: wrong Host header rejected (403).
            for bad_host in ("evil.example:80", f"localhost:{port}", "127.0.0.1:1"):
                status, _ = send_raw_request(
                    host,
                    port,
                    "GET",
                    "/pickers/alpha/items",
                    {"Host": bad_host, "Authorization": f"Bearer {token}"},
                )
                assert status == 403

            # 4. Strict HTTP parsing (M10 / H3): duplicate Host, Transfer-Encoding,
            #    oversized header line, and unterminated headers are rejected.
            dup_host = (
                f"GET /pickers/alpha/items HTTP/1.1\r\n"
                f"Host: {valid_host}\r\n"
                f"Host: {valid_host}\r\n"
                f"Authorization: Bearer {token}\r\n\r\n"
            ).encode()
            assert send_wire_bytes(host, port, dup_host) == 400

            te_req = (
                f"POST /pickers/alpha/run HTTP/1.1\r\n"
                f"Host: {valid_host}\r\n"
                f"Authorization: Bearer {token}\r\n"
                f"Transfer-Encoding: chunked\r\n\r\n"
            ).encode()
            assert send_wire_bytes(host, port, te_req) == 501

            huge_hdr = (
                f"GET /pickers/alpha/items HTTP/1.1\r\n"
                f"Host: {valid_host}\r\n"
                f"X-Pad: {'A' * 5000}\r\n\r\n"
            ).encode()
            assert send_wire_bytes(host, port, huge_hdr) == 431

            unterminated = (
                f"GET /pickers/alpha/items HTTP/1.1\r\nHost: {valid_host}\r\n"
            ).encode()
            assert send_wire_bytes(host, port, unterminated) == 400

            # Still no provider command executed after rejected requests.
            assert not (markers / "alpha_list").exists()
            assert not (markers / "beta_list").exists()

            # 5. Unknown picker runs nothing (404).
            status, _ = send_raw_request(
                host, port, "GET", "/pickers/unknown/items", valid_auth
            )
            assert status == 404

            # 6. Running before listing runs nothing (403).
            status, _ = send_raw_request(
                host,
                port,
                "POST",
                "/pickers/beta/run",
                {**valid_auth, "Content-Type": "application/json"},
                json.dumps({"id": "i0"}).encode("utf-8"),
            )
            assert status == 403
            assert not (markers / "beta_run").exists()

            # 7. Listing alpha runs ONLY alpha_list and returns safe ASCII handles (H5).
            status, payload = send_raw_request(
                host, port, "GET", "/pickers/alpha/items", valid_auth
            )
            assert status == 200
            assert (markers / "alpha_list").exists()
            assert not (markers / "beta_list").exists()
            items = payload["items"]
            assert isinstance(items, list) and len(items) == 4
            assert [it["id"] for it in items] == ["i0", "i1", "i2", "i3"]

            # 8. Unknown handle on listed picker runs nothing (403).
            status, _ = send_raw_request(
                host,
                port,
                "POST",
                "/pickers/alpha/run",
                {**valid_auth, "Content-Type": "application/json"},
                json.dumps({"id": "win-1"}).encode("utf-8"),
            )
            assert status == 403
            assert not (markers / "alpha_run").exists()

            # 9. Metacharacter ID (i1) and bidi ID (i2) map back to exact original IDs via argv, no shell.
            meta_id = f"bad;touch {markers / 'pwn'}"
            status, _ = send_raw_request(
                host,
                port,
                "POST",
                "/pickers/alpha/run",
                {**valid_auth, "Content-Type": "application/json"},
                json.dumps({"id": "i1"}).encode("utf-8"),
            )
            assert status == 200
            assert not (markers / "pwn").exists()
            assert json.loads((markers / "alpha_run").read_text()) == ["--id", meta_id]

            status, _ = send_raw_request(
                host,
                port,
                "POST",
                "/pickers/alpha/run",
                {**valid_auth, "Content-Type": "application/json"},
                json.dumps({"id": "i2"}).encode("utf-8"),
            )
            assert status == 200
            assert json.loads((markers / "alpha_run").read_text()) == [
                "--id",
                "a\u202eb",
            ]

            # 10. Descendant holding stdout open is killed within timeout (H4).
            t0 = time.monotonic()
            status, _ = send_raw_request(
                host, port, "GET", "/pickers/linger/items", valid_auth
            )
            elapsed = time.monotonic() - t0
            assert status == 500
            assert elapsed < 4.0, f"linger command hung for {elapsed:.2f}s"

            # 11. Failed refresh clears previous authorized handles (M1 fail closed).
            (markers / "fail_alpha").write_text("1")
            status, _ = send_raw_request(
                host, port, "GET", "/pickers/alpha/items", valid_auth
            )
            assert status == 500
            status, _ = send_raw_request(
                host,
                port,
                "POST",
                "/pickers/alpha/run",
                {**valid_auth, "Content-Type": "application/json"},
                json.dumps({"id": "i0"}).encode("utf-8"),
            )
            assert status == 403
            (markers / "fail_alpha").unlink()
        finally:
            proc.terminate()
            proc.wait(timeout=5)

        # 12. Systemd socket activation (LISTEN_FDS=1 on fd 3), FD_CLOEXEC (M4),
        #     idle exit, and persisted handle reactivation (H2).
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.bind(("127.0.0.1", 0))
        sock.listen(5)
        sock_port = sock.getsockname()[1]

        def pass_fd3() -> None:
            if sock.fileno() != 3:
                os.dup2(sock.fileno(), 3)
            os.set_inheritable(3, True)
            os.environ["LISTEN_PID"] = str(os.getpid())
            os.environ["LISTEN_FDS"] = "1"

        sa_ready = root / "sa_ready.json"
        sa_proc = subprocess.Popen(
            [
                helper_bin,
                "serve",
                "--config",
                str(config_file),
                "--token-file",
                str(token_file),
                "--state-file",
                str(state_file),
                "--idle-timeout",
                "0.4",
                "--ready-file",
                str(sa_ready),
            ],
            close_fds=False,
            preexec_fn=pass_fd3,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            sa_host, actual_port = wait_for_ready(sa_ready, sa_proc)
            assert actual_port == sock_port
            status, _ = send_raw_request(
                sa_host,
                actual_port,
                "GET",
                "/pickers/beta/items",
                {
                    "Host": f"{sa_host}:{actual_port}",
                    "Authorization": f"Bearer {token}",
                },
            )
            assert status == 200
            beta_meta = json.loads((markers / "beta_list").read_text())
            assert beta_meta["fd3_open"] is False, "fd 3 leaked into provider child!"
            assert beta_meta["listen_fds"] is None, (
                "LISTEN_FDS leaked into provider child!"
            )

            # Wait for helper to exit due to idle timeout.
            rc = sa_proc.wait(timeout=5)
            assert rc == 0, f"expected clean idle exit 0, got {rc}"
        finally:
            if sa_proc.poll() is None:
                sa_proc.terminate()
                sa_proc.wait(timeout=5)

        # Reactivate a fresh helper on the same socket + state-file and run "i0" WITHOUT re-listing (H2).
        sa_ready2 = root / "sa_ready2.json"
        sa_proc2 = subprocess.Popen(
            [
                helper_bin,
                "serve",
                "--config",
                str(config_file),
                "--token-file",
                str(token_file),
                "--state-file",
                str(state_file),
                "--idle-timeout",
                "0.4",
                "--ready-file",
                str(sa_ready2),
            ],
            close_fds=False,
            preexec_fn=pass_fd3,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        sock.close()
        try:
            sa_host2, actual_port2 = wait_for_ready(sa_ready2, sa_proc2)
            status, _ = send_raw_request(
                sa_host2,
                actual_port2,
                "POST",
                "/pickers/beta/run",
                {
                    "Host": f"{sa_host2}:{actual_port2}",
                    "Authorization": f"Bearer {token}",
                    "Content-Type": "application/json",
                },
                json.dumps({"id": "i0"}).encode("utf-8"),
            )
            assert status == 200, (
                f"persisted handle failed after idle restart: {status}"
            )
            assert (markers / "beta_run").read_text().strip() == "b1"
            assert sa_proc2.wait(timeout=5) == 0
        finally:
            if sa_proc2.poll() is None:
                sa_proc2.terminate()
                sa_proc2.wait(timeout=5)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: test_helper.py <helper-bin>")
    run_tests(sys.argv[1])
