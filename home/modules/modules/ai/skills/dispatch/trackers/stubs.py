"""Linear and Jira adapters: naming and handoff only, no CLI integration yet."""

from __future__ import annotations

import re
import shutil
from urllib.parse import urlparse

from .base import Tracker, TrackerError

_KEY = re.compile(r"[A-Za-z][A-Za-z0-9]*-\d+")


class _Stub(Tracker):
    def _key(self, ref: str) -> str:
        text = urlparse(ref).path if ref.startswith("http") else ref
        match = _KEY.search(text)
        if not match:
            raise TrackerError(f"No {self.name} issue key found in {ref!r}.")
        return match.group(0)

    def slug(self, ref):
        return self._key(ref).lower()

    def _unavailable(self) -> TrackerError:
        if shutil.which(self.cli or ""):
            return TrackerError(
                f"The {self.name} adapter is a stub: {self.cli} is installed but "
                "not wired up yet."
            )
        return TrackerError(
            f"The {self.name} adapter needs the {self.cli} CLI, which is not on PATH."
        )

    def fetch(self, ref, cwd, env):
        raise self._unavailable()

    def claim(self, ref, cwd, env):
        raise self._unavailable()

    def handoff(self, ref):
        return (
            f"Reference {self._key(ref)} in the branch, commits and pull request "
            f"so {self.name} links them. Move the ticket forward by hand when merged."
        )


class Linear(_Stub):
    name = "linear"
    cli = "linear"
    hosts = ("linear.app",)


class Jira(_Stub):
    name = "jira"
    cli = "jira"
    hosts = ("atlassian.net",)

    def matches_url(self, host, path):
        return super().matches_url(host, path) or path.startswith("/browse/")
