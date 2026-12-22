"""Durable Firefox window identity through the companion extension.

The extension stores a UUID on each window. To find which compositor window
carries which UUID, each window briefly gets a random title prefix that is read
back from the compositor. Matching is fail-closed: it never guesses.
"""

from __future__ import annotations

import json
import logging
import secrets
import socket
import time
from collections import Counter
from collections.abc import Callable, Sequence
from pathlib import Path
from types import TracebackType
from typing import Any

from .backend import CompositorBackend, IdentityProvider
from .firefox_host import socket_dir
from .launcher import BROWSER_APPS
from .models import WindowState

logger = logging.getLogger(__name__)

LABEL_WAIT_SECONDS = 3.0
POLL_SECONDS = 0.25
# Windows the extension cannot see (private ones) are not re-probed at once:
# labelling emits title events, which would otherwise schedule probes forever.
UNIDENTIFIED_RETRY_SECONDS = 60.0


class _HostClient:
    def __init__(self, path: Path) -> None:
        self._sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self._sock.settimeout(8.0)
        try:
            self._sock.connect(str(path))
        except OSError:
            self._sock.close()
            raise
        self._stream = self._sock.makefile("rwb")

    def request(self, payload: dict[str, Any]) -> dict[str, Any]:
        self._stream.write(json.dumps(payload).encode("utf-8") + b"\n")
        self._stream.flush()
        line = self._stream.readline()
        reply = json.loads(line) if line else None
        if not isinstance(reply, dict) or not reply.get("ok"):
            raise OSError(f"Firefox host request failed: {reply}")
        return reply

    def close(self) -> None:
        for closeable in (self._stream, self._sock):
            try:
                closeable.close()
            except OSError:
                pass


class _Hosts:
    """Connections to every running Firefox host, in a stable order."""

    def __init__(self, directory: Path | None) -> None:
        self._directory = directory
        self.clients: list[_HostClient] = []

    def __enter__(self) -> _Hosts:
        if self._directory is not None:
            for path in sorted(self._directory.glob("*.sock")):
                try:
                    self.clients.append(_HostClient(path))
                except OSError:
                    logger.debug("Ignoring stale Firefox host socket %s", path)
        return self

    def __exit__(
        self,
        exc_type: type[BaseException] | None,
        exc: BaseException | None,
        tb: TracebackType | None,
    ) -> None:
        for client in self.clients:
            client.close()

    def list_windows(self, *, enroll: bool) -> list[tuple[int, int, str | None]]:
        """Return (client index, extension window id, uuid) for every window."""
        result: list[tuple[int, int, str | None]] = []
        for index, client in enumerate(self.clients):
            reply = client.request({"op": "list", "enroll": enroll})
            for window in reply.get("windows", []):
                value = window.get("uuid")
                result.append((index, int(window["id"]), str(value) if value else None))
        return result


