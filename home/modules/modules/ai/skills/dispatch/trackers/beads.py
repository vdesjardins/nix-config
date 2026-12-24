"""Beads (bd) adapter."""

from __future__ import annotations

import json
import re

from .base import Tracker, TrackerError, as_text, run_checked

_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")


def _check(ref: str) -> str:
    if not _ID.match(ref):
        raise TrackerError(f"{ref!r} is not a valid bead id.")
    return ref


class Beads(Tracker):
    name = "beads"
    cli = "bd"

    def slug(self, ref: str) -> str:
        return _check(ref).lower()

    def fetch(self, ref, cwd, env):
        out = run_checked(["bd", "show", _check(ref), "--json"], cwd, env)
        try:
            data = json.loads(out)
        except json.JSONDecodeError as exc:
            raise TrackerError(f"bd show returned invalid JSON: {exc}") from exc
        if isinstance(data, list):
            data = data[0] if data else {}
        if not isinstance(data, dict):
            raise TrackerError("bd show returned an unexpected JSON shape.")
        return {
            "title": as_text(data.get("title")),
            "body": as_text(data.get("description")),
            "url": "",
        }

    def claim(self, ref, cwd, env):
        run_checked(["bd", "update", _check(ref), "--claim"], cwd, env)

    def handoff(self, ref):
        return (
            f"The bead {ref} is already claimed. Do not close it yourself: the "
            "wrap-up workflow closes it after confirming the pull request is "
            f"merged. Name {ref} in the pull request description. If the work "
            "produces no pull request (for example research), record the findings "
            "in the bead's notes and leave it open; wrap-up closes it once the "
            "user confirms the work is done."
        )
