"""Hyprland (>= 0.55, Lua config) backend using `hyprctl` and the socket2 event stream."""

from __future__ import annotations

import itertools
import json
import logging
import os
import re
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

# Swaps, resizes and floating moves emit no socket2 event.
GEOMETRY_POLL_SECONDS = 5.0

_EVENT_KINDS = {
    "openwindow": "window_opened",
    "closewindow": "window_closed",
    "movewindowv2": "layout_changed",
    "changefloatingmode": "layout_changed",
    "activewindowv2": "layout_changed",
    "workspacev2": "workspace_changed",
    "focusedmonv2": "workspace_changed",
    "createworkspacev2": "workspace_changed",
    "destroyworkspacev2": "workspace_changed",
    "moveworkspacev2": "workspace_changed",
    "monitoraddedv2": "outputs_changed",
    "monitorremovedv2": "outputs_changed",
}


def lua_string(value: str) -> str:
    """Quote `value` as a Lua string literal."""
    out = []
    for char in value:
        if char in ('"', "\\"):
            out.append("\\" + char)
        elif ord(char) < 32 or ord(char) == 127:
            out.append(f"\\{ord(char):03d}")
        else:
            out.append(char)
    return '"' + "".join(out) + '"'


def workspace_selector(reference: str) -> str:
    """Turn a normalized workspace reference into a Hyprland workspace selector."""
    if reference.isdigit() or reference.startswith(("special:", "name:")):
        return reference
    return f"name:{reference}"


def _workspace_reference(data: dict[str, Any]) -> tuple[str | None, int]:
    """Return (name, idx): numbered workspaces are referenced by id, others by name."""
    number = data.get("id")
    if isinstance(number, int) and number > 0:
        return (None, number)
    return (str(data.get("name") or ""), 0)


def parse_hyprland_outputs(monitors: list[dict[str, Any]]) -> list[OutputInfo]:
    """Parse `hyprctl -j monitors` into logical-coordinate OutputInfo objects."""
    result = []
    for mon in monitors:
        if mon.get("disabled"):
            continue
        scale = float(mon.get("scale") or 1.0)
        width, height = int(mon.get("width", 0)), int(mon.get("height", 0))
        # Odd transforms are quarter turns.
        if int(mon.get("transform", 0)) % 2:
            width, height = height, width
        result.append(
            OutputInfo(
                name=str(mon["name"]),
                make=str(mon.get("make") or ""),
                model=str(mon.get("model") or ""),
                serial=mon.get("serial") or None,
                x=int(mon.get("x", 0)),
                y=int(mon.get("y", 0)),
                width=round(width / scale),
                height=round(height / scale),
                scale=scale,
                is_focused=bool(mon.get("focused", False)),
            )
        )
    return sorted(result, key=lambda o: o.name)


def parse_hyprland_workspaces(
    workspaces: list[dict[str, Any]],
    monitors: list[dict[str, Any]],
) -> list[WorkspaceState]:
    active: dict[str, str] = {}
    focused: str | None = None
    for mon in monitors:
        address = str((mon.get("activeWorkspace") or {}).get("address") or "")
        active[str(mon.get("name"))] = address
        if mon.get("focused"):
            focused = address

    result = []
    for ws in workspaces:
        address = str(ws.get("address") or "")
        output = str(ws.get("monitor") or "")
        name, idx = _workspace_reference(ws)
        last = str(ws.get("lastwindow") or "")
        result.append(
            WorkspaceState(
                id=address,
                idx=idx,
                output=output,
                name=name,
                is_active=active.get(output) == address,
                is_focused=focused == address,
                active_window_id=last if last not in ("", "0x0") else None,
            )
        )
    return sorted(result, key=lambda w: (w.output, w.idx, str(w.id)))


