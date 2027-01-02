#!/usr/bin/env python3
"""Deterministic worktree preparation and agent dispatch helper.

Replaces fragile inline shell/jq/quoting in the dispatch workflow with a
stdlib-only CLI that resolves multiplexer, worktree path, branch slug,
git state, .envrc approval gating, and safe argv construction.

Exit codes:
  0 - Success (or --dry-run succeeded)
  2 - Usage, validation, or configuration error
  3 - Human approval gate required (e.g., untrusted .envrc)
  4 - External command / runtime failure (git, direnv, rex, herdr-app)
  6 - Automatic dispatch deferred (all quota pools known-low)
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from scripts.dispatch_log import (  # noqa: E402
    append_record,
    build_record,
    format_display_name,
    resolve_log_path,
)
from scripts.dispatch_quota import AutoPolicy, observe  # noqa: E402
from trackers import (  # noqa: E402
    Tracker,
    TrackerError,
    load_config,
    resolve_tracker,
)

EXIT_OK = 0
EXIT_USAGE = 2
EXIT_APPROVAL_REQUIRED = 3
EXIT_RUNTIME = 4
EXIT_QUOTA_DEFERRED = 6


class DispatchError(Exception):
    """Structured error carrying a deterministic exit code and metadata."""

    def __init__(
        self,
        message: str,
        exit_code: int,
        extra: dict[str, Any] | None = None,
    ) -> None:
        super().__init__(message)
        self.message = message
        self.exit_code = exit_code
        self.extra = extra or {}


def sanitize_slug(name: str) -> str:
    """Convert a branch or work item name into a safe worktree folder slug."""
    raw = name.strip()
    if not raw:
        raise DispatchError("Branch/worktree name must not be empty.", EXIT_USAGE)

    slug = raw.replace("/", "-").lower()
    slug = re.sub(r"[^a-z0-9._-]+", "-", slug)
    slug = re.sub(r"-{2,}", "-", slug)
    slug = slug.strip("-.")

    if not slug or slug in {".", ".."}:
        raise DispatchError(
            f"Name {name!r} does not produce a valid worktree slug.",
            EXIT_USAGE,
        )
    return slug


def detect_multiplexer(
    requested: str,
    env: dict[str, str] | None = None,
) -> str:
    """Detect or validate the target terminal multiplexer."""
    if requested in {"rex", "herdr-app"}:
        return requested
    if requested != "auto":
        raise DispatchError(
            f"Unsupported multiplexer {requested!r}; expected auto, rex, or herdr-app.",
            EXIT_USAGE,
        )

    environ = os.environ if env is None else env
    has_rex = bool(environ.get("REX_BLOCK") or environ.get("REX_BIN_DIR"))
    has_herdr = bool(
        environ.get("HC_TERMINAL_SOCKET") or environ.get("HERDR_ENV") == "1"
    )

    if has_rex and has_herdr:
        raise DispatchError(
            "Ambiguous multiplexer environment: both rex and herdr-app are detected. "
            "Ask the user or specify --multiplexer rex|herdr-app.",
            EXIT_USAGE,
        )
    if has_rex:
        return "rex"
    if has_herdr:
        return "herdr-app"

    raise DispatchError(
        "No supported multiplexer detected in environment. "
        "Ask the user or specify --multiplexer rex|herdr-app.",
        EXIT_USAGE,
    )


def expand_home(directory: str, home: Path) -> Path:
    if directory == "~":
        return home
    if directory.startswith("~/"):
        return home / directory[2:]
    return Path(directory)


def resolve_worktrees_root(multiplexer: str, env: dict[str, str] | None = None) -> Path:
    """Resolve the neutral root, overridden by an explicit Herdr setting for Herdr."""
    environ = os.environ if env is None else env
    home = Path(environ.get("HOME") or str(Path.home()))
    default_root = expand_home(
        environ.get("DISPATCH_WORKTREES_ROOT") or "~/.worktrees", home
    )
    if multiplexer != "herdr-app":
        return default_root

    herdr_home_raw = environ.get("HERDR_APP_HOME")
    herdr_home = (
        Path(herdr_home_raw) if herdr_home_raw else home / ".config" / "herdr-app"
    )
    settings_path = herdr_home / "settings.json"

    if not settings_path.exists():
        return default_root

    try:
        raw_text = settings_path.read_text(encoding="utf-8")
        data = json.loads(raw_text)
    except (OSError, json.JSONDecodeError) as exc:
        raise DispatchError(
            f"Malformed settings.json at {settings_path}: {exc}",
            EXIT_USAGE,
        ) from exc

    if not isinstance(data, dict):
        raise DispatchError(
            f"Malformed settings.json at {settings_path}: root must be a JSON object.",
            EXIT_USAGE,
        )

    worktrees_cfg = data.get("worktrees")
    if worktrees_cfg is None:
        return default_root
    if not isinstance(worktrees_cfg, dict):
        raise DispatchError(
            f"Malformed settings.json at {settings_path}: 'worktrees' must be an object.",
            EXIT_USAGE,
        )

    directory = worktrees_cfg.get("directory")
    if directory is None or directory == "":
        return default_root
    if not isinstance(directory, str):
        raise DispatchError(
            f"Malformed settings.json at {settings_path}: 'worktrees.directory' must be a string.",
            EXIT_USAGE,
        )

    return expand_home(directory, home)


def run_cmd(
    argv: list[str],
    *,
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    """Run an external command without a shell."""
    try:
        return subprocess.run(
            argv,
            cwd=str(cwd) if cwd is not None else None,
            env=env,
            text=True,
            capture_output=True,
            check=False,
        )
    except FileNotFoundError as exc:
        raise DispatchError(
            f"Required executable not found: {argv[0]}",
            EXIT_RUNTIME,
        ) from exc
    except OSError as exc:
        raise DispatchError(
            f"Failed to execute {argv[0]}: {exc}",
            EXIT_RUNTIME,
        ) from exc


def resolve_repo_root(repo: Path, env: dict[str, str] | None = None) -> Path:
    """Resolve the top-level Git repository directory."""
    if not repo.exists():
        raise DispatchError(
            f"Target repository path does not exist: {repo}", EXIT_USAGE
        )

    proc = run_cmd(["git", "-C", str(repo), "rev-parse", "--show-toplevel"], env=env)
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise DispatchError(
            f"Target path is not a Git repository ({repo}): {detail}",
            EXIT_USAGE,
        )
    return Path(proc.stdout.strip())


def find_linked_worktree(
    repo_root: Path, branch: str, env: dict[str, str] | None = None
) -> Path | None:
    proc = run_cmd(
        ["git", "-C", str(repo_root), "worktree", "list", "--porcelain", "-z"],
        env=env,
    )
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise DispatchError(f"git worktree list failed: {detail}", EXIT_RUNTIME)

    for entry in proc.stdout.split("\0\0")[1:]:  # Skip the primary checkout.
        path_field, *fields = entry.split("\0")
        if f"branch refs/heads/{branch}" in fields:
            path = Path(path_field.removeprefix("worktree "))
            if not path.is_dir():
                raise DispatchError(
                    f"Git registers worktree {path}, but its directory is missing.",
                    EXIT_RUNTIME,
                )
            return path.resolve()
    return None


def branch_exists(
    repo_root: Path, branch: str, env: dict[str, str] | None = None
) -> bool:
    """Return True if a local Git branch exists."""
    proc = run_cmd(
        [
            "git",
            "-C",
            str(repo_root),
            "show-ref",
            "--verify",
            "--quiet",
            f"refs/heads/{branch}",
        ],
        env=env,
    )
    return proc.returncode == 0


def build_launch_command(
    *,
    multiplexer: str,
    name: str,
    worktree_path: Path,
    agent: str,
    agent_args: list[str],
    task: str,
    focus: bool,
    use_direnv: bool,
) -> list[str]:
    """Build safe argv for rex or herdr-app without shell interpolation."""
    wt_str = str(worktree_path)

    if multiplexer == "rex":
        # One session per task. `rex new` never changes what the app shows,
        # so --focus is handled after launch with a client action.
        cmd = [
            "rex",
            "new",
            name,
            "--cwd",
            wt_str,
            "--json",
            "--",
        ]
        if use_direnv:
            cmd.extend(["direnv", "exec", wt_str])
        cmd.append(agent)
        cmd.extend(agent_args)
        cmd.append(task)
        return cmd

    if multiplexer == "herdr-app":
        focus_val = "true" if focus else "false"
        if use_direnv:
            argv_payload = json.dumps(
                ["direnv", "exec", wt_str, agent, *agent_args, task]
            )
            return [
                "herdr-app",
                "do",
                "space.new",
                "--name",
                name,
                "--folder",
                wt_str,
                "--argv",
                argv_payload,
                "--focus",
                focus_val,
            ]

        argv_payload = json.dumps([agent, *agent_args])
        return [
            "herdr-app",
            "do",
            "space.new",
            "--name",
            name,
            "--folder",
            wt_str,
            "--argv",
            argv_payload,
            "--task",
            task,
            "--focus",
            focus_val,
        ]

    raise DispatchError(f"Unsupported multiplexer: {multiplexer}", EXIT_USAGE)


def build_prompt(
    tracker: Tracker | None,
    ticket_ref: str,
    info: dict[str, str],
    extra_task: str,
) -> str:
    """Compose the agent prompt from the ticket, extra instructions and handoff."""
    if tracker is None:
        return extra_task

    title = info.get("title", "")
    header = f"Work on {tracker.name} ticket {ticket_ref}"
    parts = [f"{header}: {title}" if title else header]
    if info.get("url"):
        parts.append(info["url"])
    if info.get("body"):
        parts.append(info["body"].strip())
    if extra_task:
        parts.append(extra_task)
    try:
        parts.append(tracker.handoff(ticket_ref))
    except TrackerError:
        pass
    return "\n\n".join(parts)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    """Parse CLI arguments."""
    parser = argparse.ArgumentParser(
        description="Prepare an isolated Git worktree and dispatch a coding agent."
    )
    parser.add_argument(
        "--name",
        help="Branch and worktree name (e.g., gh-42, eng-123). The multiplexer "
        "session/space is named '<name> (<agent>)'. Defaults to the tracker's "
        "name for --ticket.",
    )
    parser.add_argument(
        "--ref",
        help="Explicit ticket reference recorded in the dispatch log without "
        "tracker lookup (e.g., ENG-123, nix-av8, or a GitHub issue URL).",
    )
    parser.add_argument(
        "--task",
        help="Ad-hoc task description for the coding agent. With --ticket, "
        "extra instructions appended to the ticket prompt.",
    )
    parser.add_argument(
        "--ticket",
        help="Ticket reference (bead id, issue URL or number, Linear/Jira key). "
        "The helper claims it and builds the prompt from it.",
    )
    parser.add_argument(
        "--tracker",
        help="Tracker owning --ticket: beads, github, linear or jira. Required "
        "when the ref alone is ambiguous.",
    )
    parser.add_argument(
        "--repo",
        default=".",
        help="Target Git repository path (default: current directory).",
    )
    parser.add_argument(
        "--agent",
        default="pi",
        help="Coding agent executable to launch, or auto for Tokscale selection (default: pi).",
    )
    parser.add_argument(
        "--agent-arg",
        dest="agent_args",
        action="append",
        default=[],
        help="Additional argument passed to the agent before the task (repeatable).",
    )
    parser.add_argument(
        "--multiplexer",
        default="auto",
        choices=["auto", "rex", "herdr-app"],
        help="Terminal multiplexer to use (default: auto).",
    )
    parser.add_argument(
        "--focus",
        action="store_true",
        help="Switch focus to the newly created session/space.",
    )
    parser.add_argument(
        "--allow-envrc",
        action="store_true",
        help="Approve .envrc in the new worktree after human/agent review.",
    )
    parser.add_argument(
        "--skip-pull",
        action="store_true",
        help="Skip 'git pull --ff-only' on the target repository.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Resolve paths and launch command without mutating git or launching.",
    )
    return parser.parse_args(argv)


def dispatch(
    args: argparse.Namespace, env: dict[str, str] | None = None
) -> dict[str, Any]:
    """Execute the dispatch workflow and return a structured result dict."""
    result: dict[str, Any] = {
        "ok": False,
        "exit_code": EXIT_OK,
        "dry_run": bool(args.dry_run),
        "multiplexer": None,
        "repo_root": None,
        "repo_name": None,
        "branch": None,
        "slug": None,
        "display_name": None,
        "agent": None,
        "ref": None,
        "worktree_path": None,
        "worktree_created": False,
        "envrc_present": False,
        "envrc_path": None,
        "use_direnv": False,
        "needs_envrc_approval": False,
        "command": None,
        "launch_output": None,
        "tracker": None,
        "ticket": None,
        "claimed": False,
        "claim_reason": None,
        "error": None,
    }

    extra_task = (args.task or "").strip()
    ticket_ref = (args.ticket or "").strip()
    explicit_ref = (args.ref or "").strip()
    log_ref = explicit_ref or ticket_ref or None
    result["ref"] = log_ref
    if not ticket_ref and not extra_task:
        raise DispatchError(
            "Pass --ticket <ref> or --task <description>.", EXIT_USAGE, result
        )

    tracker: Tracker | None = None
    ticket_info: dict[str, str] = {}
    default_name = ""
    if ticket_ref:
        try:
            tracker = resolve_tracker(
                ticket_ref,
                explicit=args.tracker,
                project=resolve_repo_root(Path(args.repo), env=env).name,
                config=load_config(env),
            )
            default_name = tracker.slug(ticket_ref)
        except TrackerError as exc:
            result["needs_tracker"] = True
            raise DispatchError(str(exc), EXIT_USAGE, result) from exc
        result["tracker"] = tracker.name
        result["ticket"] = ticket_ref

    branch = (args.name or default_name).strip()
    if not branch:
        raise DispatchError("--name is required without --ticket.", EXIT_USAGE, result)
    slug = sanitize_slug(branch)
    result["branch"] = branch
    result["slug"] = slug

    multiplexer = detect_multiplexer(args.multiplexer, env=env)
    result["multiplexer"] = multiplexer

    repo_root = resolve_repo_root(Path(args.repo), env=env)
    repo_name = repo_root.name
    result["repo_root"] = str(repo_root)
    result["repo_name"] = repo_name

    worktrees_root = resolve_worktrees_root(multiplexer, env=env)
    repo_wt_dir = (worktrees_root / repo_name).resolve()
    worktree_path = (repo_wt_dir / slug).resolve()
    try:
        worktree_path.relative_to(repo_wt_dir)
    except ValueError as exc:
        raise DispatchError(
            f"Resolved worktree path {worktree_path} escapes {repo_wt_dir}.",
            EXIT_USAGE,
            result,
        ) from exc

    worktree_path = find_linked_worktree(repo_root, branch, env=env) or worktree_path
    result["worktree_path"] = str(worktree_path)

    if tracker is not None:
        try:
            ticket_info = tracker.fetch(ticket_ref, repo_root, env)
        except TrackerError as exc:
            result["fetch_warning"] = str(exc)
    task = build_prompt(tracker, ticket_ref, ticket_info, extra_task)

    agent = args.agent
    agent_args = list(args.agent_args)
    policy = None
    if agent == "auto":
        if agent_args:
            raise DispatchError(
                "--agent-arg requires an explicit agent.", EXIT_USAGE, result
            )
        try:
            policy = AutoPolicy.from_config(
                load_config(env), os.environ if env is None else env
            )
        except (TrackerError, ValueError) as exc:
            message = (
                "Cannot load dispatch configuration."
                if isinstance(exc, TrackerError)
                else str(exc)
            )
            raise DispatchError(message, EXIT_USAGE, result) from exc
        decision = observe(policy, env)
        result["auto_agent"] = decision
        if policy.mode == "shadow":
            agent = "pi"
        elif decision["selected"] is None:
            raise DispatchError(
                "All candidate quota pools are below the minimum.",
                EXIT_QUOTA_DEFERRED,
                result,
            )
        else:
            agent = decision["selected"]
            agent_args = policy.launch_args(agent)
        decision["launch_agent"] = agent

    display_name = format_display_name(branch, agent)
    result["agent"] = agent
    result["display_name"] = display_name

    if args.dry_run:
        envrc_candidate = worktree_path / ".envrc"
        if not envrc_candidate.is_file():
            repo_envrc = repo_root / ".envrc"
            envrc_present = repo_envrc.is_file()
        else:
            envrc_present = True
        result["envrc_present"] = envrc_present
        result["envrc_path"] = str(envrc_candidate) if envrc_present else None
        use_direnv = envrc_present and bool(args.allow_envrc)
        result["use_direnv"] = use_direnv
        result["needs_envrc_approval"] = envrc_present and not bool(args.allow_envrc)
        if tracker is not None:
            result["claim_reason"] = "dry run; ticket not claimed"
        result["command"] = build_launch_command(
            multiplexer=multiplexer,
            name=display_name,
            worktree_path=worktree_path,
            agent=agent,
            agent_args=agent_args,
            task=task,
            focus=bool(args.focus),
            use_direnv=use_direnv,
        )
        result["ok"] = True
        result["exit_code"] = EXIT_OK
        return result

    if not args.skip_pull:
        pull_proc = run_cmd(["git", "-C", str(repo_root), "pull", "--ff-only"], env=env)
        if pull_proc.returncode != 0:
            detail = (pull_proc.stderr or pull_proc.stdout).strip()
            raise DispatchError(
                f"git pull --ff-only failed: {detail}",
                EXIT_RUNTIME,
                result,
            )

    if worktree_path.exists():
        wt_check = run_cmd(
            ["git", "-C", str(worktree_path), "rev-parse", "--show-toplevel"],
            env=env,
        )
        if (
            wt_check.returncode == 0
            and Path(wt_check.stdout.strip()).resolve() == worktree_path
        ):
            result["worktree_created"] = False
        else:
            raise DispatchError(
                f"Worktree destination already exists and is not a valid worktree: {worktree_path}",
                EXIT_RUNTIME,
                result,
            )
    else:
        worktree_path.parent.mkdir(parents=True, exist_ok=True)
        if branch_exists(repo_root, branch, env=env):
            wt_cmd = [
                "git",
                "-C",
                str(repo_root),
                "worktree",
                "add",
                str(worktree_path),
                branch,
            ]
        else:
            wt_cmd = [
                "git",
                "-C",
                str(repo_root),
                "worktree",
                "add",
                "-b",
                branch,
                str(worktree_path),
            ]
        wt_proc = run_cmd(wt_cmd, env=env)
        if wt_proc.returncode != 0:
            detail = (wt_proc.stderr or wt_proc.stdout).strip()
            raise DispatchError(
                f"git worktree add failed: {detail}",
                EXIT_RUNTIME,
                result,
            )
        result["worktree_created"] = True

    envrc_path = worktree_path / ".envrc"
    envrc_present = envrc_path.is_file()
    result["envrc_present"] = envrc_present
    result["envrc_path"] = str(envrc_path) if envrc_present else None

    use_direnv = False
    if envrc_present:
        if not args.allow_envrc:
            result["needs_envrc_approval"] = True
            raise DispatchError(
                f"Untrusted .envrc found at {envrc_path}. Review it and its sourced "
                "scripts, then re-run with --allow-envrc to approve.",
                EXIT_APPROVAL_REQUIRED,
                result,
            )

        allow_proc = run_cmd(["direnv", "allow", str(worktree_path)], env=env)
        if allow_proc.returncode != 0:
            detail = (allow_proc.stderr or allow_proc.stdout).strip()
            raise DispatchError(
                f"direnv allow failed: {detail}",
                EXIT_RUNTIME,
                result,
            )

        exec_proc = run_cmd(["direnv", "exec", str(worktree_path), "true"], env=env)
        if exec_proc.returncode != 0:
            detail = (exec_proc.stderr or exec_proc.stdout).strip()
            raise DispatchError(
                f"direnv exec verification failed: {detail}",
                EXIT_RUNTIME,
                result,
            )
        use_direnv = True

    result["use_direnv"] = use_direnv

    if tracker is not None:
        # A failed claim is reported, never fatal: the work still gets dispatched.
        try:
            tracker.claim(ticket_ref, repo_root, env)
            result["claimed"] = True
        except TrackerError as exc:
            result["claim_reason"] = str(exc)

    cmd = build_launch_command(
        multiplexer=multiplexer,
        name=display_name,
        worktree_path=worktree_path,
        agent=agent,
        agent_args=agent_args,
        task=task,
        focus=bool(args.focus),
        use_direnv=use_direnv,
    )
    result["command"] = cmd

    launch_proc = run_cmd(cmd, env=env)
    if launch_proc.returncode != 0:
        detail = (launch_proc.stderr or launch_proc.stdout).strip()
        raise DispatchError(
            f"{multiplexer} launch failed (exit {launch_proc.returncode}): {detail}",
            EXIT_RUNTIME,
            result,
        )

    if policy is not None and policy.mode == "enforce":
        try:
            policy.record_launch(agent)
        except OSError:
            result["rotation_warning"] = (
                "Launch succeeded, but dispatch rotation could not be saved."
            )

    stdout_text = launch_proc.stdout.strip()
    if stdout_text:
        try:
            result["launch_output"] = json.loads(stdout_text)
        except json.JSONDecodeError:
            result["launch_output"] = stdout_text

    log_path = resolve_log_path(env)
    record = build_record(
        repo_root=str(repo_root),
        repo_name=repo_name,
        name=slug,
        branch=branch,
        ref=log_ref,
        worktree_path=str(worktree_path),
        agent=agent,
        agent_args=agent_args,
        multiplexer=multiplexer,
        launch_output=result["launch_output"],
        task=args.task,
    )
    try:
        append_record(record, log_path)
        result["log_path"] = str(log_path)
    except OSError as exc:
        result["log_warning"] = (
            f"Launch succeeded, but dispatch log write failed: {exc}"
        )

    if multiplexer == "rex" and args.focus:
        # The agent is already running, so a focus failure is only a warning.
        output = result["launch_output"]
        session_id = output.get("session_id") if isinstance(output, dict) else None
        if not session_id:
            result["focus_warning"] = "rex new returned no session_id to focus."
        else:
            focus_proc = run_cmd(
                ["rex", "do", "session.select", f"session_id={session_id}"],
                env=env,
            )
            if focus_proc.returncode != 0:
                result["focus_warning"] = (
                    focus_proc.stderr or focus_proc.stdout
                ).strip()

    result["ok"] = True
    result["exit_code"] = EXIT_OK
    return result


def main(argv: list[str] | None = None) -> int:
    """CLI entrypoint."""
    try:
        args = parse_args(argv)
    except SystemExit as exc:
        code = exc.code if isinstance(exc.code, int) else EXIT_USAGE
        return code

    try:
        result = dispatch(args)
        print(json.dumps(result, indent=2))
        return EXIT_OK
    except DispatchError as exc:
        payload: dict[str, Any] = {
            "ok": False,
            "exit_code": exc.exit_code,
            "error": exc.message,
        }
        payload.update(exc.extra)
        payload["ok"] = False
        payload["exit_code"] = exc.exit_code
        payload["error"] = exc.message
        print(json.dumps(payload, indent=2))
        return exc.exit_code


if __name__ == "__main__":
    sys.exit(main())
