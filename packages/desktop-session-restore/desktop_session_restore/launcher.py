"""Application launch resolution: terminal cwd, Herdr/Rex session handoff, and .desktop lookup."""

from __future__ import annotations

import configparser
import logging
import os
import re
import shlex
import shutil
import subprocess
from collections.abc import Iterable
from pathlib import Path

from .models import LaunchSpec, WindowState

logger = logging.getLogger(__name__)

# Terminal app_ids (lowercased) mapped to (executable, cwd_flag_style)
# cwd_flag_style: "eq" -> --flag=dir, "sep" -> [flag, dir], "wezterm" -> ["start", "--cwd", dir]
TERMINAL_APPS: dict[str, tuple[str, str, str]] = {
    "foot": ("foot", "-D", "sep"),
    "footclient": ("foot", "-D", "sep"),
    "ghostty": ("ghostty", "--working-directory", "eq"),
    "com.mitchellh.ghostty": ("ghostty", "--working-directory", "eq"),
    "alacritty": ("alacritty", "--working-directory", "sep"),
    "org.wezfurlong.wezterm": ("wezterm", "--cwd", "wezterm"),
    "wezterm": ("wezterm", "--cwd", "wezterm"),
    "kitty": ("kitty", "--directory", "sep"),
    "konsole": ("konsole", "--workdir", "sep"),
    "org.kde.konsole": ("konsole", "--workdir", "sep"),
}

SINGLE_INSTANCE_APPS: set[str] = {
    "firefox",
    "org.mozilla.firefox",
    "firefox-esr",
    "librewolf",
    "chromium",
    "chromium-browser",
    "google-chrome",
    "brave-browser",
    "signal",
    "signal-desktop",
    "slack",
    "discord",
    "obsidian",
    "logseq",
    "bitwarden",
    "bitwarden-desktop",
    "rex-rune",
    "herdr-app",
}

BROWSER_APPS: set[str] = {
    "firefox",
    "org.mozilla.firefox",
    "firefox-esr",
    "librewolf",
}

HERDR_REX_APPS: set[str] = {
    "rex-rune",
    "rex",
    "herdr",
    "herdr-app",
}

SHELL_NAMES: set[str] = {
    "bash",
    "zsh",
    "fish",
    "nu",
    "nushell",
    "sh",
    "dash",
    "ash",
    "ksh",
    "tcsh",
    "csh",
}

FIELD_CODE_RE = re.compile(r"%[fFuUdDnNickvm]")


def read_proc_cmdline(pid: int) -> list[str]:
    """Read /proc/<pid>/cmdline as a list of arguments."""
    try:
        raw = Path(f"/proc/{pid}/cmdline").read_bytes()
    except OSError:
        return []
    if not raw:
        return []
    return [
        part.decode("utf-8", errors="replace") for part in raw.split(b"\x00") if part
    ]


def read_proc_cwd(pid: int) -> str | None:
    """Read /proc/<pid>/cwd target path."""
    try:
        return os.readlink(f"/proc/{pid}/cwd")
    except OSError:
        return None


def read_proc_environ(pid: int) -> dict[str, str]:
    """Read /proc/<pid>/environ as a dict."""
    try:
        raw = Path(f"/proc/{pid}/environ").read_bytes()
    except OSError:
        return {}
    env: dict[str, str] = {}
    for entry in raw.split(b"\x00"):
        if b"=" in entry:
            key, val = entry.split(b"=", 1)
            env[key.decode("utf-8", errors="replace")] = val.decode(
                "utf-8", errors="replace"
            )
    return env


