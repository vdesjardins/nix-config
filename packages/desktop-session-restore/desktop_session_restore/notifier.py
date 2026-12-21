"""Problem notifications (notify-send + logging) and optional login confirmation hook."""

from __future__ import annotations

import logging
import shutil
import subprocess

from .config import Config
from .models import RestoreReport, Snapshot

logger = logging.getLogger(__name__)


def notify_problems(report: RestoreReport, *, enabled: bool = True) -> bool:
    """Log and send a desktop notification ONLY if windows were skipped or failed.

    Returns True if a desktop notification was dispatched.
    """
    problems = report.problem_outcomes
    if not problems:
        return False

    lines = [
        f"{o.app_id} ({o.title or 'untitled'}): {o.status} [{o.reason}]"
        for o in problems
    ]
    summary = (
        f"Session restore ({report.mode}): {len(problems)} window(s) skipped or failed"
    )
    body = "\n".join(lines[:8])
    if len(lines) > 8:
        body += f"\n... and {len(lines) - 8} more"

    logger.warning("%s\n%s", summary, body)

    if not enabled:
        return False

    notify_bin = shutil.which("notify-send")
    if not notify_bin:
        logger.debug("notify-send not found in PATH; skipping desktop notification")
        return False

    try:
        subprocess.run(
            [
                notify_bin,
                "--app-name=desktop-session-restore",
                "--urgency=normal",
                summary,
                body,
            ],
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
        return True
    except (OSError, subprocess.SubprocessError) as exc:
        logger.debug("notify-send failed: %s", exc)
        return False


def confirm_login_restore(config: Config, target: Snapshot) -> bool:
    """Run the optional promptOnLogin confirmation hook.

    When `config.prompt_on_login` is False (default), returns True immediately.
    When enabled, runs `config.prompt_command` if configured, otherwise falls back
    to zenity, kdialog, or rofi. Returns True iff the user confirms.
    """
    if not config.prompt_on_login:
        return True

    prompt_text = (
        f"Restore {len(target.windows)} window(s) from saved "
        f"{target.compositor} session ({target.topology_key})?"
    )

    if config.prompt_command:
        cmd = [
            arg.replace("{message}", prompt_text)
            .replace("{count}", str(len(target.windows)))
            .replace("{topology}", target.topology_key)
            for arg in config.prompt_command
        ]
        try:
            proc = subprocess.run(cmd, check=False, timeout=60)
            return proc.returncode == 0
        except (OSError, subprocess.SubprocessError) as exc:
            logger.warning("promptCommand failed (%s); dismissing login restore", exc)
            return False

    if zenity := shutil.which("zenity"):
        proc = subprocess.run(
            [
                zenity,
                "--question",
                "--title=Restore Desktop Session",
                f"--text={prompt_text}",
                "--ok-label=Restore",
                "--cancel-label=Dismiss",
            ],
            check=False,
            timeout=60,
        )
        return proc.returncode == 0

    if kdialog := shutil.which("kdialog"):
        proc = subprocess.run(
            [
                kdialog,
                "--title",
                "Restore Desktop Session",
                "--yesno",
                prompt_text,
            ],
            check=False,
            timeout=60,
        )
        return proc.returncode == 0

    if rofi := shutil.which("rofi"):
        proc = subprocess.run(
            [rofi, "-dmenu", "-p", "Restore session?"],
            input="Restore\nDismiss\n",
            text=True,
            capture_output=True,
            check=False,
            timeout=60,
        )
        return proc.returncode == 0 and proc.stdout.strip().lower() == "restore"

    logger.warning(
        "promptOnLogin is enabled but no prompt command (zenity/kdialog/rofi) was found; "
        "dismissing login restore"
    )
    return False
