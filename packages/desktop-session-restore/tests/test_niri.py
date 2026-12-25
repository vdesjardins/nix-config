"""Unit tests for NiriBackend JSON parsing and IPC action sequences."""

from __future__ import annotations

import json
import unittest
from dataclasses import dataclass, field

from desktop_session_restore.models import WindowState, WorkspaceState
from desktop_session_restore.niri import (
    NiriBackend,
    parse_niri_event,
    parse_niri_outputs,
    parse_niri_windows,
    parse_niri_workspaces,
)

BASELINE_OUTPUTS = {
    "Virtual-1": {
        "name": "Virtual-1",
        "make": "Red Hat, Inc.",
        "model": "QEMU Monitor",
        "serial": None,
        "logical": {
            "x": 0,
            "y": 0,
            "width": 1280,
            "height": 800,
            "scale": 1.0,
            "transform": "Normal",
        },
    },
    "Virtual-2": {
        "name": "Virtual-2",
        "make": "Unknown",
        "model": "Unknown",
        "serial": None,
        "logical": {
            "x": 1280,
            "y": 0,
            "width": 1861,
            "height": 785,
            "scale": 2.75,
            "transform": "Normal",
        },
    },
}

BASELINE_WORKSPACES = [
    {
        "id": 2,
        "idx": 1,
        "name": "W3",
        "output": "Virtual-2",
        "is_urgent": False,
        "is_active": True,
        "is_focused": False,
        "active_window_id": 6,
    },
    {
        "id": 1,
        "idx": 1,
        "name": "W1",
        "output": "Virtual-1",
        "is_urgent": False,
        "is_active": True,
        "is_focused": True,
        "active_window_id": 3,
    },
    {
        "id": 3,
        "idx": 2,
        "name": "W2",
        "output": "Virtual-1",
        "is_urgent": False,
        "is_active": False,
        "is_focused": False,
        "active_window_id": 5,
    },
]

BASELINE_WINDOWS = [
    {
        "id": 2,
        "title": "A — Mozilla Firefox",
        "app_id": "firefox",
        "pid": 877,
        "workspace_id": 1,
        "is_focused": False,
        "is_floating": False,
        "layout": {
            "pos_in_scrolling_layout": [1, 1],
            "tile_size": [679.0, 768.0],
            "window_size": [679, 768],
            "tile_pos_in_workspace_view": None,
        },
    },
    {
        "id": 3,
        "title": "B — Mozilla Firefox",
        "app_id": "firefox",
        "pid": 877,
        "workspace_id": 1,
        "is_focused": True,
        "is_floating": False,
        "layout": {
            "pos_in_scrolling_layout": [2, 1],
            "tile_size": [500.0, 768.0],
            "window_size": [500, 768],
            "tile_pos_in_workspace_view": None,
        },
    },
    {
        "id": 6,
        "title": "D — Mozilla Firefox",
        "app_id": "firefox",
        "pid": 877,
        "workspace_id": 2,
        "is_focused": False,
        "is_floating": False,
        "layout": {
            "pos_in_scrolling_layout": [1, 1],
            "tile_size": [906.909, 753.09],
            "window_size": [907, 753],
            "tile_pos_in_workspace_view": None,
        },
    },
    {
        "id": 5,
        "title": "tester@placement-niri: ~",
        "app_id": "foot",
        "pid": 1394,
        "workspace_id": 3,
        "is_focused": False,
        "is_floating": False,
        "layout": {
            "pos_in_scrolling_layout": [2, 1],
            "tile_size": [612.0, 767.0],
            "window_size": [612, 767],
            "tile_pos_in_workspace_view": None,
        },
    },
]


