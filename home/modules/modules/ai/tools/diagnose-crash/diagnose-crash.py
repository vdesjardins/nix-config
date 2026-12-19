#!/usr/bin/env python3
"""On-demand coredumpctl crash diagnosis CLI backed by registered coding agents."""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path


def load_agent_registry() -> tuple[str, dict[str, dict[str, object]]]:
    config_path = os.environ.get("DIAGNOSE_AGENTS_CONFIG")
    if not config_path:
        print("diagnose-crash: DIAGNOSE_AGENTS_CONFIG is not set", file=sys.stderr)
        sys.exit(1)

    data = json.loads(Path(config_path).read_text(encoding="utf-8"))
    default_agent = str(data.get("defaultAgent", "pi"))
    agents = data.get("agents", {})
    if not isinstance(agents, dict):
        print("diagnose-crash: invalid agent registry format", file=sys.stderr)
        sys.exit(1)
    return default_agent, agents


def select_pid(coredumpctl_bin: str, fzf_bin: str) -> str:
    proc = subprocess.run(
        [coredumpctl_bin, "list", "--no-pager"],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        print("No coredumps found.")
        sys.exit(0)

    lines = [line for line in proc.stdout.splitlines()[1:] if line.strip()]
    if not lines:
        print("No coredumps found.")
        sys.exit(0)

    if sys.stdin.isatty() and sys.stdout.isatty() and shutil.which(fzf_bin):
        fzf_proc = subprocess.run(
            [fzf_bin, "--tac", "--header=Select a crash to diagnose (newest first)"],
            input="\n".join(lines) + "\n",
            capture_output=True,
            text=True,
            check=False,
        )
        if fzf_proc.returncode != 0:
            sys.exit(0)
        selected = fzf_proc.stdout.strip()
    else:
        selected = lines[-1]

    for token in selected.split():
        if token.isdigit():
            return token

    print(
        "diagnose-crash: could not determine PID from coredumpctl list output",
        file=sys.stderr,
    )
    sys.exit(1)


def sanitize_coredump_info(raw_info: str) -> str:
    """Strip Storage lines so raw core dump file paths are never passed to agents."""
    return "\n".join(
        line for line in raw_info.splitlines() if not re.match(r"^\s*Storage:", line)
    )


def build_prompt(pid: str, sanitized_info: str) -> str:
    return (
        f"Analyze the following sanitized systemd-coredump report for PID {pid}.\n"
        "Raw core dump files are intentionally excluded for privacy; work only "
        "from the metadata and stack trace below.\n\n"
        "Please provide:\n"
        "1. Binary, signal, and faulting frame (if present in the stack trace).\n"
        "2. Assessment of whether this looks like a local NixOS/Home Manager "
        "configuration issue versus an upstream bug.\n"
        "3. Concrete next diagnostic commands or a concise upstream bug report "
        "summary.\n\n"
        "--- coredumpctl info (sanitized) ---\n"
        f"{sanitized_info}\n"
    )


def main() -> None:
    default_agent, agents = load_agent_registry()
    supported_list = ", ".join(sorted(agents.keys())) or "(none registered)"

    parser = argparse.ArgumentParser(
        prog="diagnose-crash",
        description=(
            "Extract sanitized coredumpctl metadata and stack trace for a crash "
            "and pass it to a registered coding agent for triage. Raw core dump "
            "files are never uploaded or passed."
        ),
    )
    parser.add_argument(
        "--agent",
        default=os.environ.get("DIAGNOSE_AGENT") or default_agent,
        help=(
            f"Coding agent to invoke (default: $DIAGNOSE_AGENT or {default_agent}). "
            f"Registered: {supported_list}"
        ),
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Print the sanitized prompt without invoking any agent",
    )
    parser.add_argument(
        "pid",
        nargs="?",
        help="PID of the crashed process (defaults to interactive picker or latest)",
    )
    args = parser.parse_args()

    if args.agent not in agents:
        print(
            f"diagnose-crash: unsupported agent '{args.agent}' "
            f"(registered: {supported_list})",
            file=sys.stderr,
        )
        sys.exit(2)

    coredumpctl_bin = os.environ.get("DIAGNOSE_COREDUMPCTL_BIN", "coredumpctl")
    fzf_bin = os.environ.get("DIAGNOSE_FZF_BIN", "fzf")

    pid = args.pid if args.pid is not None else select_pid(coredumpctl_bin, fzf_bin)
    if not pid.isdigit():
        print(
            f"diagnose-crash: PID must be a positive integer, got '{pid}'",
            file=sys.stderr,
        )
        sys.exit(2)

    info_proc = subprocess.run(
        [coredumpctl_bin, "info", pid, "--no-pager"],
        capture_output=True,
        text=True,
        check=False,
    )
    if info_proc.returncode != 0:
        print(
            f"diagnose-crash: failed to retrieve coredump info for PID {pid}:",
            file=sys.stderr,
        )
        output = (info_proc.stderr or info_proc.stdout).strip()
        if output:
            print(output, file=sys.stderr)
        sys.exit(1)

    sanitized_info = sanitize_coredump_info(info_proc.stdout)
    prompt = build_prompt(pid, sanitized_info)

    if args.dry_run:
        sys.stdout.write(prompt)
        sys.exit(0)

    agent_spec = agents[args.agent]
    command = str(agent_spec["command"])
    prompt_args = [str(a) for a in agent_spec.get("promptArgs", [])]

    resolved = shutil.which(command)
    if not resolved:
        print(
            f"diagnose-crash: agent CLI '{command}' not found in PATH",
            file=sys.stderr,
        )
        sys.exit(127)

    os.execvp(resolved, [command, *prompt_args, prompt])


if __name__ == "__main__":
    main()
