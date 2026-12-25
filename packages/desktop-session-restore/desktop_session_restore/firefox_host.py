"""Firefox native messaging host: relay between the extension and local clients.

Firefox owns this process. Clients (daemon or CLI) reach it through a private
Unix socket, one at a time, using newline-delimited JSON.
"""

from __future__ import annotations

import contextlib
import json
import os
import queue
import socket
import struct
import sys
import threading
from pathlib import Path
from typing import Any, BinaryIO

REPLY_TIMEOUT_SECONDS = 5.0
CLIENT_IDLE_TIMEOUT_SECONDS = 10.0
MAX_MESSAGE_BYTES = 1024 * 1024


def socket_dir() -> Path | None:
    runtime = os.environ.get("XDG_RUNTIME_DIR")
    if not runtime:
        return None
    return Path(runtime) / "desktop-session-restore" / "firefox"


def read_message(stream: BinaryIO) -> dict[str, Any] | None:
    header = stream.read(4)
    if len(header) < 4:
        return None
    (length,) = struct.unpack("=I", header)
    if length > MAX_MESSAGE_BYTES:
        return None
    body = stream.read(length)
    if len(body) < length:
        return None
    message = json.loads(body)
    return message if isinstance(message, dict) else {}


def write_message(stream: BinaryIO, message: dict[str, Any]) -> None:
    body = json.dumps(message).encode("utf-8")
    stream.write(struct.pack("=I", len(body)) + body)
    stream.flush()


class Relay:
    def __init__(self, to_extension: BinaryIO) -> None:
        self._out = to_extension
        self._replies: queue.Queue[dict[str, Any]] = queue.Queue()
        self._next_id = 0

    def deliver(self, message: dict[str, Any]) -> None:
        self._replies.put(message)

    def request(
        self, payload: dict[str, Any], timeout: float = REPLY_TIMEOUT_SECONDS
    ) -> dict[str, Any]:
        self._next_id += 1
        request_id = self._next_id
        write_message(self._out, {**payload, "id": request_id})
        while True:
            try:
                reply = self._replies.get(timeout=timeout)
            except queue.Empty:
                return {"ok": False, "error": "extension_timeout"}
            if reply.get("id") == request_id:
                return reply

    def serve_client(self, conn: socket.socket) -> None:
        conn.settimeout(CLIENT_IDLE_TIMEOUT_SECONDS)
        labelled = False
        try:
            with conn, conn.makefile("rwb") as stream:
                for line in stream:
                    payload = json.loads(line)
                    if not isinstance(payload, dict):
                        break
                    labelled = labelled or payload.get("op") == "label"
                    reply = self.request(payload)
                    if payload.get("op") == "clear" and reply.get("ok"):
                        labelled = False
                    stream.write(json.dumps(reply).encode("utf-8") + b"\n")
                    stream.flush()
        except (OSError, ValueError):
            pass
        finally:
            # A client that died mid-probe must not leave labels behind.
            if labelled:
                with contextlib.suppress(OSError):
                    self.request({"op": "clear"})


def _listen(path: Path) -> socket.socket:
    for directory in (path.parent.parent, path.parent):
        directory.mkdir(mode=0o700, exist_ok=True)
        info = directory.lstat()
        if info.st_uid != os.getuid() or directory.is_symlink():
            raise PermissionError(f"Refusing unsafe socket directory: {directory}")
        directory.chmod(0o700)
    # Publish the socket atomically after listen() so clients scanning *.sock
    # never race a bound-but-unlistening socket and hit ECONNREFUSED.
    staging = path.with_name(f".{path.name}.tmp")
    staging.unlink(missing_ok=True)
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        server.bind(str(staging))
        server.listen()
        os.replace(staging, path)
    except BaseException:
        server.close()
        staging.unlink(missing_ok=True)
        raise
    return server


def main() -> int:
    directory = socket_dir()
    if directory is None:
        print("XDG_RUNTIME_DIR is not set", file=sys.stderr)
        return 1

    path = directory / f"{os.getpid()}.sock"
    server = _listen(path)
    relay = Relay(sys.stdout.buffer)

    def accept_loop() -> None:
        while True:
            try:
                conn, _ = server.accept()
            except OSError:
                return
            relay.serve_client(conn)

    threading.Thread(target=accept_loop, daemon=True).start()
    try:
        while (message := read_message(sys.stdin.buffer)) is not None:
            relay.deliver(message)
    finally:
        path.unlink(missing_ok=True)
        server.close()
    return 0
