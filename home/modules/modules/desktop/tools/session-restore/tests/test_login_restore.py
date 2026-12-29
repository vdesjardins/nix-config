"""Login restore regressions across checkpointing, matching and Niri placement."""

import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from desktop_session_restore.backend import CompositorEvent
from desktop_session_restore.config import Config
from desktop_session_restore.daemon import SessionRestoreDaemon
from desktop_session_restore.models import AppExitSnapshot
from desktop_session_restore.niri import NiriBackend
from desktop_session_restore.store import SessionStore
from test_daemon import FakeBackend, _win
from test_niri import FakeNiri


class LoginRestoreTests(unittest.TestCase):
    def test_restores_active_window_in_stacked_column(self):
        saved = FakeNiri({"OUT": ["1", "9"]}, "OUT")
        saved_ws = saved.ws_id("OUT", "9")
        saved.add_window(1, saved_ws)
        saved.add_window(2, saved_ws)
        saved.add_window(3, saved_ws, column_idx=2)
        saved.active_window_by_ws[saved_ws] = 3
        saved.focused_workspaces = [saved_ws]
        saved.focused_window_id = 3

        live = FakeNiri({"OUT": ["1", "9"]}, "OUT")
        live_ws = live.ws_id("OUT", "9")
        for wid in (11, 12, 13):
            live.add_window(wid, live_ws)
        live.focused_workspaces = [live_ws]
        live.focused_window_id = 11

        def backend_for(niri, offset):
            def run(cmd):
                result = niri.run(cmd)
                if cmd[1:] != ["msg", "-j", "windows"]:
                    return result
                windows = json.loads(result)
                for win in windows:
                    index = win["id"] - offset
                    win["app_id"] = "obsidian" if index == 1 else "firefox"
                    win["title"] = str(index)
                return json.dumps(windows)

            return NiriBackend(run_fn=run, request_fn=niri.request)

        with tempfile.TemporaryDirectory() as tmp:
            store = SessionStore(Path(tmp), "niri")
            config = Config()
            old = SessionRestoreDaemon(
                backend_for(saved, 0), store, config, inspect_launch_fn=lambda _: None
            )
            old.capture_and_save_checkpoint(force=True)
            daemon = SessionRestoreDaemon(
                backend_for(live, 10), store, config, notify_fn=lambda _: False
            )
            report = daemon.run_login_restore()

        self.assertEqual(report.restored_count, 3)
        self.assertEqual(live.ws_columns(live_ws), [[11], [12, 13]])
        self.assertEqual(live.focused_window_id, 13)

    def test_portal_picker_stays_on_current_workspace(self):
        portal = "xdg-desktop-portal-gtk"
        backend = FakeBackend(windows=[_win(10, "firefox", "Browser", ws="1")])
        with tempfile.TemporaryDirectory() as tmp:
            store = SessionStore(Path(tmp), "niri")
            daemon = SessionRestoreDaemon(
                backend, store, Config(), clock_fn=lambda: 100
            )
            daemon.capture_and_save_checkpoint()
            store.save_app_exit_snapshot(
                AppExitSnapshot(
                    app_id=portal,
                    topology_key="Virtual-1+Virtual-2",
                    timestamp=99,
                    windows=[_win(1, portal, "File Upload", ws="9")],
                )
            )
            picker = _win(11, portal, "File Upload", ws="1")
            backend.windows.append(picker)
            with patch.object(daemon, "_schedule_app_restart_replace") as schedule:
                daemon.handle_event(
                    CompositorEvent(kind="window_opened", app_id=portal)
                )
                daemon.stop()
                schedule.assert_not_called()
            self.assertEqual(picker.workspace_name, "1")
            snap = daemon.capture_and_save_checkpoint()
            self.assertEqual([win.app_id for win in snap.windows], ["firefox"])

    def test_steam_updater_does_not_satisfy_login_restore(self):
        now = 0.0
        backend = FakeBackend(windows=[_win(1, "steam", "Steam", ws="5")])

        def launch(_):
            backend.windows = [
                _win(11, "steam", "Steam – Verifying installation", ws="1")
            ]
            return 100

        def sleep(duration):
            nonlocal now
            now += duration
            if now >= 1:
                backend.windows = [_win(12, "steam", "Steam", ws="1")]

        with tempfile.TemporaryDirectory() as tmp:
            daemon = SessionRestoreDaemon(
                backend,
                SessionStore(Path(tmp), "niri"),
                Config(),
                launch_fn=launch,
                sleep_fn=sleep,
                clock_fn=lambda: now,
                notify_fn=lambda _: False,
            )
            daemon.capture_and_save_checkpoint(force=True)
            backend.windows = []
            report = daemon.run_login_restore()

        self.assertEqual(report.restored_count, 1)
        self.assertEqual(backend.placed, [(12, "Virtual-1", "5")])
