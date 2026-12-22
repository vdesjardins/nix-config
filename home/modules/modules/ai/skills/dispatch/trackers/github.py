"""GitHub issues adapter (gh CLI)."""

from __future__ import annotations

import json
import re
from urllib.parse import urlparse

from .base import Tracker, TrackerError, as_text, run_checked

_URL = re.compile(r"^/([^/]+)/([^/]+)/issues/(\d+)")


def parse(ref: str) -> tuple[str | None, str]:
    """Return (owner/repo or None, issue number) for a GitHub issue ref."""
    if ref.startswith(("http://", "https://")):
        match = _URL.match(urlparse(ref).path)
        if not match:
            raise TrackerError(f"{ref!r} is not a GitHub issue URL.")
        return f"{match.group(1)}/{match.group(2)}", match.group(3)
    match = re.match(r"^(?:([\w.-]+/[\w.-]+))?#(\d+)$", ref) or re.match(
        r"^()(\d+)$", ref
    )
    if not match:
        raise TrackerError(f"{ref!r} is not a GitHub issue reference.")
    return (match.group(1) or None), match.group(2)


def _repo_args(repo: str | None) -> list[str]:
    return ["-R", repo] if repo else []


class GitHub(Tracker):
    name = "github"
    cli = "gh"
    hosts = ("github.com",)

    def slug(self, ref):
        return f"gh-{parse(ref)[1]}"

    def fetch(self, ref, cwd, env):
        repo, number = parse(ref)
        out = run_checked(
            [
                "gh",
                "issue",
                "view",
                number,
                *_repo_args(repo),
                "--json",
                "title,body,url",
            ],
            cwd,
            env,
        )
        try:
            data = json.loads(out)
        except json.JSONDecodeError as exc:
            raise TrackerError(f"gh issue view returned invalid JSON: {exc}") from exc
        return {
            "title": as_text(data.get("title")),
            "body": as_text(data.get("body")),
            "url": as_text(data.get("url")),
        }

    def claim(self, ref, cwd, env):
        repo, number = parse(ref)
        run_checked(
            [
                "gh",
                "issue",
                "edit",
                number,
                *_repo_args(repo),
                "--add-assignee",
                "@me",
            ],
            cwd,
            env,
        )

    def handoff(self, ref):
        repo, number = parse(ref)
        target = f"{repo}#{number}" if repo else f"#{number}"
        return (
            f"The issue is already assigned to you. Put `Closes {target}` in "
            "the pull request description so merging closes it."
        )