class TestNiriBackend(unittest.TestCase):
    def test_parse_baseline_fixtures(self) -> None:
        outputs = parse_niri_outputs(BASELINE_OUTPUTS, focused_output_name="Virtual-1")
        self.assertEqual([o.name for o in outputs], ["Virtual-1", "Virtual-2"])
        self.assertTrue(outputs[0].is_focused)
        self.assertEqual(outputs[0].width, 1280)
        self.assertEqual(outputs[1].scale, 2.75)

        workspaces = parse_niri_workspaces(BASELINE_WORKSPACES)
        ws_names = {w.id: (w.output, w.name) for w in workspaces}
        self.assertEqual(ws_names[1], ("Virtual-1", "W1"))
        self.assertEqual(ws_names[2], ("Virtual-2", "W3"))
        self.assertEqual(ws_names[3], ("Virtual-1", "W2"))

        windows = parse_niri_windows(BASELINE_WINDOWS, workspaces)
        by_id = {w.window_id: w for w in windows}
        self.assertEqual(by_id[2].output, "Virtual-1")
        self.assertEqual(by_id[2].workspace_name, "W1")
        self.assertEqual(by_id[2].column_idx, 1)
        self.assertEqual(by_id[2].tile_width, 679.0)
        self.assertEqual(by_id[3].column_idx, 2)
        self.assertEqual(by_id[3].tile_width, 500.0)
        self.assertEqual(by_id[6].output, "Virtual-2")
        self.assertEqual(by_id[6].workspace_name, "W3")
        self.assertEqual(by_id[5].app_id, "foot")

    def test_parse_niri_events(self) -> None:
        e_close = parse_niri_event({"WindowClosed": {"id": 42}})
        self.assertEqual(e_close.kind, "window_closed")
        self.assertEqual(e_close.window_id, 42)

        e_open = parse_niri_event(
            {"WindowOpenedOrChanged": {"window": {"id": 7, "app_id": "foot"}}}
        )
        self.assertEqual(e_open.kind, "window_opened")
        self.assertEqual(e_open.app_id, "foot")

        e_layout = parse_niri_event({"WindowLayoutsChanged": {"changes": []}})
        self.assertEqual(e_layout.kind, "layout_changed")

    def test_apply_workspace_layout_emits_column_stack_width_and_floating_actions(
        self,
    ) -> None:
        commands: list[list[str]] = []

        def fake_run(cmd: list[str]) -> str:
            commands.append(cmd[1:])  # strip binary name
            if cmd[1:4] == ["msg", "-j", "workspaces"]:
                return json.dumps(
                    [
                        {
                            "id": 1,
                            "idx": 1,
                            "name": "W1",
                            "output": "Virtual-1",
                            "is_active": True,
                            "is_focused": True,
                            "active_window_id": 10,
                        }
                    ]
                )
            if cmd[1:4] == ["msg", "-j", "windows"]:
                return json.dumps(
                    [
                        {
                            "id": 10,
                            "title": "Left",
                            "app_id": "foot",
                            "pid": 1,
                            "workspace_id": 1,
                            "is_focused": True,
                            "is_floating": False,
                            "layout": {"pos_in_scrolling_layout": [2, 1]},
                        },
                        {
                            "id": 11,
                            "title": "RightTop",
                            "app_id": "foot",
                            "pid": 2,
                            "workspace_id": 1,
                            "is_focused": False,
                            "is_floating": False,
                            "layout": {"pos_in_scrolling_layout": [1, 1]},
                        },
                        {
                            "id": 12,
                            "title": "RightBottom",
                            "app_id": "foot",
                            "pid": 3,
                            "workspace_id": 1,
                            "is_focused": False,
                            "is_floating": False,
                            "layout": {"pos_in_scrolling_layout": [3, 1]},
                        },
                        {
                            "id": 13,
                            "title": "Float",
                            "app_id": "foot",
                            "pid": 4,
                            "workspace_id": 1,
                            "is_focused": False,
                            "is_floating": True,
                            "layout": {"pos_in_scrolling_layout": None},
                        },
                    ]
                )
            return ""

        backend = NiriBackend(niri_bin="niri", run_fn=fake_run)
        placements = [
            (
                10,
                WindowState(
                    window_id=1,
                    app_id="foot",
                    title="Left",
                    output="Virtual-1",
                    workspace_name="W1",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=1,
                    tile_width=700.0,
                ),
            ),
            (
                11,
                WindowState(
                    window_id=2,
                    app_id="foot",
                    title="RightTop",
                    output="Virtual-1",
                    workspace_name="W1",
                    workspace_idx=1,
                    column_idx=2,
                    row_idx=1,
                    tile_width=520.0,
                    tile_height=380.0,
                ),
            ),
            (
                12,
                WindowState(
                    window_id=3,
                    app_id="foot",
                    title="RightBottom",
                    output="Virtual-1",
                    workspace_name="W1",
                    workspace_idx=1,
                    column_idx=2,
                    row_idx=2,
                    tile_width=520.0,
                    tile_height=380.0,
                ),
            ),
            (
                13,
                WindowState(
                    window_id=4,
                    app_id="foot",
                    title="Float",
                    output="Virtual-1",
                    workspace_name="W1",
                    workspace_idx=1,
                    is_floating=True,
                    window_width=400,
                    window_height=300,
                    floating_x=100.0,
                    floating_y=50.0,
                ),
            ),
        ]

        backend.apply_workspace_layout("Virtual-1", "W1", placements)

        actions = [c[2:] for c in commands if c[:2] == ["msg", "action"]]
        self.assertIn(["move-column-to-last"], actions)
        self.assertIn(["set-window-width", "--id", "10", "700"], actions)
        self.assertIn(["consume-or-expel-window-left", "--id", "12"], actions)
        self.assertIn(["set-window-width", "--id", "11", "520"], actions)
        self.assertIn(["set-window-width", "--id", "13", "400"], actions)
        self.assertIn(["set-window-height", "--id", "13", "300"], actions)
        self.assertIn(
            ["move-floating-window", "--id", "13", "-x", "100", "-y", "50"], actions
        )

    def test_parse_niri_windows_detects_tabbed_columns(self) -> None:
        outputs = parse_niri_outputs(BASELINE_OUTPUTS, focused_output_name="Virtual-1")
        workspaces = parse_niri_workspaces(BASELINE_WORKSPACES)
        raw = [
            {
                "id": 10,
                "title": "stack1",
                "app_id": "foot",
                "workspace_id": 1,
                "is_floating": False,
                "layout": {
                    "pos_in_scrolling_layout": [1, 1],
                    "tile_size": [450.0, 380.0],
                    "window_size": [450, 380],
                },
            },
            {
                "id": 11,
                "title": "stack2",
                "app_id": "foot",
                "workspace_id": 1,
                "is_floating": False,
                "layout": {
                    "pos_in_scrolling_layout": [1, 2],
                    "tile_size": [450.0, 380.0],
                    "window_size": [450, 380],
                },
            },
            {
                "id": 12,
                "title": "tab1",
                "app_id": "foot",
                "workspace_id": 1,
                "is_floating": False,
                "layout": {
                    "pos_in_scrolling_layout": [2, 1],
                    "tile_size": [400.0, 767.0],
                    "window_size": [400, 767],
                },
            },
            {
                "id": 13,
                "title": "tab2",
                "app_id": "foot",
                "workspace_id": 1,
                "is_floating": False,
                "layout": {
                    "pos_in_scrolling_layout": [2, 2],
                    "tile_size": [400.0, 767.0],
                    "window_size": [400, 767],
                },
            },
        ]
        parsed = {w.window_id: w for w in parse_niri_windows(raw, workspaces, outputs)}
        self.assertIsNone(parsed[10].column_display)
        self.assertIsNone(parsed[11].column_display)
        self.assertEqual(parsed[12].column_display, "tabbed")
        self.assertEqual(parsed[13].column_display, "tabbed")

    def test_tiled_layout_returns_focus_to_the_window_that_had_it(self) -> None:
        commands: list[list[str]] = []

        def fake_run(cmd: list[str]) -> str:
            commands.append(cmd[1:])
            if cmd[1:4] == ["msg", "-j", "workspaces"]:
                return json.dumps(
                    [{"id": 5, "idx": 1, "output": "Virtual-1", "active_window_id": 99}]
                )
            if cmd[1:4] == ["msg", "-j", "windows"]:
                return json.dumps(
                    [
                        {
                            "id": 99,
                            "app_id": "foot",
                            "workspace_id": 5,
                            "layout": {"pos_in_scrolling_layout": [1, 1]},
                        },
                        {
                            "id": 10,
                            "app_id": "foot",
                            "workspace_id": 5,
                            "layout": {"pos_in_scrolling_layout": [2, 1]},
                        },
                    ]
                )
            return ""

        backend = NiriBackend(niri_bin="niri", run_fn=fake_run)
        target = WindowState(
            window_id=1,
            app_id="foot",
            title="t",
            output="Virtual-1",
            workspace_name=None,
            workspace_idx=1,
            column_idx=1,
        )
        backend.apply_workspace_layout("Virtual-1", "1", [(10, target)])

        focused = [
            c[2:] for c in commands if c[:3] == ["msg", "action", "focus-window"]
        ]
        self.assertEqual(focused[-1], ["focus-window", "--id", "99"])

    def test_ensure_workspaces_creates_named_workspace_on_mapped_output(self) -> None:
        commands: list[list[str]] = []

        def fake_run(cmd: list[str]) -> str:
            commands.append(cmd[1:])
            if cmd[1:4] == ["msg", "-j", "workspaces"]:
                return json.dumps(
                    [
                        {
                            "id": 1,
                            "idx": 1,
                            "name": None,
                            "output": "Virtual-1",
                            "is_active": True,
                            "is_focused": True,
                            "active_window_id": None,
                        }
                    ]
                )
            return ""

        backend = NiriBackend(niri_bin="niri", run_fn=fake_run)
        backend.ensure_workspaces(
            [WorkspaceState(id=2, idx=1, output="Virtual-2", name="W3")],
            output_map={"Virtual-2": "Virtual-1"},
        )
        actions = [c[2:] for c in commands if c[:2] == ["msg", "action"]]
        self.assertIn(["focus-monitor", "Virtual-1"], actions)
        self.assertIn(["focus-workspace", "1"], actions)
        self.assertIn(["set-workspace-name", "W3"], actions)


