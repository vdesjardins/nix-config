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


def test_workspace_stacking_and_order() -> bool:
    """Save and restore mixed single, 3-stacked, 2-tabbed, and floating windows."""
    daemon = SessionRestoreDaemon(
        backend,
        SessionStore(Path(tempfile.mkdtemp()), "niri"),
        Config(),
        notify_fn=lambda report: True,
    )
    action("focus-monitor", LANDSCAPE)
    action("focus-workspace", "1")
    titles = ["c1", "c2r1", "c2r2", "c2r3", "c3r1", "c3r2", "flt"]
    procs = spawn(titles)

    w = windows()
    action("focus-window", "--id", str(w["c1"].window_id))
    action("move-column-to-index", "1")
    action("set-column-width", "300")

    action("focus-window", "--id", str(w["c2r1"].window_id))
    action("move-column-to-index", "2")
    for sub in ("c2r2", "c2r3"):
        action("focus-window", "--id", str(w[sub].window_id))
        action("move-column-to-index", "3")
        action("consume-or-expel-window-left", "--id", str(w[sub].window_id))
    action("focus-window", "--id", str(w["c2r1"].window_id))
    action("set-column-width", "450")

    action("focus-window", "--id", str(w["c3r1"].window_id))
    action("move-column-to-index", "3")
    action("focus-window", "--id", str(w["c3r2"].window_id))
    action("move-column-to-index", "4")
    action("consume-or-expel-window-left", "--id", str(w["c3r2"].window_id))
    action("focus-window", "--id", str(w["c3r1"].window_id))
    action("set-column-width", "400")
    action("set-column-display", "tabbed")

    action("move-window-to-floating", "--id", str(w["flt"].window_id))
    action("set-window-width", "--id", str(w["flt"].window_id), "350")
    action("set-window-height", "--id", str(w["flt"].window_id), "250")
    time.sleep(0.3)

    snap = daemon.capture_and_save_checkpoint(force=True)
    assert snap is not None

    for proc in procs:
        proc.terminate()
        proc.wait()
    time.sleep(0.5)

    # Reopen in scrambled order on workspace "3", with two wrongly stacked.
    action("focus-workspace", "3")
    procs = spawn(["c2r3", "flt", "c3r2", "c1", "c2r1", "c3r1", "c2r2"])
    w2 = windows()
    action("focus-window", "--id", str(w2["c3r2"].window_id))
    action("consume-or-expel-window-left", "--id", str(w2["c3r2"].window_id))
    time.sleep(0.3)

    daemon.restore_snapshot(
        snap, mode="manual", launch_missing=False, restore_saved_focus=False
    )
    time.sleep(0.5)

    live = windows()
    ok = True
    expected_pos = {
        "c1": (1, 1, False),
        "c2r1": (2, 1, False),
        "c2r2": (2, 2, False),
        "c2r3": (2, 3, False),
        "c3r1": (3, 1, False),
        "c3r2": (3, 2, False),
        "flt": (None, None, True),
    }
    for title, (col, row, flt) in expected_pos.items():
        win = live[title]
        got = (win.workspace_name, win.column_idx, win.row_idx, win.is_floating)
        want = ("1", col, row, flt)
        verdict = "ok " if got == want else "BAD"
        ok &= verdict == "ok "
        print(f"{verdict} layout {title}: want {want} got {got}")

    # Verify tabbed column was restored as tabbed (both tiles keep full height,
    # rather than squishing c3r1 to a tiny strip in normal mode).
    tab_heights = (live["c3r1"].tile_height or 0.0, live["c3r2"].tile_height or 0.0)
    tab_ok = min(tab_heights) > 600.0
    print(f"{'ok ' if tab_ok else 'BAD'} layout tabbed heights: {tab_heights}")
    ok &= tab_ok

    for proc in procs:
        proc.terminate()
        proc.wait()
    time.sleep(0.5)

    # Bystander interleaving: stacked app restarts between two bystanders while
    # the bottom tile starts to the left of both bystanders.
    action("focus-monitor", LANDSCAPE)
    action("focus-workspace", "2")
    bystanders = spawn(["keep-left", "keep-right"], "--app-id=bystander")
    stacked = spawn(["stack-top", "stack-bot"])
    w3 = windows()
    action("focus-window", "--id", str(w3["keep-left"].window_id))
    action("move-column-to-index", "1")
    action("focus-window", "--id", str(w3["stack-top"].window_id))
    action("move-column-to-index", "2")
    action("focus-window", "--id", str(w3["stack-bot"].window_id))
    action("move-column-to-index", "3")
    action("consume-or-expel-window-left", "--id", str(w3["stack-bot"].window_id))
    action("focus-window", "--id", str(w3["keep-right"].window_id))
    action("move-column-to-index", "3")
    time.sleep(0.3)

    daemon.capture_and_save_checkpoint(force=True)
    for proc in stacked:
        proc.terminate()
        proc.wait()
    time.sleep(0.5)
    daemon.capture_and_save_checkpoint(detect_app_exit=True)

    stacked = spawn(["stack-bot", "stack-top"])
    w4 = windows()
    # Put stack-bot to the LEFT of keep-left to exercise leftward-sub handling.
    action("focus-window", "--id", str(w4["stack-bot"].window_id))
    action("move-column-to-index", "1")
    keep_left_id = w4["keep-left"].window_id
    action("focus-window", "--id", str(keep_left_id))
    before = focus_state()

    daemon.handle_app_restart("foot")
    time.sleep(0.5)

    live4 = windows()
    interleave_want = {
        "keep-left": (1, 1),
        "stack-top": (2, 1),
        "stack-bot": (2, 2),
        "keep-right": (3, 1),
    }
    for title, (col, row) in interleave_want.items():
        win = live4[title]
        got = (win.column_idx, win.row_idx)
        verdict = "ok " if got == (col, row) else "BAD"
        ok &= verdict == "ok "
        print(f"{verdict} interleave {title}: want {(col, row)} got {got}")

    focused = [w["id"] for w in backend._msg_json("windows") if w["is_focused"]]
    kept = focus_state() == before and focused == [keep_left_id]
    print(f"{'ok ' if kept else 'BAD'} interleave focus kept")
    ok &= kept

    for proc in [*stacked, *bystanders]:
        proc.terminate()
        proc.wait()
    time.sleep(0.5)

    # Cross-app stacking on single-app restart: bystander stays open on ws 7
    # while the restarted app re-stacks into bystander's column.
    action("focus-monitor", VERTICAL)
    action("focus-workspace", "1")
    peer_proc = spawn(["peer-app"], "--app-id=bystander")
    restarter = spawn(["restarter-tile"])
    w5 = windows()
    action("focus-window", "--id", str(w5["peer-app"].window_id))
    action("move-column-to-index", "1")
    action("focus-window", "--id", str(w5["restarter-tile"].window_id))
    action("move-column-to-index", "2")
    action("consume-or-expel-window-left", "--id", str(w5["restarter-tile"].window_id))
    time.sleep(0.3)

    daemon.capture_and_save_checkpoint(force=True)
    for proc in restarter:
        proc.terminate()
        proc.wait()
    time.sleep(0.5)
    daemon.capture_and_save_checkpoint(detect_app_exit=True)

    # Reopen on LANDSCAPE while user stays focused on LANDSCAPE.
    action("focus-monitor", LANDSCAPE)
    action("focus-workspace", "1")
    stay_proc = spawn(["stay-here"], "--app-id=bystander")
    restarter = spawn(["restarter-tile"])
    stay_id = windows()["stay-here"].window_id
    action("focus-window", "--id", str(stay_id))
    before_peer = focus_state()

    daemon.handle_app_restart("foot")
    time.sleep(0.5)

    live5 = windows()
    peer_w = live5["peer-app"]
    restarter_w = live5["restarter-tile"]
    stacked_with_peer = (
        peer_w.workspace_name == "7"
        and restarter_w.workspace_name == "7"
        and peer_w.column_idx == restarter_w.column_idx == 1
        and (peer_w.row_idx, restarter_w.row_idx) == (1, 2)
    )
    print(
        f"{'ok ' if stacked_with_peer else 'BAD'} cross-app peer stack: "
        f"peer={(peer_w.workspace_name, peer_w.column_idx, peer_w.row_idx)} "
        f"restarter={(restarter_w.workspace_name, restarter_w.column_idx, restarter_w.row_idx)}"
    )
    ok &= stacked_with_peer
    focused5 = [w["id"] for w in backend._msg_json("windows") if w["is_focused"]]
    kept5 = focus_state() == before_peer and focused5 == [stay_id]
    print(f"{'ok ' if kept5 else 'BAD'} cross-app peer stack focus kept")
    ok &= kept5

    for proc in [*restarter, *peer_proc, *stay_proc]:
        proc.terminate()
        proc.wait()
    time.sleep(0.5)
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
    bystander_procs = spawn(["bystander"], "--app-id=bystander")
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
    for proc in [*procs, *bystander_procs]:
        proc.terminate()
        proc.wait()
    time.sleep(0.5)
    ok &= test_workspace_stacking_and_order()
    return ok


try:
    print("RESULT", "PASS" if main() else "FAIL", flush=True)
except Exception:
    traceback.print_exc()
    print("RESULT ERROR", flush=True)
