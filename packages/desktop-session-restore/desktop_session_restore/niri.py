"""Niri compositor backend using `niri msg` JSON IPC and event-stream."""

from __future__ import annotations

import json
import logging
import os
import shutil
import socket
import subprocess
import time
from collections.abc import Callable, Iterator, Sequence
from pathlib import Path
from typing import Any

from .backend import CompositorBackend, CompositorEvent
from .models import (
    OutputInfo,
    Snapshot,
    WindowState,
    WorkspaceState,
    compute_topology_key,
)

logger = logging.getLogger(__name__)


def _read_boot_id() -> str:
    try:
        return (
            Path("/proc/sys/kernel/random/boot_id").read_text(encoding="utf-8").strip()
        )
    except OSError:
        return "unknown-boot"


def parse_niri_outputs(
    outputs_json: dict[str, Any],
    focused_output_name: str | None = None,
) -> list[OutputInfo]:
    """Parse `niri msg -j outputs` JSON into normalized OutputInfo objects."""
    result: list[OutputInfo] = []
    for name, info in sorted(outputs_json.items()):
        if not isinstance(info, dict):
            continue
        logical = info.get("logical") or {}
        out_name = str(info.get("name") or name)
        result.append(
            OutputInfo(
                name=out_name,
                make=str(info.get("make") or ""),
                model=str(info.get("model") or ""),
                serial=info.get("serial"),
                x=int(logical.get("x", 0)),
                y=int(logical.get("y", 0)),
                width=int(logical.get("width", 0)),
                height=int(logical.get("height", 0)),
                scale=float(logical.get("scale", 1.0)),
                is_focused=(out_name == focused_output_name),
            )
        )
    return result


def parse_niri_workspaces(
    workspaces_json: list[dict[str, Any]],
) -> list[WorkspaceState]:
    """Parse `niri msg -j workspaces` JSON into normalized WorkspaceState objects."""
    workspaces: list[WorkspaceState] = []
    for ws in workspaces_json:
        if not isinstance(ws, dict):
            continue
        workspaces.append(
            WorkspaceState(
                id=int(ws["id"]),
                idx=int(ws.get("idx", 1)),
                output=str(ws.get("output") or ""),
                name=ws.get("name"),
                is_active=bool(ws.get("is_active", False)),
                is_focused=bool(ws.get("is_focused", False)),
                active_window_id=ws.get("active_window_id"),
            )
        )
    return sorted(workspaces, key=lambda w: (w.output, w.idx, str(w.id)))


