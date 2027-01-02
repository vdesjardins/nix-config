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
from trackers import ADAPTERS, TrackerError, resolve_tracker  # noqa: E402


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


class TestAutoDispatch(unittest.TestCase):
    def test_shadow_enforcement_and_rotation(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            repo, _ = _make_git_repo_with_remote(root)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            config = root / "projects.json"
            state = root / "state" / "dispatch" / "rotation.json"
            env = {
                **os.environ,
                "HOME": td,
                "XDG_STATE_HOME": str(root / "state"),
                "HERDR_APP_HOME": str(root / "herdr-config"),
                "DISPATCH_CONFIG": str(config),
                "PATH": f"{bin_dir}:{os.environ['PATH']}",
            }

            def configure(mode):
                config.write_text(
                    json.dumps(
                        {
                            "auto_agent": {
                                "mode": mode,
                                "candidates": ["codex", "pi", "claude"],
                            }
                        }
                    )
                )

            def quota(weekly):
                rows = [
                    {
                        "provider": provider,
                        "account": {"id": "private-identity"},
                        "metrics": [
                            {
                                "label": label,
                                "remaining_percent": percent,
                                "resets_at": None,
                            }
                            for label, percent in [(short, 95), ("Weekly", weekly)]
                        ],
                    }
                    for provider, short in [("Claude", "Session"), ("Codex", "5h")]
                ]
                _write_fake_bin(bin_dir, "tokscale", f"print({json.dumps(rows)!r})")

            def invoke(name, *extra, code=0):
                proc = subprocess.run(
                    [
                        sys.executable,
                        str(SCRIPT_PATH),
                        "--repo",
                        str(repo),
                        "--task",
                        "test auto",
                        "--name",
                        name,
                        "--multiplexer",
                        "rex",
                        "--skip-pull",
                        "--agent",
                        "auto",
                        *extra,
                    ],
                    env=env,
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(proc.returncode, code, proc.stderr or proc.stdout)
                self.assertNotIn("private-identity", proc.stdout + proc.stderr)
                return json.loads(proc.stdout)

            configure("shadow")
            quota(10)
            _write_fake_bin(bin_dir, "rex", "print('{}')")
            result = invoke("shadow")
            self.assertEqual(result["auto_agent"]["reason"], "all_known_low")
            self.assertIn("pi", result["command"])
            self.assertEqual(result["auto_agent"]["launch_agent"], "pi")
            self.assertFalse(state.exists())

            configure("enforce")
            result = invoke("deferred", code=6)
            self.assertFalse(Path(result["worktree_path"]).exists())
            self.assertFalse(state.exists())

            quota(60)
            self.assertEqual(
                invoke("preview", "--dry-run")["auto_agent"]["selected"], "codex"
            )
            self.assertFalse(state.exists())
            _write_fake_bin(bin_dir, "rex", "raise SystemExit(1)")
            invoke("failed", code=4)
            self.assertFalse(state.exists())
            _write_fake_bin(bin_dir, "rex", "print('{}')")
            self.assertEqual(invoke("first")["auto_agent"]["selected"], "codex")
            self.assertEqual(invoke("second")["auto_agent"]["selected"], "claude")
            self.assertEqual(
                invoke("third", "--dry-run")["auto_agent"]["selected"], "pi"
            )
            self.assertEqual(invoke("third")["auto_agent"]["selected"], "pi")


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

            env = {"HOME": str(home), "HERDR_APP_HOME": str(herdr_home)}
            for multiplexer in ("rex", "herdr-app"):
                self.assertEqual(
                    dw.resolve_worktrees_root(multiplexer, env), home / ".worktrees"
                )

            env["DISPATCH_WORKTREES_ROOT"] = "~/Custom Worktrees"
            for multiplexer in ("rex", "herdr-app"):
                self.assertEqual(
                    dw.resolve_worktrees_root(multiplexer, env),
                    home / "Custom Worktrees",
                )

            # Tilde expansion with spaces
            settings = herdr_home / "settings.json"
            settings.write_text(
                json.dumps({"worktrees": {"directory": "~/My Worktrees"}}),
                encoding="utf-8",
            )
            self.assertEqual(
                dw.resolve_worktrees_root("herdr-app", env), home / "My Worktrees"
            )
            settings.write_text('{"worktrees": {"directory": ""}}', encoding="utf-8")
            self.assertEqual(
                dw.resolve_worktrees_root("herdr-app", env), home / "Custom Worktrees"
            )

            # Only Herdr validates its settings.
            settings.write_text("{not valid json", encoding="utf-8")
            self.assertEqual(
                dw.resolve_worktrees_root("rex", env), home / "Custom Worktrees"
            )
            with self.assertRaises(dw.DispatchError) as ctx:
                dw.resolve_worktrees_root("herdr-app", env)
            self.assertEqual(ctx.exception.exit_code, dw.EXIT_USAGE)

            # Non-object root
            settings.write_text("[]", encoding="utf-8")
            with self.assertRaises(dw.DispatchError) as ctx2:
                dw.resolve_worktrees_root("herdr-app", env)
            self.assertEqual(ctx2.exception.exit_code, dw.EXIT_USAGE)

            # Non-string directory
            settings.write_text(
                json.dumps({"worktrees": {"directory": 123}}), encoding="utf-8"
            )
            with self.assertRaises(dw.DispatchError) as ctx3:
                dw.resolve_worktrees_root("herdr-app", env)
            self.assertEqual(ctx3.exception.exit_code, dw.EXIT_USAGE)


class TestEndToEndDispatch(unittest.TestCase):
    def _run_cli(self, cli_args: list[str], env: dict[str, str]) -> tuple[int, dict]:
        proc = subprocess.run(
            [sys.executable, "-B", str(SCRIPT_PATH), *cli_args],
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
            expected_wt = (
                base / ".worktrees" / "My Cool Repo" / "feat-gh-42"
            ).resolve()
            self.assertEqual(data["worktree_path"], str(expected_wt))
            self.assertFalse(expected_wt.exists())
            self.assertEqual(data["display_name"], "feat/gh-42 (pi)")
            self.assertEqual(
                data["command"],
                [
                    "rex",
                    "new",
                    "feat/gh-42 (pi)",
                    "--cwd",
                    str(expected_wt),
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
            self.assertEqual(
                data2["worktree_path"], str((wt_root / repo.name / "gh-42").resolve())
            )
            self.assertEqual(data2["display_name"], "gh-42 (agy)")
            name_idx = data2["command"].index("--name") + 1
            self.assertEqual(data2["command"][name_idx], "gh-42 (agy)")
            argv_idx = data2["command"].index("--argv") + 1
            self.assertEqual(json.loads(data2["command"][argv_idx]), ["agy", "-i"])

    def test_rex_creates_in_neutral_root_and_reuses_registered_legacy_worktree(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td).resolve()
            repo, _ = _make_git_repo_with_remote(base)
            legacy = base / "previous-worktrees" / repo.name / "legacy"
            _git(repo, "worktree", "add", "-b", "legacy", str(legacy))
            bin_dir = base / "fake-bin"
            bin_dir.mkdir()
            _write_fake_bin(bin_dir, "rex", "print('{}')")
            env = {
                "HOME": str(base),
                "PATH": f"{bin_dir}:{os.environ['PATH']}",
                "REX_BLOCK": "blk-1",
            }
            args = ["--repo", str(repo), "--task", "Test migration", "--skip-pull"]

            code, reused = self._run_cli([*args, "--name", "legacy"], env)
            self.assertEqual(code, dw.EXIT_OK, reused)
            self.assertFalse(reused["worktree_created"])
            self.assertEqual(reused["worktree_path"], str(legacy))
            self.assertTrue((legacy / ".git").is_file())

            neutral = base / ".worktrees" / repo.name / "new"
            code, created = self._run_cli([*args, "--name", "new"], env)
            self.assertEqual(code, dw.EXIT_OK, created)
            self.assertTrue(created["worktree_created"])
            self.assertEqual(created["worktree_path"], str(neutral))
            self.assertTrue((neutral / ".git").is_file())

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
            name_idx = recorded[2].index("--name") + 1
            self.assertEqual(recorded[2][name_idx], "gh-77 (pi)")
            argv_idx = recorded[2].index("--argv") + 1
            self.assertEqual(
                json.loads(recorded[2][argv_idx]),
                ["direnv", "exec", wt_path, "pi", "Fix auth"],
            )
            self.assertNotIn("--task", recorded[2])


class TestDispatchRecording(unittest.TestCase):
    def _run_cli(self, cli_args: list[str], env: dict[str, str]) -> tuple[int, dict]:
        proc = subprocess.run(
            [sys.executable, "-B", str(SCRIPT_PATH), *cli_args],
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )
        return proc.returncode, json.loads(proc.stdout)

    def test_records_successful_launches_and_redispatch_history(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, _ = _make_git_repo_with_remote(base, repo_name="demo-repo")
            bin_dir = base / "fake-bin"
            bin_dir.mkdir()
            state_dir = base / "state"
            log_path = state_dir / "dispatch" / "dispatches.jsonl"

            _write_fake_bin(
                bin_dir,
                "herdr-app",
                'import json; print(json.dumps({"space": "sp-42", "terminal": "tm-99"}))',
            )
            _write_fake_bin(
                bin_dir,
                "rex",
                'import json; print(json.dumps({"session_id": "sess-7", "initial_windows": [{"window_id": "win-1", "block_ids": ["blk-3"]}]}))',
            )

            env = {
                "PATH": f"{bin_dir}:{os.environ['PATH']}",
                "HOME": str(base),
                "XDG_STATE_HOME": str(state_dir),
                "HERDR_ENV": "1",
            }

            # Dry-run must NOT record
            code, _ = self._run_cli(
                [
                    "--repo",
                    str(repo),
                    "--name",
                    "nix-uic",
                    "--task",
                    "Dry run task",
                    "--dry-run",
                ],
                env,
            )
            self.assertEqual(code, dw.EXIT_OK)
            self.assertFalse(log_path.exists())

            # First real launch via herdr-app with --ref and --agent agy
            raw_task = "  Fix ENG-123 and https://github.com/a/b/issues/9 verbatim  "
            code1, data1 = self._run_cli(
                [
                    "--repo",
                    str(repo),
                    "--name",
                    "nix-uic",
                    "--ref",
                    "ENG-123",
                    "--agent",
                    "agy",
                    "--agent-arg=-i",
                    "--task",
                    raw_task,
                    "--skip-pull",
                ],
                env,
            )
            self.assertEqual(code1, dw.EXIT_OK, data1)
            self.assertEqual(data1["display_name"], "nix-uic (agy)")
            self.assertEqual(data1["branch"], "nix-uic")
            self.assertEqual(Path(data1["worktree_path"]).name, "nix-uic")
            self.assertEqual(data1["log_path"], str(log_path))

            # Re-dispatch same worktree with another agent via rex
            rex_env = {**env, "REX_BLOCK": "blk-0"}
            del rex_env["HERDR_ENV"]
            code2, data2 = self._run_cli(
                [
                    "--repo",
                    str(repo),
                    "--name",
                    "nix-uic",
                    "--agent",
                    "claude",
                    "--task",
                    "Continue with Claude",
                    "--skip-pull",
                ],
                rex_env,
            )
            self.assertEqual(code2, dw.EXIT_OK, data2)
            self.assertEqual(data2["display_name"], "nix-uic (claude)")
            self.assertEqual(data2["command"][2], "nix-uic (claude)")
            self.assertFalse(data2["worktree_created"])

            lines = log_path.read_text(encoding="utf-8").splitlines()
            self.assertEqual(len(lines), 2)
            first, second = json.loads(lines[0]), json.loads(lines[1])

            self.assertTrue(first["timestamp"].endswith("Z"))
            self.assertEqual(first["repo_root"], str(repo.resolve()))
            self.assertEqual(first["repo_name"], "demo-repo")
            self.assertEqual(first["name"], "nix-uic")
            self.assertEqual(first["branch"], "nix-uic")
            self.assertEqual(first["ref"], "ENG-123")
            self.assertEqual(first["worktree_path"], data1["worktree_path"])
            self.assertEqual(first["agent"], "agy")
            self.assertEqual(first["agent_args"], ["-i"])
            self.assertEqual(first["multiplexer"], "herdr-app")
            self.assertEqual(first["space_id"], "sp-42")
            self.assertEqual(first["terminal_id"], "tm-99")
            self.assertEqual(first["task"], raw_task)

            self.assertEqual(second["agent"], "claude")
            self.assertEqual(second["agent_args"], [])
            self.assertEqual(second["multiplexer"], "rex")
            self.assertEqual(second["space_id"], "sess-7")
            self.assertEqual(second["terminal_id"], "blk-3")
            self.assertIsNone(second["ref"])
            self.assertEqual(second["task"], "Continue with Claude")

    def test_failed_launch_does_not_record(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, _ = _make_git_repo_with_remote(base)
            bin_dir = base / "fake-bin"
            bin_dir.mkdir()
            state_dir = base / "state"
            log_path = state_dir / "dispatch" / "dispatches.jsonl"
            _write_fake_bin(bin_dir, "rex", "raise SystemExit(1)")

            env = {
                "PATH": f"{bin_dir}:{os.environ['PATH']}",
                "HOME": str(base),
                "XDG_STATE_HOME": str(state_dir),
                "REX_BLOCK": "blk-1",
            }
            code, _ = self._run_cli(
                [
                    "--repo",
                    str(repo),
                    "--name",
                    "fail-wt",
                    "--task",
                    "Should not log",
                    "--skip-pull",
                ],
                env,
            )
            self.assertEqual(code, dw.EXIT_RUNTIME)
            self.assertFalse(log_path.exists())


class TestTrackerResolver(unittest.TestCase):
    def _resolve(self, ref, explicit=None, project="proj", config=None):
        return resolve_tracker(
            ref, explicit=explicit, project=project, config=config or {}
        ).name

    def test_explicit_wins(self) -> None:
        cfg = {"prefixes": {"eng": "linear"}}
        self.assertEqual(self._resolve("ENG-1", explicit="jira", config=cfg), "jira")
        with self.assertRaises(TrackerError):
            self._resolve("ENG-1", explicit="nope")

    def test_url_hosts(self) -> None:
        self.assertEqual(self._resolve("https://github.com/a/b/issues/4"), "github")
        self.assertEqual(self._resolve("https://linear.app/t/issue/ENG-9/x"), "linear")
        self.assertEqual(
            self._resolve("https://acme.atlassian.net/browse/OPS-2"), "jira"
        )
        self.assertEqual(self._resolve("https://jira.example.com/browse/OPS-2"), "jira")

    def test_project_tracker_then_prefix_map(self) -> None:
        cfg = {
            "prefixes": {"ENG": "linear"},
            "projects": {"proj": {"tracker": "beads"}},
        }
        self.assertEqual(self._resolve("ENG-5", config=cfg), "beads")
        self.assertEqual(self._resolve("ENG-5", project="other", config=cfg), "linear")
        self.assertEqual(self._resolve("eng-5", project="other", config=cfg), "linear")

    def test_ambiguous_ref_is_never_guessed(self) -> None:
        for ref in ("ENG-123", "nix-n2a", "42"):
            with self.assertRaises(TrackerError) as ctx:
                self._resolve(ref)
            self.assertIn("--tracker", str(ctx.exception))

    def test_unknown_tracker_in_config(self) -> None:
        with self.assertRaises(TrackerError):
            self._resolve("ENG-1", config={"prefixes": {"ENG": "trello"}})

    def test_slugs(self) -> None:
        self.assertEqual(ADAPTERS["beads"].slug("nix-n2a"), "nix-n2a")
        self.assertEqual(
            ADAPTERS["github"].slug("https://github.com/a/b/issues/42"), "gh-42"
        )
        self.assertEqual(ADAPTERS["github"].slug("#42"), "gh-42")
        self.assertEqual(
            ADAPTERS["linear"].slug("https://linear.app/t/issue/ENG-9/x"), "eng-9"
        )
        self.assertEqual(ADAPTERS["jira"].slug("OPS-2"), "ops-2")
        with self.assertRaises(TrackerError):
            ADAPTERS["beads"].slug("bad id; rm")


class TestTicketDispatch(unittest.TestCase):
    def _setup(self, base: Path, bd_exit: int = 0, *, dependencies=()):
        repo, _ = _make_git_repo_with_remote(base)
        bin_dir = base / "fake-bin"
        bin_dir.mkdir()
        log = base / "calls.jsonl"
        record = (
            "import json, sys\n"
            f"open({str(log)!r}, 'a').write(json.dumps([sys.argv[0].rsplit('/', 1)[-1], *sys.argv[1:]]) + '\\n')\n"
        )
        _write_fake_bin(
            bin_dir,
            "bd",
            record
            + f"""
if sys.argv[1] == "show":
    print(json.dumps([{{"id": sys.argv[2], "status": "open", "title": "Do it", "description": "Body text", "dependencies": {list(dependencies)!r}}}]))
elif sys.argv[1] == "update":
    sys.stderr.write("already claimed by someone\\n")
    sys.exit({bd_exit})
""",
        )
        _write_fake_bin(
            bin_dir,
            "gh",
            record
            + """
if sys.argv[2] == "view":
    print(json.dumps({"title": "Gh issue", "body": "Gh body", "url": "https://github.com/a/b/issues/7"}))
""",
        )
        _write_fake_bin(
            bin_dir,
            "rex",
            record + "print(json.dumps({'session_id': 's1'}))\n",
        )
        env = {
            "PATH": f"{bin_dir}:{os.environ['PATH']}",
            "HOME": str(base),
            "REX_BLOCK": "b1",
            "DISPATCH_CONFIG": str(base / "projects.json"),
        }
        return repo, env, log

    def _run(self, args: list[str], env: dict[str, str]) -> tuple[int, dict]:
        proc = subprocess.run(
            [sys.executable, "-B", str(SCRIPT_PATH), *args],
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )
        return proc.returncode, json.loads(proc.stdout)

    def _calls(self, log: Path) -> list[list[str]]:
        if not log.exists():
            return []
        return [json.loads(x) for x in log.read_text().splitlines()]

    def test_explicit_ad_hoc_dispatch_ignores_scheduler_capacity(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            repo, env, _ = self._setup(Path(td))
            env["DISPATCH_MAX_ACTIVE"] = "1"
            for name in ("first", "second"):
                code, data = self._run(
                    ["--repo", str(repo), "--name", name, "--task", "One-off task"],
                    env,
                )
                self.assertEqual(code, dw.EXIT_OK, data)
                self.assertTrue(data["worktree_created"])
                git_dir = _git(
                    Path(data["worktree_path"]), "rev-parse", "--absolute-git-dir"
                ).stdout.strip()
                self.assertFalse((Path(git_dir) / "dispatch.json").exists())

    def test_explicit_bead_dispatch_leaves_dependency_checks_to_scheduler(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            repo, env, log = self._setup(
                Path(td),
                dependencies=(
                    {
                        "id": "nix-blocker",
                        "status": "open",
                        "dependency_type": "blocks",
                    },
                ),
            )
            code, data = self._run(
                ["--repo", str(repo), "--ticket", "nix-abc", "--tracker", "beads"], env
            )
            self.assertEqual(code, dw.EXIT_OK, data)
            self.assertTrue(data["claimed"])
            calls = self._calls(log)
            self.assertEqual([call[0] for call in calls], ["bd", "bd", "rex"])
            self.assertEqual(calls[0], ["bd", "show", "nix-abc", "--json"])

    def test_beads_claim_before_launch(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, env, log = self._setup(base)
            code, data = self._run(
                ["--repo", str(repo), "--ticket", "nix-abc", "--tracker", "beads"], env
            )
            self.assertEqual(code, dw.EXIT_OK, data)
            self.assertTrue(data["claimed"])
            self.assertEqual(data["tracker"], "beads")
            self.assertEqual(data["branch"], "nix-abc")
            calls = self._calls(log)
            names = [c[0] for c in calls]
            self.assertLess(names.index("bd"), names.index("rex"))
            self.assertIn(["bd", "update", "nix-abc", "--claim"], calls)
            prompt = calls[names.index("rex")][-1]
            self.assertIn("Do it", prompt)
            self.assertIn("Body text", prompt)
            self.assertIn("Do not close it yourself", prompt)
            self.assertNotIn("bd close", prompt)

    def test_failed_claim_does_not_block_dispatch(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, env, log = self._setup(base, bd_exit=1)
            code, data = self._run(
                ["--repo", str(repo), "--ticket", "nix-abc", "--tracker", "beads"], env
            )
            self.assertEqual(code, dw.EXIT_OK, data)
            self.assertTrue(data["ok"])
            self.assertFalse(data["claimed"])
            self.assertIn("already claimed", data["claim_reason"])
            self.assertIn("rex", [c[0] for c in self._calls(log)])

    def test_github_url_claims_and_names(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, env, log = self._setup(base)
            code, data = self._run(
                [
                    "--repo",
                    str(repo),
                    "--ticket",
                    "https://github.com/a/b/issues/7",
                    "--task",
                    "Be careful.",
                ],
                env,
            )
            self.assertEqual(code, dw.EXIT_OK, data)
            self.assertEqual(data["branch"], "gh-7")
            self.assertTrue(data["claimed"])
            calls = self._calls(log)
            self.assertIn(
                ["gh", "issue", "edit", "7", "-R", "a/b", "--add-assignee", "@me"],
                calls,
            )
            prompt = [c for c in calls if c[0] == "rex"][0][-1]
            self.assertIn("Be careful.", prompt)
            self.assertIn("Closes a/b#7", prompt)

    def test_ambiguous_ticket_asks_and_changes_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, env, log = self._setup(base)
            code, data = self._run(["--repo", str(repo), "--ticket", "ENG-12"], env)
            self.assertEqual(code, dw.EXIT_USAGE)
            self.assertTrue(data["needs_tracker"])
            self.assertEqual(self._calls(log), [])

    def test_prefix_map_from_config(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, env, log = self._setup(base)
            (base / "projects.json").write_text(
                json.dumps({"prefixes": {"ENG": "linear"}}), encoding="utf-8"
            )
            code, data = self._run(
                ["--repo", str(repo), "--ticket", "ENG-12", "--dry-run"], env
            )
            self.assertEqual(code, dw.EXIT_OK, data)
            self.assertEqual(data["tracker"], "linear")
            self.assertEqual(data["branch"], "eng-12")

    def test_stub_trackers_report_unclaimed_but_dispatch(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, env, log = self._setup(base)
            for tracker, ref in (("linear", "ENG-3"), ("jira", "OPS-4")):
                code, data = self._run(
                    ["--repo", str(repo), "--ticket", ref, "--tracker", tracker], env
                )
                self.assertEqual(code, dw.EXIT_OK, data)
                self.assertFalse(data["claimed"])
                self.assertIn(f"{tracker} adapter", data["claim_reason"])
                self.assertIn("fetch_warning", data)

    def test_dry_run_does_not_claim(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, env, log = self._setup(base)
            code, data = self._run(
                [
                    "--repo",
                    str(repo),
                    "--ticket",
                    "nix-abc",
                    "--tracker",
                    "beads",
                    "--dry-run",
                ],
                env,
            )
            self.assertEqual(code, dw.EXIT_OK, data)
            self.assertFalse(data["claimed"])
            self.assertNotIn(["bd", "update", "nix-abc", "--claim"], self._calls(log))

    def test_requires_ticket_or_task(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo, env, _ = self._setup(base)
            code, _ = self._run(["--repo", str(repo), "--name", "x"], env)
            self.assertEqual(code, dw.EXIT_USAGE)


if __name__ == "__main__":
    unittest.main()
