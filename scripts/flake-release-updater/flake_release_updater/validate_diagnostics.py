"""Structured error diagnostic extraction for Dagu Nix validation steps."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

DEFAULT_TARGETS: tuple[str, ...] = (
    "prek",
    "falcon-system",
    "v-system",
    "vince-falcon-home",
    "vince-v-home",
)

# Patterns that identify high-signal Nix build/eval/lint error lines.
ERROR_LINE_RE = re.compile(
    r"(?:"
    r"^\s*error:"
    r"|^\s*Reason:\s+builder failed"
    r"|builder for '([^']+\.drv)' failed"
    r"|For full logs, run:"
    r"|^\s*nix log \S+\.drv"
    r"|cannot build derivation '([^']+\.drv)'"
    r"|assertion '.*' failed"
    r"|hash mismatch in fixed-output derivation"
    r"|^\s*(?:specified|got):\s+sha256-"
    r"|evaluation error:"
    r"|FAILED STEP:"
    r")",
    re.IGNORECASE,
)

DRV_PATH_RE = re.compile(r"(/nix/store/[a-z0-9]+-[^\s'\"]+\.drv)")

MAX_ERROR_LINES = 80
MAX_DRV_LOGS = 3
MAX_DRV_LOG_LINES = 80
MAX_STEP_TAIL_LINES = 150


def extract_failing_derivations(log_text: str, *, limit: int = MAX_DRV_LOGS) -> list[str]:
    """Return unique failing .drv paths in order of appearance, prioritizing direct builder failures."""
    primary: list[str] = []
    secondary: list[str] = []
    lines = log_text.splitlines()

    for idx, line in enumerate(lines):
        if "builder for " in line or "nix log " in line:
            for drv in DRV_PATH_RE.findall(line):
                if drv not in primary:
                    primary.append(drv)
        elif "cannot build '" in line.lower():
            next_line = lines[idx + 1] if idx + 1 < len(lines) else ""
            target = primary if "builder failed" in next_line.lower() else secondary
            for drv in DRV_PATH_RE.findall(line):
                if drv not in primary and drv not in secondary:
                    target.append(drv)
        elif "cannot build derivation" in line.lower():
            for drv in DRV_PATH_RE.findall(line):
                if drv not in primary and drv not in secondary:
                    secondary.append(drv)

    ordered = primary + [d for d in secondary if d not in primary]
    return ordered[:limit]


def extract_error_lines(log_text: str, *, limit: int = MAX_ERROR_LINES) -> list[str]:
    """Extract high-signal error lines from a validation step log."""
    matches: list[str] = []
    for line in log_text.splitlines():
        if ERROR_LINE_RE.search(line):
            matches.append(line)
    if len(matches) > limit:
        return matches[-limit:]
    return matches


def fetch_nix_log(drv_path: str, *, tail_lines: int = MAX_DRV_LOG_LINES) -> str | None:
    """Fetch the tail of `nix log <drv_path>` if available."""
    try:
        proc = subprocess.run(
            ["nix", "log", drv_path],
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0 or not proc.stdout.strip():
        return None
    lines = proc.stdout.splitlines()
    return "\n".join(lines[-tail_lines:])


def format_failure_report(
    *,
    step_id: str,
    command: str,
    step_log_path: Path,
    combined_log_path: Path | None = None,
    fetch_drv_logs: bool = True,
    tail_lines: int = MAX_STEP_TAIL_LINES,
) -> str:
    """Build a structured diagnostic report for validate-issues.txt."""
    log_text = step_log_path.read_text(encoding="utf-8", errors="replace") if step_log_path.exists() else ""
    lines = log_text.splitlines()

    sections: list[str] = [
        f"FAILED STEP: {step_id}",
        f"FAILED COMMAND: {command}",
        f"STEP LOG: {step_log_path}",
    ]
    if combined_log_path is not None:
        sections.append(f"COMBINED LOG: {combined_log_path}")

    error_lines = extract_error_lines(log_text)
    if error_lines:
        sections.append("")
        sections.append("=== EXTRACTED ERROR LINES ===")
        sections.extend(error_lines)

    failing_drvs = extract_failing_derivations(log_text)
    if failing_drvs:
        sections.append("")
        sections.append("=== FAILING DERIVATIONS ===")
        for drv in failing_drvs:
            sections.append(f"- {drv}")
            if fetch_drv_logs:
                drv_log = fetch_nix_log(drv)
                if drv_log:
                    sections.append(f"--- nix log {drv} (last {MAX_DRV_LOG_LINES} lines) ---")
                    sections.append(drv_log)

    tail = lines[-tail_lines:] if lines else []
    if tail:
        sections.append("")
        sections.append(f"=== STEP LOG TAIL (last {len(tail)} lines) ===")
        sections.extend(tail)

    return "\n".join(sections) + "\n"


def order_targets_for_revalidation(
    failed_step: str | None,
    targets: tuple[str, ...] = DEFAULT_TARGETS,
) -> list[str]:
    """Order validation targets so prek runs first, then the previously failed target, then the rest."""
    ordered = list(targets)
    if not failed_step or failed_step not in ordered or failed_step == "prek":
        return ordered

    result: list[str] = []
    if "prek" in ordered:
        result.append("prek")
    result.append(failed_step)
    for target in ordered:
        if target not in result:
            result.append(target)
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Format Nix validation failure diagnostics.")
    sub = parser.add_subparsers(dest="subcommand", required=True)

    fmt = sub.add_parser("format-failure", help="Generate structured diagnostics from a failed step log.")
    fmt.add_argument("--step-id", required=True)
    fmt.add_argument("--command", required=True)
    fmt.add_argument("--step-log", required=True, type=Path)
    fmt.add_argument("--combined-log", type=Path, default=None)
    fmt.add_argument("--output", required=True, type=Path)
    fmt.add_argument("--no-nix-log", action="store_true")

    order = sub.add_parser("order-targets", help="Print revalidation target order, one per line.")
    order.add_argument("--failed-step-file", type=Path, default=None)

    args = parser.parse_args(argv)

    if args.subcommand == "format-failure":
        report = format_failure_report(
            step_id=args.step_id,
            command=args.command,
            step_log_path=args.step_log,
            combined_log_path=args.combined_log,
            fetch_drv_logs=not args.no_nix_log,
        )
        args.output.parent.mkdir(parents=True, exist_ok=True)
        with args.output.open("a", encoding="utf-8") as fh:
            fh.write(report)
        return 0

    if args.subcommand == "order-targets":
        failed_step: str | None = None
        if args.failed_step_file and args.failed_step_file.exists():
            raw = args.failed_step_file.read_text(encoding="utf-8").strip()
            failed_step = raw or None
        for target in order_targets_for_revalidation(failed_step):
            print(target)
        return 0

    return 2


if __name__ == "__main__":
    sys.exit(main())
