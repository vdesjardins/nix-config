"""Configuration loading and defaults for desktop-session-restore."""

from __future__ import annotations

import fnmatch
import json
import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any


def default_state_dir() -> Path:
    xdg = os.environ.get("XDG_STATE_HOME")
    base = Path(xdg) if xdg else Path.home() / ".local" / "state"
    return base / "desktop-session-restore"


def default_config_path() -> Path:
    xdg = os.environ.get("XDG_CONFIG_HOME")
    base = Path(xdg) if xdg else Path.home() / ".config"
    return base / "desktop-session-restore" / "config.json"


@dataclass
class Config:
    """Runtime configuration for the session-restore daemon and CLI."""

    compositor: str = "auto"  # auto | niri | hyprland
    state_dir: Path = field(default_factory=default_state_dir)
    debounce_seconds: float = 1.5
    launch_timeout_seconds: float = 15.0
    app_restart_settle_seconds: float = 1.0
    app_snapshot_ttl_seconds: float = 3600.0
    prompt_on_login: bool = False
    prompt_command: list[str] | None = None
    exclude_app_ids: list[str] = field(default_factory=list)
    notify_on_problems: bool = True
    auto_restore_on_login: bool = True
    auto_replace_on_app_restart: bool = True
    firefox_identity: bool = False

    def is_excluded(self, app_id: str) -> bool:
        """Return True if app_id matches any exclude_app_ids entry (case-insensitive or glob)."""
        lowered = app_id.lower()
        # The portal's windows are request-scoped dialogs, not app sessions.
        if not lowered or lowered == "xdg-desktop-portal-gtk":
            return True
        for pattern in self.exclude_app_ids:
            pat = pattern.strip()
            if not pat:
                continue
            if lowered == pat.lower() or fnmatch.fnmatchcase(lowered, pat.lower()):
                return True
        return False

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> Config:
        state_dir = (
            Path(data["state_dir"]).expanduser()
            if data.get("state_dir")
            else default_state_dir()
        )
        exclude_raw = data.get("excludeAppIds", data.get("exclude_app_ids", []))
        prompt_on_login = bool(
            data.get("promptOnLogin", data.get("prompt_on_login", False))
        )
        prompt_cmd = data.get("promptCommand", data.get("prompt_command"))
        return cls(
            compositor=str(data.get("compositor", "auto")),
            state_dir=state_dir,
            debounce_seconds=float(
                data.get("debounceSeconds", data.get("debounce_seconds", 1.5))
            ),
            launch_timeout_seconds=float(
                data.get(
                    "launchTimeoutSeconds", data.get("launch_timeout_seconds", 15.0)
                )
            ),
            app_restart_settle_seconds=float(
                data.get(
                    "appRestartSettleSeconds",
                    data.get("app_restart_settle_seconds", 1.0),
                )
            ),
            app_snapshot_ttl_seconds=float(
                data.get(
                    "appSnapshotTtlSeconds",
                    data.get("app_snapshot_ttl_seconds", 3600.0),
                )
            ),
            prompt_on_login=prompt_on_login,
            prompt_command=[str(x) for x in prompt_cmd] if prompt_cmd else None,
            exclude_app_ids=[str(x) for x in exclude_raw],
            notify_on_problems=bool(
                data.get("notifyOnProblems", data.get("notify_on_problems", True))
            ),
            auto_restore_on_login=bool(
                data.get("autoRestoreOnLogin", data.get("auto_restore_on_login", True))
            ),
            auto_replace_on_app_restart=bool(
                data.get(
                    "autoReplaceOnAppRestart",
                    data.get("auto_replace_on_app_restart", True),
                )
            ),
            firefox_identity=bool(
                data.get("firefoxIdentity", data.get("firefox_identity", False))
            ),
        )

    @classmethod
    def load(cls, path: Path | None = None) -> Config:
        cfg_path = path or default_config_path()
        if not cfg_path.exists():
            return cls()
        raw = json.loads(cfg_path.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            raise ValueError(f"Config at {cfg_path} must be a JSON object")
        return cls.from_dict(raw)
