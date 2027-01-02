import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECKER = os.environ.get("CHECKER", Path(__file__).parents[2] / "private-leaks.py")

# Assembled at run time so that this file passes the check it tests.
SESSION_ID = "ses_" + "0123456789abcXYZ"
KEY_HEADERS = [
    "-----BEGIN " + kind + "PRIVATE KEY"
    for kind in ("", "OPENSSH ", "RSA ", "EC ", "ENCRYPTED ", "PGP ")
]
LINUX_HOME = "/home" + "/someone/project"
MAC_HOME = "/Users" + "/someone/project"


class PrivateLeaksTest(unittest.TestCase):
    def check(self, files: dict[str, str | bytes]) -> subprocess.CompletedProcess:
        with tempfile.TemporaryDirectory() as root:
            for name, content in files.items():
                path = Path(root, name)
                path.parent.mkdir(parents=True, exist_ok=True)
                data = content.encode() if isinstance(content, str) else content
                path.write_bytes(data)
            return subprocess.run(
                [sys.executable, CHECKER, "--root", root, *files],
                capture_output=True,
                text=True,
            )

    def assert_findings(self, files, expected: list[str]) -> None:
        result = self.check(files)
        self.assertEqual(result.stderr.splitlines(), expected)
        self.assertEqual(result.returncode, 1 if expected else 0)

    def test_session_id_in_any_file(self):
        self.assert_findings(
            {"home/a.nix": f'x\nid = "{SESSION_ID}";\n'},
            ["home/a.nix:2: agent session ID"],
        )

    def test_session_id_after_underscore(self):
        self.assert_findings(
            {"a.log": f"log_{SESSION_ID}"}, ["a.log:1: agent session ID"]
        )

    def test_private_key_headers(self):
        for header in KEY_HEADERS:
            with self.subTest(header=header):
                self.assert_findings(
                    {"misc/key": f"{header}-----\n"},
                    ["misc/key:1: private key header"],
                )

    def test_binary_file(self):
        self.assert_findings(
            {"blob": b"\xff\x00" + SESSION_ID.encode()},
            ["blob:1: agent session ID"],
        )

    def test_home_paths_in_prose(self):
        for name in (
            "AGENTS.md",
            "README.md",
            "docs/a/b.md",
            ".agents/skills/x/SKILL.md",
        ):
            for text in (
                f"cd {LINUX_HOME}",
                f"`{MAC_HOME}`",
                f"file://{LINUX_HOME}",
                f"DIR={MAC_HOME}",
            ):
                with self.subTest(name=name, text=text):
                    self.assert_findings(
                        {name: text}, [f"{name}:1: absolute home path"]
                    )

    def test_home_paths_allowed_outside_prose(self):
        self.assert_findings(
            {"hosts/a.nix": LINUX_HOME, "packages/x/README.md": MAC_HOME}, []
        )

    def test_clean_prose(self):
        text = "\n".join(
            [
                "[a](../home/modules/a.nix) [b](./home/b.nix)",
                "$PWD/home/modules ${root}/home/modules <repo>/home/modules",
                "~/projects /home/<user> /home/$USER under /home/ and /Users/",
                "houses_abcdefghijkl ses_short",
                "ses_[0-9A-Za-z]{10,} BEGIN .* PRIVATE KEY",
                "-----BEGIN PUBLIC KEY-----",
            ]
        )
        self.assert_findings({"docs/a.md": text}, [])

    def test_output_omits_matched_text(self):
        result = self.check({"docs/a.md": f"{SESSION_ID} {LINUX_HOME}"})
        self.assertNotIn(SESSION_ID, result.stderr)
        self.assertNotIn("someone", result.stderr)


if __name__ == "__main__":
    unittest.main()