def parse_niri_windows(
    windows_json: list[dict[str, Any]],
    workspaces: Sequence[WorkspaceState],
    outputs: Sequence[OutputInfo] | None = None,
) -> list[WindowState]:
    """Parse `niri msg -j windows` JSON joined with workspaces."""
    ws_by_id = {ws.id: ws for ws in workspaces}
    output_height_by_name = {
        out.name: out.height for out in (outputs or ()) if out.height > 0
    }
    windows: list[WindowState] = []
    # Track tiled windows per (workspace_id, column_idx) to infer tabbed columns.
    tiled_by_column: dict[tuple[int | str | None, int], list[WindowState]] = {}
    for win in windows_json:
        if not isinstance(win, dict):
            continue
        ws_id = win.get("workspace_id")
        ws = ws_by_id.get(ws_id) if ws_id is not None else None
        layout = win.get("layout") or {}
        pos = layout.get("pos_in_scrolling_layout")
        col_idx = int(pos[0]) if isinstance(pos, list) and len(pos) >= 2 else None
        row_idx = int(pos[1]) if isinstance(pos, list) and len(pos) >= 2 else None
        col_display_raw = layout.get("column_display")
        col_display = (
            str(col_display_raw).lower() if col_display_raw is not None else None
        )
        tile_size = layout.get("tile_size")
        tile_w = (
            float(tile_size[0])
            if isinstance(tile_size, list) and len(tile_size) >= 2
            else None
        )
        tile_h = (
            float(tile_size[1])
            if isinstance(tile_size, list) and len(tile_size) >= 2
            else None
        )
        win_size = layout.get("window_size")
        win_w = (
            int(win_size[0])
            if isinstance(win_size, list) and len(win_size) >= 2
            else None
        )
        win_h = (
            int(win_size[1])
            if isinstance(win_size, list) and len(win_size) >= 2
            else None
        )
        float_pos = layout.get("tile_pos_in_workspace_view")
        float_x = (
            float(float_pos[0])
            if isinstance(float_pos, list) and len(float_pos) >= 2
            else None
        )
        float_y = (
            float(float_pos[1])
            if isinstance(float_pos, list) and len(float_pos) >= 2
            else None
        )

        wstate = WindowState(
            window_id=int(win["id"]),
            app_id=str(win.get("app_id") or ""),
            title=str(win.get("title") or ""),
            output=ws.output if ws else "",
            workspace_name=ws.name if ws else None,
            workspace_idx=ws.idx if ws else 1,
            is_floating=bool(win.get("is_floating", False)),
            is_focused=bool(win.get("is_focused", False)),
            pid=int(win["pid"]) if win.get("pid") is not None else None,
            column_idx=col_idx,
            row_idx=row_idx,
            column_display=col_display,
            tile_width=tile_w,
            tile_height=tile_h,
            window_width=win_w,
            window_height=win_h,
            floating_x=float_x,
            floating_y=float_y,
        )
        windows.append(wstate)
        if not wstate.is_floating and col_idx is not None:
            tiled_by_column.setdefault((ws_id, col_idx), []).append(wstate)

    # niri 26.04 does not report column display mode in `niri msg -j windows`.
    # In a tabbed column, every tile gets the full column height, so for >= 2
    # tiles their heights sum to more than the output height (impossible in a
    # normal vertical stack). Also record sibling window ids in each multi-window
    # column so an in-session single-app restart can re-stack with still-open peers.
    for col_windows in tiled_by_column.values():
        if len(col_windows) < 2:
            continue
        ordered_col = sorted(
            col_windows,
            key=lambda w: (
                w.row_idx if w.row_idx is not None else 999,
                str(w.window_id),
            ),
        )
        for win in ordered_col:
            win.extra["column_peers"] = [
                {
                    "window_id": other.window_id,
                    "app_id": other.app_id,
                    "row_idx": other.row_idx,
                }
                for other in ordered_col
                if other.window_id != win.window_id
            ]
        if any(w.column_display is not None for w in col_windows):
            continue
        out_h = output_height_by_name.get(col_windows[0].output, 0)
        if out_h <= 0:
            continue
        heights = [w.tile_height for w in col_windows]
        if (
            all(h is not None and h > 0 for h in heights)
            and sum(h for h in heights if h is not None) > out_h
        ):
            for w in col_windows:
                w.column_display = "tabbed"

    return windows


def parse_niri_event(raw: dict[str, Any]) -> CompositorEvent:
    """Normalize a single JSON object from `niri msg -j event-stream`."""
    if "WindowClosed" in raw:
        payload = raw["WindowClosed"] or {}
        return CompositorEvent(
            kind="window_closed",
            window_id=payload.get("id"),
            raw=raw,
        )
    if "WindowOpenedOrChanged" in raw:
        payload = raw["WindowOpenedOrChanged"] or {}
        win = payload.get("window") or {}
        return CompositorEvent(
            kind="window_opened",
            window_id=win.get("id"),
            app_id=win.get("app_id"),
            raw=raw,
        )
    if "WindowLayoutsChanged" in raw or "WindowsChanged" in raw:
        return CompositorEvent(kind="layout_changed", raw=raw)
    if (
        "WorkspacesChanged" in raw
        or "WorkspaceActivated" in raw
        or "WorkspaceActiveWindowChanged" in raw
    ):
        return CompositorEvent(kind="workspace_changed", raw=raw)
    if "OutputsChanged" in raw:
        return CompositorEvent(kind="outputs_changed", raw=raw)
    return CompositorEvent(kind="other", raw=raw)


