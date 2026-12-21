"""Unit tests for SessionStore: topology keying, pre-reboot target protection, and app snapshots."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from desktop_session_restore.models import (
    AppExitSnapshot,
    OutputInfo,
    Snapshot,
    WindowState,
    compute_topology_key,
    select_primary_output,
)
from desktop_session_restore.store import SessionStore


def _make_window(
    wid: int,
    app_id: str = "foot",
    title: str = "term",
    output: str = "Virtual-1",
    ws: str = "W1",
) -> WindowState:
    return WindowState(
        window_id=wid,
        app_id=app_id,
        title=title,
        output=output,
        workspace_name=ws,
        workspace_idx=1,
        column_idx=1,
        row_idx=1,
        tile_width=640.0,
    )


def _make_snapshot(
    outputs: list[str],
    windows: list[WindowState],
    ts: float = 100.0,
) -> Snapshot:
    out_infos = [OutputInfo(name=name) for name in outputs]
    return Snapshot(
        compositor="niri",
        topology_key=compute_topology_key(out_infos),
        timestamp=ts,
        outputs=out_infos,
        workspaces=[],
        windows=windows,
    )


class TestSessionStore(unittest.TestCase):
    def test_topology_key_is_sorted_and_deterministic(self) -> None:
        o1 = OutputInfo(name="Virtual-2", x=1280, y=0)
        o2 = OutputInfo(name="Virtual-1", x=0, y=0)
        self.assertEqual(compute_topology_key([o1, o2]), "Virtual-1+Virtual-2")
        self.assertEqual(compute_topology_key([o2, o1]), "Virtual-1+Virtual-2")
        self.assertEqual(compute_topology_key([]), "none")

    def test_select_primary_output_prefers_focused_then_origin(self) -> None:
        o1 = OutputInfo(name="DP-2", x=1920, y=0, is_focused=False)
        o2 = OutputInfo(name="DP-1", x=0, y=0, is_focused=False)
        self.assertEqual(select_primary_output([o1, o2]), "DP-1")

        o1_focused = OutputInfo(name="DP-2", x=1920, y=0, is_focused=True)
        self.assertEqual(select_primary_output([o1_focused, o2]), "DP-2")

    def test_topology_keyed_checkpoints_and_missing_output_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = SessionStore(Path(tmp), "niri")
            dual = _make_snapshot(
                ["Virtual-1", "Virtual-2"],
                [
                    _make_window(1, "foot", "w1", "Virtual-1", "W1"),
                    _make_window(2, "foot", "w2", "Virtual-2", "W3"),
                ],
                ts=200.0,
            )
            single = _make_snapshot(
                ["Virtual-1"],
                [_make_window(3, "foot", "solo", "Virtual-1", "W1")],
                ts=100.0,
            )
            self.assertTrue(store.save_checkpoint(single))
            self.assertTrue(store.save_checkpoint(dual))

            # Exact topology match returns exact checkpoint
            self.assertEqual(
                store.resolve_restore_target("Virtual-1").windows[0].title,
                "solo",
            )
            self.assertEqual(
                len(store.resolve_restore_target("Virtual-1+Virtual-2").windows),
                2,
            )

            # Unknown topology (e.g. HDMI-A-1 only) falls back to last_topology_key (dual)
            fallback = store.resolve_restore_target("HDMI-A-1")
            self.assertIsNotNone(fallback)
            self.assertEqual(fallback.topology_key, "Virtual-1+Virtual-2")

    def test_pre_reboot_target_protection_blocks_overwrites(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = SessionStore(Path(tmp), "niri")
            pre_reboot = _make_snapshot(
                ["Virtual-1"],
                [_make_window(1, "foot", "pre-reboot")],
                ts=100.0,
            )
            self.assertTrue(store.save_checkpoint(pre_reboot))

            # Simulate reboot with new compositor instance
            store2 = SessionStore(Path(tmp), "niri")
            target = store2.protect_login_target("niri:boot2:sock2", "Virtual-1")
            self.assertIsNotNone(target)
            self.assertTrue(store2.is_protected)
            self.assertEqual(target.windows[0].title, "pre-reboot")

            # Empty fresh-login checkpoint MUST be rejected while protected
            empty = _make_snapshot(["Virtual-1"], [], ts=200.0)
            self.assertFalse(store2.save_checkpoint(empty))
            self.assertEqual(
                store2.get_checkpoint("Virtual-1").windows[0].title,
                "pre-reboot",
            )

            # Completing login restore releases protection and marks instance handled
            store2.complete_login_restore("niri:boot2:sock2")
            self.assertFalse(store2.is_protected)
            self.assertTrue(store2.has_handled_instance("niri:boot2:sock2"))
            self.assertEqual(store2.instance_status("niri:boot2:sock2"), "completed")

            # Second login-protect on the same instance returns None (once per instance)
            self.assertIsNone(
                store2.protect_login_target("niri:boot2:sock2", "Virtual-1")
            )

            # Now checkpoint updates succeed again
            updated = _make_snapshot(
                ["Virtual-1"],
                [_make_window(2, "foot", "post-restore")],
                ts=300.0,
            )
            self.assertTrue(store2.save_checkpoint(updated))
            self.assertEqual(
                store2.get_checkpoint("Virtual-1").windows[0].title,
                "post-restore",
            )

    def test_dismiss_releases_protection_and_records_dismissed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = SessionStore(Path(tmp), "niri")
            store.save_checkpoint(
                _make_snapshot(["Virtual-1"], [_make_window(1, "foot", "saved")])
            )
            target = store.protect_login_target("niri:boot2:sock2", "Virtual-1")
            self.assertIsNotNone(target)
            store.dismiss_login_restore("niri:boot2:sock2")
            self.assertFalse(store.is_protected)
            self.assertEqual(store.instance_status("niri:boot2:sock2"), "dismissed")
            self.assertIsNone(
                store.protect_login_target("niri:boot2:sock2", "Virtual-1")
            )

    def test_app_exit_snapshot_ttl_and_clearing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = SessionStore(Path(tmp), "niri")
            snap = AppExitSnapshot(
                app_id="Foot",
                topology_key="Virtual-1",
                timestamp=1000.0,
                windows=[_make_window(1, "Foot", "term1")],
            )
            store.save_app_exit_snapshot(snap)
            self.assertIsNotNone(
                store.get_app_exit_snapshot("foot", max_age_seconds=60.0, now=1030.0)
            )
            # Expired snapshot is evicted
            self.assertIsNone(
                store.get_app_exit_snapshot("foot", max_age_seconds=60.0, now=1100.0)
            )


if __name__ == "__main__":
    unittest.main()
