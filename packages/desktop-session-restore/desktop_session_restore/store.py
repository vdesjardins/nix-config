"""Atomic persistent state store for checkpoints, topology keys, and pre-reboot protection."""

from __future__ import annotations

import json
import os
import tempfile
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .models import SCHEMA_VERSION, AppExitSnapshot, Snapshot

MAX_RECORDED_INSTANCES = 32


@dataclass
class StoreState:
    """Serialized state on disk."""

    schema_version: int = SCHEMA_VERSION
    checkpoints: dict[str, Snapshot] = field(default_factory=dict)
    last_topology_key: str | None = None
    app_snapshots: dict[str, AppExitSnapshot] = field(default_factory=dict)
    restored_instances: dict[str, dict[str, Any]] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        return {
            "schema_version": self.schema_version,
            "checkpoints": {k: v.to_dict() for k, v in self.checkpoints.items()},
            "last_topology_key": self.last_topology_key,
            "app_snapshots": {k: v.to_dict() for k, v in self.app_snapshots.items()},
            "restored_instances": dict(self.restored_instances),
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> StoreState:
        checkpoints = {
            k: Snapshot.from_dict(v)
            for k, v in data.get("checkpoints", {}).items()
            if isinstance(v, dict)
        }
        app_snapshots = {
            k: AppExitSnapshot.from_dict(v)
            for k, v in data.get("app_snapshots", {}).items()
            if isinstance(v, dict)
        }
        return cls(
            schema_version=int(data.get("schema_version", SCHEMA_VERSION)),
            checkpoints=checkpoints,
            last_topology_key=data.get("last_topology_key"),
            app_snapshots=app_snapshots,
            restored_instances=dict(data.get("restored_instances", {})),
        )


class SessionStore:
    """Manages topology-keyed checkpoints, pre-reboot target protection, and app snapshots.

    Pre-reboot target protection:
      When a new compositor instance starts and a saved checkpoint exists, calling
      `protect_login_target(instance_id, current_topology_key)` latches a read-only
      target snapshot in memory and blocks checkpoint overwrites until
      `complete_login_restore(instance_id)` or `dismiss_login_restore(instance_id)`
      is called.
    """

    def __init__(self, state_dir: Path, compositor: str) -> None:
        self.state_dir = state_dir
        self.compositor = compositor
        self.state_file = state_dir / f"{compositor}-state.json"
        self._state = self._load()
        self._protected_instance: str | None = None
        self._protected_target: Snapshot | None = None

    @property
    def is_protected(self) -> bool:
        return self._protected_target is not None

    @property
    def protected_target(self) -> Snapshot | None:
        return self._protected_target

    def _load(self) -> StoreState:
        if not self.state_file.exists():
            return StoreState()
        try:
            raw = json.loads(self.state_file.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                return StoreState.from_dict(raw)
        except (OSError, ValueError, KeyError):
            # Corrupt state file fails safe to empty state rather than crashing daemon.
            return StoreState()
        return StoreState()

    def _save(self) -> None:
        self.state_dir.mkdir(parents=True, exist_ok=True)
        payload = json.dumps(self._state.to_dict(), indent=2, sort_keys=True) + "\n"
        fd, tmp_path = tempfile.mkstemp(
            prefix=f".{self.compositor}-state.",
            suffix=".tmp",
            dir=str(self.state_dir),
        )
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                handle.write(payload)
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(tmp_path, self.state_file)
        except Exception:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
            raise

    def reload(self) -> None:
        """Reload state from disk (useful for CLI commands inspecting live state)."""
        self._state = self._load()

    def has_handled_instance(self, instance_id: str) -> bool:
        return instance_id in self._state.restored_instances

    def instance_status(self, instance_id: str) -> str | None:
        entry = self._state.restored_instances.get(instance_id)
        return str(entry["status"]) if entry and "status" in entry else None

    def get_checkpoint(self, topology_key: str) -> Snapshot | None:
        return self._state.checkpoints.get(topology_key)

    def resolve_restore_target(self, current_topology_key: str) -> Snapshot | None:
        """Resolve the best saved checkpoint for the current output topology.

        Prefers an exact match for `current_topology_key`. If none exists (or it has
        no windows), falls back to `last_topology_key`, then to the most recent
        non-empty checkpoint across any topology so missing-output fallback works.
        """
        exact = self._state.checkpoints.get(current_topology_key)
        if exact and exact.windows:
            return exact

        if self._state.last_topology_key:
            last = self._state.checkpoints.get(self._state.last_topology_key)
            if last and last.windows:
                return last

        non_empty = [s for s in self._state.checkpoints.values() if s.windows]
        if not non_empty:
            return exact
        return max(non_empty, key=lambda s: s.timestamp)

    def protect_login_target(
        self,
        instance_id: str,
        current_topology_key: str,
    ) -> Snapshot | None:
        """Latch and protect the pre-reboot target for this compositor instance.

        Returns the protected Snapshot if login restore should run, or None if this
        instance was already handled or no restorable checkpoint exists.
        """
        if self.has_handled_instance(instance_id):
            return None
        target = self.resolve_restore_target(current_topology_key)
        if target is None or not target.windows:
            # Nothing to restore; mark handled so we don't block checkpointing.
            self._record_instance(instance_id, "no_target")
            return None
        self._protected_instance = instance_id
        self._protected_target = Snapshot.from_dict(target.to_dict())
        return self._protected_target

    def complete_login_restore(self, instance_id: str) -> None:
        """Mark login restore completed and release pre-reboot target protection."""
        self._protected_instance = None
        self._protected_target = None
        self._record_instance(instance_id, "completed")

    def dismiss_login_restore(self, instance_id: str) -> None:
        """Dismiss login restore for this instance and release protection."""
        self._protected_instance = None
        self._protected_target = None
        self._record_instance(instance_id, "dismissed")

    def _record_instance(self, instance_id: str, status: str) -> None:
        self._state.restored_instances[instance_id] = {
            "status": status,
            "timestamp": time.time(),
        }
        # Prune oldest entries to keep state bounded.
        if len(self._state.restored_instances) > MAX_RECORDED_INSTANCES:
            ordered = sorted(
                self._state.restored_instances.items(),
                key=lambda item: float(item[1].get("timestamp", 0.0)),
            )
            for key, _ in ordered[:-MAX_RECORDED_INSTANCES]:
                self._state.restored_instances.pop(key, None)
        self._save()

    def save_checkpoint(self, snapshot: Snapshot, *, force: bool = False) -> bool:
        """Persist a topology-keyed checkpoint.

        Returns False and refuses to overwrite when pre-reboot target protection is
        active (unless `force=True`, used by explicit manual `save`).
        """
        if self.is_protected and not force:
            return False
        self._state.checkpoints[snapshot.topology_key] = snapshot
        if snapshot.windows or self._state.last_topology_key is None:
            self._state.last_topology_key = snapshot.topology_key
        self._save()
        return True

    def save_app_exit_snapshot(self, app_snapshot: AppExitSnapshot) -> None:
        """Preserve a per-app pre-exit snapshot when all windows of an app close."""
        key = app_snapshot.app_id.lower()
        self._state.app_snapshots[key] = app_snapshot
        self._save()

    def get_app_exit_snapshot(
        self,
        app_id: str,
        *,
        max_age_seconds: float | None = None,
        now: float | None = None,
    ) -> AppExitSnapshot | None:
        key = app_id.lower()
        snap = self._state.app_snapshots.get(key)
        if snap is None:
            return None
        if max_age_seconds is not None:
            current = time.time() if now is None else now
            if current - snap.timestamp > max_age_seconds:
                self._state.app_snapshots.pop(key, None)
                self._save()
                return None
        return snap

    def clear_app_exit_snapshot(self, app_id: str) -> bool:
        key = app_id.lower()
        if key in self._state.app_snapshots:
            self._state.app_snapshots.pop(key, None)
            self._save()
            return True
        return False

    def status_summary(self, instance_id: str | None = None) -> dict[str, Any]:
        return {
            "compositor": self.compositor,
            "state_file": str(self.state_file),
            "last_topology_key": self._state.last_topology_key,
            "protected": self.is_protected,
            "instance_id": instance_id,
            "instance_status": (
                self.instance_status(instance_id) if instance_id else None
            ),
            "checkpoints": {
                k: {
                    "timestamp": v.timestamp,
                    "window_count": len(v.windows),
                    "outputs": [o.name for o in v.outputs],
                }
                for k, v in self._state.checkpoints.items()
            },
            "app_snapshots": {
                k: {
                    "timestamp": v.timestamp,
                    "window_count": len(v.windows),
                    "topology_key": v.topology_key,
                }
                for k, v in self._state.app_snapshots.items()
            },
        }
