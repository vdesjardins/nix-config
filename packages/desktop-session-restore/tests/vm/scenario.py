"""Restart an app in a live two-output Niri session and check where its windows land."""

from __future__ import annotations

import subprocess
import tempfile
import time
import traceback
from pathlib import Path

from desktop_session_restore.config import Config
from desktop_session_restore.daemon import SessionRestoreDaemon
from desktop_session_restore.niri import NiriBackend
from desktop_session_restore.store import SessionStore

LANDSCAPE, VERTICAL = "Virtual-1", "Virtual-2"
# title -> (output, workspace name); None is the unnamed workspace after "6".
TARGETS = {
    "w5": (LANDSCAPE, "5"),
    "w3": (LANDSCAPE, "3"),
    "w9": (VERTICAL, "9"),
    "w7": (VERTICAL, "7"),
    "unnamed": (LANDSCAPE, None),
}

backend = NiriBackend()


def action(*args: str) -> None:
    backend._run(["msg", "action", *args])
    time.sleep(0.2)


def windows() -> dict:
    return {w.title: w for w in backend.get_windows()}


def spawn(titles, *options: str) -> list[subprocess.Popen]:
    procs = []
    for count, title in enumerate(titles, start=len(windows()) + 1):
        # A window holding the console pipe open would keep the guest running.
        procs.append(
            subprocess.Popen(
                ["foot", "-T", title, "-o", "locked-title=yes", *options],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        )
        deadline = time.time() + 20
        while len(windows()) < count and time.time() < deadline:
            time.sleep(0.2)
    return procs


def place(title: str, output: str, name: str | None) -> None:
    """Put a window on its workspace using only unambiguous actions."""
    wid = str(windows()[title].window_id)
    action("focus-window", "--id", wid)
    action("move-window-to-monitor", "--id", wid, output)
    on_output = [w for w in backend.get_workspaces() if w.output == output]
    if name is None:
        idx = max(w.idx for w in on_output)
    else:
        idx = next(w.idx for w in on_output if w.name == name)
    action("move-window-to-workspace", str(idx))


def focus_state() -> list:
    return sorted(
        (w.output, w.id, w.is_focused) for w in backend.get_workspaces() if w.is_active
    )


def check(label: str) -> bool:
    live = windows()
    ok = True
    for title, (output, name) in TARGETS.items():
        win = live[title]
        got = (win.output, win.workspace_name)
        verdict = "ok " if got == (output, name) else "BAD"
        ok &= verdict == "ok "
        print(
            f"{verdict} {label} {title}: want {output}/{name} "
            f"got {got[0]}/{got[1]} (idx {win.workspace_idx})"
        )
    return ok


def main() -> bool:
    daemon = SessionRestoreDaemon(
        backend,
        SessionStore(Path(tempfile.mkdtemp()), "niri"),
        Config(),
        notify_fn=lambda report: True,
    )
    procs = spawn(TARGETS)
    for title, (output, name) in TARGETS.items():
        place(title, output, name)
    if not check("saved"):
        return False

    # Another app sharing a workspace with a restored window: the user stays on it.
    spawn(["bystander"], "--app-id=bystander")
    place("bystander", LANDSCAPE, "5")

    ok = True
    # The restarted app opens on whichever monitor has focus.
    for start in (VERTICAL, LANDSCAPE):
        daemon.capture_and_save_checkpoint(force=True)
        for proc in procs:
            proc.terminate()
            proc.wait()
        time.sleep(1)
        daemon.capture_and_save_checkpoint(detect_app_exit=True)
        action("focus-monitor", start)
        procs = spawn(TARGETS)
        bystander = windows()["bystander"].window_id
        action("focus-window", "--id", str(bystander))
        before = focus_state()
        daemon.handle_app_restart("foot")
        time.sleep(1)
        ok &= check(f"restart-from-{start}")
        focused = [w["id"] for w in backend._msg_json("windows") if w["is_focused"]]
        kept = focus_state() == before and focused == [bystander]
        print(f"{'ok ' if kept else 'BAD'} restart-from-{start} focus kept")
        ok &= kept
        # Put everything back so the next round starts from a correct layout.
        for title, (output, name) in TARGETS.items():
            place(title, output, name)
    # A missing output moves its workspaces to the fallback one.
    for destination in (LANDSCAPE, VERTICAL):
        saved = [w for w in backend.get_workspaces() if w.name == "9"]
        backend.ensure_workspaces(saved, {saved[0].output: destination})
        got = next(w.output for w in backend.get_workspaces() if w.name == "9")
        verdict = "ok " if got == destination else "BAD"
        print(f"{verdict} workspace 9 moved to {destination}: on {got}")
        ok &= got == destination
    return ok


try:
    print("RESULT", "PASS" if main() else "FAIL", flush=True)
except Exception:
    traceback.print_exc()
    print("RESULT ERROR", flush=True)
