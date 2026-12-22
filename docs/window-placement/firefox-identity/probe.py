"""Guest-side fixture control and independent marker verification."""

import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import lz4.block

PROFILE = Path.home() / "profile"
BASE = "http://localhost:8000"
MAGIC = b"mozLz40\0"
VALUE_KEY = (
    "extension:desktop-session-restore@vdesjardins.github.io:desktop-session-restore-id"
)


def niri(*args):
    out = subprocess.run(
        ["niri", "msg", *args], capture_output=True, text=True, check=True
    ).stdout
    return json.loads(out) if args[0] == "-j" else out


def action(*args):
    niri("action", *args)
    time.sleep(0.4)


def windows():
    spaces = {w["id"]: w for w in niri("-j", "workspaces")}
    result = []
    for win in niri("-j", "windows"):
        if win["app_id"] != "firefox":
            continue
        space = spaces[win["workspace_id"]]
        result.append(
            {
                "id": win["id"],
                "output": space["output"],
                "workspace": space["name"],
                "column": win["layout"]["pos_in_scrolling_layout"][0],
                "width": round(win["layout"]["tile_size"][0]),
                "title": win["title"],
            }
        )
    return sorted(result, key=lambda w: (w["workspace"] or "", w["column"]))


def wait_windows(count, timeout=60):
    deadline = time.monotonic() + timeout
    while len(windows()) != count:
        if time.monotonic() > deadline:
            sys.exit(f"expected {count} firefox windows, have {windows()}")
        time.sleep(0.5)


def firefox(*args):
    subprocess.Popen(
        ["firefox", "-profile", str(PROFILE), *args],
        stdout=(Path.home() / "firefox.log").open("a"),
        stderr=subprocess.STDOUT,
        start_new_session=True,
    )
    time.sleep(3)


def share():
    """Make every window show an identically titled active tab."""
    for win in windows():
        action("focus-window", "--id", str(win["id"]))
        firefox("-new-tab", f"{BASE}/Shared.html")


def setup():
    PROFILE.mkdir()
    (PROFILE / "user.js").write_text(
        'user_pref("browser.startup.page", 3);\n'
        'user_pref("browser.sessionstore.interval", 1000);\n'
        'user_pref("browser.warnOnQuit", false);\n'
        'user_pref("datareporting.policy.dataSubmissionEnabled", false);\n'
        'user_pref("browser.aboutwelcome.enabled", false);\n'
    )
    action("focus-monitor", "Virtual-2")
    action("set-workspace-name", "W3")
    action("focus-monitor", "Virtual-1")
    action("set-workspace-name", "W2")
    subprocess.Popen(["foot"], start_new_session=True)
    time.sleep(2)
    action("focus-workspace-down")
    action("set-workspace-name", "W1")
    firefox(f"{BASE}/A2.html")
    wait_windows(1)
    time.sleep(8)  # first-run extension installation
    firefox("-new-tab", f"{BASE}/A.html")
    firefox("-new-window", f"{BASE}/B2.html")
    wait_windows(2)
    firefox("-new-tab", f"{BASE}/B.html")
    share()
    right = windows()[1]["id"]  # B
    action("focus-window", "--id", str(right))
    action("move-column-left")
    action("set-column-width", "55%")
    other = windows()[1]["id"]  # A
    action("focus-window", "--id", str(other))
    action("set-column-width", "38%")


def session_file():
    running = PROFILE / "sessionstore-backups" / "recovery.jsonlz4"
    return running if running.exists() else PROFILE / "sessionstore.jsonlz4"


def load_session(path):
    return json.loads(lz4.block.decompress(path.read_bytes()[len(MAGIC) :]))


def marker_of(win):
    names = {
        tab["entries"][-1]["url"].rsplit("/", 1)[-1].removesuffix(".html")
        for tab in win["tabs"]
        if tab["entries"]
    }
    pair = {"A", "B"} & names
    return pair.pop() if len(pair) == 1 else f"?{sorted(names)}"


def mark(phase):
    """Open a probe tab in each compositor window, then ask the session file."""
    live = windows()
    for win in live:
        action("focus-window", "--id", str(win["id"]))
        firefox("-new-tab", f"{BASE}/probe-{phase}-{win['id']}.html")
        assert niri("-j", "focused-window")["id"] == win["id"]
    time.sleep(5)
    stored = load_session(session_file())["windows"]
    result = []
    for win in live:
        probe = f"/probe-{phase}-{win['id']}.html"
        owners = [
            w
            for w in stored
            if any(
                t["entries"] and t["entries"][-1]["url"].endswith(probe)
                for t in w["tabs"]
            )
        ]
        assert len(owners) == 1, f"probe {probe} found in {len(owners)} windows"
        result.append(
            {
                **{k: win[k] for k in ("output", "workspace", "column", "width")},
                "marker": marker_of(owners[0]),
                "value": (owners[0].get("extData") or {}).get(VALUE_KEY, "")[:12],
            }
        )
    print("RESULT", json.dumps(result))
    share()


def quit_firefox():
    pids = subprocess.run(
        ["pgrep", "-o", "-u", str(os.getuid()), "firefox"],
        capture_output=True,
        text=True,
        check=True,
    ).stdout.split()
    os.kill(int(pids[0]), signal.SIGTERM)
    wait_windows(0)
    time.sleep(3)


def tamper(kind):
    """Damage the stored values while Firefox is closed."""
    for path in (
        PROFILE / "sessionstore.jsonlz4",
        PROFILE / "sessionstore-backups" / "recovery.jsonlz4",
    ):
        if not path.exists():
            continue
        data = load_session(path)
        holders = [w for w in data["windows"] if VALUE_KEY in (w.get("extData") or {})]
        assert len(holders) == 2, f"{path}: {len(holders)} enrolled windows"
        if kind == "missing":
            del holders[0]["extData"][VALUE_KEY]
        else:
            holders[0]["extData"][VALUE_KEY] = holders[1]["extData"][VALUE_KEY]
        path.write_bytes(MAGIC + lz4.block.compress(json.dumps(data).encode()))


if __name__ == "__main__":
    command, *rest = sys.argv[1:]
    if command == "windows":
        print("RESULT", json.dumps(windows()))
    elif command == "wait":
        wait_windows(int(rest[0]))
    else:
        {
            "setup": setup,
            "mark": mark,
            "quit": quit_firefox,
            "tamper": tamper,
            "share": share,
            "action": action,
            "firefox": firefox,
        }[command](*rest)
