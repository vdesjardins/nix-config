"""Core data models for desktop session snapshots, topology keys, and restore reports."""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from typing import Any

SCHEMA_VERSION = 1


@dataclass(frozen=True)
class OutputInfo:
    """Connected compositor output geometry and identity."""

    name: str
    make: str = ""
    model: str = ""
    serial: str | None = None
    x: int = 0
    y: int = 0
    width: int = 0
    height: int = 0
    scale: float = 1.0
    is_focused: bool = False

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> OutputInfo:
        return cls(
            name=str(data["name"]),
            make=str(data.get("make", "")),
            model=str(data.get("model", "")),
            serial=data.get("serial"),
            x=int(data.get("x", 0)),
            y=int(data.get("y", 0)),
            width=int(data.get("width", 0)),
            height=int(data.get("height", 0)),
            scale=float(data.get("scale", 1.0)),
            is_focused=bool(data.get("is_focused", False)),
        )


@dataclass(frozen=True)
class WorkspaceState:
    """Compositor workspace state."""

    id: int | str
    idx: int
    output: str
    name: str | None = None
    is_active: bool = False
    is_focused: bool = False
    active_window_id: int | str | None = None

    @property
    def reference(self) -> str:
        """Stable workspace reference preferring explicit name over index."""
        return self.name if self.name else str(self.idx)

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> WorkspaceState:
        return cls(
            id=data["id"],
            idx=int(data.get("idx", 1)),
            output=str(data.get("output", "")),
            name=data.get("name"),
            is_active=bool(data.get("is_active", False)),
            is_focused=bool(data.get("is_focused", False)),
            active_window_id=data.get("active_window_id"),
        )


@dataclass
class LaunchSpec:
    """How to relaunch an application window on restore."""

    kind: str = "generic"  # generic | desktop | terminal | herdr | rex | browser
    argv: list[str] = field(default_factory=list)
    cwd: str | None = None
    desktop_id: str | None = None
    session_name: str | None = None
    profile_dir: str | None = None
    single_instance: bool = False

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any] | None) -> LaunchSpec | None:
        if not data:
            return None
        return cls(
            kind=str(data.get("kind", "generic")),
            argv=[str(x) for x in data.get("argv", [])],
            cwd=data.get("cwd"),
            desktop_id=data.get("desktop_id"),
            session_name=data.get("session_name"),
            profile_dir=data.get("profile_dir"),
            single_instance=bool(data.get("single_instance", False)),
        )


@dataclass
class WindowState:
    """Saved or live compositor window state."""

    window_id: int | str
    app_id: str
    title: str
    output: str
    workspace_name: str | None
    workspace_idx: int
    is_floating: bool = False
    is_focused: bool = False
    pid: int | None = None
    column_idx: int | None = None
    row_idx: int | None = None
    column_display: str | None = None
    tile_width: float | None = None
    tile_height: float | None = None
    window_width: int | None = None
    window_height: int | None = None
    floating_x: float | None = None
    floating_y: float | None = None
    cwd: str | None = None
    launch: LaunchSpec | None = None
    identity_token: str | None = None
    extra: dict[str, Any] = field(default_factory=dict)

    @property
    def workspace_ref(self) -> str:
        return self.workspace_name if self.workspace_name else str(self.workspace_idx)

    def to_dict(self) -> dict[str, Any]:
        d = asdict(self)
        return d

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> WindowState:
        return cls(
            window_id=data["window_id"],
            app_id=str(data.get("app_id", "")),
            title=str(data.get("title", "")),
            output=str(data.get("output", "")),
            workspace_name=data.get("workspace_name"),
            workspace_idx=int(data.get("workspace_idx", 1)),
            is_floating=bool(data.get("is_floating", False)),
            is_focused=bool(data.get("is_focused", False)),
            pid=int(data["pid"]) if data.get("pid") is not None else None,
            column_idx=(
                int(data["column_idx"]) if data.get("column_idx") is not None else None
            ),
            row_idx=int(data["row_idx"]) if data.get("row_idx") is not None else None,
            column_display=data.get("column_display"),
            tile_width=(
                float(data["tile_width"])
                if data.get("tile_width") is not None
                else None
            ),
            tile_height=(
                float(data["tile_height"])
                if data.get("tile_height") is not None
                else None
            ),
            window_width=(
                int(data["window_width"])
                if data.get("window_width") is not None
                else None
            ),
            window_height=(
                int(data["window_height"])
                if data.get("window_height") is not None
                else None
            ),
            floating_x=(
                float(data["floating_x"])
                if data.get("floating_x") is not None
                else None
            ),
            floating_y=(
                float(data["floating_y"])
                if data.get("floating_y") is not None
                else None
            ),
            cwd=data.get("cwd"),
            launch=LaunchSpec.from_dict(data.get("launch")),
            identity_token=data.get("identity_token"),
            extra=dict(data.get("extra", {})),
        )


