#!/usr/bin/env python3
"""Unit tests for dispatch_worktree.py."""

from __future__ import annotations

import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(
    os.environ.get(
        "DISPATCH_SCRIPT_PATH",
        str(
            Path(__file__).resolve().parent.parent / "scripts" / "dispatch_worktree.py"
        ),
    )
)
sys.path.insert(0, str(SCRIPT_PATH.parent))

import dispatch_worktree as dw  # noqa: E402


def _git(cwd: Path, *args: str) -> subprocess.CompletedProcess[str]:
    env = {
        **os.environ,
        "GIT_AUTHOR_NAME": "Test User",
        "GIT_AUTHOR_EMAIL": "test@example.com",
        "GIT_COMMITTER_NAME": "Test User",
        "GIT_COMMITTER_EMAIL": "test@example.com",
    }
    return subprocess.run(
        ["git", "-C", str(cwd), *args],
        env=env,
        text=True,
        capture_output=True,
        check=True,
    )


def _make_git_repo_with_remote(
    base: Path, repo_name: str = "demo-repo"
) -> tuple[Path, Path]:
    """Create a bare origin remote and a local clone with one commit."""
    remote = base / f"{repo_name}.git"
    remote.mkdir(parents=True)
    _git(remote, "init", "--bare")

    repo = base / repo_name
    subprocess.run(
        ["git", "clone", str(remote), str(repo)],
        text=True,
        capture_output=True,
        check=True,
    )
    (repo / "README.md").write_text("# Demo\n", encoding="utf-8")
    _git(repo, "add", "README.md")
    _git(repo, "commit", "-m", "initial commit")
    _git(repo, "push", "-u", "origin", "HEAD")
    return repo, remote


def _write_fake_bin(bin_dir: Path, name: str, script_body: str) -> Path:
    path = bin_dir / name
    path.write_text(f"#!{sys.executable}\n{script_body}\n", encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IEXEC)
    return path