def list_child_pids(root_pid: int) -> list[int]:
    """Find direct and nested child PIDs of root_pid via /proc."""
    children_by_ppid: dict[int, list[int]] = {}
    proc_root = Path("/proc")
    try:
        entries = list(proc_root.iterdir())
    except OSError:
        return []
    for entry in entries:
        if not entry.name.isdigit():
            continue
        pid = int(entry.name)
        try:
            stat = (entry / "stat").read_text(encoding="utf-8", errors="replace")
            rparen = stat.rfind(")")
            if rparen == -1:
                continue
            fields = stat[rparen + 2 :].split()
            if len(fields) < 2:
                continue
            ppid = int(fields[1])
        except (OSError, ValueError):
            continue
        children_by_ppid.setdefault(ppid, []).append(pid)

    ordered: list[int] = []
    queue = list(children_by_ppid.get(root_pid, []))
    seen: set[int] = {root_pid}
    while queue:
        cur = queue.pop(0)
        if cur in seen:
            continue
        seen.add(cur)
        ordered.append(cur)
        queue.extend(children_by_ppid.get(cur, []))
    return ordered


def resolve_terminal_cwd(pid: int) -> str | None:
    """Resolve the active working directory of a terminal by checking child shells."""
    children = list_child_pids(pid)
    # Check deepest descendants first (e.g. terminal -> shell -> subshell)
    for child in reversed(children):
        cmdline = read_proc_cmdline(child)
        if not cmdline:
            continue
        prog = os.path.basename(cmdline[0]).lstrip("-")
        if prog in SHELL_NAMES:
            cwd = read_proc_cwd(child)
            if cwd and os.path.isdir(cwd):
                return cwd
    for child in reversed(children):
        cwd = read_proc_cwd(child)
        if cwd and os.path.isdir(cwd):
            return cwd
    cwd = read_proc_cwd(pid)
    if cwd and os.path.isdir(cwd):
        return cwd
    return None


def detect_herdr_or_rex_session(pid: int) -> tuple[str | None, str | None]:
    """Detect whether a process or its children belong to a Rex or Herdr session.

    Returns (kind, session_name) where kind is 'rex' or 'herdr' or None.
    """
    pids = [pid, *list_child_pids(pid)]
    for candidate in pids:
        env = read_proc_environ(candidate)
        if env.get("REX_SESSION"):
            return ("rex", env["REX_SESSION"])
        if env.get("HERDR_SESSION"):
            return ("herdr", env["HERDR_SESSION"])
        cmdline = read_proc_cmdline(candidate)
        if not cmdline:
            continue
        prog = os.path.basename(cmdline[0])
        if prog in ("rex", "rex-rune"):
            session = _extract_session_arg(cmdline)
            return ("rex", session)
        if prog in ("herdr", "herdr-app", "hc"):
            session = _extract_session_arg(cmdline)
            return ("herdr", session)
    return (None, None)


def _extract_session_arg(cmdline: list[str]) -> str | None:
    for idx, arg in enumerate(cmdline[1:], start=1):
        if arg in ("-s", "--session", "attach") and idx + 1 < len(cmdline):
            nxt = cmdline[idx + 1]
            if not nxt.startswith("-"):
                return nxt
        if arg.startswith("--session="):
            return arg.split("=", 1)[1] or None
    return None


def _extract_firefox_profile(cmdline: list[str]) -> str | None:
    for idx, arg in enumerate(cmdline[1:], start=1):
        if arg in ("-profile", "--profile") and idx + 1 < len(cmdline):
            return cmdline[idx + 1]
        if arg.startswith("--profile="):
            return arg.split("=", 1)[1] or None
    return None


def desktop_search_dirs(extra_dirs: Iterable[Path] = ()) -> list[Path]:
    """Return XDG application directories in search priority order."""
    dirs: list[Path] = list(extra_dirs)
    xdg_data_home = os.environ.get("XDG_DATA_HOME")
    if xdg_data_home:
        dirs.append(Path(xdg_data_home) / "applications")
    else:
        dirs.append(Path.home() / ".local" / "share" / "applications")

    xdg_data_dirs = os.environ.get(
        "XDG_DATA_DIRS", "/usr/local/share:/usr/share"
    ).split(":")
    for raw in xdg_data_dirs:
        if raw:
            dirs.append(Path(raw) / "applications")

    for fallback in (
        Path.home() / ".nix-profile" / "share" / "applications",
        Path("/run/current-system/sw/share/applications"),
    ):
        if fallback not in dirs:
            dirs.append(fallback)
    return dirs


