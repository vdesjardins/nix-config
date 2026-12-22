"""CLI entry point for desktop-session-restore."""

from __future__ import annotations

import argparse
import json
import logging
import os
import sys
from pathlib import Path

from . import __version__
from .backend import CompositorBackend
from .config import Config
from .daemon import SessionRestoreDaemon
from .firefox import FirefoxIdentityProvider
from .hyprland import HyprlandBackend
from .models import compute_topology_key
from .niri import NiriBackend
from .store import SessionStore


def detect_compositor(requested: str) -> str:
    if requested != "auto":
        return requested
    if os.environ.get("NIRI_SOCKET"):
        return "niri"
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return "hyprland"
    desktop = os.environ.get("XDG_CURRENT_DESKTOP", "").lower()
    if "niri" in desktop:
        return "niri"
    if "hyprland" in desktop:
        return "hyprland"
    return "niri"


def build_backend(compositor: str) -> CompositorBackend:
    if compositor == "niri":
        return NiriBackend()
    if compositor == "hyprland":
        return HyprlandBackend()
    raise ValueError(f"Unsupported compositor backend: {compositor!r}")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="desktop-session-restore",
        description="Automatic desktop session-restore daemon and CLI for Niri and Hyprland.",
    )
    parser.add_argument(
        "--version",
        action="version",
        version=f"%(prog)s {__version__}",
    )
    parser.add_argument(
        "--config",
        type=Path,
        default=None,
        help="Path to JSON configuration file.",
    )
    parser.add_argument(
        "--state-dir",
        type=Path,
        default=None,
        help="Override state directory for checkpoints.",
    )
    parser.add_argument(
        "--compositor",
        choices=["auto", "niri", "hyprland"],
        default=None,
        help="Compositor backend to use (default: auto).",
    )
    parser.add_argument(
        "--exclude-app-id",
        action="append",
        default=[],
        help="Additional app_id pattern to exclude (repeatable).",
    )
    parser.add_argument(
        "--prompt-on-login",
        action="store_true",
        default=None,
        help="Prompt for confirmation before login auto-restore.",
    )
    parser.add_argument(
        "--verbose",
        "-v",
        action="store_true",
        help="Enable debug logging.",
    )

    sub = parser.add_subparsers(dest="command", required=True)

    p_daemon = sub.add_parser(
        "daemon", help="Run the continuous session-restore daemon."
    )
    p_daemon.add_argument(
        "--no-login-restore",
        action="store_true",
        help="Skip login auto-restore on startup and only checkpoint events.",
    )

    p_save = sub.add_parser("save", help="Capture and save a layout checkpoint now.")
    p_save.add_argument("--json", action="store_true", help="Output snapshot as JSON.")

    p_restore = sub.add_parser("restore", help="Restore the saved layout checkpoint.")
    p_restore.add_argument(
        "--login",
        action="store_true",
        help="Run as login auto-restore (once per compositor instance, with protection).",
    )
    p_restore.add_argument(
        "--no-launch",
        action="store_true",
        help="Only reposition already-open windows without launching missing apps.",
    )
    p_restore.add_argument("--json", action="store_true", help="Output report as JSON.")

    p_dismiss = sub.add_parser(
        "dismiss",
        help="Dismiss pending login restore for the current compositor instance.",
    )
    p_dismiss.add_argument("--json", action="store_true", help="Output status as JSON.")

    p_status = sub.add_parser(
        "status", help="Show saved checkpoints and instance state."
    )
    p_status.add_argument("--json", action="store_true", help="Output status as JSON.")

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    config = Config.load(args.config)
    if args.state_dir is not None:
        config.state_dir = args.state_dir
    if args.compositor is not None:
        config.compositor = args.compositor
    if args.exclude_app_id:
        config.exclude_app_ids.extend(args.exclude_app_id)
    if args.prompt_on_login:
        config.prompt_on_login = True

    compositor = detect_compositor(config.compositor)
    backend = build_backend(compositor)
    store = SessionStore(config.state_dir, compositor)
    identity_providers = []
    if config.firefox_identity:
        identity_providers.append(
            FirefoxIdentityProvider(match_timeout_seconds=config.launch_timeout_seconds)
        )
    daemon = SessionRestoreDaemon(
        backend, store, config, identity_providers=identity_providers
    )

    if args.command == "daemon":
        if args.no_login_restore:
            config.auto_restore_on_login = False
        daemon.run()
        return 0

    if args.command == "save":
        snap = daemon.capture_and_save_checkpoint(force=True, detect_app_exit=False)
        if snap is None:
            return 1
        if args.json:
            print(json.dumps(snap.to_dict(), indent=2))
        else:
            print(
                f"Saved checkpoint for {snap.compositor} topology={snap.topology_key} "
                f"({len(snap.windows)} window(s))"
            )
        return 0

    if args.command == "restore":
        if args.login:
            report = daemon.run_login_restore()
            if report is None:
                if args.json:
                    print(
                        json.dumps(
                            {"skipped": True, "reason": "already_handled_or_empty"}
                        )
                    )
                else:
                    print("Login restore already handled or no checkpoint available.")
                return 0
        else:
            outputs = backend.get_outputs()
            topology = compute_topology_key(outputs)
            target = store.resolve_restore_target(topology)
            if target is None or not target.windows:
                if args.json:
                    print(json.dumps({"skipped": True, "reason": "no_checkpoint"}))
                else:
                    print("No saved checkpoint found to restore.")
                return 1
            report = daemon.restore_snapshot(
                target,
                mode="manual",
                launch_missing=not args.no_launch,
                restore_saved_focus=True,
            )

        if args.json:
            print(json.dumps(report.to_dict(), indent=2))
        else:
            print(
                f"Restore ({report.mode}) topology={report.topology_key}: "
                f"{report.restored_count} restored, {len(report.problem_outcomes)} problem(s)"
            )
        return 0

    if args.command == "dismiss":
        inst = backend.instance_id()
        store.dismiss_login_restore(inst)
        if args.json:
            print(json.dumps({"instance_id": inst, "status": "dismissed"}))
        else:
            print(f"Dismissed login restore for instance {inst}")
        return 0

    if args.command == "status":
        inst = backend.instance_id()
        summary = store.status_summary(instance_id=inst)
        if args.json:
            print(json.dumps(summary, indent=2))
        else:
            print(
                f"Compositor: {summary['compositor']} | Instance: {inst} "
                f"({summary['instance_status'] or 'pending'})"
            )
            print(f"State file: {summary['state_file']}")
            print(f"Last topology: {summary['last_topology_key']}")
            for topo, info in summary["checkpoints"].items():
                print(
                    f"  checkpoint [{topo}]: {info['window_count']} window(s) "
                    f"on {info['outputs']}"
                )
            for app, info in summary["app_snapshots"].items():
                print(
                    f"  app-snapshot [{app}]: {info['window_count']} window(s) "
                    f"(topology={info['topology_key']})"
                )
        return 0

    return 1


if __name__ == "__main__":
    sys.exit(main())
