"""Drive the guest over its serial console: python3 run.py <built-vm> <new-dir>."""

import contextlib
import json
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path


class Guest:
    def __init__(self, vm, workdir):
        workdir.mkdir(parents=True)
        (workdir / "tmp").mkdir()
        self.log = (workdir / "serial.log").open("wb")
        self.proc = subprocess.Popen(
            [str(next((vm / "bin").glob("run-*-vm")))],
            cwd=workdir,
            env={
                "PATH": os.environ["PATH"],
                "HOME": str(workdir),
                "TMPDIR": str(workdir / "tmp"),
                "USE_TMPDIR": "1",
                "NIX_DISK_IMAGE": str(workdir / "root.qcow2"),
            },
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        self.workdir = workdir
        self.buffer = ""
        self.count = 0

    def close(self):
        """Stop QEMU too, not just the launch script, and free its disks."""
        with contextlib.suppress(ProcessLookupError):
            os.killpg(self.proc.pid, signal.SIGKILL)
        self.proc.wait()
        (self.workdir / "root.qcow2").unlink(missing_ok=True)
        shutil.rmtree(self.workdir / "tmp", ignore_errors=True)

    def expect(self, pattern, timeout=240):
        deadline = time.monotonic() + timeout
        while not (match := re.search(pattern, self.buffer)):
            if time.monotonic() > deadline:
                raise TimeoutError(f"waiting for {pattern!r}:\n{self.buffer[-3000:]}")
            if select.select([self.proc.stdout], [], [], 1)[0]:
                chunk = os.read(self.proc.stdout.fileno(), 65536)
                if not chunk:
                    raise EOFError(self.buffer[-3000:])
                self.log.write(chunk)
                self.log.flush()
                self.buffer += chunk.decode("utf-8", "replace")
        before, self.buffer = self.buffer[: match.start()], self.buffer[match.end() :]
        return before

    def send(self, line):
        self.proc.stdin.write(line.encode() + b"\n")
        self.proc.stdin.flush()

    def login(self):
        self.expect(r"identity login: ")
        self.send("tester")
        self.expect(r"Password: ")
        self.send("fixture")
        time.sleep(3)
        self.send("stty -echo; export PS1= TERM=dumb WAYLAND_DISPLAY=wayland-1")
        self.run(
            "until ls $XDG_RUNTIME_DIR/niri*.sock >/dev/null 2>&1; do sleep 1; done"
        )
        self.run("export NIRI_SOCKET=$(echo $XDG_RUNTIME_DIR/niri*.sock)")
        time.sleep(10)

    def run(self, command, timeout=300, check=True):
        self.count += 1
        tag = f"DONE{self.count}"
        self.send(f"{command}; echo {tag[:2]}''{tag[2:]}:$?")
        output = self.expect(rf"{tag}:(\d+)\r?\n", timeout)
        status = int(re.search(rf"{tag}:(\d+)", output + f"{tag}:0")[1])
        del status
        return output

    def probe(self, *args, timeout=300):
        output = self.run(f"python3 /etc/identity-probe.py {' '.join(args)}", timeout)
        if "Traceback" in output or "expected " in output:
            raise RuntimeError(output)
        found = re.search(r"RESULT (.*?)\r?\n", output)
        return json.loads(found[1]) if found else None


def layout(rows):
    return [
        (r["output"], r["workspace"], r["column"], r["marker"], r["width"])
        for r in sorted(rows, key=lambda r: r["column"])
    ]


def placement(rows):
    return [
        (r["output"], r["workspace"], r["column"], r["width"], r["id"]) for r in rows
    ]


def main():
    vm, workdir = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    guest = Guest(vm, workdir)
    journal = "journalctl --user -u session-restore -o cat --no-pager"
    failures = []

    def check(name, ok, detail):
        print(f"{'PASS' if ok else 'FAIL'} {name}: {detail}", flush=True)
        if not ok:
            failures.append(name)

    def clean_titles(name):
        titles = [w["title"] for w in guest.probe("windows")]
        check(f"{name}: labels cleared", not any("[dsr:" in t for t in titles), titles)
        # A relaunch may add a blank tab, which has no URL to append.
        pages = [t for t in titles if not t.startswith("New Tab")]
        check(
            f"{name}: add-url-to-window-title active",
            bool(pages) and all("localhost/" in t for t in pages),
            titles,
        )

    try:
        guest.login()
        print(guest.run("niri msg outputs | grep Output"))
        guest.probe("setup")
        time.sleep(8)
        clean_titles("saved")
        saved = layout(guest.probe("mark", "saved"))
        check(
            "saved active titles are identical",
            len({w["title"] for w in guest.probe("windows")}) == 1,
            [w["title"] for w in guest.probe("windows")],
        )
        check(
            "saved layout is B-left/A-right, unequal",
            [r[3] for r in saved] == ["B", "A"] and saved[0][4] != saved[1][4],
            saved,
        )
        time.sleep(8)
        print(
            guest.run(
                "desktop-session-restore status; grep -c identity_token ~/.local/state/desktop-session-restore/*.json"
            )
        )

        guest.probe("action", "focus-workspace", "W2")
        guest.probe("quit")
        time.sleep(3)
        guest.probe("firefox")
        guest.probe("wait", "2")
        time.sleep(20)
        print(guest.run(f"{journal} | grep -iv debug | tail -15"))
        clean_titles("restart")
        restarted = layout(guest.probe("mark", "restart"))
        check("in-session restart restores exact layout", restarted == saved, restarted)
        time.sleep(8)

        guest.send("sudo systemctl reboot")
        guest.login()
        time.sleep(60)
        print(guest.run(f"{journal} -b | grep -iv debug | tail -20"))
        print(
            guest.run(
                "python3 -c \"import json,os; d=json.load(open(os.path.expanduser('~/.local/state/desktop-session-restore/niri-state.json'))); print('CHECKPOINTS', {k:[w['app_id'] for w in v['windows']] for k,v in d['checkpoints'].items()})\""
            )
        )
        guest.probe("wait", "2", timeout=120)
        print(guest.run(f"{journal} -b | grep -iv debug | tail -20"))
        clean_titles("reboot")
        rebooted = layout(guest.probe("mark", "reboot"))
        check("reboot restores exact layout", rebooted == saved, rebooted)
        time.sleep(8)

        def unchanged_after_refusal(name, reason):
            before = placement(guest.probe("windows"))
            output = guest.run(
                "desktop-session-restore --config /etc/session-restore.json restore --json 2>&1"
            )
            after = placement(guest.probe("windows"))
            check(
                f"{name} refused",
                reason in output and before == after,
                f"{reason in output=} {before} {after}",
            )

        guest.run("systemctl --user stop session-restore")
        guest.run(
            "state=$(ls ~/.local/state/desktop-session-restore/*.json); cp $state ~/good-state.json"
        )
        guest.probe(
            "action", "focus-window", "--id", str(guest.probe("windows")[1]["id"])
        )
        guest.probe("action", "move-column-left")
        for name, expression, reason in (
            ("stale saved value", "t[0]", "identity_missing"),
            ("duplicate saved value", "t[1]", "identity_duplicate_saved"),
        ):
            replacement = "'00000000-stale'" if name.startswith("stale") else expression
            guest.run(
                "python3 -c \"import json,glob,os; p=glob.glob(os.path.expanduser('~/.local/state/desktop-session-restore/*.json'))[0]; "
                "d=json.load(open(os.path.expanduser('~/good-state.json')))\n"
                "def walk(n):\n"
                " if isinstance(n, dict):\n"
                "  ws=[w for w in n.get('windows', []) if isinstance(w, dict) and w.get('identity_token')]\n"
                "  if len(ws) == 2:\n"
                "   t=[w['identity_token'] for w in ws]; ws[0]['identity_token']="
                + replacement
                + "\n"
                "  [walk(v) for v in n.values()]\n"
                "walk(d); json.dump(d, open(p, 'w'))\""
            )
            unchanged_after_refusal(name, reason)
        guest.run(
            "cp ~/good-state.json $(ls ~/.local/state/desktop-session-restore/*.json)"
        )

        for kind, reason in (
            ("missing", "identity_missing"),
            ("duplicate", "identity_duplicate"),
        ):
            guest.run("cp -r ~/profile ~/profile.good")
            guest.probe("quit")
            guest.probe("tamper", kind)
            guest.probe("firefox")
            guest.probe("wait", "2")
            time.sleep(8)
            unchanged_after_refusal(f"{kind} live value", reason)
            guest.probe("quit")
            guest.run("rm -rf ~/profile && mv ~/profile.good ~/profile")
            guest.probe("firefox")
            guest.probe("wait", "2")
            time.sleep(8)

        clean_titles("after refusals")
    finally:
        guest.close()
    print("FAILURES", failures)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
