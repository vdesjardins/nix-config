"""CLI entry point for the flake stable-release input updater (nix-dsm.6).

Exposes ``discover``, ``plan`` (alias ``dry-run``), and ``apply`` modes with
deterministic machine-readable JSON on stdout and human diagnostics on stderr.

File mutation boundaries:
- ``discover``: read-only local inspection of ``flake.nix`` (and optional
  ``flake.lock`` corroboration). No network calls, no file writes.
- ``plan`` / ``dry-run``: read-only discovery plus read-only GitHub API
  resolution for eligible candidates. Never modifies ``flake.nix`` or
  ``flake.lock``, never runs ``nix flake update``, and never deploys.
- ``apply``: fresh discovery, annotation validation, and GitHub release
  resolution followed by transactional atomic replacement of literal ref spans
  in ``flake.nix`` only. Never modifies ``flake.lock``, never runs
  ``nix flake update``, and never deploys host or user configurations.
"""

from __future__ import annotations

import argparse
import contextlib
import json
import os
import sys
from collections.abc import Sequence
from pathlib import Path
from typing import TextIO

from .discovery import load_nix_language
from .editor import apply_flake_updates
from .github_resolver import GitHubReleaseResolver
from .models import (
    ContractViolationError,
    ExitCode,
    InventoryReport,
    validate_inventory,
)
from .planner import (
    compute_errors_exit_code,
    compute_exit_code,
    discover_and_annotate,
    format_plan_human,
    format_plan_json,
    plan_flake_updates,
)

_EPILOG = """\
File mutation boundaries:
  discover        Read-only local inspection. No network calls, no file writes.
  plan / dry-run  Read-only discovery + GitHub release lookup. Never modifies
                  flake.nix, flake.lock, or system/user configurations.
  apply           Atomically updates literal ref spans in flake.nix only.
                  Never modifies flake.lock, never runs 'nix flake update',
                  and never deploys host or user configurations.

Exit codes (precedence 2 > 3 > 1 > 0):
  0  Success (updates planned/applied or clean no-op)
  1  Operational failure (api_error, edit_conflict, io_error, missing runtime dep)
  2  CLI usage error or schema/contract violation (schema_error)
  3  Configuration/source error (annotation_error, discovery_error)

Examples:
  ./infra.nu flake-release-update discover
  ./infra.nu flake-release-update plan --flake-root /path/to/repo
  ./infra.nu flake-release-update dry-run --format human
  ./infra.nu flake-release-update apply --token-env GITHUB_TOKEN
"""


def format_inventory_json(report: InventoryReport, *, indent: int | None = 2) -> str:
    """Serialize a validated InventoryReport to deterministic versioned JSON."""
    validate_inventory(report)
    return json.dumps(report.to_dict(), indent=indent, ensure_ascii=False) + "\n"


def format_inventory_human(report: InventoryReport) -> str:
    """Format an InventoryReport into a concise human-readable summary."""
    validate_inventory(report)
    lines: list[str] = [
        f"Flake Release Discovery: {report.flake_path}",
        f"Inputs discovered: {len(report.inputs)} | Errors: {len(report.errors)}",
        "Read-only: no network calls were made and no files were modified.",
    ]
    if report.inputs:
        lines.append("")
        lines.append("Inputs:")
        for rec in report.inputs:
            ref_part = f" ({rec.github.ref})" if rec.github and rec.github.ref else ""
            lines.append(f"  - {rec.name}: [{rec.classification.value}]{ref_part}")
    if report.errors:
        lines.append("")
        lines.append("Errors:")
        for err in report.errors:
            loc_parts: list[str] = []
            if err.input_name:
                loc_parts.append(f"input={err.input_name}")
            if err.line is not None:
                loc_parts.append(f"line={err.line}")
            loc = f" ({', '.join(loc_parts)})" if loc_parts else ""
            lines.append(f"  - [{err.code.value}]{loc}: {err.message}")
    return "\n".join(lines) + "\n"