class FirefoxIdentityProvider(IdentityProvider):
    def __init__(
        self,
        *,
        match_timeout_seconds: float = 15.0,
        directory: Path | None = None,
        sleep_fn: Callable[[float], None] = time.sleep,
        clock_fn: Callable[[], float] = time.monotonic,
    ) -> None:
        self._directory = directory if directory is not None else socket_dir()
        self._match_timeout = match_timeout_seconds
        self._sleep = sleep_fn
        self._clock = clock_fn
        # (window_id, pid) -> (uuid or None, time it was learned)
        self._cache: dict[tuple[int | str, int | None], tuple[str | None, float]] = {}

    def handles_app(self, app_id: str) -> bool:
        return app_id.lower() in BROWSER_APPS

    def capture_identities(
        self,
        backend: CompositorBackend,
        windows: list[WindowState],
    ) -> dict[int | str, str]:
        now = self._clock()
        keys = {(w.window_id, w.pid) for w in windows}
        self._cache = {
            key: (value, learned)
            for key, (value, learned) in self._cache.items()
            if key in keys and (value or now - learned < UNIDENTIFIED_RETRY_SECONDS)
        }
        if keys - self._cache.keys():
            with _Hosts(self._directory) as hosts:
                if hosts.clients:
                    listed = hosts.list_windows(enroll=True)
                    found = self._label_and_join(backend, hosts, listed)
                    counts = Counter(uuid for _, _, uuid in listed if uuid)
                    for window in windows:
                        value = found.get(window.window_id)
                        if value and counts[value] != 1:
                            value = None
                        self._cache[(window.window_id, window.pid)] = (value, now)

        result: dict[int | str, str] = {}
        for window in windows:
            value, _ = self._cache.get((window.window_id, window.pid), (None, now))
            if value:
                result[window.window_id] = value
        return result

    def match_windows(
        self,
        backend: CompositorBackend,
        saved: list[WindowState],
        live: list[WindowState],
    ) -> tuple[dict[int | str, WindowState], list[tuple[WindowState, str]]]:
        enrolled = [w for w in saved if w.identity_token]
        failures = [(w, "identity_not_enrolled") for w in saved if not w.identity_token]
        if not enrolled:
            return {}, failures

        def refuse(
            reason: str,
        ) -> tuple[dict[int | str, WindowState], list[tuple[WindowState, str]]]:
            logger.warning("Refusing Firefox placement: %s", reason)
            return {}, failures + [(w, reason) for w in enrolled]

        wanted = {w.identity_token: w for w in enrolled}
        if len(wanted) != len(enrolled):
            return refuse("identity_duplicate_saved")

        deadline = self._clock() + self._match_timeout
        reason = "identity_unavailable"
        while True:
            try:
                with _Hosts(self._directory) as hosts:
                    if hosts.clients:
                        listed = hosts.list_windows(enroll=False)
                        counts = Counter(uuid for _, _, uuid in listed if uuid)
                        if any(n > 1 for n in counts.values()):
                            return refuse("identity_duplicate")
                        if all(counts[token] == 1 for token in wanted):
                            found = self._label_and_join(backend, hosts, listed)
                            matched = {
                                window_id: wanted[uuid]
                                for window_id, uuid in found.items()
                                if uuid in wanted
                            }
                            if len(matched) == len(wanted):
                                return matched, failures
                            reason = "identity_unconfirmed"
                        else:
                            reason = "identity_missing"
            except (OSError, ValueError) as exc:
                logger.debug("Firefox identity probe failed: %s", exc)
                reason = "identity_unavailable"
            if self._clock() >= deadline:
                return refuse(reason)
            self._sleep(POLL_SECONDS)

    def _label_and_join(
        self,
        backend: CompositorBackend,
        hosts: _Hosts,
        listed: Sequence[tuple[int, int, str | None]],
    ) -> dict[int | str, str]:
        """Map compositor window id to uuid; labels are always cleared."""
        labels: dict[str, str] = {}
        per_client: dict[int, dict[str, str]] = {}
        for client, window_id, uuid in listed:
            if not uuid:
                continue
            # A fresh label per probe means a leftover title cannot match.
            label = f"[dsr:{secrets.token_hex(8)}] "
            labels[label] = uuid
            per_client.setdefault(client, {})[str(window_id)] = label
        if not labels:
            return {}

        seen: dict[str, list[int | str]] = {}
        try:
            for client, assigned in per_client.items():
                hosts.clients[client].request({"op": "label", "labels": assigned})
            deadline = self._clock() + LABEL_WAIT_SECONDS
            while True:
                seen = {}
                for window in backend.get_windows():
                    if not self.handles_app(window.app_id):
                        continue
                    for label in labels:
                        if window.title.startswith(label):
                            seen.setdefault(label, []).append(window.window_id)
                if len(seen) == len(labels) or self._clock() >= deadline:
                    break
                self._sleep(POLL_SECONDS)
        finally:
            for client in per_client:
                try:
                    hosts.clients[client].request({"op": "clear"})
                except (OSError, ValueError) as exc:
                    logger.warning("Failed clearing Firefox title labels: %s", exc)

        # Re-read so a window that vanished during the probe is never returned.
        alive = {w.window_id for w in backend.get_windows()}
        return {
            ids[0]: labels[label]
            for label, ids in seen.items()
            if len(ids) == 1 and ids[0] in alive
        }
