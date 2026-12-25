import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECKER = os.environ.get(
    "CHECKER", str(Path(__file__).parents[2] / "module-test-harness.py")
)
USES = 'h = import "module-independence-eval.nix"; r = h.checkModule {};\n'
SUITE = "home/modules/modules/a/b/tests/default.nix"


class ModuleTestHarnessTest(unittest.TestCase):
    def run_checker(self, suite=None, exceptions=""):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "checks").mkdir()
            (root / "checks/module-test-harness-exceptions.txt").write_text(exceptions)
            if suite is not None:
                (root / SUITE).parent.mkdir(parents=True)
                (root / SUITE).write_text(suite)
            return subprocess.run(
                [sys.executable, CHECKER, "--root", directory],
                capture_output=True,
                text=True,
                check=False,
            )

    def test_suite_using_harness_passes(self):
        self.assertEqual(self.run_checker(USES).returncode, 0)

    def test_suite_without_harness_fails(self):
        result = self.run_checker("{}\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn(SUITE, result.stderr)

    def test_commented_harness_does_not_count(self):
        self.assertEqual(self.run_checker("# " + USES).returncode, 1)

    def test_listed_suite_passes(self):
        result = self.run_checker("{}\n", f"# legacy\n{SUITE}\n")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_exception_for_migrated_suite_fails(self):
        self.assertEqual(self.run_checker(USES, SUITE).returncode, 1)

    def test_exception_for_removed_suite_fails(self):
        self.assertEqual(self.run_checker(None, SUITE).returncode, 1)


if __name__ == "__main__":
    unittest.main()