def _resolve_flake_paths(
    flake_root: str | None,
    flake_path: str | None,
    lock_path: str | None,
) -> tuple[Path, Path]:
    """Resolve flake.nix and flake.lock paths independent of current working directory."""
    if flake_path is not None:
        resolved_flake = Path(flake_path)
    else:
        default_root = os.environ.get("FLAKE_RELEASE_UPDATER_DEFAULT_ROOT")
        if flake_root is not None:
            root = Path(flake_root)
        elif default_root:
            root = Path(default_root)
        else:
            root = Path.cwd()
        resolved_flake = root / "flake.nix"

    if lock_path is not None:
        resolved_lock = Path(lock_path)
    else:
        resolved_lock = resolved_flake.parent / "flake.lock"

    return resolved_flake, resolved_lock


def _resolve_grammar_path(explicit: str | None) -> Path:
    """Validate that the tree-sitter-nix grammar shared library is configured and loadable."""
    raw = explicit or os.environ.get("TREE_SITTER_NIX_GRAMMAR")
    if not raw:
        raise RuntimeError(
            "TREE_SITTER_NIX_GRAMMAR is not set and --grammar-path was not provided. "
            "Run inside 'nix develop' or pass --grammar-path."
        )
    grammar = Path(raw).resolve()
    if not grammar.is_file():
        raise RuntimeError(
            f"tree-sitter-nix grammar library not found at {grammar}. "
            "Run inside 'nix develop' or pass a valid --grammar-path."
        )
    try:
        load_nix_language(str(grammar))
    except (OSError, AttributeError, ValueError, RuntimeError) as exc:
        raise RuntimeError(
            f"failed to load tree-sitter-nix grammar library at {grammar}: {exc}"
        ) from None
    return grammar


def _build_resolver(
    *,
    token_env: str | None,
    no_token: bool,
    resolver: GitHubReleaseResolver | None = None,
) -> GitHubReleaseResolver:
    """Construct a GitHubReleaseResolver honoring explicit token configuration."""
    if resolver is not None:
        return resolver
    if no_token:
        return GitHubReleaseResolver(token=None)
    if token_env is not None:
        raw = os.environ.get(token_env)
        if raw is None or not raw.strip():
            raise ValueError(
                "environment variable selected by --token-env is unset or empty"
            )
        return GitHubReleaseResolver(token=raw.strip())
    return GitHubReleaseResolver()


