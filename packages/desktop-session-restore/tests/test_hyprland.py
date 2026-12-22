"""Unit tests for HyprlandBackend JSON parsing, IPC command sequences, and events."""

from __future__ import annotations

import json
import os
import socket
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

from desktop_session_restore.cli import build_backend, detect_compositor
from desktop_session_restore.hyprland import (
    HyprlandBackend,
    lua_string,
    parse_hyprland_event,
    parse_hyprland_outputs,
    parse_hyprland_windows,
    parse_hyprland_workspaces,
    plan_tile_swaps,
    workspace_selector,
)
from desktop_session_restore.models import WindowState

MONITORS = [
    {
        "id": 0,
        "name": "Virtual-1",
        "width": 1280,
        "height": 800,
        "x": 0,
        "y": 0,
        "scale": 1.0,
        "focused": True,
        "activeWorkspace": {"address": "1", "id": 1, "name": "1"},
    },
    {
        "id": 1,
        "name": "Virtual-2",
        "width": 5120,
        "height": 2160,
        "x": 1280,
        "y": 0,
        "scale": 2.0,
        "focused": False,
        "activeWorkspace": {"address": "mail", "name": "mail"},
    },
]

WORKSPACES = [
    {"address": "1", "id": 1, "name": "1", "monitor": "Virtual-1"},
    {"address": "mail", "name": "mail", "monitor": "Virtual-2"},
]


def client(address, *, at=(0, 0), size=(600, 700), ws=1, floating=False, **extra):
    workspace = {"address": str(ws), "name": str(ws)}
    if isinstance(ws, int):
        workspace["id"] = ws
    return {
        "address": address,
        "mapped": True,
        "class": "foot",
        "title": address,
        "pid": 100,
        "monitor": 0,
        "workspace": workspace,
        "at": list(at),
        "size": list(size),
        "floating": floating,
        **extra,
    }


def side_by_side(*addresses, ws=1):
    return parse_hyprland_windows(
        [client(a, at=(i * 620, 0), ws=ws) for i, a in enumerate(addresses)], MONITORS
    )


class FakeHyprctl:
    def __init__(self, clients=(), workspaces=WORKSPACES):
        self.clients = list(clients)
        self.workspaces = list(workspaces)
        self.evals: list[str] = []
        self.answer = "ok"

    def __call__(self, cmd):
        if cmd[1] == "eval":
            self.evals.append(cmd[2])
            return self.answer
        return json.dumps(
            {
                "monitors": MONITORS,
                "workspaces": self.workspaces,
                "clients": self.clients,
            }[cmd[2]]
        )

    def backend(self):
        return HyprlandBackend(run_fn=self, instance_signature="sig")


class ParserTests(unittest.TestCase):
    def test_outputs_use_logical_size_and_focus(self):
        first, second = parse_hyprland_outputs(MONITORS)
        self.assertTrue(first.is_focused)
        self.assertEqual((second.width, second.height, second.x), (2560, 1080, 1280))
        self.assertIsNone(second.serial)

    def test_workspaces_distinguish_numbered_and_named(self):
        numbered, named = parse_hyprland_workspaces(WORKSPACES, MONITORS)
        self.assertEqual((numbered.reference, numbered.name), ("1", None))
        self.assertTrue(numbered.is_active and numbered.is_focused)
        self.assertEqual(named.reference, "mail")
        self.assertTrue(named.is_active)
        self.assertEqual(workspace_selector("1"), "1")
        self.assertEqual(workspace_selector("mail"), "name:mail")
        self.assertEqual(workspace_selector("special:term"), "special:term")

    def test_windows_tile_slots_and_floating_geometry(self):
        windows = parse_hyprland_windows(
            [
                client("0xb", at=(720, 20), size=(500, 700)),
                client("0xa", at=(20, 20), size=(680, 700), focusHistoryID=0),
                client("0xf", at=(1300, 50), floating=True, monitor=1),
                client("0xu", mapped=False),
            ],
            MONITORS,
        )
        right, left, floating = windows
        self.assertEqual(left.extra["slot"], [0, 0, 1, 1])
        self.assertEqual(right.extra["slot"], [2, 0, 3, 1])
        self.assertEqual(left.extra["tile_count"], 2)
        self.assertTrue(left.is_focused)
        self.assertNotIn("slot", floating.extra)
        self.assertEqual((floating.floating_x, floating.floating_y), (20.0, 50.0))
        restored = WindowState.from_dict(json.loads(json.dumps(left.to_dict())))
        self.assertEqual(restored.extra["slot"], left.extra["slot"])

    def test_events(self):
        opened = parse_hyprland_event("openwindow>>abc,1,foot,title, with comma")
        self.assertEqual(
            (opened.kind, opened.window_id, opened.app_id),
            ("window_opened", "0xabc", "foot"),
        )
        closed = parse_hyprland_event("closewindow>>abc")
        self.assertEqual((closed.kind, closed.window_id), ("window_closed", "0xabc"))
        self.assertEqual(parse_hyprland_event("bell>>").kind, "other")

    def test_lua_string_escapes_injection(self):
        self.assertEqual(lua_string('a"\\\nb'), '"a\\"\\\\\\010b"')