@dataclass
class Snapshot:
    """Complete desktop layout checkpoint keyed by connected monitor topology."""

    compositor: str
    topology_key: str
    timestamp: float
    outputs: list[OutputInfo] = field(default_factory=list)
    workspaces: list[WorkspaceState] = field(default_factory=list)
    windows: list[WindowState] = field(default_factory=list)
    focused_output: str | None = None
    focused_workspace: str | None = None
    schema_version: int = SCHEMA_VERSION

    def to_dict(self) -> dict[str, Any]:
        return {
            "schema_version": self.schema_version,
            "compositor": self.compositor,
            "topology_key": self.topology_key,
            "timestamp": self.timestamp,
            "outputs": [o.to_dict() for o in self.outputs],
            "workspaces": [w.to_dict() for w in self.workspaces],
            "windows": [w.to_dict() for w in self.windows],
            "focused_output": self.focused_output,
            "focused_workspace": self.focused_workspace,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> Snapshot:
        return cls(
            schema_version=int(data.get("schema_version", SCHEMA_VERSION)),
            compositor=str(data.get("compositor", "")),
            topology_key=str(data.get("topology_key", "")),
            timestamp=float(data.get("timestamp", 0.0)),
            outputs=[OutputInfo.from_dict(o) for o in data.get("outputs", [])],
            workspaces=[
                WorkspaceState.from_dict(w) for w in data.get("workspaces", [])
            ],
            windows=[WindowState.from_dict(w) for w in data.get("windows", [])],
            focused_output=data.get("focused_output"),
            focused_workspace=data.get("focused_workspace"),
        )


@dataclass
class AppExitSnapshot:
    """Per-app pre-exit snapshot saved when all windows of an app close."""

    app_id: str
    topology_key: str
    timestamp: float
    windows: list[WindowState] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "app_id": self.app_id,
            "topology_key": self.topology_key,
            "timestamp": self.timestamp,
            "windows": [w.to_dict() for w in self.windows],
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> AppExitSnapshot:
        return cls(
            app_id=str(data["app_id"]),
            topology_key=str(data.get("topology_key", "")),
            timestamp=float(data.get("timestamp", 0.0)),
            windows=[WindowState.from_dict(w) for w in data.get("windows", [])],
        )


@dataclass
class WindowRestoreOutcome:
    """Per-window result from a restore attempt."""

    app_id: str
    title: str
    status: str  # restored | already_open | skipped | failed
    reason: str = ""
    target_output: str | None = None
    target_workspace: str | None = None
    live_window_id: int | str | None = None
    fallback_output: bool = False

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class RestoreReport:
    """Aggregate result of a login or in-session restore run."""

    mode: str  # login | manual | app_restart
    topology_key: str
    source_topology_key: str
    outcomes: list[WindowRestoreOutcome] = field(default_factory=list)
    fallback_outputs: dict[str, str] = field(default_factory=dict)
    dismissed: bool = False
    skipped_reason: str | None = None

    @property
    def restored_count(self) -> int:
        return sum(1 for o in self.outcomes if o.status in ("restored", "already_open"))

    @property
    def problem_outcomes(self) -> list[WindowRestoreOutcome]:
        return [o for o in self.outcomes if o.status in ("skipped", "failed")]

    @property
    def has_problems(self) -> bool:
        return bool(self.problem_outcomes)

    def to_dict(self) -> dict[str, Any]:
        return {
            "mode": self.mode,
            "topology_key": self.topology_key,
            "source_topology_key": self.source_topology_key,
            "dismissed": self.dismissed,
            "skipped_reason": self.skipped_reason,
            "fallback_outputs": dict(self.fallback_outputs),
            "outcomes": [o.to_dict() for o in self.outcomes],
        }


def compute_topology_key(outputs: list[OutputInfo]) -> str:
    """Compute a deterministic key for the currently connected output topology."""
    names = sorted({o.name for o in outputs if o.name})
    if not names:
        return "none"
    return "+".join(names)


def select_primary_output(outputs: list[OutputInfo]) -> str | None:
    """Choose the primary connected output for missing-output fallback.

    Prefers the focused output, then the output at logical origin (0, 0),
    then the first output sorted by name.
    """
    if not outputs:
        return None
    for out in outputs:
        if out.is_focused:
            return out.name
    for out in outputs:
        if out.x == 0 and out.y == 0:
            return out.name
    return sorted(outputs, key=lambda o: o.name)[0].name