def build_parser() -> argparse.ArgumentParser:
    """Build the CLI argument parser."""
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument(
        "--flake-root",
        default=None,
        help="Directory containing flake.nix (default: current working directory).",
    )
    common.add_argument(
        "--flake-path",
        default=None,
        help="Explicit path to flake.nix (overrides --flake-root).",
    )
    common.add_argument(
        "--lock-path",
        default=None,
        help="Explicit path to flake.lock (default: sibling of flake.nix).",
    )
    common.add_argument(
        "--grammar-path",
        default=None,
        help="Explicit path to tree-sitter-nix parser shared library (default: $TREE_SITTER_NIX_GRAMMAR).",
    )
    common.add_argument(
        "--format",
        choices=("json", "human"),
        default="json",
        help="Output format on stdout (default: json).",
    )
    common.add_argument(
        "--human-summary-stderr",
        action="store_true",
        help="Also emit the human-readable summary to stderr when --format json is active.",
    )

    remote_opts = argparse.ArgumentParser(add_help=False)
    token_group = remote_opts.add_mutually_exclusive_group()
    token_group.add_argument(
        "--token-env",
        default=None,
        help=(
            "Environment variable name containing a GitHub token "
            "(default: reads GITHUB_TOKEN, then GH_TOKEN if set)."
        ),
    )
    token_group.add_argument(
        "--no-token",
        action="store_true",
        help="Force unauthenticated GitHub API requests (ignore GITHUB_TOKEN/GH_TOKEN).",
    )

    parser = argparse.ArgumentParser(
        prog="flake-release-updater",
        description="Discover, plan, and apply stable-release upgrades for GitHub flake inputs.",
        epilog=_EPILOG,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        allow_abbrev=False,
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    subparsers.add_parser(
        "discover",
        parents=[common],
        allow_abbrev=False,
        help="Discover GitHub flake inputs and validate # nix-update: annotations (read-only, offline).",
    )
    subparsers.add_parser(
        "plan",
        parents=[common, remote_opts],
        allow_abbrev=False,
        help="Resolve stable GitHub releases and build a dry-run update plan (read-only).",
    )
    subparsers.add_parser(
        "dry-run",
        parents=[common, remote_opts],
        allow_abbrev=False,
        help="Alias for 'plan' (read-only dry-run; never modifies files).",
    )
    subparsers.add_parser(
        "apply",
        parents=[common, remote_opts],
        allow_abbrev=False,
        help="Resolve fresh stable releases and atomically update literal ref spans in flake.nix.",
    )
    return parser


def main(
    argv: Sequence[str] | None = None,
    *,
    stdout: TextIO | None = None,
    stderr: TextIO | None = None,
    resolver: GitHubReleaseResolver | None = None,
) -> int:
    """Run the CLI and return a stable exit code."""
    out = stdout if stdout is not None else sys.stdout
    err = stderr if stderr is not None else sys.stderr
    parser = build_parser()

    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            args = parser.parse_args(argv)
    except SystemExit as exc:
        code = (
            exc.code
            if isinstance(exc.code, int)
            else int(ExitCode.USAGE_OR_SCHEMA_ERROR)
        )
        return code

    flake_path, lock_path = _resolve_flake_paths(
        args.flake_root,
        args.flake_path,
        args.lock_path,
    )

    try:
        # Validate semantic CLI options (exit 2) before runtime prerequisites (exit 1)
        # to preserve exit-code precedence (2 > 3 > 1 > 0).
        active_resolver: GitHubReleaseResolver | None = None
        if args.command in ("plan", "dry-run", "apply"):
            active_resolver = _build_resolver(
                token_env=args.token_env,
                no_token=args.no_token,
                resolver=resolver,
            )
        elif args.command != "discover":
            err.write(f"error: unknown command {args.command!r}\n")
            return int(ExitCode.USAGE_OR_SCHEMA_ERROR)

        grammar = _resolve_grammar_path(args.grammar_path)

        if args.command == "discover":
            inventory = discover_and_annotate(
                flake_path,
                lock_path=lock_path,
                grammar_path=grammar,
            )
            if args.format == "json":
                out.write(format_inventory_json(inventory))
                if args.human_summary_stderr:
                    err.write(format_inventory_human(inventory))
            else:
                out.write(format_inventory_human(inventory))
            return int(compute_errors_exit_code(inventory.errors))

        if args.command in ("plan", "dry-run"):
            plan, _inventory = plan_flake_updates(
                flake_path,
                resolver=active_resolver,
                lock_path=lock_path,
                grammar_path=grammar,
            )
        else:
            plan = apply_flake_updates(
                flake_path,
                resolver=active_resolver,
                lock_path=lock_path,
                grammar_path=grammar,
            )

        if args.format == "json":
            out.write(format_plan_json(plan))
            if args.human_summary_stderr:
                err.write(format_plan_human(plan))
        else:
            out.write(format_plan_human(plan))
        return int(compute_exit_code(plan))

    except ContractViolationError as exc:
        err.write(f"schema error: {exc}\n")
        return int(ExitCode.USAGE_OR_SCHEMA_ERROR)
    except ValueError as exc:
        err.write(f"error: {exc}\n")
        return int(ExitCode.USAGE_OR_SCHEMA_ERROR)
    except RuntimeError as exc:
        err.write(f"runtime error: {exc}\n")
        return int(ExitCode.OPERATIONAL_ERROR)


if __name__ == "__main__":
    raise SystemExit(main())
