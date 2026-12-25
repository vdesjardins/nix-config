"""Unit tests for SessionRestoreDaemon state machine, checkpoints, and restore policies."""

from __future__ import annotations

import tempfile
import time
import unittest
from pathlib import Path

from desktop_session_restore.backend import CompositorBackend, CompositorEvent
from desktop_session_restore.config import Config
from desktop_session_restore.daemon import SessionRestoreDaemon
from desktop_session_restore.models import (
    LaunchSpec,
    OutputInfo,
    Snapshot,
    WindowState,
    WorkspaceState,
    compute_topology_key,
)
from desktop_session_restore.store import SessionStore


class FakeBackend(CompositorBackend):
    name = "niri"

    def __init__(
        self,
        instance: str = "niri:boot1:sock1",
        outputs: list[OutputInfo] | None = None,
        workspaces: list[WorkspaceState] | None = None,
        windows: list[WindowState] | None = None,
    ) -> None:
        self._instance = instance
        self.outputs = outputs or [
            OutputInfo(
                name="Virtual-1", x=0, y=0, width=1280, height=800, is_focused=True
            ),
            OutputInfo(name="Virtual-2", x=1280, y=0, width=1280, height=800),
        ]
        self.workspaces = workspaces or [
            WorkspaceState(
                id=1,
                idx=1,
                output="Virtual-1",
                name="W1",
                is_active=True,
                is_focused=True,
            ),
            WorkspaceState(
                id=2,
                idx=2,
                output="Virtual-1",
                name="W2",
                is_active=False,
                is_focused=False,
            ),
            WorkspaceState(
                id=3,
                idx=1,
                output="Virtual-2",
                name="W3",
                is_active=True,
                is_focused=False,
            ),
        ]
        self.windows = list(windows or [])
        self.placed: list[tuple[int | str, str, str]] = []
        self.layouts_applied: list[tuple[str, str, list[int | str]]] = []
        self.focus_restored: list[tuple[dict[str, str], str | None, str | None]] = []

    def instance_id(self) -> str:
        return self._instance

    def get_outputs(self) -> list[OutputInfo]:
        return list(self.outputs)

    def get_workspaces(self) -> list[WorkspaceState]:
        return list(self.workspaces)

    def get_windows(self) -> list[WindowState]:
        return list(self.windows)

    def capture_snapshot(self) -> Snapshot:
        focused = next((w for w in self.workspaces if w.is_focused), None)
        return Snapshot(
            compositor=self.name,
            topology_key=compute_topology_key(self.outputs),
            timestamp=100.0,
            outputs=list(self.outputs),
            workspaces=list(self.workspaces),
            windows=[WindowState.from_dict(w.to_dict()) for w in self.windows],
            focused_output=focused.output if focused else None,
            focused_workspace=focused.reference if focused else None,
        )

    def iter_events(self):
        return iter(())

    def ensure_workspaces(self, workspaces, output_map):
        pass

    def apply_window_placement(
        self, live_window_id, target, target_output, target_workspace
    ):
        self.placed.append((live_window_id, target_output, target_workspace))
        for w in self.windows:
            if w.window_id == live_window_id:
                w.output = target_output
                w.workspace_name = target_workspace

    def apply_workspace_layout(self, target_output, target_workspace, placements):
        self.layouts_applied.append(
            (target_output, target_workspace, [wid for wid, _ in placements])
        )

    def restore_focus(
        self, active_workspaces_by_output, focused_output, focused_workspace
    ):
        self.focus_restored.append(
            (dict(active_workspaces_by_output), focused_output, focused_workspace)
        )


def _win(
    wid: int,
    app_id: str,
    title: str,
    output: str = "Virtual-1",
    ws: str = "W1",
    col: int = 1,
    width: float = 600.0,
    pid: int | None = None,
) -> WindowState:
    return WindowState(
        window_id=wid,
        app_id=app_id,
        title=title,
        output=output,
        workspace_name=ws,
        workspace_idx=1,
        column_idx=col,
        row_idx=1,
        tile_width=width,
        pid=pid,
        launch=LaunchSpec(kind="generic", argv=[app_id]),
    )