def parse_desktop_exec(desktop_file: Path) -> list[str] | None:
    """Parse [Desktop Entry] Exec= from a .desktop file, stripping field codes."""
    parser = configparser.ConfigParser(interpolation=None, strict=False)
    try:
        parser.read(desktop_file, encoding="utf-8")
    except (OSError, configparser.Error):
        return None
    if not parser.has_section("Desktop Entry"):
        return None
    section = parser["Desktop Entry"]
    if section.get("Hidden", "false").lower() == "true":
        return None
    exec_val = section.get("Exec", "").strip()
    if not exec_val:
        return None
    cleaned = FIELD_CODE_RE.sub("", exec_val).replace("%%", "%").strip()
    try:
        argv = [tok for tok in shlex.split(cleaned) if tok]
    except ValueError:
        return None
    return argv or None


def find_desktop_entry(
    app_id: str,
    search_dirs: Iterable[Path] | None = None,
) -> tuple[str, list[str]] | None:
    """Locate a .desktop entry for `app_id` and return (desktop_id, argv)."""
    if not app_id:
        return None
    dirs = list(search_dirs) if search_dirs is not None else desktop_search_dirs()
    candidates = [f"{app_id}.desktop"]
    if app_id.lower() != app_id:
        candidates.append(f"{app_id.lower()}.desktop")

    # Pass 1: direct filename match
    for directory in dirs:
        if not directory.is_dir():
            continue
        for name in candidates:
            candidate = directory / name
            if candidate.is_file():
                argv = parse_desktop_exec(candidate)
                if argv:
                    return (candidate.stem, argv)

    # Pass 2: StartupWMClass match
    target_lower = app_id.lower()
    for directory in dirs:
        if not directory.is_dir():
            continue
        try:
            files = sorted(directory.glob("*.desktop"))
        except OSError:
            continue
        for desktop_file in files:
            parser = configparser.ConfigParser(interpolation=None, strict=False)
            try:
                parser.read(desktop_file, encoding="utf-8")
            except (OSError, configparser.Error):
                continue
            if not parser.has_section("Desktop Entry"):
                continue
            wm_class = parser["Desktop Entry"].get("StartupWMClass", "").strip()
            if wm_class and wm_class.lower() == target_lower:
                argv = parse_desktop_exec(desktop_file)
                if argv:
                    return (desktop_file.stem, argv)

    return None


def inspect_window_launch(
    window: WindowState,
    *,
    desktop_dirs: Iterable[Path] | None = None,
) -> LaunchSpec:
    """Inspect a live window and produce a clean, reusable LaunchSpec."""
    app_lower = window.app_id.lower()
    cmdline = read_proc_cmdline(window.pid) if window.pid else []
    single_instance = app_lower in SINGLE_INSTANCE_APPS

    # 1. Browser handling: never carry stale URLs from /proc cmdline.
    if app_lower in BROWSER_APPS:
        profile_dir = _extract_firefox_profile(cmdline) if cmdline else None
        desktop = find_desktop_entry(window.app_id, search_dirs=desktop_dirs)
        base_argv = desktop[1] if desktop else [app_lower]
        if profile_dir:
            argv = [base_argv[0], "-profile", profile_dir]
        else:
            argv = base_argv
        return LaunchSpec(
            kind="browser",
            argv=argv,
            desktop_id=desktop[0] if desktop else None,
            profile_dir=profile_dir,
            single_instance=True,
        )

    # 2. Native Herdr / Rex GUI apps
    if app_lower in HERDR_REX_APPS:
        kind = "rex" if "rex" in app_lower else "herdr"
        _, session = (
            detect_herdr_or_rex_session(window.pid) if window.pid else (None, None)
        )
        cwd = read_proc_cwd(window.pid) if window.pid else None
        desktop = find_desktop_entry(window.app_id, search_dirs=desktop_dirs)
        argv = desktop[1] if desktop else [app_lower]
        return LaunchSpec(
            kind=kind,
            argv=argv,
            cwd=cwd,
            desktop_id=desktop[0] if desktop else None,
            session_name=session,
            single_instance=single_instance,
        )

    # 3. Terminal emulators (with cwd and optional Herdr/Rex session handoff)
    if app_lower in TERMINAL_APPS:
        exe, flag, style = TERMINAL_APPS[app_lower]
        cwd = window.cwd or (resolve_terminal_cwd(window.pid) if window.pid else None)
        window.cwd = cwd
        session_kind, session_name = (
            detect_herdr_or_rex_session(window.pid) if window.pid else (None, None)
        )
        argv = _build_terminal_argv(exe, flag, style, cwd, session_kind, session_name)
        return LaunchSpec(
            kind=session_kind or "terminal",
            argv=argv,
            cwd=cwd,
            session_name=session_name,
            single_instance=False,
        )

    # 4. Generic .desktop lookup
    desktop = find_desktop_entry(window.app_id, search_dirs=desktop_dirs)
    if desktop:
        return LaunchSpec(
            kind="desktop",
            argv=desktop[1],
            desktop_id=desktop[0],
            single_instance=single_instance,
        )

    # 5. Fallback to binary matching app_id or safe argv[0]
    if shutil.which(window.app_id):
        argv = [window.app_id]
    elif shutil.which(app_lower):
        argv = [app_lower]
    elif cmdline and os.path.isabs(cmdline[0]) and os.access(cmdline[0], os.X_OK):
        argv = [cmdline[0]]
    else:
        argv = [window.app_id]

    return LaunchSpec(
        kind="generic",
        argv=argv,
        single_instance=single_instance,
    )


