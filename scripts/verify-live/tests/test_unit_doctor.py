import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

DOCTOR = Path(os.environ.get("DOCTOR", Path(__file__).parents[1] / "unit_doctor.py"))
UNITS = Path(".config/systemd/user")
UNIT = "demo.service"

FAKE_SYSTEMCTL = """#!{python}
import os, sys
if sys.argv[2] == "show":
    print(os.environ["FAKE_SHOW"])
else:
    print("active" if sys.argv[3] in os.environ["FAKE_ACTIVE"].split() else "inactive")
"""


class UnitDoctorTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.built = self.root / "result/home-files" / UNITS
        self.installed = self.root / "home" / UNITS
        self.program = self.root / "store/demo"
        self.write("store/demo", "")
        self.write("store/unit", f"[Service]\nExecStart=-{self.program} run\n")
        # Home Manager installs units as symlinks into the store.
        for units in (self.built, self.installed):
            self.link(units / UNIT, self.root / "store/unit")
        self.link(self.built / "default.target.wants" / UNIT, self.built / UNIT)
        self.process(self.program, [str(self.program), "run"])
        self.active = "default.target"
        self.show = {"ActiveState": "active", "SubState": "running", "MainPID": "42"}

        fake = self.write("bin/systemctl", FAKE_SYSTEMCTL.format(python=sys.executable))
        fake.chmod(0o755)

    def write(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)
        return target

    def link(self, path, target):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.symlink_to(target)

    def process(self, exe, argv):
        proc = self.root / "proc/42"
        proc.mkdir(parents=True, exist_ok=True)
        (proc / "exe").unlink(missing_ok=True)
        (proc / "exe").symlink_to(exe)
        (proc / "cmdline").write_bytes("\0".join(argv).encode() + b"\0")

    def doctor(self, unit=UNIT):
        show = {"FragmentPath": str(self.installed / UNIT), **self.show}
        env = {
            "PATH": str(self.root / "bin"),
            "FAKE_SHOW": "\n".join(f"{k}={v}" for k, v in show.items()),
            "FAKE_ACTIVE": self.active,
        }
        result = subprocess.run(
            [sys.executable, str(DOCTOR), unit]
            + ["--build", str(self.root / "result")]
            + ["--home", str(self.root / "home")]
            + ["--proc", str(self.root / "proc")],
            env=env,
            capture_output=True,
            text=True,
        )
        return result.returncode, result.stdout + result.stderr

    def assert_reports(self, code, text, unit=UNIT):
        actual, output = self.doctor(unit)
        self.assertEqual(actual, code, output)
        self.assertIn(text, output)

    def test_applied_and_running(self):
        self.assert_reports(0, "runs the built ExecStart")

    def test_script_run_by_an_interpreter(self):
        self.process("/bin/sh", ["/bin/sh", str(self.program), "run"])
        self.assert_reports(0, "runs the built ExecStart")

    def test_stale_process(self):
        self.process("/bin/sh", ["/old/demo", "run"])
        self.assert_reports(1, "stale since a switch")

    def test_not_applied(self):
        (self.installed / UNIT).unlink()
        self.assert_reports(1, "differs from this build")

    def test_extra_drop_in(self):
        self.write(f"home/{UNITS}/{UNIT}.d/local.conf", "[Service]\n")
        self.assert_reports(1, "differs from this build")

    def test_not_reloaded(self):
        self.show["NeedDaemonReload"] = "yes"
        self.assert_reports(1, "has not reloaded")

    def test_other_fragment(self):
        self.show["FragmentPath"] = "/run/user/1000/systemd/user/demo.service"
        self.assert_reports(1, "loaded another file")

    def test_failed(self):
        self.show = {"ActiveState": "failed", "SubState": "failed", "MainPID": "0"}
        self.assert_reports(1, "FAIL: state: failed/failed")

    def test_installed_but_never_started(self):
        self.show = {"ActiveState": "inactive", "SubState": "dead", "MainPID": "0"}
        self.assert_reports(1, "although an active target wants it")

    def test_finished_oneshot(self):
        self.show = {"ActiveState": "inactive", "MainPID": "0", "Type": "oneshot"}
        self.assert_reports(0, "info: state: inactive")

    def test_no_active_target(self):
        self.active = ""
        self.assert_reports(0, "WARN: no active target wants it")

    def test_unknown_unit(self):
        self.assert_reports(2, "is not in", unit="absent.service")


if __name__ == "__main__":
    unittest.main()