class TestUnitHelpers(unittest.TestCase):
    def test_sanitize_slug(self) -> None:
        self.assertEqual(dw.sanitize_slug("gh-42"), "gh-42")
        self.assertEqual(dw.sanitize_slug("feat/Login Fix!"), "feat-login-fix")
        self.assertEqual(dw.sanitize_slug("  ENG-123  "), "eng-123")
        with self.assertRaises(dw.DispatchError) as ctx:
            dw.sanitize_slug("   ")
        self.assertEqual(ctx.exception.exit_code, dw.EXIT_USAGE)
        with self.assertRaises(dw.DispatchError) as ctx2:
            dw.sanitize_slug("...")
        self.assertEqual(ctx2.exception.exit_code, dw.EXIT_USAGE)

    def test_detect_multiplexer_variants(self) -> None:
        self.assertEqual(dw.detect_multiplexer("auto", {"REX_BLOCK": "blk-1"}), "rex")
        self.assertEqual(dw.detect_multiplexer("auto", {"REX_BIN_DIR": "/bin"}), "rex")
        self.assertEqual(
            dw.detect_multiplexer("auto", {"HC_TERMINAL_SOCKET": "/tmp/hc.sock"}),
            "herdr-app",
        )
        self.assertEqual(dw.detect_multiplexer("auto", {"HERDR_ENV": "1"}), "herdr-app")
        self.assertEqual(dw.detect_multiplexer("rex", {"HERDR_ENV": "1"}), "rex")
        self.assertEqual(
            dw.detect_multiplexer("herdr-app", {"REX_BLOCK": "1"}), "herdr-app"
        )

    def test_detect_multiplexer_ambiguous_and_missing(self) -> None:
        with self.assertRaises(dw.DispatchError) as ctx:
            dw.detect_multiplexer("auto", {"REX_BLOCK": "1", "HERDR_ENV": "1"})
        self.assertEqual(ctx.exception.exit_code, dw.EXIT_USAGE)
        self.assertIn("Ambiguous", ctx.exception.message)

        with self.assertRaises(dw.DispatchError) as ctx2:
            dw.detect_multiplexer("auto", {})
        self.assertEqual(ctx2.exception.exit_code, dw.EXIT_USAGE)
        self.assertIn("No supported multiplexer", ctx2.exception.message)

    def test_resolve_worktrees_root_settings_json(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            home = Path(td) / "home"
            herdr_home = Path(td) / "herdr-cfg"
            herdr_home.mkdir(parents=True)

            # Missing settings.json -> default
            env = {"HOME": str(home), "HERDR_APP_HOME": str(herdr_home)}
            self.assertEqual(
                dw.resolve_worktrees_root(env), home / ".herdr" / "worktrees"
            )

            # Tilde expansion with spaces
            settings = herdr_home / "settings.json"
            settings.write_text(
                json.dumps({"worktrees": {"directory": "~/My Worktrees"}}),
                encoding="utf-8",
            )
            self.assertEqual(dw.resolve_worktrees_root(env), home / "My Worktrees")

            # Malformed JSON
            settings.write_text("{not valid json", encoding="utf-8")
            with self.assertRaises(dw.DispatchError) as ctx:
                dw.resolve_worktrees_root(env)
            self.assertEqual(ctx.exception.exit_code, dw.EXIT_USAGE)

            # Non-object root
            settings.write_text("[]", encoding="utf-8")
            with self.assertRaises(dw.DispatchError) as ctx2:
                dw.resolve_worktrees_root(env)
            self.assertEqual(ctx2.exception.exit_code, dw.EXIT_USAGE)

            # Non-string directory
            settings.write_text(
                json.dumps({"worktrees": {"directory": 123}}), encoding="utf-8"
            )
            with self.assertRaises(dw.DispatchError) as ctx3:
                dw.resolve_worktrees_root(env)
            self.assertEqual(ctx3.exception.exit_code, dw.EXIT_USAGE)


class TestEndToEndDispatch(unittest.TestCase):
    def _run_cli(self, cli_args: list[str], env: dict[str, str]) -> tuple[int, dict]:
        proc = subprocess.run(
            [sys.executable, str(SCRIPT_PATH), *cli_args],
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )
        payload = json.loads(proc.stdout)
        return proc.returncode, payload

    def test_dry_run_paths_with_spaces_rex_and_herdr(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, _ = _make_git_repo_with_remote(base, repo_name="My Cool Repo")
            herdr_home = base / "herdr config"
            herdr_home.mkdir()
            wt_root = base / "worktrees with spaces"
            (herdr_home / "settings.json").write_text(
                json.dumps({"worktrees": {"directory": str(wt_root)}}),
                encoding="utf-8",
            )

            task = 'Fix "quoting" & $vars in path'
            base_env = {
                "PATH": os.environ["PATH"],
                "HOME": str(base),
                "HERDR_APP_HOME": str(herdr_home),
            }

            # Rex dry-run
            code, data = self._run_cli(
                [
                    "--repo",
                    str(repo),
                    "--name",
                    "feat/gh-42",
                    "--task",
                    task,
                    "--dry-run",
                ],
                {**base_env, "REX_BLOCK": "blk-99"},
            )
            self.assertEqual(code, dw.EXIT_OK)
            self.assertTrue(data["ok"])
            self.assertTrue(data["dry_run"])
            self.assertEqual(data["multiplexer"], "rex")
            expected_wt = (wt_root / "My Cool Repo" / "feat-gh-42").resolve()
            self.assertEqual(data["worktree_path"], str(expected_wt))
            self.assertFalse(expected_wt.exists())
            self.assertEqual(
                data["command"],
                [
                    "rex",
                    "window",
                    "new",
                    "feat/gh-42",
                    "--cwd",
                    str(expected_wt),
                    "--focus=false",
                    "--json",
                    "--",
                    "pi",
                    task,
                ],
            )

            # Herdr dry-run
            code2, data2 = self._run_cli(
                [
                    "--repo",
                    str(repo),
                    "--name",
                    "gh-42",
                    "--task",
                    task,
                    "--agent",
                    "agy",
                    "--agent-arg=-i",
                    "--dry-run",
                ],
                {**base_env, "HERDR_ENV": "1"},
            )
            self.assertEqual(code2, dw.EXIT_OK)
            self.assertEqual(data2["multiplexer"], "herdr-app")
            argv_idx = data2["command"].index("--argv") + 1
            self.assertEqual(json.loads(data2["command"][argv_idx]), ["agy", "-i"])

    def test_untrusted_envrc_fail_closed_then_allow_envrc(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, _ = _make_git_repo_with_remote(base, repo_name="envrc repo")
            (repo / ".envrc").write_text("export FOO=bar\n", encoding="utf-8")
            _git(repo, "add", ".envrc")
            _git(repo, "commit", "-m", "add envrc")
            _git(repo, "push")

            bin_dir = base / "fake-bin"
            bin_dir.mkdir()
            calls_log = base / "calls.jsonl"

            _write_fake_bin(
                bin_dir,
                "direnv",
                f"""
import json, sys
with open({str(calls_log)!r}, "a", encoding="utf-8") as fh:
    fh.write(json.dumps(["direnv", *sys.argv[1:]]) + "\\n")
""",
            )
            _write_fake_bin(
                bin_dir,
                "herdr-app",
                f"""
import json, sys
with open({str(calls_log)!r}, "a", encoding="utf-8") as fh:
    fh.write(json.dumps(["herdr-app", *sys.argv[1:]]) + "\\n")
print(json.dumps({{"space": "sp-1", "pane": "pn-1", "terminal": "tm-1"}}))
""",
            )

            env = {
                "PATH": f"{bin_dir}:{os.environ['PATH']}",
                "HOME": str(base),
                "HERDR_ENV": "1",
            }

            # First run without --allow-envrc must fail closed with exit 3
            code, data = self._run_cli(
                ["--repo", str(repo), "--name", "gh-77", "--task", "Fix auth"],
                env,
            )
            self.assertEqual(code, dw.EXIT_APPROVAL_REQUIRED)
            self.assertFalse(data["ok"])
            self.assertTrue(data["envrc_present"])
            self.assertTrue(data["needs_envrc_approval"])
            self.assertTrue(Path(data["worktree_path"]).is_dir())
            self.assertFalse(
                calls_log.exists(), "must not call direnv or herdr-app when untrusted"
            )

            # Second run with --allow-envrc reuses worktree, approves direnv, and launches
            code2, data2 = self._run_cli(
                [
                    "--repo",
                    str(repo),
                    "--name",
                    "gh-77",
                    "--task",
                    "Fix auth",
                    "--allow-envrc",
                ],
                env,
            )
            self.assertEqual(code2, dw.EXIT_OK)
            self.assertTrue(data2["ok"])
            self.assertTrue(data2["use_direnv"])
            self.assertFalse(data2["worktree_created"])
            self.assertEqual(data2["launch_output"]["space"], "sp-1")

            recorded = [
                json.loads(line)
                for line in calls_log.read_text(encoding="utf-8").splitlines()
            ]
            wt_path = data2["worktree_path"]
            self.assertEqual(recorded[0], ["direnv", "allow", wt_path])
            self.assertEqual(recorded[1], ["direnv", "exec", wt_path, "true"])
            self.assertEqual(recorded[2][0:3], ["herdr-app", "do", "space.new"])
            argv_idx = recorded[2].index("--argv") + 1
            self.assertEqual(
                json.loads(recorded[2][argv_idx]),
                ["direnv", "exec", wt_path, "pi", "Fix auth"],
            )
            self.assertNotIn("--task", recorded[2])


if __name__ == "__main__":
    unittest.main()