@dataclass
class FakeColumn:
    windows: list[int]
    width: float = 600.0
    display: str = "normal"
    heights: dict[int, float | str] = field(default_factory=dict)


class FakeNiri:
    """Stateful model of niri 26.04 workspace references, scrolling columns, and focus.

    A number passed to the CLI is an index, never a name. Window and workspace
    moves apply it to the window's monitor and the focused monitor respectively,
    clamped to the last workspace. Only ids and names cross monitors.
    """

    def __init__(
        self,
        workspaces: dict[str, list[str | None]],
        focused: str,
        *,
        output_heights: dict[str, int] | None = None,
    ) -> None:
        self.outputs: dict[str, list[tuple[int, str | None]]] = {}
        self.output_heights: dict[str, int] = dict(output_heights or {})
        self.columns: dict[int, list[FakeColumn]] = {}
        self.floating: dict[int, list[int]] = {}
        self.active_window_by_ws: dict[int, int | None] = {}
        next_id = 100
        for output, names in workspaces.items():
            self.outputs[output] = []
            self.output_heights.setdefault(output, 800)
            for name in names:
                self.outputs[output].append((next_id, name))
                self.columns[next_id] = []
                self.floating[next_id] = []
                self.active_window_by_ws[next_id] = None
                next_id += 1
        self.focused = focused
        self.focused_window_id: int | None = None
        self.windows: dict[int, int] = {}
        self.window_sizes: dict[int, tuple[int, int]] = {}
        self.floating_pos: dict[int, tuple[float, float]] = {}
        self.focused_workspaces: list[int] = []
        self.move_focus_flags: list[bool] = []
        self.focus_window_calls: list[int] = []
        self.height_commands: list[tuple[int, str]] = []

    def add_window(
        self,
        wid: int,
        ws_id: int,
        *,
        floating: bool = False,
        column_idx: int | None = None,
        width: float = 600.0,
        display: str = "normal",
    ) -> None:
        self.windows[wid] = ws_id
        if floating:
            self.floating[ws_id].append(wid)
        elif column_idx is not None and 1 <= column_idx <= len(self.columns[ws_id]):
            self.columns[ws_id][column_idx - 1].windows.append(wid)
        else:
            self.columns[ws_id].append(
                FakeColumn(windows=[wid], width=width, display=display)
            )
        if self.active_window_by_ws[ws_id] is None:
            self.active_window_by_ws[ws_id] = wid

    def _ensure_tracked(self, wid: int) -> None:
        """Keep tests that assign `niri.windows[wid] = ws_id` working."""
        ws_id = self.windows[wid]
        if wid in self.floating[ws_id]:
            return
        for col in self.columns[ws_id]:
            if wid in col.windows:
                return
        self.columns[ws_id].append(FakeColumn(windows=[wid]))

    def _find_window(self, wid: int) -> tuple[int, FakeColumn | None, int | None]:
        self._ensure_tracked(wid)
        ws_id = self.windows[wid]
        if wid in self.floating[ws_id]:
            return (ws_id, None, None)
        for idx, col in enumerate(self.columns[ws_id]):
            if wid in col.windows:
                return (ws_id, col, idx)
        raise AssertionError(f"window {wid} missing from workspace {ws_id}")

    def _detach_window(self, wid: int) -> tuple[int, bool]:
        ws_id, col, col_idx = self._find_window(wid)
        if col is None:
            self.floating[ws_id].remove(wid)
            was_floating = True
        else:
            col.windows.remove(wid)
            if not col.windows and col_idx is not None:
                self.columns[ws_id].pop(col_idx)
            was_floating = False
        if self.active_window_by_ws[ws_id] == wid:
            remaining = [w for c in self.columns[ws_id] for w in c.windows] + list(
                self.floating[ws_id]
            )
            self.active_window_by_ws[ws_id] = remaining[0] if remaining else None
        return (ws_id, was_floating)

    def ws_columns(self, ws_id: int) -> list[list[int]]:
        return [list(col.windows) for col in self.columns[ws_id]]

    def ws_id(self, output: str, name: str | None) -> int:
        return next(i for i, n in self.outputs[output] if n == name)

    def location(self, window_id: int) -> tuple[str, str | None]:
        return self._find(self.windows[window_id])

    def _find(self, ws_id: int) -> tuple[str, str | None]:
        return next(
            (output, name)
            for output, entries in self.outputs.items()
            for i, name in entries
            if i == ws_id
        )

    def _at_index(self, output: str, idx: int) -> int:
        entries = self.outputs[output]
        return entries[min(max(idx, 1), len(entries)) - 1][0]

    def _resolve(self, reference: str | dict, index_output: str) -> int:
        if isinstance(reference, dict):
            return reference["Id"]
        if reference.isdigit():
            return self._at_index(index_output, int(reference))
        return next(
            i for entries in self.outputs.values() for i, n in entries if n == reference
        )

    def _move_window(self, window_id: int, ws_id: int, focus: bool) -> None:
        old_ws, was_floating = self._detach_window(window_id)
        self.windows[window_id] = ws_id
        if was_floating:
            self.floating[ws_id].append(window_id)
        elif old_ws != ws_id or not any(
            window_id in c.windows for c in self.columns[ws_id]
        ):
            self.columns[ws_id].append(FakeColumn(windows=[window_id]))
        if self.active_window_by_ws[ws_id] is None:
            self.active_window_by_ws[ws_id] = window_id
        self.move_focus_flags.append(focus)
        if focus:
            self.focused = self._find(ws_id)[0]
            self.focused_workspaces.append(ws_id)
            self.active_window_by_ws[ws_id] = window_id
            self.focused_window_id = window_id

    def _move_workspace(self, ws_id: int, target: str) -> None:
        source = self._find(ws_id)[0]
        entry = next(e for e in self.outputs[source] if e[0] == ws_id)
        self.outputs[source].remove(entry)
        self.outputs[target].insert(len(self.outputs[target]) - 1, entry)

    def _focused_column(self) -> tuple[int, FakeColumn, int]:
        assert self.focused_window_id is not None, "no focused window"
        ws_id, col, col_idx = self._find_window(self.focused_window_id)
        assert col is not None and col_idx is not None, "focused window is floating"
        return (ws_id, col, col_idx)

    def _consume_or_expel(self, wid: int, direction: int) -> None:
        ws_id, col, col_idx = self._find_window(wid)
        assert col is not None and col_idx is not None
        cols = self.columns[ws_id]
        if len(col.windows) > 1:
            col.windows.remove(wid)
            insert_at = col_idx if direction < 0 else col_idx + 1
            cols.insert(insert_at, FakeColumn(windows=[wid]))
        else:
            neighbor = col_idx + direction
            if 0 <= neighbor < len(cols):
                cols[neighbor].windows.append(wid)
                cols.pop(col_idx)

    def request(self, action: dict) -> None:
        [(kind, args)] = action.items()
        if kind == "MoveWindowToWorkspace":
            # niri follows the window unless told otherwise.
            self._move_window(
                args["window_id"], args["reference"]["Id"], args.get("focus", True)
            )
        elif kind == "FocusWorkspace":
            ws_id = args["reference"]["Id"]
            self.focused = self._find(ws_id)[0]
            self.focused_workspaces.append(ws_id)
            self.focused_window_id = self.active_window_by_ws[ws_id]
        elif kind == "MoveWorkspaceToMonitor":
            self._move_workspace(args["reference"]["Id"], args["output"])
        else:
            raise AssertionError(f"unexpected request {kind}")

    def run(self, cmd: list[str]) -> str:
        args = cmd[1:]
        if args == ["msg", "-j", "outputs"]:
            return json.dumps(
                {
                    output: {
                        "name": output,
                        "logical": {
                            "x": 0,
                            "y": 0,
                            "width": 1280,
                            "height": self.output_heights[output],
                            "scale": 1.0,
                        },
                    }
                    for output in self.outputs
                }
            )
        if args == ["msg", "-j", "focused-output"]:
            return json.dumps({"name": self.focused})
        if args == ["msg", "-j", "workspaces"]:
            return json.dumps(
                [
                    {
                        "id": i,
                        "idx": idx,
                        "name": name,
                        "output": output,
                        "active_window_id": self.active_window_by_ws[i],
                    }
                    for output, entries in self.outputs.items()
                    for idx, (i, name) in enumerate(entries, start=1)
                ]
            )
        if args == ["msg", "-j", "windows"]:
            out = []
            for wid in list(self.windows):
                ws_id, col, col_idx = self._find_window(wid)
                is_floating = col is None
                if is_floating:
                    pos = None
                    w, h = self.window_sizes.get(wid, (400, 300))
                    tile_size = [float(w), float(h)]
                    fpos = list(self.floating_pos.get(wid, (0.0, 0.0)))
                else:
                    assert col_idx is not None
                    row_idx = col.windows.index(wid) + 1
                    pos = [col_idx + 1, row_idx]
                    out_name = self._find(ws_id)[0]
                    out_h = self.output_heights[out_name]
                    tile_h = (
                        float(out_h - 33)
                        if col.display == "tabbed"
                        else float(out_h - 33) / max(len(col.windows), 1)
                    )
                    tile_size = [col.width, tile_h]
                    fpos = None
                out.append(
                    {
                        "id": wid,
                        "app_id": "firefox",
                        "workspace_id": ws_id,
                        "is_focused": wid == self.focused_window_id,
                        "is_floating": is_floating,
                        "layout": {
                            "pos_in_scrolling_layout": pos,
                            "tile_size": tile_size,
                            "window_size": [int(tile_size[0]), int(tile_size[1])],
                            "tile_pos_in_workspace_view": fpos,
                        },
                    }
                )
            return json.dumps(out)
        action, rest = args[2], args[3:]
        if action == "focus-monitor":
            self.focused = rest[0]
        elif action == "focus-window":
            wid = int(rest[1])
            self.focus_window_calls.append(wid)
            ws_id = self.windows[wid]
            self.focused = self._find(ws_id)[0]
            self.active_window_by_ws[ws_id] = wid
            self.focused_window_id = wid
        elif action == "move-window-to-monitor":
            wid = int(rest[1])
            if self.location(wid)[0] != rest[2]:
                self._move_window(wid, self.outputs[rest[2]][0][0], focus=False)
        elif action == "move-window-to-workspace":
            wid = int(rest[1])
            focus = "--focus" not in rest or rest[rest.index("--focus") + 1] == "true"
            self._move_window(
                wid, self._resolve(rest[-1], self.location(wid)[0]), focus
            )
        elif action == "focus-workspace":
            ws_id = self._resolve(rest[0], self.focused)
            self.focused = self._find(ws_id)[0]
            self.focused_workspaces.append(ws_id)
            self.focused_window_id = self.active_window_by_ws[ws_id]
        elif action == "move-workspace-to-monitor":
            self._move_workspace(self._resolve(rest[1], self.focused), rest[2])
        elif action == "move-column-to-index":
            ws_id, col, col_idx = self._focused_column()
            cols = self.columns[ws_id]
            target = min(max(int(rest[0]), 1), len(cols)) - 1
            cols.pop(col_idx)
            cols.insert(target, col)
        elif action == "move-column-to-last":
            ws_id, col, col_idx = self._focused_column()
            cols = self.columns[ws_id]
            cols.pop(col_idx)
            cols.append(col)
        elif action == "consume-or-expel-window-left":
            wid = int(rest[1]) if rest and rest[0] == "--id" else self.focused_window_id
            assert wid is not None
            self._consume_or_expel(wid, -1)
        elif action == "consume-or-expel-window-right":
            wid = int(rest[1]) if rest and rest[0] == "--id" else self.focused_window_id
            assert wid is not None
            self._consume_or_expel(wid, 1)
        elif action == "move-window-up":
            _, col, _ = self._focused_column()
            assert self.focused_window_id is not None
            idx = col.windows.index(self.focused_window_id)
            if idx > 0:
                col.windows[idx - 1], col.windows[idx] = (
                    col.windows[idx],
                    col.windows[idx - 1],
                )
        elif action == "set-column-width":
            _, col, _ = self._focused_column()
            col.width = float(rest[0].rstrip("%"))
        elif action == "set-column-display":
            _, col, _ = self._focused_column()
            col.display = rest[0]
        elif action == "set-window-width":
            wid = int(rest[1]) if rest[0] == "--id" else self.focused_window_id
            assert wid is not None
            w = int(rest[-1].rstrip("%"))
            _, col, _ = self._find_window(wid)
            if col is not None:
                col.width = float(w)
            else:
                _, h = self.window_sizes.get(wid, (w, 300))
                self.window_sizes[wid] = (w, h)
        elif action == "set-window-height":
            wid = int(rest[1]) if rest[0] == "--id" else self.focused_window_id
            assert wid is not None
            self.height_commands.append((wid, rest[-1]))
            ws_id, col, _ = self._find_window(wid)
            if col is not None:
                col.heights[wid] = rest[-1]
            else:
                w, _ = self.window_sizes.get(wid, (400, 300))
                self.window_sizes[wid] = (w, int(rest[-1].rstrip("%")))
        elif action == "move-window-to-floating":
            wid = int(rest[1])
            ws_id, was_floating = self._detach_window(wid)
            if not was_floating:
                self.floating[ws_id].append(wid)
            else:
                self.floating[ws_id].append(wid)
        elif action == "move-window-to-tiling":
            wid = int(rest[1])
            ws_id, _ = self._detach_window(wid)
            self.columns[ws_id].append(FakeColumn(windows=[wid]))
        elif action == "move-floating-window":
            wid = int(rest[rest.index("--id") + 1])
            x = float(rest[rest.index("-x") + 1])
            y = float(rest[rest.index("-y") + 1])
            self.floating_pos[wid] = (x, y)
        else:
            raise AssertionError(f"unexpected action {action}")
        return ""


