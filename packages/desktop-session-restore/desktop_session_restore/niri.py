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
) -> list[WindowState]:
    """Parse `niri msg -j windows` JSON joined with workspaces."""
    ws_by_id = {ws.id: ws for ws in workspaces}
    windows: list[WindowState] = []
    for win in windows_json:
        if not isinstance(win, dict):
            continue
        ws_id = win.get("workspace_id")
        ws = ws_by_id.get(ws_id) if ws_id is not None else None
        layout = win.get("layout") or {}
        pos = layout.get("pos_in_scrolling_layout")
        col_idx = int(pos[0]) if isinstance(pos, list) and len(pos) >= 2 else None
        row_idx = int(pos[1]) if isinstance(pos, list) and len(pos) >= 2 else None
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

        windows.append(
            WindowState(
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
                tile_width=tile_w,
                tile_height=tile_h,
                window_width=win_w,
                window_height=win_h,
                floating_x=float_x,
                floating_y=float_y,
            )
        )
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

    def _workspace_id(self, reference: str, output: str | None) -> int:
        """Resolve a saved workspace name, or index on `output`, to a niri id."""
        workspaces = self.get_workspaces()
        on_output = [w for w in workspaces if w.output == output]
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
        windows = parse_niri_windows(self._msg_json("windows") or [], workspaces)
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
            self._apply_tiled_layout(tiled)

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
    ) -> None:
        # Group by saved column index, preserving ascending column and row order.
        columns: dict[int, list[tuple[int | str, WindowState]]] = {}
        fallback_col = 1000
        for wid, tgt in tiled:
            col_key = tgt.column_idx if tgt.column_idx is not None else fallback_col
            if tgt.column_idx is None:
                fallback_col += 1
            columns.setdefault(col_key, []).append((wid, tgt))

        sorted_columns = [
            sorted(
                col_items,
                key=lambda item: (
                    item[1].row_idx if item[1].row_idx is not None else 999,
                    str(item[0]),
                ),
            )
            for _, col_items in sorted(columns.items(), key=lambda kv: kv[0])
        ]

        # niri only reorders the focused column, so remember which window had
        # focus on this workspace and give it back afterwards.
        previous_focus = self._active_window_id(tiled[0][0])

        # First, expel any window that is currently stacked in a multi-window column
        # so column-index moves operate cleanly on single-window columns.
        live_by_id = {str(w.window_id): w for w in self.get_windows()}
        for col_items in sorted_columns:
            for wid, _ in col_items:
                lwin = live_by_id.get(str(wid))
                if lwin and lwin.row_idx is not None and lwin.row_idx > 1:
                    self._action("consume-or-expel-window-right", "--id", str(wid))

        # Place columns left-to-right and rebuild stacks within each column.
        for col_pos, col_items in enumerate(sorted_columns, start=1):
            top_id, top_tgt = col_items[0]
            top_str = str(top_id)
            self._action("focus-window", "--id", top_str)
            self._action("move-column-to-index", str(col_pos))

            for sub_id, _ in col_items[1:]:
                sub_str = str(sub_id)
                self._action("focus-window", "--id", sub_str)
                self._action("move-column-to-index", str(col_pos + 1))
                self._action("consume-or-expel-window-left", "--id", sub_str)

            # Apply saved column width (preferring exact tile_width over window_width).
            width_px = (
                int(round(top_tgt.tile_width))
                if top_tgt.tile_width and top_tgt.tile_width > 0
                else (
                    top_tgt.window_width
                    if top_tgt.window_width and top_tgt.window_width > 0
                    else None
                )
            )
            if width_px is not None:
                self._action("focus-window", "--id", top_str)
                self._action("set-column-width", str(width_px))

            # If column has stacked windows, apply saved per-window heights.
            if len(col_items) > 1:
                for sub_id, sub_tgt in col_items:
                    height_px = (
                        int(round(sub_tgt.tile_height))
                        if sub_tgt.tile_height and sub_tgt.tile_height > 0
                        else sub_tgt.window_height
                    )
                    if height_px and height_px > 0:
                        self._action(
                            "set-window-height", "--id", str(sub_id), str(height_px)
                        )

        if previous_focus is not None:
            self._action("focus-window", "--id", str(previous_focus))

    def _active_window_id(self, window_id: int | str) -> int | None:
        """Return the active window of the workspace holding `window_id`."""
        windows = self._msg_json("windows") or []
        workspace_id = next(
            (w.get("workspace_id") for w in windows if str(w["id"]) == str(window_id)),
            None,
        )
        return next(
            (
                ws.get("active_window_id")
                for ws in self._msg_json("workspaces") or []
                if ws["id"] == workspace_id
            ),
            None,
        )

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
        for output, ws_ref in active_workspaces_by_output.items():
            if not output or not ws_ref:
                continue
            try:
                focus_workspace(ws_ref, output)
            except errors as exc:
                logger.debug(
                    "Failed focusing workspace %s on %s: %s", ws_ref, output, exc
                )
        if focused_output:
            try:
                self._action("focus-monitor", focused_output)
            except errors as exc:
                logger.debug("Failed focusing monitor %s: %s", focused_output, exc)
        if focused_workspace:
            try:
                focus_workspace(focused_workspace, focused_output)
            except errors as exc:
                logger.debug("Failed focusing workspace %s: %s", focused_workspace, exc)