class TestDaemon(unittest.TestCase):
    def test_single_window_close_vs_full_app_exit_snapshot(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            backend = FakeBackend(
                windows=[
                    _win(1, "foot", "term-1", "Virtual-1", "W1", col=1),
                    _win(2, "foot", "term-2", "Virtual-1", "W1", col=2),
                    _win(3, "alacritty", "ala-1", "Virtual-2", "W3", col=1),
                ]
            )
            cfg = Config(state_dir=Path(tmp), debounce_seconds=0.05)
            store = SessionStore(Path(tmp), "niri")
            daemon = SessionRestoreDaemon(backend, store, cfg)

            # Initial capture
            daemon.capture_and_save_checkpoint()
            cp = store.get_checkpoint("Virtual-1+Virtual-2")
            self.assertEqual(len(cp.windows), 3)

            # Single-window close of foot (1 of 2): immediate checkpoint update (no zombie),
            # and NO full-app pre-exit snapshot created.
            backend.windows = [w for w in backend.windows if w.window_id != 2]
            daemon.handle_event(CompositorEvent(kind="window_closed", window_id=2))
            cp = store.get_checkpoint("Virtual-1+Virtual-2")
            self.assertEqual(len(cp.windows), 2)
            self.assertIsNone(store.get_app_exit_snapshot("foot"))

            # Full-app exit of foot (last window closes): immediate checkpoint update
            # removes foot (no zombie), AND preserves per-app pre-exit snapshot!
            backend.windows = [w for w in backend.windows if w.window_id != 1]
            daemon.handle_event(CompositorEvent(kind="window_closed", window_id=1))
            cp = store.get_checkpoint("Virtual-1+Virtual-2")
            self.assertEqual([w.app_id for w in cp.windows], ["alacritty"])
            app_snap = store.get_app_exit_snapshot("foot")
            self.assertIsNotNone(app_snap)
            self.assertEqual(len(app_snap.windows), 1)
            self.assertEqual(app_snap.windows[0].title, "term-1")

            # App restarts in-session: auto-replaced to its saved output/workspace!
            backend.windows.append(_win(99, "foot", "term-1", "Virtual-2", "W3", col=2))
            report = daemon.handle_app_restart("foot")
            self.assertIsNotNone(report)
            self.assertEqual(report.mode, "app_restart")
            self.assertEqual(report.restored_count, 1)
            self.assertIn((99, "Virtual-1", "W1"), backend.placed)
            # Pre-exit snapshot is cleared after handling
            self.assertIsNone(store.get_app_exit_snapshot("foot"))

    def test_windows_closed_by_shutdown_keep_the_checkpoint(self) -> None:
        backend = FakeBackend(windows=[_win(1, "firefox", "A"), _win(2, "foot", "B")])
        stopping = False
        with tempfile.TemporaryDirectory() as tmp:
            store = SessionStore(Path(tmp), "niri")
            daemon = SessionRestoreDaemon(
                backend,
                store,
                Config(state_dir=Path(tmp)),
                inspect_launch_fn=lambda _: LaunchSpec(),
                shutting_down_fn=lambda: stopping,
            )
            saved = daemon.capture_and_save_checkpoint()
            stopping = True
            backend.windows.clear()
            daemon.handle_event(CompositorEvent(kind="window_closed", window_id=1))

            checkpoint = store.get_checkpoint(saved.topology_key)
            self.assertEqual(len(checkpoint.windows), 2)
            self.assertIsNone(store.get_app_exit_snapshot("firefox"))

    def test_debounced_layout_checkpoint(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            backend = FakeBackend(windows=[_win(1, "foot", "term-1", width=500.0)])
            cfg = Config(state_dir=Path(tmp), debounce_seconds=0.08)
            store = SessionStore(Path(tmp), "niri")
            daemon = SessionRestoreDaemon(backend, store, cfg)
            daemon.capture_and_save_checkpoint()

            # Mutate width and fire rapid layout events
            backend.windows[0].tile_width = 750.0
            daemon.handle_event(CompositorEvent(kind="layout_changed"))
            daemon.handle_event(CompositorEvent(kind="layout_changed"))
            time.sleep(0.2)
            daemon.stop()

            cp = store.get_checkpoint("Virtual-1+Virtual-2")
            self.assertEqual(cp.windows[0].tile_width, 750.0)

    def test_login_restore_already_open_no_duplicate_and_missing_output_fallback(
        self,
    ) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            # Save two-output checkpoint
            store = SessionStore(Path(tmp), "niri")
            pre_backend = FakeBackend(
                instance="niri:boot1:sock1",
                windows=[
                    _win(1, "foot", "term-a", "Virtual-1", "W1", col=1, width=680.0),
                    _win(
                        2, "alacritty", "ala-b", "Virtual-2", "W3", col=1, width=900.0
                    ),
                ],
            )
            cfg = Config(state_dir=Path(tmp), launch_timeout_seconds=1.0)
            SessionRestoreDaemon(pre_backend, store, cfg).capture_and_save_checkpoint()

            # Reboot with ONLY Virtual-1 connected and `foot` already autostarted!
            post_backend = FakeBackend(
                instance="niri:boot2:sock2",
                outputs=[
                    OutputInfo(
                        name="Virtual-1",
                        x=0,
                        y=0,
                        width=1280,
                        height=800,
                        is_focused=True,
                    )
                ],
                workspaces=[
                    WorkspaceState(
                        id=10,
                        idx=1,
                        output="Virtual-1",
                        name="W1",
                        is_active=True,
                        is_focused=True,
                    )
                ],
                windows=[
                    _win(50, "foot", "term-a", "Virtual-1", "W2", col=1, pid=1001),
                ],
            )

            launched_apps: list[str] = []

            def fake_launch(win: WindowState) -> int:
                launched_apps.append(win.app_id)
                new_pid = 2000 + len(launched_apps)
                post_backend.windows.append(
                    _win(
                        60 + len(launched_apps),
                        win.app_id,
                        win.title,
                        "Virtual-1",
                        "W1",
                        pid=new_pid,
                    )
                )
                return new_pid

            notified: list[bool] = []
            daemon = SessionRestoreDaemon(
                post_backend,
                SessionStore(Path(tmp), "niri"),
                cfg,
                launch_fn=fake_launch,
                notify_fn=lambda r: notified.append(r.has_problems) or False,
                sleep_fn=lambda _: None,
            )

            report = daemon.run_login_restore()
            self.assertIsNotNone(report)
            # `foot` was already_open -> NOT duplicated; only `alacritty` launched!
            self.assertEqual(launched_apps, ["alacritty"])
            self.assertEqual(report.fallback_outputs, {"Virtual-2": "Virtual-1"})
            self.assertFalse(report.has_problems)

            statuses = {o.app_id: o.status for o in report.outcomes}
            self.assertEqual(statuses["foot"], "already_open")
            self.assertEqual(statuses["alacritty"], "restored")
            # alacritty fell back from Virtual-2 to Virtual-1
            ala_outcome = next(o for o in report.outcomes if o.app_id == "alacritty")
            self.assertEqual(ala_outcome.target_output, "Virtual-1")
            self.assertTrue(ala_outcome.fallback_output)

            # Second login restore call on same instance is a no-op
            self.assertIsNone(daemon.run_login_restore())

    def test_prompt_on_login_dismiss_and_exclude_app_ids(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            backend = FakeBackend(
                instance="niri:boot1:sock1",
                windows=[
                    _win(1, "foot", "term-a"),
                    _win(2, "org.my.quake", "quake"),
                ],
            )
            cfg = Config(
                state_dir=Path(tmp),
                exclude_app_ids=["org.my.quake"],
                prompt_on_login=True,
            )
            store = SessionStore(Path(tmp), "niri")
            daemon = SessionRestoreDaemon(backend, store, cfg)
            snap = daemon.capture_and_save_checkpoint()
            # Excluded app_id is never saved
            self.assertEqual([w.app_id for w in snap.windows], ["foot"])

            # On next instance, user declines prompt -> dismissed, nothing launched
            launched: list[str] = []
            backend2 = FakeBackend(instance="niri:boot2:sock2", windows=[])
            daemon2 = SessionRestoreDaemon(
                backend2,
                SessionStore(Path(tmp), "niri"),
                cfg,
                launch_fn=lambda w: launched.append(w.app_id) or 999,
                confirm_fn=lambda _c, _t: False,
            )
            report = daemon2.run_login_restore()
            self.assertIsNotNone(report)
            self.assertTrue(report.dismissed)
            self.assertEqual(launched, [])
            self.assertFalse(daemon2.store.is_protected)
            self.assertEqual(
                daemon2.store.instance_status("niri:boot2:sock2"), "dismissed"
            )

    def test_fail_closed_per_window_best_effort_across_desktop(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            # 2 ambiguous foot windows + 1 unambiguous alacritty window
            target = Snapshot(
                compositor="niri",
                topology_key="Virtual-1",
                timestamp=100.0,
                outputs=[OutputInfo(name="Virtual-1", is_focused=True)],
                workspaces=[
                    WorkspaceState(
                        id=1,
                        idx=1,
                        output="Virtual-1",
                        name="W1",
                        is_active=True,
                        is_focused=True,
                    )
                ],
                windows=[
                    _win(1, "foot", "same-title", "Virtual-1", "W1", col=1),
                    _win(2, "foot", "same-title", "Virtual-1", "W1", col=2),
                    _win(3, "alacritty", "unique", "Virtual-1", "W1", col=3),
                ],
            )
            backend = FakeBackend(
                outputs=[OutputInfo(name="Virtual-1", is_focused=True)],
                windows=[
                    _win(10, "foot", "same-title", "Virtual-1", "W2"),
                    _win(11, "foot", "same-title", "Virtual-1", "W2"),
                    _win(12, "alacritty", "unique", "Virtual-1", "W2"),
                ],
            )
            cfg = Config(state_dir=Path(tmp))
            notified_reports = []
            daemon = SessionRestoreDaemon(
                backend,
                SessionStore(Path(tmp), "niri"),
                cfg,
                notify_fn=lambda r: notified_reports.append(r) or True,
            )

            report = daemon.restore_snapshot(target, launch_missing=False)
            # Ambiguous foot windows were NOT moved, while alacritty WAS placed!
            self.assertEqual(backend.placed, [(12, "Virtual-1", "W1")])
            self.assertEqual(report.restored_count, 1)
            self.assertEqual(len(report.problem_outcomes), 2)
            self.assertTrue(
                all(o.reason == "ambiguous_match" for o in report.problem_outcomes)
            )
            self.assertEqual(len(notified_reports), 1)
            self.assertTrue(notified_reports[0].has_problems)

    def test_failed_launch_does_not_stall_wait_for_other_windows(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            target = Snapshot(
                compositor="niri",
                topology_key="Virtual-1",
                timestamp=100.0,
                outputs=[OutputInfo(name="Virtual-1", is_focused=True)],
                workspaces=[
                    WorkspaceState(
                        id=1,
                        idx=1,
                        output="Virtual-1",
                        name="W1",
                        is_active=True,
                        is_focused=True,
                    )
                ],
                windows=[
                    _win(1, "foot", "ok-term", "Virtual-1", "W1", col=1),
                    _win(2, "missing-app", "gone", "Virtual-1", "W1", col=2),
                ],
            )
            backend = FakeBackend(
                outputs=[OutputInfo(name="Virtual-1", is_focused=True)],
                windows=[],
            )
            now = [0.0]

            def fake_launch(win: WindowState) -> int | None:
                if win.app_id == "missing-app":
                    return None
                backend.windows.append(
                    _win(50, win.app_id, win.title, "Virtual-1", "W2", pid=5001)
                )
                return 5001

            def fake_sleep(dt: float) -> None:
                now[0] += dt

            cfg = Config(state_dir=Path(tmp), launch_timeout_seconds=15.0)
            daemon = SessionRestoreDaemon(
                backend,
                SessionStore(Path(tmp), "niri"),
                cfg,
                launch_fn=fake_launch,
                notify_fn=lambda _r: True,
                sleep_fn=fake_sleep,
                clock_fn=lambda: now[0],
            )
            report = daemon.restore_snapshot(target, launch_missing=True)
            self.assertLess(now[0], 1.0)
            self.assertEqual(backend.placed, [(50, "Virtual-1", "W1")])
            self.assertEqual(report.restored_count, 1)
            self.assertEqual(
                [(o.app_id, o.reason) for o in report.problem_outcomes],
                [("missing-app", "window_not_found")],
            )


if __name__ == "__main__":
    unittest.main()