LANDSCAPE = "DP-3"
VERTICAL = "DP-2"


def numbered_desktop(focused: str) -> FakeNiri:
    """Numerically named workspaces whose names differ from their indices."""
    return FakeNiri(
        {
            LANDSCAPE: ["1", "scratchpad", "2", "3", "4", "5", "6", None],
            VERTICAL: ["7", "8", "9", "10", None],
        },
        focused=focused,
    )


class TestNiriWorkspaceReferences(unittest.TestCase):
    def test_placement_reaches_the_saved_output_and_workspace(self) -> None:
        targets = [
            (LANDSCAPE, "5", 6),
            (LANDSCAPE, "3", 4),
            (VERTICAL, "9", 3),
            (LANDSCAPE, None, 8),
            (VERTICAL, None, 5),
        ]
        for output, name, idx in targets:
            for focused in (LANDSCAPE, VERTICAL):
                for start in (LANDSCAPE, VERTICAL):
                    with self.subTest(
                        output=output, name=name, focused=focused, start=start
                    ):
                        niri = numbered_desktop(focused)
                        niri.windows[1] = niri.outputs[start][0][0]
                        target = WindowState(
                            window_id=9,
                            app_id="firefox",
                            title="t",
                            output=output,
                            workspace_name=name,
                            workspace_idx=idx,
                        )
                        backend = NiriBackend(
                            niri_bin="niri", run_fn=niri.run, request_fn=niri.request
                        )
                        backend.apply_window_placement(
                            1, target, output, target.workspace_ref
                        )
                        self.assertEqual(niri.location(1), (output, name))
                        self.assertEqual(niri.move_focus_flags, [False])
                        self.assertEqual(niri.focused, focused)
                        self.assertEqual(niri.focused_workspaces, [])

    def test_restore_focus_scopes_an_index_to_its_output(self) -> None:
        niri = numbered_desktop(LANDSCAPE)
        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        backend.restore_focus({VERTICAL: "5", LANDSCAPE: "5"}, VERTICAL, "9")
        self.assertEqual(
            niri.focused_workspaces,
            [
                niri.ws_id(VERTICAL, None),
                niri.ws_id(LANDSCAPE, "5"),
                niri.ws_id(VERTICAL, "9"),
            ],
        )

    def test_ensure_workspaces_moves_the_numbered_workspace_itself(self) -> None:
        niri = numbered_desktop(LANDSCAPE)
        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        moved = niri.ws_id(VERTICAL, "7")
        backend.ensure_workspaces(
            [WorkspaceState(id=1, idx=1, output="gone", name="7")],
            output_map={"gone": LANDSCAPE},
        )
        self.assertEqual(niri._find(moved), (LANDSCAPE, "7"))

    def test_unnamed_workspace_index_does_not_collide_with_named_workspace(
        self,
    ) -> None:
        # Output has named "5" at idx 6 and an unnamed workspace at idx 5.
        niri = FakeNiri(
            {LANDSCAPE: ["1", "2", "3", "4", None, "5"]},
            focused=LANDSCAPE,
        )
        start_ws = niri.ws_id(LANDSCAPE, "1")
        niri.add_window(1, start_ws)
        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        target = WindowState(
            window_id=9,
            app_id="foot",
            title="unnamed-5",
            output=LANDSCAPE,
            workspace_name=None,
            workspace_idx=5,
        )
        backend.apply_window_placement(1, target, LANDSCAPE, target.workspace_ref)
        self.assertEqual(niri.location(1), (LANDSCAPE, None))


