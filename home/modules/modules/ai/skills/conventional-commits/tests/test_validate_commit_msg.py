import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SKILL = Path(__file__).absolute().parent.parent
SCRIPT = SKILL / "scripts/validate_commit_msg.py"


class ValidatorTests(unittest.TestCase):
    def validate(self, message, *args, valid=True):
        result = subprocess.run(
            [sys.executable, os.environ.get("VALIDATOR_SCRIPT", str(SCRIPT)), *args],
            input=message,
            text=True,
            encoding="utf-8",
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0 if valid else 2, result.stderr)
        self.assertEqual(result.stderr, "")
        report = json.loads(result.stdout)
        self.assertIs(report["valid"], valid)
        self.assertEqual(bool(report["errors"]), not valid)
        return report

    def test_headers(self):
        for header in ("fix: handle errors", "feat(cli): add help", "custom: add café"):
            with self.subTest(header=header):
                self.validate(header + "\n")
        for header in (
            "fix errors",
            "fix:missing space",
            "fix(): empty scope",
            "fix:  ",
            "✨ feat: add help",
        ):
            with self.subTest(header=header):
                self.validate(header, valid=False)

    def test_breaking_changes(self):
        for message in (
            "feat!: remove endpoint",
            "feat(api)!: remove endpoint",
            "fix: update validation\n\nBREAKING CHANGE: reject blanks",
            "fix: update validation\n\nBREAKING-CHANGE: reject blanks",
        ):
            with self.subTest(message=message):
                self.validate(message)
        self.validate("feat!(api): remove endpoint", valid=False)
        self.validate("fix: update validation\n\nBREAKING CHANGE:", valid=False)

    def test_no_emoji(self):
        for emoji in ("🎉", "⚡️", "1️⃣", "©️"):
            with self.subTest(emoji=emoji):
                self.validate(f"feat: add {emoji}")
                self.validate(f"feat: add {emoji}", "--no-emoji", valid=False)
        self.validate("feat: add help\n\nUpdated docs ✅", "--no-emoji", valid=False)
        self.validate("fix: handle café and © notices", "--no-emoji")

    def test_line_limits_and_body_separator(self):
        self.validate("fix: example", "--max-subject", "12")
        self.validate("fix: example", "--max-subject", "11", valid=False)
        self.validate("fix: example\n\n12345\n12345", "--max-body-line", "5")
        report = self.validate(
            "fix: example\n\n123456", "--max-body-line", "5", valid=False
        )
        self.assertIn("line 3", report["errors"][0])
        self.validate("fix: example\nMissing blank line", valid=False)
        self.validate("fix: example\n\n" + "x" * 73, valid=False)

    def test_empty_input(self):
        for message in ("", " \n\t\n"):
            self.validate(message, valid=False)

    def test_file_and_input_errors(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "message.txt"
            self.validate("", str(path), valid=False)
            path.write_bytes(b"\xff")
            self.validate("", str(path), valid=False)
            path.write_bytes(b"fix: example\r\n\r\nExplain why.\r\n")
            self.validate("ignored", str(path))
        self.validate("fix: example", "-")
        self.validate("fix: example", "--max-subject", "0", valid=False)
