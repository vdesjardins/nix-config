"""Unit tests for NiriBackend JSON parsing and IPC action sequences."""

from __future__ import annotations

import json
import unittest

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
        self.assertIn(["move-column-to-index", "1"], actions)
        self.assertIn(["set-column-width", "700"], actions)
        self.assertIn(["move-column-to-index", "2"], actions)
        self.assertIn(["consume-or-expel-window-left", "--id", "12"], actions)
        self.assertIn(["set-column-width", "520"], actions)
        self.assertIn(["set-window-width", "--id", "13", "400"], actions)
        self.assertIn(["set-window-height", "--id", "13", "300"], actions)
        self.assertIn(
            ["move-floating-window", "--id", "13", "-x", "100", "-y", "50"], actions
        )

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
                    [{"id": i, "app_id": "foot", "workspace_id": 5} for i in (10, 99)]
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


class FakeNiri:
    """The part of niri 26.04 that workspace references depend on.

    A number passed to the CLI is an index, never a name. Window and workspace
    moves apply it to the window's monitor and the focused monitor respectively,
    clamped to the last workspace. Only ids and names cross monitors.
    """

    def __init__(self, workspaces: dict[str, list[str | None]], focused: str) -> None:
        self.outputs: dict[str, list[tuple[int, str | None]]] = {}
        next_id = 100
        for output, names in workspaces.items():
            self.outputs[output] = []
            for name in names:
                self.outputs[output].append((next_id, name))
                next_id += 1
        self.focused = focused
        self.windows: dict[int, int] = {}
        self.focused_workspaces: list[int] = []
        self.move_focus_flags: list[bool] = []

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
        self.windows[window_id] = ws_id
        self.move_focus_flags.append(focus)
        if focus:
            self.focused = self._find(ws_id)[0]
            self.focused_workspaces.append(ws_id)

    def _move_workspace(self, ws_id: int, target: str) -> None:
        source = self._find(ws_id)[0]
        entry = next(e for e in self.outputs[source] if e[0] == ws_id)
        self.outputs[source].remove(entry)
        self.outputs[target].insert(len(self.outputs[target]) - 1, entry)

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
        elif kind == "MoveWorkspaceToMonitor":
            self._move_workspace(args["reference"]["Id"], args["output"])
        else:
            raise AssertionError(f"unexpected request {kind}")

    def run(self, cmd: list[str]) -> str:
        args = cmd[1:]
        if args == ["msg", "-j", "workspaces"]:
            return json.dumps(
                [
                    {"id": i, "idx": idx, "name": name, "output": output}
                    for output, entries in self.outputs.items()
                    for idx, (i, name) in enumerate(entries, start=1)
                ]
            )
        if args == ["msg", "-j", "windows"]:
            return json.dumps(
                [
                    {"id": wid, "app_id": "firefox", "workspace_id": ws}
                    for wid, ws in self.windows.items()
                ]
            )
        action, rest = args[2], args[3:]
        if action == "focus-monitor":
            self.focused = rest[0]
        elif action == "move-window-to-monitor":
            wid = int(rest[1])
            if self.location(wid)[0] != rest[2]:
                self.windows[wid] = self.outputs[rest[2]][0][0]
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
        elif action == "move-workspace-to-monitor":
            self._move_workspace(self._resolve(rest[1], self.focused), rest[2])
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


if __name__ == "__main__":
    unittest.main()