def _build_terminal_argv(
    exe: str,
    flag: str,
    style: str,
    cwd: str | None,
    session_kind: str | None,
    session_name: str | None,
) -> list[str]:
    argv = [exe]
    if style == "wezterm":
        argv.append("start")
        if cwd:
            argv.extend([flag, cwd])
    elif cwd:
        if style == "eq":
            argv.append(f"{flag}={cwd}")
        else:
            argv.extend([flag, cwd])

    # Handoff to Rex/Herdr session if one was running inside the terminal.
    if session_kind == "rex" and session_name:
        if style == "wezterm":
            argv.extend(["--", "rex", "attach", session_name])
        else:
            argv.extend(["-e", "rex", "attach", session_name])
    elif session_kind == "herdr" and session_name:
        if style == "wezterm":
            argv.extend(["--", "herdr", "attach", session_name])
        else:
            argv.extend(["-e", "herdr", "attach", session_name])
    return argv


def build_launch_command(
    window: WindowState,
    *,
    desktop_dirs: Iterable[Path] | None = None,
) -> tuple[list[str], str | None]:
    """Return (argv, cwd) to launch `window`."""
    spec = window.launch or inspect_window_launch(window, desktop_dirs=desktop_dirs)
    argv = list(spec.argv)
    if not argv:
        desktop = find_desktop_entry(window.app_id, search_dirs=desktop_dirs)
        if desktop:
            argv = desktop[1]
        else:
            argv = [window.app_id]
    cwd = spec.cwd if spec.cwd and os.path.isdir(spec.cwd) else None
    return (argv, cwd)


def launch_window(
    window: WindowState,
    *,
    desktop_dirs: Iterable[Path] | None = None,
) -> int | None:
    """Spawn an application detached in the background and return its PID."""
    argv, cwd = build_launch_command(window, desktop_dirs=desktop_dirs)
    if not argv:
        logger.warning("No launch command for app_id=%s", window.app_id)
        return None
    exe = shutil.which(argv[0]) if not os.path.isabs(argv[0]) else argv[0]
    if not exe or not os.access(exe, os.X_OK):
        logger.warning("Executable not found for app_id=%s: %s", window.app_id, argv[0])
        return None
    cmd = [exe, *argv[1:]]
    try:
        proc = subprocess.Popen(
            cmd,
            cwd=cwd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        logger.info("Launched app_id=%s pid=%d cmd=%s", window.app_id, proc.pid, cmd)
        return proc.pid
    except OSError as exc:
        logger.warning("Failed to launch app_id=%s (%s): %s", window.app_id, cmd, exc)
        return None