class TileOrderTests(unittest.TestCase):
    def test_swapped_pair_is_exchanged_once(self):
        saved = side_by_side("a", "b")
        live = side_by_side("b", "a")
        swaps = plan_tile_swaps([(w.window_id, w) for w in saved], live)
        self.assertEqual(swaps, [("a", "b")])

    def test_partial_placement_moves_only_restored_window(self):
        saved = side_by_side("c", "foot")
        live = side_by_side("foot", "c")
        self.assertEqual(plan_tile_swaps([("c", saved[0])], live), [("c", "foot")])

    def test_three_window_rotation(self):
        saved = side_by_side("a", "b", "c")
        live = side_by_side("c", "a", "b")
        swaps = plan_tile_swaps([(w.window_id, w) for w in saved], live)
        order = ["c", "a", "b"]
        for first, second in swaps:
            i, j = order.index(first), order.index(second)
            order[i], order[j] = order[j], order[i]
        self.assertEqual(order, ["a", "b", "c"])

    def test_refuses_different_window_count_or_shape(self):
        saved = side_by_side("a", "b")
        placements = [(w.window_id, w) for w in saved]
        self.assertIsNone(plan_tile_swaps(placements, side_by_side("a", "b", "x")))
        stacked = parse_hyprland_windows(
            [client("b", at=(0, 0)), client("a", at=(0, 720))], MONITORS
        )
        self.assertIsNone(plan_tile_swaps(placements, stacked))

    def test_layout_swaps_atomically_without_cursor_warps(self):
        hypr = FakeHyprctl([client("b", at=(0, 0)), client("a", at=(620, 0))])
        saved = side_by_side("a", "b")
        hypr.backend().apply_workspace_layout(
            "Virtual-1", "1", [(w.window_id, w) for w in saved]
        )
        (script,) = hypr.evals
        self.assertIn('window = "address:a", target = "address:b"', script)
        self.assertIn("no_warps = true", script)
        self.assertIn("no_warps = no_warps == true", script)

    def test_floating_geometry_is_applied_relative_to_output(self):
        hypr = FakeHyprctl()
        target = WindowState(
            "f",
            "foot",
            "f",
            "Virtual-2",
            None,
            1,
            is_floating=True,
            window_width=400,
            window_height=300,
            floating_x=10.0,
            floating_y=20.0,
        )
        hypr.backend().apply_workspace_layout("Virtual-2", "1", [("f", target)])
        (script,) = hypr.evals
        self.assertIn("resize({ x = 400, y = 300", script)
        self.assertIn("move({ x = 1290, y = 20", script)


