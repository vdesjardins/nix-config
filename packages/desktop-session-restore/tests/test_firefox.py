"""Firefox identity tests: real host process and socket, fake extension and compositor."""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

import desktop_session_restore
from desktop_session_restore.config import Config
from desktop_session_restore.firefox import FirefoxIdentityProvider
from desktop_session_restore.firefox_host import read_message, write_message
from desktop_session_restore.matching import match_app_windows
from desktop_session_restore.models import WindowState

PACKAGE_ROOT = Path(desktop_session_restore.__file__).resolve().parent.parent
HOST = "import sys; from desktop_session_restore.firefox_host import main; sys.exit(main())"


def window(wid: int, *, token: str | None = None, pid: int = 100) -> WindowState:
    return WindowState(
        window_id=wid,
        app_id="firefox",
        title="Shared",
        output="Virtual-1",
        workspace_name="W1",
        workspace_idx=1,
        pid=pid,
        identity_token=token,
    )


class FakeFirefox:
    """A running host plus the extension behaviour on its stdio."""

    def __init__(self, runtime: str, values: dict[int, str | None]) -> None:
        # extension window id -> stored uuid; compositor id is 10 + that id
        self.values = values
        self.labels: dict[int, str] = {}
        self.label_requests = 0
        self.show_labels = True
        self.proc = subprocess.Popen(
            [sys.executable, "-c", HOST],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            env={
                **os.environ,
                "XDG_RUNTIME_DIR": runtime,
                "PYTHONPATH": str(PACKAGE_ROOT),
            },
        )
        self.directory = Path(runtime) / "desktop-session-restore" / "firefox"
        self._thread = threading.Thread(target=self._serve, daemon=True)
        self._thread.start()
        deadline = time.monotonic() + 5
        while not list(self.directory.glob("*.sock")):
            assert time.monotonic() < deadline, "host socket never appeared"
            time.sleep(0.01)

    def _serve(self) -> None:
        assert self.proc.stdin and self.proc.stdout
        while (message := read_message(self.proc.stdout)) is not None:
            reply = {"id": message["id"], "ok": True}
            if message["op"] == "list":
                if message["enroll"]:
                    for wid, value in self.values.items():
                        self.values[wid] = value or f"minted-{wid}"
                reply["windows"] = [
                    {"id": wid, "uuid": value} for wid, value in self.values.items()
                ]
            elif message["op"] == "label":
                self.label_requests += 1
                self.labels = {int(k): v for k, v in message["labels"].items()}
            elif message["op"] == "clear":
                self.labels = {}
            write_message(self.proc.stdin, reply)

    def stop(self) -> None:
        assert self.proc.stdin and self.proc.stdout
        self.proc.stdin.close()
        self.proc.wait(timeout=5)
        self._thread.join(timeout=5)
        self.proc.stdout.close()


class FakeBackend:
    def __init__(self, firefox: FakeFirefox) -> None:
        self.firefox = firefox

    def get_windows(self) -> list[WindowState]:
        windows = []
        for wid in self.firefox.values:
            live = window(10 + wid)
            if self.firefox.show_labels:
                live.title = self.firefox.labels.get(wid, "") + live.title
            windows.append(live)
        return windows


class FirefoxIdentityTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.now = 0.0

    def start(self, values: dict[int, str | None]):
        firefox = FakeFirefox(self.tmp.name, values)
        self.addCleanup(firefox.stop)
        provider = FirefoxIdentityProvider(
            directory=firefox.directory,
            match_timeout_seconds=2.0,
            sleep_fn=self.sleep,
            clock_fn=lambda: self.now,
        )
        return firefox, FakeBackend(firefox), provider

    def sleep(self, seconds: float) -> None:
        self.now += seconds

    def test_capture_enrolls_clears_labels_and_probes_once(self) -> None:
        firefox, backend, provider = self.start({1: None, 2: "kept"})
        for _ in range(2):
            tokens = provider.capture_identities(backend, backend.get_windows())
            self.assertEqual(tokens, {11: "minted-1", 12: "kept"})
        self.assertEqual(firefox.label_requests, 1)
        self.assertEqual(firefox.labels, {})

    def test_unidentified_window_is_not_reprobed_immediately(self) -> None:
        firefox, backend, provider = self.start({1: "a"})
        windows = [*backend.get_windows(), window(99)]
        provider.capture_identities(backend, windows)
        provider.capture_identities(backend, windows)
        self.assertEqual(firefox.label_requests, 1)
        self.now += 61
        provider.capture_identities(backend, windows)
        self.assertEqual(firefox.label_requests, 2)

    def test_capture_withholds_duplicated_values(self) -> None:
        _, backend, provider = self.start({1: "same", 2: "same"})
        self.assertEqual(
            provider.capture_identities(backend, backend.get_windows()), {}
        )

    def test_match_follows_value_not_order_or_title(self) -> None:
        firefox, backend, provider = self.start({1: "right", 2: "left"})
        saved = [window(1, token="left"), window(2, token="right")]
        matched, failures = provider.match_windows(
            backend, saved, backend.get_windows()
        )
        self.assertEqual(
            {wid: w.identity_token for wid, w in matched.items()},
            {11: "right", 12: "left"},
        )
        self.assertEqual(failures, [])
        self.assertEqual(firefox.labels, {})

    def refused(self, values, saved_tokens, reason, *, show_labels=True) -> FakeFirefox:
        firefox, backend, provider = self.start(values)
        firefox.show_labels = show_labels
        saved = [window(i, token=t) for i, t in enumerate(saved_tokens, start=1)]
        matched, failures = provider.match_windows(
            backend, saved, backend.get_windows()
        )
        self.assertEqual(matched, {})
        self.assertEqual({r for _, r in failures}, {reason})
        self.assertEqual(len(failures), len(saved))
        self.assertEqual(firefox.labels, {})
        # Refusal must never mint a replacement value.
        self.assertEqual(firefox.values, values)
        return firefox

    def test_refuses_whole_set_on_missing_value(self) -> None:
        self.refused({1: "a", 2: None}, ["a", "b"], "identity_missing")

    def test_refuses_duplicate_live_values(self) -> None:
        self.refused({1: "a", 2: "a"}, ["a", "b"], "identity_duplicate")

    def test_refuses_duplicate_saved_values(self) -> None:
        self.refused({1: "a"}, ["a", "a"], "identity_duplicate_saved")

    def test_refuses_stale_value(self) -> None:
        self.refused({1: "a", 2: "new"}, ["a", "old"], "identity_missing")

    def test_refuses_when_label_never_reaches_compositor(self) -> None:
        self.refused({1: "a"}, ["a"], "identity_unconfirmed", show_labels=False)

    def test_refuses_without_a_host(self) -> None:
        provider = FirefoxIdentityProvider(
            directory=Path(self.tmp.name) / "absent",
            match_timeout_seconds=1.0,
            sleep_fn=self.sleep,
            clock_fn=lambda: self.now,
        )
        matched, failures = provider.match_windows(None, [window(1, token="a")], [])
        self.assertEqual(matched, {})
        self.assertEqual(failures[0][1], "identity_unavailable")

    def test_waits_for_late_window(self) -> None:
        firefox, backend, provider = self.start({1: "a"})

        def arrive(seconds: float) -> None:
            self.now += seconds
            firefox.values[2] = "b"

        provider._sleep = arrive
        saved = [window(1, token="a"), window(2, token="b")]
        matched, failures = provider.match_windows(backend, saved, [])
        self.assertEqual(sorted(matched), [11, 12])
        self.assertEqual(failures, [])

    def test_unenrolled_saved_window_is_skipped_without_blocking_others(self) -> None:
        _, backend, provider = self.start({1: "a"})
        result = match_app_windows(
            "firefox",
            [window(1, token="a"), window(2)],
            backend.get_windows(),
            backend=backend,
            identity_providers=[provider],
        )
        self.assertEqual(sorted(result.matched), [11])
        self.assertEqual([r for _, r in result.failures], ["identity_not_enrolled"])

    def test_disabled_by_default(self) -> None:
        self.assertFalse(Config.from_dict({}).firefox_identity)
        self.assertTrue(Config.from_dict({"firefoxIdentity": True}).firefox_identity)


if __name__ == "__main__":
    unittest.main()