class TestNiriWorkspaceLayoutRestore(unittest.TestCase):
    def test_restore_mixed_columns_stacks_widths_tabbed_and_floating_from_scrambled_order(
        self,
    ) -> None:
        niri = numbered_desktop(LANDSCAPE)
        ws1 = niri.ws_id(LANDSCAPE, "1")
        ws3 = niri.ws_id(LANDSCAPE, "3")
        # Windows open in scrambled order on ws3, with two wrongly stacked and flt tiled.
        niri.add_window(23, ws3)  # c2r3
        niri.add_window(40, ws3)  # flt (currently tiled)
        niri.add_window(32, ws3, column_idx=1)  # c3r2 wrongly stacked with c2r3
        niri.add_window(11, ws3)  # c1
        niri.add_window(21, ws3)  # c2r1
        niri.add_window(31, ws3)  # c3r1
        niri.add_window(22, ws3)  # c2r2

        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        placements = [
            (
                11,
                WindowState(
                    window_id=1,
                    app_id="foot",
                    title="c1",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=1,
                    tile_width=300.0,
                ),
            ),
            (
                21,
                WindowState(
                    window_id=2,
                    app_id="foot",
                    title="c2r1",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=2,
                    row_idx=1,
                    tile_width=450.0,
                    tile_height=250.0,
                ),
            ),
            (
                22,
                WindowState(
                    window_id=3,
                    app_id="foot",
                    title="c2r2",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=2,
                    row_idx=2,
                    tile_width=450.0,
                    tile_height=250.0,
                ),
            ),
            (
                23,
                WindowState(
                    window_id=4,
                    app_id="foot",
                    title="c2r3",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=2,
                    row_idx=3,
                    tile_width=450.0,
                    tile_height=250.0,
                ),
            ),
            (
                31,
                WindowState(
                    window_id=5,
                    app_id="foot",
                    title="c3r1",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=3,
                    row_idx=1,
                    column_display="tabbed",
                    tile_width=400.0,
                    tile_height=767.0,
                ),
            ),
            (
                32,
                WindowState(
                    window_id=6,
                    app_id="foot",
                    title="c3r2",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=3,
                    row_idx=2,
                    column_display="tabbed",
                    tile_width=400.0,
                    tile_height=767.0,
                ),
            ),
            (
                40,
                WindowState(
                    window_id=7,
                    app_id="foot",
                    title="flt",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    is_floating=True,
                    window_width=350,
                    window_height=250,
                    floating_x=120.0,
                    floating_y=60.0,
                ),
            ),
        ]

        for wid, tgt in placements:
            backend.apply_window_placement(wid, tgt, LANDSCAPE, tgt.workspace_ref)
        backend.apply_workspace_layout(LANDSCAPE, "1", placements)

        self.assertEqual(niri.move_focus_flags, [False] * len(placements))
        self.assertEqual(niri.ws_columns(ws1), [[11], [21, 22, 23], [31, 32]])
        self.assertEqual([c.width for c in niri.columns[ws1]], [300.0, 450.0, 400.0])
        self.assertEqual(
            [c.display for c in niri.columns[ws1]], ["normal", "normal", "tabbed"]
        )
        # Tabbed column tiles must not have set-window-height called on them.
        height_wids = {wid for wid, _ in niri.height_commands}
        self.assertNotIn(31, height_wids)
        self.assertNotIn(32, height_wids)
        self.assertEqual(niri.floating[ws1], [40])
        self.assertEqual(niri.window_sizes[40], (350, 250))
        self.assertEqual(niri.floating_pos[40], (120.0, 60.0))

    def test_restore_expels_managed_row1_from_mixed_managed_unmanaged_column(
        self,
    ) -> None:
        niri = numbered_desktop(LANDSCAPE)
        ws1 = niri.ws_id(LANDSCAPE, "1")
        # Live col 1 has managed window 10 at row 1 stacked above bystander 99 at row 2.
        niri.add_window(10, ws1)
        niri.add_window(99, ws1, column_idx=1)
        niri.add_window(20, ws1)

        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        placements = [
            (
                20,
                WindowState(
                    window_id=1,
                    app_id="foot",
                    title="top",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=1,
                ),
            ),
            (
                10,
                WindowState(
                    window_id=2,
                    app_id="foot",
                    title="bottom",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=2,
                ),
            ),
        ]
        backend.apply_workspace_layout(LANDSCAPE, "1", placements)
        self.assertEqual(niri.ws_columns(ws1), [[20, 10], [99]])

    def test_restore_preserves_order_with_bystanders_when_sub_starts_left_of_top(
        self,
    ) -> None:
        niri = numbered_desktop(LANDSCAPE)
        ws1 = niri.ws_id(LANDSCAPE, "1")
        # B2 (22) starts to the LEFT of bystanders (90, 91) and B1 (21).
        niri.add_window(22, ws1)
        niri.add_window(90, ws1)
        niri.add_window(91, ws1)
        niri.add_window(21, ws1)
        niri.active_window_by_ws[ws1] = 90
        niri.focused_window_id = 90

        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        placements = [
            (
                21,
                WindowState(
                    window_id=1,
                    app_id="foot",
                    title="B1",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=2,
                    row_idx=1,
                    tile_width=500.0,
                ),
            ),
            (
                22,
                WindowState(
                    window_id=2,
                    app_id="foot",
                    title="B2",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=2,
                    row_idx=2,
                    tile_width=500.0,
                ),
            ),
        ]
        backend.apply_workspace_layout(LANDSCAPE, "1", placements)
        self.assertEqual(niri.ws_columns(ws1), [[90], [21, 22], [91]])
        self.assertEqual(niri.focused_window_id, 90)

    def test_restore_with_missing_column_preserves_relative_order(self) -> None:
        niri = numbered_desktop(LANDSCAPE)
        ws1 = niri.ws_id(LANDSCAPE, "1")
        niri.add_window(40, ws1)
        niri.add_window(10, ws1)
        niri.add_window(30, ws1)

        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        # Saved column 2 failed to start; 1, 3, 4 must still land in order [10], [30], [40].
        placements = [
            (
                10,
                WindowState(
                    window_id=1,
                    app_id="foot",
                    title="c1",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=1,
                ),
            ),
            (
                30,
                WindowState(
                    window_id=3,
                    app_id="foot",
                    title="c3",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=3,
                    row_idx=1,
                ),
            ),
            (
                40,
                WindowState(
                    window_id=4,
                    app_id="foot",
                    title="c4",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=4,
                    row_idx=1,
                ),
            ),
        ]
        backend.apply_workspace_layout(LANDSCAPE, "1", placements)
        self.assertEqual(niri.ws_columns(ws1), [[10], [30], [40]])

    def test_restore_stacked_heights_use_proportions_on_smaller_fallback_output(
        self,
    ) -> None:
        niri = numbered_desktop(LANDSCAPE)
        ws1 = niri.ws_id(LANDSCAPE, "1")
        niri.add_window(10, ws1)
        niri.add_window(20, ws1)

        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        # Saved on a 1800px vertical monitor (600 + 1200 = 1800 > 800 on LANDSCAPE).
        placements = [
            (
                10,
                WindowState(
                    window_id=1,
                    app_id="foot",
                    title="top",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=1,
                    tile_height=600.0,
                ),
            ),
            (
                20,
                WindowState(
                    window_id=2,
                    app_id="foot",
                    title="bottom",
                    output=LANDSCAPE,
                    workspace_name="1",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=2,
                    tile_height=1200.0,
                ),
            ),
        ]
        backend.apply_workspace_layout(LANDSCAPE, "1", placements)
        self.assertEqual(niri.ws_columns(ws1), [[10, 20]])
        self.assertEqual(niri.height_commands, [(10, "33%"), (20, "67%")])

    def test_single_app_restart_merges_below_live_peer_without_focus_switch(
        self,
    ) -> None:
        niri = numbered_desktop(LANDSCAPE)
        ws7 = niri.ws_id(VERTICAL, "7")
        # vesktop (id=50) stayed open in col 1; restarted firefox (id=60) landed in col 2.
        niri.add_window(50, ws7)
        niri.add_window(60, ws7)
        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        placements = [
            (
                60,
                WindowState(
                    window_id=9,
                    app_id="firefox",
                    title="FF",
                    output=VERTICAL,
                    workspace_name="7",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=2,
                    tile_width=700.0,
                    tile_height=380.0,
                    extra={
                        "column_peers": [
                            {"window_id": 50, "app_id": "vesktop", "row_idx": 1}
                        ]
                    },
                ),
            )
        ]
        backend.apply_workspace_layout(VERTICAL, "7", placements)
        self.assertEqual(niri.ws_columns(ws7), [[50, 60]])
        self.assertEqual(niri.columns[ws7][0].width, 700.0)
        # Merged purely with `--id` actions: zero focus-window calls (no flicker).
        self.assertEqual(niri.focus_window_calls, [])

    def test_single_app_restart_merges_above_live_peer_with_move_window_up(
        self,
    ) -> None:
        niri = numbered_desktop(LANDSCAPE)
        ws7 = niri.ws_id(VERTICAL, "7")
        # vesktop (id=50) was row 2; restarted firefox (id=60) was row 1 (top).
        niri.add_window(50, ws7)
        niri.add_window(60, ws7)
        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        placements = [
            (
                60,
                WindowState(
                    window_id=9,
                    app_id="firefox",
                    title="FF",
                    output=VERTICAL,
                    workspace_name="7",
                    workspace_idx=1,
                    column_idx=1,
                    row_idx=1,
                    tile_width=700.0,
                    extra={
                        "column_peers": [
                            {"window_id": 50, "app_id": "vesktop", "row_idx": 2}
                        ]
                    },
                ),
            )
        ]
        backend.apply_workspace_layout(VERTICAL, "7", placements)
        self.assertEqual(niri.ws_columns(ws7), [[60, 50]])

    def test_single_window_workspace_avoids_focus_window_and_flicker(self) -> None:
        niri = numbered_desktop(LANDSCAPE)
        ws3 = niri.ws_id(LANDSCAPE, "3")
        niri.add_window(10, ws3, width=600.0)
        backend = NiriBackend(niri_bin="niri", run_fn=niri.run, request_fn=niri.request)
        placements = [
            (
                10,
                WindowState(
                    window_id=1,
                    app_id="firefox",
                    title="solo",
                    output=LANDSCAPE,
                    workspace_name="3",
                    workspace_idx=4,
                    column_idx=1,
                    row_idx=1,
                    tile_width=820.0,
                ),
            )
        ]
        backend.apply_workspace_layout(LANDSCAPE, "3", placements)
        self.assertEqual(niri.ws_columns(ws3), [[10]])
        self.assertEqual(niri.columns[ws3][0].width, 820.0)
        self.assertEqual(niri.focus_window_calls, [])


if __name__ == "__main__":
    unittest.main()
