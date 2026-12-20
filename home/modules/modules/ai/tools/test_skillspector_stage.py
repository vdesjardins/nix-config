"""Exercise the actual Nix scan builder with immutable fixtures (see checks/skillspector)."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent


class BuildHarness(unittest.TestCase):
    def setUp(self):
        self.fixture = Path(os.environ["SKILL_FIXTURE"])
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.output = self.work / "report.txt"

    def scan(self, entries, *, collection=False, label=".agents/skills/demo"):
        layout = {
            "entries": [{"target": t, "source": str(s)} for t, s in entries],
            "collection": collection,
            "label": label,
        }
        manifest = self.work / "layout.json"
        manifest.write_text(json.dumps(layout))
        env = dict(
            os.environ,
            manifestPath=str(manifest),
            target=label,
            collection=str(int(collection)),
            python=sys.executable,
            scanner=os.environ["SKILL_SCANNER"],
            reporter=str(TOOLS / "skillspector-report.py"),
            stage=str(TOOLS / "skillspector-stage.py"),
            out=str(self.output),
            block="1",
            verbose="0",
            threshold="CAUTION",
        )
        return subprocess.run(
            ["bash", TOOLS / "skillspector-build.sh", "--no-llm"],
            env=env,
            text=True,
            capture_output=True,
        )

    def test_linked_directory_and_files(self):
        clean = self.fixture / "clean"
        regular = self.fixture / "regular"
        for entries in [
            [("", clean)],
            [("SKILL.md", clean / "doc"), ("scripts", clean / "helpers")],
            [("", regular)],
            [
                ("SKILL.md", regular / "SKILL.md"),
                ("scripts/run.py", regular / "scripts/run.py"),
            ],
            [("SKILL.md", self.fixture / "single-file-clean.md")],
        ]:
            result = self.scan(entries)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_flagged_content_in_composed_skill_and_collection_blocks(self):
        for entries, collection in [
            (
                [
                    ("SKILL.md", self.fixture / "clean/doc"),
                    (
                        "scripts/run.py",
                        self.fixture / "collection/second/scripts/run.py",
                    ),
                ],
                False,
            ),
            ([("", self.fixture / "regular-flagged")], False),
            (
                [
                    ("SKILL.md", self.fixture / "regular-flagged/SKILL.md"),
                    (
                        "scripts/run.py",
                        self.fixture / "regular-flagged/scripts/run.py",
                    ),
                ],
                False,
            ),
            ([("SKILL.md", self.fixture / "single-file-flagged.md")], False),
            ([("", self.fixture / "collection")], True),
        ]:
            result = self.scan(entries, collection=collection)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("DO_NOT_INSTALL", result.stderr)
            if collection:
                self.assertIn("demo/second", result.stderr)

    def test_report_policy(self):
        base = {"risk_assessment": {"severity": "MEDIUM", "recommendation": "CAUTION"}}
        for report, allowed, message in [
            (
                {
                    **base,
                    "analysis_completeness": {
                        "is_complete": False,
                        "coverage_percent": 0,
                        "partially_inspected_files": 1,
                    },
                },
                True,
                "incomplete inspection",
            ),
            (
                {
                    **base,
                    "analysis_completeness": {
                        "is_complete": False,
                        "entirely_uninspected_files": 1,
                    },
                },
                False,
                "incomplete inspection",
            ),
            ({**base, "execution_successful": False}, False, "scan failed"),
            ({}, False, "malformed JSON"),
        ]:
            with self.subTest(report=report):
                source = self.work / "scanner.json"
                source.write_text(json.dumps(report))
                result = subprocess.run(
                    [
                        sys.executable,
                        TOOLS / "skillspector-report.py",
                        source,
                        "fixture",
                        "1",
                        "0",
                        "CAUTION",
                    ],
                    text=True,
                    capture_output=True,
                )
                self.assertEqual(result.returncode == 0, allowed, result.stderr)
                self.assertIn(message, result.stderr)

    def test_uninspectable_or_mutable_sources_block(self):
        for src in [
            self.fixture / "empty",
            self.fixture / "unsafe",
            self.fixture / "dangling",
            self.fixture / "absolute-escape",
            self.work,
        ]:
            result = self.scan([("", src)])
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("incomplete inspection", result.stderr)
            self.assertIn(".agents/skills/demo", result.stderr)


if __name__ == "__main__":
    unittest.main()
