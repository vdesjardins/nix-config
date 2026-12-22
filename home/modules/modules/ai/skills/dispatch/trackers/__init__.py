"""Tracker adapters and ticket-reference resolution for dispatch."""

from __future__ import annotations

import json
import os
from pathlib import Path
from urllib.parse import urlparse

from .base import Tracker, TrackerError
from .beads import Beads
from .github import GitHub
from .stubs import Jira, Linear

ADAPTERS: dict[str, Tracker] = {
    t.name: t for t in (Beads(), GitHub(), Linear(), Jira())
}

__all__ = ["ADAPTERS", "Tracker", "TrackerError", "load_config", "resolve_tracker"]


def config_path(env: dict[str, str] | None = None) -> Path:
    environ = os.environ if env is None else env
    if environ.get("DISPATCH_CONFIG"):
        return Path(environ["DISPATCH_CONFIG"])
    home = Path(environ.get("HOME") or str(Path.home()))
    base = Path(environ.get("XDG_CONFIG_HOME") or home / ".config")
    return base / "dispatch" / "projects.json"


def load_config(env: dict[str, str] | None = None) -> dict:
    """Read projects.json: {"prefixes": {...}, "projects": {name: {"tracker": ...}}}."""
    path = config_path(env)
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise TrackerError(f"Malformed dispatch config {path}: {exc}") from exc
    if not isinstance(data, dict):
        raise TrackerError(f"Malformed dispatch config {path}: root must be an object.")
    for key in ("prefixes", "projects"):
        if not isinstance(data.get(key, {}), dict):
            raise TrackerError(
                f"Malformed dispatch config {path}: {key!r} must be an object."
            )
    return data


def _known(name: object, where: str) -> Tracker:
    if not isinstance(name, str) or name not in ADAPTERS:
        raise TrackerError(
            f"Unknown tracker {name!r} in {where}; expected one of {sorted(ADAPTERS)}."
        )
    return ADAPTERS[name]


def resolve_tracker(
    ref: str,
    *,
    explicit: str | None,
    project: str,
    config: dict,
) -> Tracker:
    """Pick the tracker for a ticket ref; raise rather than guess.

    Order: explicit --tracker, URL host, project tracker field, prefix map.
    """
    if explicit:
        return _known(explicit, "--tracker")

    if ref.startswith(("http://", "https://")):
        parsed = urlparse(ref)
        for tracker in ADAPTERS.values():
            if tracker.matches_url(parsed.hostname or "", parsed.path):
                return tracker

    proj_cfg = config.get("projects", {}).get(project)
    if isinstance(proj_cfg, dict) and proj_cfg.get("tracker"):
        return _known(proj_cfg["tracker"], f"project {project!r}")

    prefix = ref.split("-", 1)[0].lower() if "-" in ref else None
    if prefix:
        prefixes = {k.lower(): v for k, v in config.get("prefixes", {}).items()}
        if prefix in prefixes:
            return _known(prefixes[prefix], "prefixes")

    raise TrackerError(
        f"Cannot tell which tracker owns {ref!r}: ticket keys from Beads, Linear "
        f"and Jira look alike. Pass --tracker {'|'.join(sorted(ADAPTERS))}, or map "
        f"the prefix in {config_path()}."
    )