def assign_tile_slots(windows: Sequence[WindowState]) -> None:
    """Record each tiled window's slot as edge ranks, independent of split ratios."""
    by_workspace: dict[str, list[WindowState]] = {}
    for win in windows:
        if not win.is_floating and "rect" in win.extra:
            by_workspace.setdefault(win.workspace_ref, []).append(win)

    for group in by_workspace.values():
        rects = [w.extra["rect"] for w in group]
        xs = sorted({edge for r in rects for edge in (r[0], r[0] + r[2])})
        ys = sorted({edge for r in rects for edge in (r[1], r[1] + r[3])})
        for win, (x, y, width, height) in zip(group, rects, strict=True):
            win.extra["slot"] = [
                xs.index(x),
                ys.index(y),
                xs.index(x + width),
                ys.index(y + height),
            ]
            win.extra["tile_count"] = len(group)


def parse_hyprland_windows(
    clients: list[dict[str, Any]],
    monitors: list[dict[str, Any]],
) -> list[WindowState]:
    """Parse `hyprctl -j clients`; floating positions are stored output-relative."""
    by_id = {mon.get("id"): mon for mon in monitors}
    active = next((c for c in clients if c.get("focusHistoryID") == 0), None)
    windows = []
    for client in clients:
        if not client.get("mapped", True):
            continue
        mon = by_id.get(client.get("monitor")) or {}
        name, idx = _workspace_reference(client.get("workspace") or {})
        x, y = client.get("at") or (0, 0)
        width, height = client.get("size") or (0, 0)
        floating = bool(client.get("floating", False))
        win = WindowState(
            window_id=str(client["address"]),
            app_id=str(client.get("class") or ""),
            title=str(client.get("title") or ""),
            output=str(mon.get("name") or ""),
            workspace_name=name,
            workspace_idx=idx,
            is_floating=floating,
            is_focused=client is active,
            pid=int(client["pid"]) if int(client.get("pid", 0)) > 0 else None,
            window_width=int(width),
            window_height=int(height),
            floating_x=float(x - int(mon.get("x", 0))) if floating else None,
            floating_y=float(y - int(mon.get("y", 0))) if floating else None,
        )
        if not (floating or client.get("fullscreen") or client.get("grouped")):
            win.extra["rect"] = [int(x), int(y), int(width), int(height)]
        windows.append(win)
    assign_tile_slots(windows)
    return windows


def parse_hyprland_event(line: str) -> CompositorEvent:
    """Normalize one `EVENT>>DATA` line from socket2."""
    name, _, data = line.partition(">>")
    kind = _EVENT_KINDS.get(name, "other")
    window_id: str | None = None
    app_id: str | None = None
    if name == "openwindow":
        fields = data.split(",", 3)
        window_id = f"0x{fields[0]}"
        app_id = fields[2] if len(fields) > 2 else None
    elif name == "closewindow":
        window_id = f"0x{data}"
    return CompositorEvent(
        kind=kind,
        window_id=window_id,
        app_id=app_id,
        raw={"event": name, "data": data},
    )


def plan_tile_swaps(
    placements: Sequence[tuple[int | str, WindowState]],
    live: Sequence[WindowState],
) -> list[tuple[str, str]] | None:
    """Return the swaps that put placed windows back into their saved tile slots.

    Returns None when the workspace cannot reproduce the saved arrangement (different
    window count or split shape); split trees are never reconstructed.
    """
    wanted: dict[tuple[int, ...], str] = {}
    for wid, target in placements:
        slot = target.extra.get("slot")
        if slot is None or target.extra.get("tile_count") != len(live):
            return None
        wanted[tuple(slot)] = str(wid)
    if len(wanted) != len(placements) or any("slot" not in w.extra for w in live):
        return None

    occupant = {tuple(w.extra["slot"]): str(w.window_id) for w in live}
    if len(occupant) != len(live) or not set(wanted) <= set(occupant):
        return None
    position = {wid: slot for slot, wid in occupant.items()}
    if not set(wanted.values()) <= set(position):
        return None

    swaps: list[tuple[str, str]] = []
    for slot, wid in sorted(wanted.items()):
        other = occupant[slot]
        if other == wid:
            continue
        source = position[wid]
        swaps.append((wid, other))
        occupant[slot], occupant[source] = wid, other
        position[wid], position[other] = slot, source
    return swaps