class NiriBackend(CompositorBackend):
    """Niri IPC backend implemented via `niri msg`."""

    name = "niri"

    def __init__(
        self,
        *,
        niri_bin: str | None = None,
        socket_path: str | None = None,
        run_fn: Callable[[list[str]], str] | None = None,
        request_fn: Callable[[dict[str, Any]], None] | None = None,
    ) -> None:
        self.niri_bin = niri_bin or shutil.which("niri") or "niri"
        self.socket_path = socket_path or os.environ.get("NIRI_SOCKET")
        self._run_fn = run_fn
        self._request_fn = request_fn
        self._event_proc: subprocess.Popen[str] | None = None

    def _env(self) -> dict[str, str]:
        env = dict(os.environ)
        if self.socket_path:
            env["NIRI_SOCKET"] = self.socket_path
        return env

    def _run(self, args: list[str]) -> str:
        cmd = [self.niri_bin, *args]
        if self._run_fn is not None:
            return self._run_fn(cmd)
        proc = subprocess.run(
            cmd,
            env=self._env(),
            capture_output=True,
            text=True,
            check=True,
            timeout=10,
        )
        return proc.stdout

    def _msg_json(self, *args: str) -> Any:
        raw = self._run(["msg", "-j", *args])
        return json.loads(raw) if raw.strip() else None

    def _action(self, *args: str) -> None:
        self._run(["msg", "action", *args])

    def _request(self, action: str, **arguments: Any) -> None:
        """Send an action over the IPC socket, which can address workspaces by id.

        `niri msg` takes only a name or an index, and reads a numeric name such
        as "5" as an index on whichever monitor the action applies to.
        """
        payload = {action: arguments}
        if self._request_fn is not None:
            self._request_fn(payload)
            return
        if not self.socket_path:
            raise RuntimeError("NIRI_SOCKET is not set")
        with socket.socket(socket.AF_UNIX) as sock:
            sock.settimeout(10)
            sock.connect(self.socket_path)
            sock.sendall(json.dumps({"Action": payload}).encode() + b"\n")
            with sock.makefile(encoding="utf-8") as stream:
                reply = json.loads(stream.readline())
        if "Err" in reply:
            raise RuntimeError(f"niri rejected {action}: {reply['Err']}")

    def _workspace_id(
        self,
        reference: str,
        output: str | None,
        *,
        prefer_index: bool = False,
    ) -> int:
        """Resolve a saved workspace name, or index on `output`, to a niri id."""
        workspaces = self.get_workspaces()
        on_output = [w for w in workspaces if w.output == output]
        match: WorkspaceState | None = None
        if prefer_index and reference.isdigit() and on_output:
            idx = min(int(reference), max(w.idx for w in on_output))
            match = next((w for w in on_output if w.idx == idx), None)
        if match is None:
            match = next((w for w in on_output if w.name == reference), None)
        if match is None and reference.isdigit() and on_output:
            # An unnamed workspace; its index may exceed what exists now.
            idx = min(int(reference), max(w.idx for w in on_output))
            match = next((w for w in on_output if w.idx == idx), None)
        if match is None:
            match = next((w for w in workspaces if w.name == reference), None)
        if match is None:
            raise RuntimeError(f"No workspace {reference!r} for output {output!r}")
        return int(match.id)

    def instance_id(self) -> str:
        sock = self.socket_path or os.environ.get("NIRI_SOCKET") or "default"
        return f"niri:{_read_boot_id()}:{os.path.basename(sock)}"

    def get_outputs(self) -> list[OutputInfo]:
        outputs_json = self._msg_json("outputs") or {}
        focused_name: str | None = None
        try:
            focused = self._msg_json("focused-output")
            if isinstance(focused, dict) and focused.get("name"):
                focused_name = str(focused["name"])
        except (subprocess.SubprocessError, ValueError):
            pass
        return parse_niri_outputs(outputs_json, focused_output_name=focused_name)

    def get_workspaces(self) -> list[WorkspaceState]:
        return parse_niri_workspaces(self._msg_json("workspaces") or [])

    def get_windows(self) -> list[WindowState]:
        workspaces = self.get_workspaces()
        return parse_niri_windows(self._msg_json("windows") or [], workspaces)

    def capture_snapshot(self) -> Snapshot:
        outputs = self.get_outputs()
        workspaces = self.get_workspaces()
        windows = parse_niri_windows(
            self._msg_json("windows") or [], workspaces, outputs=outputs
        )
        focused_ws = next((w for w in workspaces if w.is_focused), None)
        focused_out = (
            focused_ws.output
            if focused_ws
            else next((o.name for o in outputs if o.is_focused), None)
        )
        return Snapshot(
            compositor=self.name,
            topology_key=compute_topology_key(outputs),
            timestamp=time.time(),
            outputs=outputs,
            workspaces=workspaces,
            windows=windows,
            focused_output=focused_out,
            focused_workspace=focused_ws.reference if focused_ws else None,
        )

    def close(self) -> None:
        proc = self._event_proc
        if proc is not None and proc.poll() is None:
            proc.terminate()

    def iter_events(self) -> Iterator[CompositorEvent]:
        proc = subprocess.Popen(
            [self.niri_bin, "msg", "-j", "event-stream"],
            env=self._env(),
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            bufsize=1,
        )
        self._event_proc = proc
        assert proc.stdout is not None
        try:
            for line in proc.stdout:
                stripped = line.strip()
                if not stripped:
                    continue
                try:
                    raw = json.loads(stripped)
                except ValueError:
                    logger.debug(
                        "Skipping non-JSON line from event-stream: %s", stripped
                    )
                    continue
                if isinstance(raw, dict):
                    yield parse_niri_event(raw)
        finally:
            self._event_proc = None
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()

    def ensure_workspaces(
        self,
        workspaces: list[WorkspaceState],
        output_map: dict[str, str],
    ) -> None:
        named = [ws for ws in workspaces if ws.name]
        if not named:
            return

        # Process in idx order per mapped output so workspace indices stay predictable.
        ordered = sorted(
            named,
            key=lambda ws: (output_map.get(ws.output, ws.output), ws.idx),
        )
        for ws in ordered:
            assert ws.name is not None
            target_output = output_map.get(ws.output, ws.output)
            live_workspaces = self.get_workspaces()
            existing = next((w for w in live_workspaces if w.name == ws.name), None)
            if existing is not None:
                if existing.output != target_output and target_output:
                    self._request(
                        "MoveWorkspaceToMonitor",
                        output=target_output,
                        reference={"Id": existing.id},
                    )
                continue

            if not target_output:
                continue

            self._action("focus-monitor", target_output)
            on_output = [w for w in live_workspaces if w.output == target_output]
            # Prefer an unnamed workspace with no active window (Niri always keeps a trailing empty workspace).
            unnamed_empty = [
                w for w in on_output if not w.name and w.active_window_id is None
            ]
            if unnamed_empty:
                chosen = unnamed_empty[0]
                self._action("focus-workspace", str(chosen.idx))
                self._action("set-workspace-name", ws.name)
            else:
                # Fallback: name the focused workspace on the target output.
                self._action("set-workspace-name", ws.name)

    def apply_window_placement(
        self,
        live_window_id: int | str,
        target: WindowState,
        target_output: str,
        target_workspace: str,
    ) -> None:
        wid = str(live_window_id)
        live_windows = self.get_windows()
        live = next((w for w in live_windows if str(w.window_id) == wid), None)
        if live is None:
            raise RuntimeError(f"Window {wid} disappeared before placement")

        # niri ignores a move to the workspace the window is already on.
        self._request(
            "MoveWindowToWorkspace",
            window_id=int(live_window_id),
            reference={
                "Id": self._workspace_id(
                    target.workspace_name or target_workspace,
                    target_output or live.output,
                    prefer_index=(target.workspace_name is None),
                )
            },
            focus=False,
        )

        if target.is_floating and not live.is_floating:
            self._action("move-window-to-floating", "--id", wid)
        elif not target.is_floating and live.is_floating:
            self._action("move-window-to-tiling", "--id", wid)

    def apply_workspace_layout(
        self,
        target_output: str,
        target_workspace: str,
        placements: list[tuple[int | str, WindowState]],
    ) -> None:
        tiled = [(wid, tgt) for wid, tgt in placements if not tgt.is_floating]
        floating = [(wid, tgt) for wid, tgt in placements if tgt.is_floating]

        if tiled:
            self._apply_tiled_layout(tiled, target_output=target_output)

        for wid, tgt in floating:
            wid_str = str(wid)
            if tgt.window_width and tgt.window_width > 0:
                self._action("set-window-width", "--id", wid_str, str(tgt.window_width))
            if tgt.window_height and tgt.window_height > 0:
                self._action(
                    "set-window-height", "--id", wid_str, str(tgt.window_height)
                )
            if tgt.floating_x is not None and tgt.floating_y is not None:
                self._action(
                    "move-floating-window",
                    "--id",
                    wid_str,
                    "-x",
                    str(int(round(tgt.floating_x))),
                    "-y",
                    str(int(round(tgt.floating_y))),
                )

    def _apply_tiled_layout(
        self,
        tiled: list[tuple[int | str, WindowState]],
        *,
        target_output: str = "",
    ) -> None:
        # Group by saved column index, preserving ascending column and row order.
        columns: dict[tuple[int, int], list[tuple[int | str, WindowState]]] = {}
        fallback_col = 0
        for wid, tgt in tiled:
            if tgt.column_idx is not None:
                col_key = (0, tgt.column_idx)
            else:
                col_key = (1, fallback_col)
                fallback_col += 1
            columns.setdefault(col_key, []).append((wid, tgt))

        sorted_column_entries: list[
            tuple[int | None, list[tuple[int | str, WindowState]]]
        ] = [
            (
                col_key[1] if col_key[0] == 0 else None,
                sorted(
                    col_items,
                    key=lambda item: (
                        item[1].row_idx if item[1].row_idx is not None else 999,
                        str(item[0]),
                    ),
                ),
            )
            for col_key, col_items in sorted(columns.items(), key=lambda kv: kv[0])
        ]

        raw_windows = self._msg_json("windows") or []
        raw_workspaces = self._msg_json("workspaces") or []
        target_ws_id = next(
            (
                w.get("workspace_id")
                for w in raw_windows
                if str(w["id"]) == str(tiled[0][0])
            ),
            None,
        )
        previous_focus = next(
            (
                ws.get("active_window_id")
                for ws in raw_workspaces
                if ws["id"] == target_ws_id
            ),
            None,
        )

        # Build an in-memory model of live tiled columns on this workspace so we
        # can skip no-op moves and avoid `focus-window` (which switches workspaces
        # and flickers) whenever `--id` actions suffice.
        managed_ids = {str(wid) for wid, _ in tiled}
        live_by_col: dict[int, list[tuple[int, str]]] = {}
        live_width_by_id: dict[str, float] = {}
        for win in raw_windows:
            if win.get("workspace_id") != target_ws_id or win.get("is_floating"):
                continue
            wid_str = str(win["id"])
            layout = win.get("layout") or {}
            pos = layout.get("pos_in_scrolling_layout")
            tile_size = layout.get("tile_size")
            if isinstance(tile_size, list) and len(tile_size) >= 2:
                live_width_by_id[wid_str] = float(tile_size[0])
            if isinstance(pos, list) and len(pos) >= 2:
                live_by_col.setdefault(int(pos[0]), []).append((int(pos[1]), wid_str))

        live_cols: list[list[str]] = [
            [wid_str for _, wid_str in sorted(entries, key=lambda e: e[0])]
            for _, entries in sorted(live_by_col.items(), key=lambda kv: kv[0])
        ]
        # Ensure every managed window is tracked even in minimal unit-test mocks
        # that omit `pos_in_scrolling_layout`.
        tracked_ids = {wid_str for col in live_cols for wid_str in col}
        for _, col_items in sorted_column_entries:
            for wid, _ in col_items:
                wid_str = str(wid)
                if wid_str not in tracked_ids:
                    live_cols.append([wid_str])
                    tracked_ids.add(wid_str)

        def col_of(wid_str: str) -> int:
            for idx, col in enumerate(live_cols):
                if wid_str in col:
                    return idx
            raise RuntimeError(f"Window {wid_str} not found on target workspace")

        touched_focus = False

        def move_col_to_index(wid_str: str, target_zero_based: int) -> None:
            nonlocal touched_focus
            cur = col_of(wid_str)
            clamped = min(max(target_zero_based, 0), len(live_cols) - 1)
            if cur == clamped:
                return
            self._action("focus-window", "--id", wid_str)
            self._action("move-column-to-index", str(clamped + 1))
            touched_focus = True
            col = live_cols.pop(cur)
            live_cols.insert(clamped, col)

        def move_col_to_last(wid_str: str) -> None:
            nonlocal touched_focus
            cur = col_of(wid_str)
            if cur == len(live_cols) - 1:
                return
            self._action("focus-window", "--id", wid_str)
            self._action("move-column-to-last")
            touched_focus = True
            live_cols.append(live_cols.pop(cur))

        def consume_left(wid_str: str) -> None:
            cur = col_of(wid_str)
            self._action("consume-or-expel-window-left", "--id", wid_str)
            if cur > 0 and len(live_cols[cur]) == 1:
                live_cols[cur - 1].append(wid_str)
                live_cols.pop(cur)

        # Step 1: Expel any managed window currently in a multi-window column so
        # every managed window starts in its own single-window column.
        for _, col_items in sorted_column_entries:
            for wid, _ in col_items:
                wid_str = str(wid)
                cur = col_of(wid_str)
                if len(live_cols[cur]) > 1:
                    self._action("consume-or-expel-window-right", "--id", wid_str)
                    live_cols[cur].remove(wid_str)
                    live_cols.insert(cur + 1, [wid_str])

        output_height = 0
        if target_output:
            try:
                outputs = self.get_outputs()
                output_height = next(
                    (o.height for o in outputs if o.name == target_output), 0
                )
            except (subprocess.SubprocessError, OSError, RuntimeError, ValueError):
                output_height = 0

        def apply_width(wid_str: str, tgt: WindowState) -> None:
            width_px = (
                int(round(tgt.tile_width))
                if tgt.tile_width and tgt.tile_width > 0
                else (
                    tgt.window_width
                    if tgt.window_width and tgt.window_width > 0
                    else None
                )
            )
            if width_px is None:
                return
            cur_w = live_width_by_id.get(wid_str)
            if cur_w is not None and abs(cur_w - width_px) <= 1.0:
                return
            # `set-window-width --id` resizes the window's column without
            # focusing the window or switching workspaces.
            self._action("set-window-width", "--id", wid_str, str(width_px))

        def apply_stack_display_and_heights(
            col_items: list[tuple[int | str, WindowState]],
            *,
            total_tiles: int,
        ) -> None:
            nonlocal touched_focus
            if total_tiles <= 1:
                return
            is_tabbed = any(
                sub_tgt.column_display == "tabbed" for _, sub_tgt in col_items
            )
            if is_tabbed:
                self._action("focus-window", "--id", str(col_items[0][0]))
                self._action("set-column-display", "tabbed")
                touched_focus = True
                return
            heights: list[tuple[int | str, int]] = []
            for sub_id, sub_tgt in col_items:
                height_px = (
                    int(round(sub_tgt.tile_height))
                    if sub_tgt.tile_height and sub_tgt.tile_height > 0
                    else (sub_tgt.window_height or 0)
                )
                if height_px > 0:
                    heights.append((sub_id, height_px))
            total_h = sum(h for _, h in heights)
            use_proportion = (
                output_height > 0
                and len(heights) == total_tiles
                and total_h > output_height
            )
            for sub_id, height_px in heights:
                val = (
                    f"{max(1, round(100 * height_px / total_h))}%"
                    if use_proportion
                    else str(height_px)
                )
                self._action("set-window-height", "--id", str(sub_id), val)

        # Step 2: Separate columns that belong to a still-live unmanaged peer
        # (e.g. single-app restart of a window that was stacked with another app)
        # from standalone managed columns.
        unmanaged_live_ids = {
            wid_str
            for col in live_cols
            for wid_str in col
            if wid_str not in managed_ids
        }
        peer_merges: list[
            tuple[str, dict[str, int], list[tuple[int | str, WindowState]]]
        ] = []
        standalone_entries: list[
            tuple[int | None, list[tuple[int | str, WindowState]]]
        ] = []
        for saved_col, col_items in sorted_column_entries:
            peer_anchor: str | None = None
            peer_rows: dict[str, int] = {}
            for _, tgt in col_items:
                for peer in tgt.extra.get("column_peers") or ():
                    if not isinstance(peer, dict):
                        continue
                    pid_str = str(peer.get("window_id"))
                    if pid_str in unmanaged_live_ids:
                        if peer_anchor is None:
                            peer_anchor = pid_str
                        if peer.get("row_idx") is not None:
                            peer_rows[pid_str] = int(peer["row_idx"])
            if peer_anchor is not None:
                peer_merges.append((peer_anchor, peer_rows, col_items))
            else:
                standalone_entries.append((saved_col, col_items))

        # Step 3: Merge peer-attached windows back into their live peer column.
        for peer_anchor, peer_rows, col_items in peer_merges:
            for wid, _ in col_items:
                wid_str = str(wid)
                peer_col = col_of(peer_anchor)
                cur_col = col_of(wid_str)
                if cur_col != peer_col + 1:
                    target_idx = peer_col if cur_col < peer_col else peer_col + 1
                    move_col_to_index(wid_str, target_idx)
                consume_left(wid_str)

            # Reorder tiles vertically only if any managed tile belongs above a peer.
            peer_col = col_of(peer_anchor)
            desired_row: dict[str, int] = dict(peer_rows)
            for wid, tgt in col_items:
                if tgt.row_idx is not None:
                    desired_row[str(wid)] = tgt.row_idx
            col_list = live_cols[peer_col]
            for idx in range(1, len(col_list)):
                wid_str = col_list[idx]
                row_val = desired_row.get(wid_str)
                if row_val is None:
                    continue
                pos = idx
                while pos > 0:
                    above_val = desired_row.get(col_list[pos - 1])
                    if above_val is not None and above_val <= row_val:
                        break
                    self._action("focus-window", "--id", wid_str)
                    self._action("move-window-up")
                    touched_focus = True
                    col_list[pos - 1], col_list[pos] = col_list[pos], col_list[pos - 1]
                    pos -= 1

            apply_width(str(col_items[0][0]), col_items[0][1])
            apply_stack_display_and_heights(col_items, total_tiles=len(col_list))

        # Step 4: Place standalone managed columns.
        if standalone_entries:
            num_unmanaged = sum(
                1 for col in live_cols if any(w not in managed_ids for w in col)
            )
            # Compute target 0-based indices for standalone columns.
            target_indices: list[int] = []
            prev_idx = -1
            for i, (saved_col, _) in enumerate(standalone_entries, start=1):
                if num_unmanaged == 0:
                    target_indices.append(i - 1)
                elif saved_col is not None:
                    t_idx = max(prev_idx + 1, min(saved_col - 1, num_unmanaged + i - 1))
                    target_indices.append(t_idx)
                    prev_idx = t_idx
                else:
                    t_idx = num_unmanaged + i - 1
                    target_indices.append(t_idx)
                    prev_idx = t_idx

            # Fast path: when every standalone column is single-window and
            # already sitting at its target index, avoid moving anything.
            already_ordered = all(
                len(col_items) == 1 and col_of(str(col_items[0][0])) == t_idx
                for (_, col_items), t_idx in zip(
                    standalone_entries, target_indices, strict=True
                )
            )
            if not already_ordered:
                for _, col_items in standalone_entries:
                    top_str = str(col_items[0][0])
                    move_col_to_last(top_str)
                    for sub_id, _ in col_items[1:]:
                        sub_str = str(sub_id)
                        move_col_to_last(sub_str)
                        consume_left(sub_str)

                if num_unmanaged > 0:
                    for (_, col_items), t_idx in zip(
                        standalone_entries, target_indices, strict=True
                    ):
                        move_col_to_index(str(col_items[0][0]), t_idx)

            for _, col_items in standalone_entries:
                apply_width(str(col_items[0][0]), col_items[0][1])
                apply_stack_display_and_heights(col_items, total_tiles=len(col_items))

        if touched_focus and previous_focus is not None:
            self._action("focus-window", "--id", str(previous_focus))

    def restore_workspace_window_focus(self, live_window_ids: list[int | str]) -> None:
        if not live_window_ids:
            return
        errors = (subprocess.SubprocessError, OSError, RuntimeError, ValueError)
        try:
            active_ids = {ws.active_window_id for ws in self.get_workspaces()}
        except errors:
            active_ids = set()
        for wid in live_window_ids:
            if wid not in active_ids:
                try:
                    self._action("focus-window", "--id", str(wid))
                except errors as exc:
                    logger.debug("Failed focusing window %s: %s", wid, exc)

    def restore_focus(
        self,
        active_workspaces_by_output: dict[str, str],
        focused_output: str | None,
        focused_workspace: str | None,
    ) -> None:
        def focus_workspace(reference: str, output: str | None) -> None:
            workspace_id = self._workspace_id(reference, output)
            self._request("FocusWorkspace", reference={"Id": workspace_id})

        errors = (subprocess.SubprocessError, OSError, RuntimeError, ValueError)
        try:
            live_workspaces = self.get_workspaces()
        except errors:
            live_workspaces = []
        active_id_by_output = {
            ws.output: int(ws.id) for ws in live_workspaces if ws.is_active
        }
        focused_live_ws = next((ws for ws in live_workspaces if ws.is_focused), None)

        switched = False
        for output, ws_ref in active_workspaces_by_output.items():
            if not output or not ws_ref:
                continue
            try:
                target_id = self._workspace_id(ws_ref, output)
                if active_id_by_output.get(output) == target_id:
                    continue
                self._request("FocusWorkspace", reference={"Id": target_id})
                switched = True
            except errors as exc:
                logger.debug(
                    "Failed focusing workspace %s on %s: %s", ws_ref, output, exc
                )
        if focused_output and (
            switched
            or focused_live_ws is None
            or focused_live_ws.output != focused_output
        ):
            try:
                self._action("focus-monitor", focused_output)
                switched = True
            except errors as exc:
                logger.debug("Failed focusing monitor %s: %s", focused_output, exc)
        if focused_workspace:
            try:
                target_id = self._workspace_id(focused_workspace, focused_output)
                if (
                    switched
                    or focused_live_ws is None
                    or int(focused_live_ws.id) != target_id
                ):
                    focus_workspace(focused_workspace, focused_output)
            except errors as exc:
                logger.debug("Failed focusing workspace %s: %s", focused_workspace, exc)
