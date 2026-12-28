#!/usr/bin/env python3
"""Tell whether a live user unit is the one this worktree builds.

Read-only. Exit 0: the live unit can be used as evidence for this build.
Exit 1: it cannot, see the FAIL lines. Exit 2: the check could not run.
"""

from __future__ import annotations

import argparse
import os
import shlex
import subprocess
import sys
from pathlib import Path

UNITS = Path(".config/systemd/user")


def systemctl(*args: str) -> str:
    return subprocess.run(
        ["systemctl", "--user", *args], capture_output=True, text=True, check=False
    ).stdout.strip()


def properties(unit: str) -> dict[str, str]:
    names = "ActiveState,SubState,MainPID,NeedDaemonReload,Type,FragmentPath"
    lines = systemctl("show", unit, f"--property={names}").splitlines()
    return dict(line.split("=", 1) for line in lines if "=" in line)


def unit_files(units: Path, unit: str) -> dict[str, bytes]:
    """The unit and its drop-ins, keyed by path below the unit directory."""
    paths = [units / unit, *sorted((units / f"{unit}.d").glob("*.conf"))]
    return {str(p.relative_to(units)): p.read_bytes() for p in paths if p.is_file()}


def wanted_by(units: Path, unit: str) -> list[str]:
    links = [*units.glob(f"*.wants/{unit}"), *units.glob(f"*.requires/{unit}")]
    return sorted({link.parent.name.rsplit(".", 1)[0] for link in links})


def executable(unit_text: str) -> str | None:
    for line in unit_text.splitlines():
        if line.startswith("ExecStart="):
            words = shlex.split(line.removeprefix("ExecStart="))
            if words:
                return words[0].lstrip("-@:+!")
    return None


def runs(proc: Path, pid: str, program: str) -> bool:
    """Whether the process shows the program, natively or as a script argument."""
    try:
        exe = os.readlink(proc / pid / "exe")
        argv = (proc / pid / "cmdline").read_bytes().decode(errors="replace")
    except OSError:
        return False
    return exe == os.path.realpath(program) or program in argv.split("\0")


def check(unit: str, build: Path, home: Path, proc: Path) -> list[tuple[str, str]]:
    built_dir = build / "home-files" / UNITS
    built = unit_files(built_dir, unit)
    if unit not in built:
        raise LookupError(f"{unit} is not in {build}: build first, or check the name")

    results: list[tuple[str, str]] = []
    matches = built == unit_files(home / UNITS, unit)
    if matches:
        results.append(("ok", "installed unit matches this build"))
    else:
        results.append(("FAIL", "installed unit differs from this build: not applied"))

    live = properties(unit)
    state = f"{live.get('ActiveState', 'unknown')}/{live.get('SubState', 'unknown')}"
    wants = wanted_by(built_dir, unit)
    active_targets = [
        w
        for w in wants
        if w.endswith(".target") and systemctl("is-active", w) == "active"
    ]
    results.append(("info", f"wanted by: {', '.join(wants) or 'nothing'}"))
    if wants and not active_targets:
        results.append(
            ("WARN", "no active target wants it: a switch will not start it")
        )

    fragment = live.get("FragmentPath", "")
    if fragment and Path(fragment) != home / UNITS / unit:
        results.append(("FAIL", f"systemd loaded another file: {fragment}"))
    if live.get("NeedDaemonReload") == "yes":
        results.append(("FAIL", "systemd has not reloaded the unit file"))

    pid = live.get("MainPID", "0")
    program = executable(built[unit].decode())
    stopped = live.get("ActiveState") != "active"
    if live.get("ActiveState") == "failed":
        results.append(("FAIL", f"state: {state}"))
    elif stopped and active_targets and live.get("Type") != "oneshot":
        results.append(("FAIL", f"state: {state}, although an active target wants it"))
    else:
        results.append(("info", f"state: {state}"))

    if pid != "0" and program:
        if runs(proc, pid, program):
            results.append(("ok", f"process {pid} runs the built ExecStart"))
        else:
            results.append(
                (
                    "FAIL",
                    f"process {pid} does not show {program}: "
                    "stale since a switch, or ExecStart is a wrapper",
                )
            )
    return results


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("unit", help="unit name with suffix, e.g. waybar.service")
    parser.add_argument("--build", type=Path, default=Path("result"))
    parser.add_argument("--home", type=Path, default=Path.home())
    parser.add_argument("--proc", type=Path, default=Path("/proc"))
    args = parser.parse_args()
    try:
        results = check(args.unit, args.build, args.home, args.proc)
    except (LookupError, OSError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    for level, message in results:
        print(f"{level}: {message}")
    return 1 if any(level == "FAIL" for level, _ in results) else 0


if __name__ == "__main__":
    sys.exit(main())