class HyprlandBackend(CompositorBackend):
    """Hyprland IPC backend: `hyprctl -j` queries and `hyprctl eval` Lua dispatch."""

    name = "hyprland"

    def __init__(
        self,
        *,
        hyprctl_bin: str | None = None,
        instance_signature: str | None = None,
        run_fn: Callable[[list[str]], str] | None = None,
    ) -> None:
        self.hyprctl_bin = hyprctl_bin or shutil.which("hyprctl") or "hyprctl"
        self.instance_signature = instance_signature or os.environ.get(
            "HYPRLAND_INSTANCE_SIGNATURE"
        )
        self._run_fn = run_fn
        self._event_socket: socket.socket | None = None
        self._launch_rules: list[str] = []
        self._rule_counter = itertools.count()

    def _run(self, args: list[str]) -> str:
        cmd = [self.hyprctl_bin, *args]
        if self._run_fn is not None:
            return self._run_fn(cmd)
        env = dict(os.environ)
        if self.instance_signature:
            env["HYPRLAND_INSTANCE_SIGNATURE"] = self.instance_signature
        proc = subprocess.run(
            cmd, env=env, capture_output=True, text=True, check=True, timeout=10
        )
        return proc.stdout

    def _query(self, what: str) -> list[dict[str, Any]]:
        return json.loads(self._run(["-j", what]))

    def _eval(self, code: str) -> None:
        answer = self._run(["eval", code]).strip()
        if answer != "ok":
            raise RuntimeError(f"hyprctl eval failed: {answer}")

    def _eval_without_warps(self, dispatchers: Sequence[str]) -> None:
        """Run dispatchers in one compositor callback without moving the cursor."""
        body = "".join(
            f"do local r = hl.dispatch({d}) "
            'if r and not r.ok then error(r.error or "dispatch failed") end end\n'
            for d in dispatchers
        )
        self._eval(
            'local no_warps = hl.get_config("cursor.no_warps")\n'
            "hl.config({ cursor = { no_warps = true } })\n"
            f"local ok, err = pcall(function()\n{body}end)\n"
            "hl.config({ cursor = { no_warps = no_warps == true } })\n"
            "if not ok then error(err) end"
        )

    def instance_id(self) -> str:
        return f"hyprland:{self.instance_signature or 'default'}"

    def get_outputs(self) -> list[OutputInfo]:
        return parse_hyprland_outputs(self._query("monitors"))

    def get_workspaces(self) -> list[WorkspaceState]:
        return parse_hyprland_workspaces(
            self._query("workspaces"), self._query("monitors")
        )

    def get_windows(self) -> list[WindowState]:
        return parse_hyprland_windows(self._query("clients"), self._query("monitors"))

    def capture_snapshot(self) -> Snapshot:
        monitors = self._query("monitors")
        outputs = parse_hyprland_outputs(monitors)
        workspaces = parse_hyprland_workspaces(self._query("workspaces"), monitors)
        focused = next((w for w in workspaces if w.is_focused), None)
        return Snapshot(
            compositor=self.name,
            topology_key=compute_topology_key(outputs),
            timestamp=time.time(),
            outputs=outputs,
            workspaces=workspaces,
            windows=parse_hyprland_windows(self._query("clients"), monitors),
            focused_output=focused.output if focused else None,
            focused_workspace=focused.reference if focused else None,
        )

    def _event_socket_path(self) -> Path:
        if not self.instance_signature:
            raise RuntimeError("HYPRLAND_INSTANCE_SIGNATURE is not set")
        runtime = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
        return Path(runtime) / "hypr" / self.instance_signature / ".socket2.sock"

    def _geometry_fingerprint(self) -> list[tuple[Any, ...]] | None:
        try:
            return sorted(
                (
                    c.get("address"),
                    (c.get("workspace") or {}).get("address"),
                    tuple(c.get("at") or ()),
                    tuple(c.get("size") or ()),
                    c.get("floating"),
                )
                for c in self._query("clients")
            )
        except (OSError, ValueError, subprocess.SubprocessError):
            return None

    def close(self) -> None:
        sock = self._event_socket
        if sock is not None:
            try:
                sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    def iter_events(self) -> Iterator[CompositorEvent]:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
            sock.connect(str(self._event_socket_path()))
            sock.settimeout(GEOMETRY_POLL_SECONDS)
            self._event_socket = sock
            fingerprint = self._geometry_fingerprint()
            next_poll = time.monotonic() + GEOMETRY_POLL_SECONDS
            buffer = b""
            try:
                while True:
                    try:
                        chunk = sock.recv(4096)
                    except TimeoutError:
                        chunk = None
                    if chunk == b"":
                        return
                    if chunk:
                        buffer += chunk
                        *lines, buffer = buffer.split(b"\n")
                        for line in lines:
                            yield parse_hyprland_event(line.decode(errors="replace"))
                    if time.monotonic() >= next_poll:
                        next_poll = time.monotonic() + GEOMETRY_POLL_SECONDS
                        current = self._geometry_fingerprint()
                        if current is not None and current != fingerprint:
                            fingerprint = current
                            yield CompositorEvent(kind="layout_changed")
            finally:
                self._event_socket = None

    def prepare_launch(
        self,
        targets: list[tuple[WindowState, str, str]],
        timeout_seconds: float,
    ) -> None:
        """Make new windows map silently on their workspace instead of the focused one.

        A class rule can name only one workspace, so apps whose pending windows span
        several are left to post-map placement.
        """
        by_class: dict[str, set[str]] = {}
        for win, _output, workspace in targets:
            by_class.setdefault(win.app_id, set()).add(workspace)

        for app_class, workspaces in by_class.items():
            if len(workspaces) != 1 or not re.fullmatch(r"[\w.-]+", app_class):
                continue
            rule = f"desktop-session-restore-{os.getpid()}-{next(self._rule_counter)}"
            match = "^" + app_class.replace(".", "\\.") + "$"
            workspace = workspace_selector(next(iter(workspaces))) + " silent"
            name = lua_string(rule)
            try:
                # The timer disables the rule even if this process dies first.
                self._eval(
                    f"hl.window_rule({{ name = {name}, "
                    f"match = {{ class = {lua_string(match)} }}, "
                    f"workspace = {lua_string(workspace)} }})\n"
                    f"hl.timer(function() hl.window_rule({{ name = {name}, "
                    "enabled = false }) end, "
                    f'{{ timeout = {int(timeout_seconds * 1000)}, type = "oneshot" }})'
                )
                self._launch_rules.append(rule)
            except (RuntimeError, subprocess.SubprocessError) as exc:
                logger.warning("Launch rule for %s failed: %s", app_class, exc)

    def finish_launch(self) -> None:
        while self._launch_rules:
            name = lua_string(self._launch_rules.pop())
            try:
                self._eval(f"hl.window_rule({{ name = {name}, enabled = false }})")
            except (RuntimeError, subprocess.SubprocessError) as exc:
                logger.warning("Disabling launch rule %s failed: %s", name, exc)

    def _move_workspace(self, reference: str, output: str) -> None:
        workspace = next(
            (w for w in self.get_workspaces() if w.reference == reference), None
        )
        if workspace is None or not output or workspace.output == output:
            return
        self._eval_without_warps(
            [
                "hl.dsp.workspace.move({ "
                f"workspace = {lua_string(workspace_selector(reference))}, "
                f"monitor = {lua_string(output)} }})"
            ]
        )

    def ensure_workspaces(
        self,
        workspaces: list[WorkspaceState],
        output_map: dict[str, str],
    ) -> None:
        # Hyprland creates workspaces on first use; only existing ones can be moved here.
        for ws in workspaces:
            self._move_workspace(ws.reference, output_map.get(ws.output, ws.output))

    def apply_window_placement(
        self,
        live_window_id: int | str,
        target: WindowState,
        target_output: str,
        target_workspace: str,
    ) -> None:
        live = next(
            (w for w in self.get_windows() if w.window_id == live_window_id), None
        )
        if live is None:
            raise RuntimeError(f"Window {live_window_id} disappeared before placement")

        window = lua_string(f"address:{live_window_id}")
        if live.workspace_ref != target_workspace:
            selector = lua_string(workspace_selector(target_workspace))
            self._eval_without_warps(
                [
                    f"hl.dsp.window.move({{ workspace = {selector}, "
                    f"follow = false, window = {window} }})"
                ]
            )
        self._move_workspace(target_workspace, target_output)

        if target.is_floating != live.is_floating:
            action = lua_string("enable" if target.is_floating else "disable")
            self._eval_without_warps(
                [f"hl.dsp.window.float({{ action = {action}, window = {window} }})"]
            )

    def apply_workspace_layout(
        self,
        target_output: str,
        target_workspace: str,
        placements: list[tuple[int | str, WindowState]],
    ) -> None:
        tiled = [(wid, tgt) for wid, tgt in placements if not tgt.is_floating]
        if tiled:
            self._apply_tile_order(target_workspace, tiled)

        output = next((o for o in self.get_outputs() if o.name == target_output), None)
        for wid, tgt in placements:
            if not tgt.is_floating:
                continue
            window = lua_string(f"address:{wid}")
            dispatchers = []
            if tgt.window_width and tgt.window_height:
                dispatchers.append(
                    f"hl.dsp.window.resize({{ x = {tgt.window_width}, "
                    f"y = {tgt.window_height}, window = {window} }})"
                )
            if output and tgt.floating_x is not None and tgt.floating_y is not None:
                dispatchers.append(
                    f"hl.dsp.window.move({{ x = {output.x + round(tgt.floating_x)}, "
                    f"y = {output.y + round(tgt.floating_y)}, window = {window} }})"
                )
            if dispatchers:
                self._eval_without_warps(dispatchers)

    def _apply_tile_order(
        self,
        target_workspace: str,
        tiled: list[tuple[int | str, WindowState]],
    ) -> None:
        live = [
            w
            for w in self.get_windows()
            if w.workspace_ref == target_workspace and not w.is_floating
        ]
        swaps = plan_tile_swaps(tiled, live)
        if swaps is None:
            logger.info(
                "Keeping tile order on workspace %s: arrangement differs",
                target_workspace,
            )
            return
        if not swaps:
            return
        self._eval_without_warps(
            [
                "hl.dsp.window.swap({ "
                f"window = {lua_string(f'address:{first}')}, "
                f"target = {lua_string(f'address:{second}')} }})"
                for first, second in swaps
            ]
        )

    def restore_focus(
        self,
        active_workspaces_by_output: dict[str, str],
        focused_output: str | None,
        focused_workspace: str | None,
    ) -> None:
        steps: list[tuple[str, str]] = []
        for output, reference in active_workspaces_by_output.items():
            if output and reference:
                steps += [("monitor", output), ("workspace", reference)]
        if focused_output:
            steps.append(("monitor", focused_output))
        if focused_workspace:
            steps.append(("workspace", focused_workspace))

        for field, value in steps:
            if field == "workspace":
                # Focusing a special workspace toggles its visibility.
                if value.startswith("special:"):
                    continue
                value = workspace_selector(value)
            try:
                self._eval_without_warps(
                    [f"hl.dsp.focus({{ {field} = {lua_string(value)} }})"]
                )
            except (RuntimeError, subprocess.SubprocessError) as exc:
                logger.debug("Failed focusing %s %s: %s", field, value, exc)
