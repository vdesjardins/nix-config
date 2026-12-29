"""Compositor backend and identity provider interfaces."""

from __future__ import annotations

from abc import ABC, abstractmethod
from collections.abc import Iterator
from dataclasses import dataclass
from typing import Any

from .models import OutputInfo, Snapshot, WindowState, WorkspaceState


@dataclass(frozen=True)
class CompositorEvent:
    """Normalized compositor event emitted by a backend event stream."""

    kind: str  # window_closed | window_opened | layout_changed | workspace_changed | outputs_changed | other
    window_id: int | str | None = None
    app_id: str | None = None
    raw: dict[str, Any] | None = None


class IdentityProvider(ABC):
    """Extension point for durable per-window identity (e.g. Firefox extension in nix-21b.2)."""

    @abstractmethod
    def handles_app(self, app_id: str) -> bool:
        """Return True if this provider owns identity matching for app_id."""

    @abstractmethod
    def capture_identities(
        self,
        backend: CompositorBackend,
        windows: list[WindowState],
    ) -> dict[int | str, str]:
        """Return mapping of live window_id -> durable identity_token."""

    @abstractmethod
    def match_windows(
        self,
        backend: CompositorBackend,
        saved: list[WindowState],
        live: list[WindowState],
    ) -> tuple[dict[int | str, WindowState], list[tuple[WindowState, str]]]:
        """Match live windows to saved windows fail-closed.

        Returns (matched_by_live_id, failures[(saved_window, reason)]).
        Must refuse missing, duplicate, or stale tokens without moving windows.
        """


class CompositorBackend(ABC):
    """Compositor-agnostic backend interface (implemented by Niri, Hyprland, etc.)."""

    name: str = ""

    @abstractmethod
    def instance_id(self) -> str:
        """Return a unique identifier for the current compositor instance."""

    @abstractmethod
    def get_outputs(self) -> list[OutputInfo]:
        """Return currently connected outputs."""

    @abstractmethod
    def get_workspaces(self) -> list[WorkspaceState]:
        """Return current workspaces."""

    @abstractmethod
    def get_windows(self) -> list[WindowState]:
        """Return currently open windows."""

    @abstractmethod
    def capture_snapshot(self) -> Snapshot:
        """Capture a complete normalized Snapshot of the live desktop."""

    @abstractmethod
    def iter_events(self) -> Iterator[CompositorEvent]:
        """Yield normalized compositor events until the compositor disconnects."""

    def close(self) -> None:  # noqa: B027
        """Interrupt any active event stream so the daemon can shut down promptly."""

    def prepare_launch(  # noqa: B027
        self,
        targets: list[tuple[WindowState, str, str]],
        timeout_seconds: float,
    ) -> None:
        """Hint where soon-to-be-launched (window, output, workspace) should map."""

    def finish_launch(self) -> None:  # noqa: B027
        """Withdraw any prepare_launch hints once the launched windows have mapped."""

    @abstractmethod
    def ensure_workspaces(
        self,
        workspaces: list[WorkspaceState],
        output_map: dict[str, str],
    ) -> None:
        """Ensure named workspaces exist on their mapped target outputs."""

    @abstractmethod
    def apply_window_placement(
        self,
        live_window_id: int | str,
        target: WindowState,
        target_output: str,
        target_workspace: str,
    ) -> None:
        """Move a single window to its target output, workspace, and floating/tiling mode."""

    @abstractmethod
    def apply_workspace_layout(
        self,
        target_output: str,
        target_workspace: str,
        placements: list[tuple[int | str, WindowState]],
    ) -> None:
        """Restore column/stack order, column widths, and floating geometry on a workspace."""

    def restore_workspace_window_focus(  # noqa: B027
        self, live_window_ids: list[int | str]
    ) -> None:
        """Select restored windows before reactivating the saved workspaces."""

    @abstractmethod
    def restore_focus(
        self,
        active_workspaces_by_output: dict[str, str],
        focused_output: str | None,
        focused_workspace: str | None,
    ) -> None:
        """Restore active workspace per output and final focused output/workspace."""
