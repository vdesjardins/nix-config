#!/usr/bin/env python3
"""Unit tests for dispatch_ls.py (dispatch-ls CLI)."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

LS_SCRIPT_PATH = Path(
    os.environ.get(
        "DISPATCH_LS_PATH",
        str(Path(__file__).resolve().parent.parent / "scripts" / "dispatch_ls.py"),
    )
)


class TestDispatchLs(unittest.TestCase):
    def _run(
        self, args: list[str], env: dict[str, str] | None = None
    ) -> subprocess.CompletedProcess[str]:
        run_env = {**os.environ, **(env or {})}
        return subprocess.run(
            [sys.executable, "-B", str(LS_SCRIPT_PATH), *args],
            env=run_env,
            text=True,
            capture_output=True,
            check=False,
        )

    def _write_log(self, path: Path, lines: list[object]) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        rendered = [
            line if isinstance(line, str) else json.dumps(line) for line in lines
        ]
        path.write_text("\n".join(rendered) + "\n", encoding="utf-8")

    def test_missing_log_exits_cleanly(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            missing = Path(td) / "state" / "dispatch" / "dispatches.jsonl"
            proc = self._run(["--log", str(missing)])
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("No dispatches found", proc.stdout)

            proc_json = self._run(["--log", str(missing), "--json"])
            self.assertEqual(proc_json.returncode, 0, proc_json.stderr)
            self.assertEqual(json.loads(proc_json.stdout), [])

    def test_reverse_chronological_filters_limit_and_worktree_status(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            wt_exists = base / "wt-existing"
            wt_exists.mkdir()
            wt_missing = base / "wt-gone"
            log = base / "dispatches.jsonl"

            self._write_log(
                log,
                [
                    {
                        "timestamp": "2026-12-20T10:00:00Z",
                        "repo_root": "/repos/alpha",
                        "repo_name": "alpha",
                        "name": "nix-av8",
                        "branch": "nix-av8",
                        "ref": "nix-av8",
                        "worktree_path": str(wt_exists),
                        "agent": "pi",
                        "agent_args": [],
                        "multiplexer": "rex",
                        "space_id": "s1",
                        "terminal_id": "b1",
                        "task": "first attempt",
                    },
                    {
                        "timestamp": "2026-12-22T12:30:00Z",
                        "repo_root": "/repos/beta",
                        "repo_name": "beta",
                        "name": "gh-42",
                        "branch": "gh-42",
                        "ref": "https://github.com/acme/beta/issues/42",
                        "worktree_path": str(wt_missing),
                        "agent": "claude",
                        "agent_args": [],
                        "multiplexer": "herdr-app",
                        "space_id": "sp-2",
                        "terminal_id": "tm-2",
                        "task": "fix issue 42",
                    },
                    {
                        "timestamp": "2026-12-21T15:00:00Z",
                        "repo_root": "/repos/alpha",
                        "repo_name": "alpha",
                        "name": "nix-av8",
                        "branch": "nix-av8",
                        "ref": "nix-av8",
                        "worktree_path": str(wt_exists),
                        "agent": "agy",
                        "agent_args": ["-i"],
                        "multiplexer": "rex",
                        "space_id": "s3",
                        "terminal_id": "b3",
                        "task": "second attempt",
                    },
                ],
            )

            # Default order: newest first
            proc = self._run(["--log", str(log), "--json"])
            self.assertEqual(proc.returncode, 0, proc.stderr)
            rows = json.loads(proc.stdout)
            self.assertEqual([r["agent"] for r in rows], ["claude", "agy", "pi"])
            self.assertEqual([r["worktree_exists"] for r in rows], [False, True, True])

            # Table output shows expected columns and status
            proc_tbl = self._run(["--log", str(log)])
            self.assertEqual(proc_tbl.returncode, 0)
            self.assertIn("TIMESTAMP", proc_tbl.stdout)
            self.assertIn("exists", proc_tbl.stdout)
            self.assertIn("missing", proc_tbl.stdout)

            # --repo filter
            proc_repo = self._run(["--log", str(log), "--repo", "alpha", "--json"])
            self.assertEqual(
                [r["agent"] for r in json.loads(proc_repo.stdout)], ["agy", "pi"]
            )

            # --agent filter
            proc_agent = self._run(["--log", str(log), "--agent", "claude", "--json"])
            self.assertEqual(
                [r["name"] for r in json.loads(proc_agent.stdout)], ["gh-42"]
            )

            # --name shows full history of one worktree, newest first
            proc_name = self._run(["--log", str(log), "--name", "nix-av8", "--json"])
            self.assertEqual(
                [r["agent"] for r in json.loads(proc_name.stdout)], ["agy", "pi"]
            )

            # --limit
            proc_lim = self._run(["--log", str(log), "--limit", "1", "--json"])
            self.assertEqual(len(json.loads(proc_lim.stdout)), 1)
            self.assertEqual(json.loads(proc_lim.stdout)[0]["agent"], "claude")

    def test_by_agent_view(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            log = base / "dispatches.jsonl"
            self._write_log(
                log,
                [
                    {
                        "timestamp": "2026-12-20T09:00:00Z",
                        "repo_name": "r1",
                        "name": "t1",
                        "branch": "t1",
                        "worktree_path": str(base),
                        "agent": "pi",
                    },
                    {
                        "timestamp": "2026-12-21T09:00:00Z",
                        "repo_name": "r1",
                        "name": "t2",
                        "branch": "t2",
                        "worktree_path": str(base),
                        "agent": "claude",
                    },
                    {
                        "timestamp": "2026-12-22T09:00:00Z",
                        "repo_name": "r2",
                        "name": "t3",
                        "branch": "t3",
                        "worktree_path": str(base),
                        "agent": "pi",
                    },
                ],
            )

            proc = self._run(["--log", str(log), "--by-agent", "--json"])
            self.assertEqual(proc.returncode, 0, proc.stderr)
            grouped = json.loads(proc.stdout)
            self.assertEqual([g["agent"] for g in grouped], ["pi", "claude"])
            self.assertEqual(grouped[0]["name"], "t3")
            self.assertEqual(grouped[0]["dispatch_count"], 2)
            self.assertEqual(grouped[1]["name"], "t2")
            self.assertEqual(grouped[1]["dispatch_count"], 1)

            proc_tbl = self._run(["--log", str(log), "--by-agent"])
            self.assertEqual(proc_tbl.returncode, 0)
            self.assertIn("LAST_USED", proc_tbl.stdout)
            self.assertIn("COUNT", proc_tbl.stdout)

    def test_partly_corrupt_log_does_not_crash(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            log = base / "dispatches.jsonl"
            self._write_log(
                log,
                [
                    "{not valid json",
                    "[]",
                    "123",
                    "",
                    {
                        "timestamp": "2026-12-25T10:00:00Z",
                        "repo_name": "demo",
                        "name": "ok-1",
                        "branch": "ok-1",
                        "worktree_path": str(base),
                        "agent": "agy",
                    },
                ],
            )

            proc = self._run(["--log", str(log), "--json"])
            self.assertEqual(proc.returncode, 0)
            self.assertIn("skipped 3 corrupt line(s)", proc.stderr)
            rows = json.loads(proc.stdout)
            self.assertEqual(len(rows), 1)
            self.assertEqual(rows[0]["name"], "ok-1")

    def test_uses_xdg_state_home_by_default(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            state_home = base / "xdg-state"
            log = state_home / "dispatch" / "dispatches.jsonl"
            self._write_log(
                log,
                [
                    {
                        "timestamp": "2026-12-25T11:00:00Z",
                        "repo_name": "demo",
                        "name": "xdg-test",
                        "branch": "xdg-test",
                        "worktree_path": str(base),
                        "agent": "codex",
                    }
                ],
            )

            env = {"XDG_STATE_HOME": str(state_home), "HOME": str(base)}
            env.pop("DISPATCH_LOG", None)
            proc = self._run(["--json"], env=env)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            rows = json.loads(proc.stdout)
            self.assertEqual(len(rows), 1)
            self.assertEqual(rows[0]["name"], "xdg-test")


if __name__ == "__main__":
    unittest.main()