class PlacementTests(unittest.TestCase):
    def test_moves_window_silently_then_workspace_to_output(self):
        hypr = FakeHyprctl([client("0xa")])
        target = side_by_side("0xa", ws="mail")[0]
        hypr.backend().apply_window_placement("0xa", target, "Virtual-1", "mail")
        move, monitor = hypr.evals
        self.assertIn('workspace = "name:mail", follow = false', move)
        self.assertIn(
            'workspace.move({ workspace = "name:mail", monitor = "Virtual-1"', monitor
        )

    def test_already_placed_window_needs_no_dispatch(self):
        hypr = FakeHyprctl([client("0xa")])
        target = side_by_side("0xa")[0]
        hypr.backend().apply_window_placement("0xa", target, "Virtual-1", "1")
        self.assertEqual(hypr.evals, [])

    def test_floating_toggle(self):
        hypr = FakeHyprctl([client("0xa")])
        target = side_by_side("0xa")[0]
        target.is_floating = True
        hypr.backend().apply_window_placement("0xa", target, "Virtual-1", "1")
        self.assertIn('float({ action = "enable"', hypr.evals[0])

    def test_eval_errors_and_missing_window_raise(self):
        hypr = FakeHyprctl([client("0xa")])
        hypr.answer = "error: boom"
        backend = hypr.backend()
        with self.assertRaisesRegex(RuntimeError, "boom"):
            backend.apply_window_placement(
                "0xa", side_by_side("0xa", ws=3)[0], "Virtual-1", "3"
            )
        with self.assertRaisesRegex(RuntimeError, "disappeared"):
            backend.apply_window_placement(
                "0xz", side_by_side("0xz")[0], "Virtual-1", "1"
            )

    def test_launch_rules_only_for_single_workspace_classes(self):
        hypr = FakeHyprctl()
        backend = hypr.backend()
        win = side_by_side("a")[0]
        other = side_by_side("b")[0]
        other.app_id = "firefox"
        backend.prepare_launch(
            [
                (win, "Virtual-1", "3"),
                (other, "Virtual-1", "1"),
                (other, "Virtual-2", "2"),
            ],
            15.0,
        )
        (rule,) = hypr.evals
        self.assertIn('class = "^foot$"', rule)
        self.assertIn('workspace = "3 silent"', rule)
        self.assertIn("timeout = 15000", rule)
        backend.finish_launch()
        self.assertIn("enabled = false", hypr.evals[-1])
        self.assertEqual(backend._launch_rules, [])

    def test_focus_skips_special_workspaces(self):
        hypr = FakeHyprctl()
        hypr.backend().restore_focus(
            {"Virtual-1": "special:x", "Virtual-2": "mail"}, "Virtual-1", "1"
        )
        joined = "".join(hypr.evals)
        self.assertNotIn("special:x", joined)
        self.assertIn('workspace = "name:mail"', joined)


class EventStreamTests(unittest.TestCase):
    def test_reads_socket2_and_close_unblocks(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "hypr" / "sig" / ".socket2.sock"
            path.parent.mkdir(parents=True)
            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            self.addCleanup(server.close)
            server.bind(str(path))
            server.listen()
            backend = FakeHyprctl().backend()
            connections = []

            def serve():
                conn, _ = server.accept()
                connections.append(conn)
                conn.sendall(b"openwindow>>a,1,foot,t\nclosew")
                conn.sendall(b"indow>>a\n")

            thread = threading.Thread(target=serve)
            thread.start()
            seen = []
            with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": tmp}):
                for event in backend.iter_events():
                    seen.append(event.kind)
                    if len(seen) == 2:
                        backend.close()
            thread.join()
            connections[0].close()
            self.assertEqual(seen, ["window_opened", "window_closed"])


class CliTests(unittest.TestCase):
    def test_detects_and_builds_hyprland(self):
        with mock.patch.dict(os.environ, {"HYPRLAND_INSTANCE_SIGNATURE": "x"}):
            os.environ.pop("NIRI_SOCKET", None)
            self.assertEqual(detect_compositor("auto"), "hyprland")
            self.assertEqual(build_backend("hyprland").instance_id(), "hyprland:x")


if __name__ == "__main__":
    unittest.main()
