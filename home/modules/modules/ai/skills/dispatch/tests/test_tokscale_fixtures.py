import json
import re
import unittest
from pathlib import Path

PATH = Path(__file__).parent / "fixtures" / "tokscale-usage.json"


class TokscaleFixtureTest(unittest.TestCase):
    def setUp(self):
        self.text = PATH.read_text()
        self.data = json.loads(self.text)

    def test_identities_are_synthetic(self):
        for email in re.findall(r"[^\s\"]+@[^\s\"]+", self.text):
            self.assertTrue(email.endswith("@example.invalid"), email)
        for case in self.data["cases"]:
            for row in case["rows"]:
                if row["provider"] == "Codex" and "account" in row:
                    self.assertRegex(row["account"]["id"], r"^acct-fixture-")

    def test_expected_matches_exist(self):
        for case in self.data["cases"]:
            match = case["match"]
            if match is None:
                continue
            with self.subTest(case["name"]):
                row = case["rows"][match["row"]]
                labels = {metric["label"] for metric in row["metrics"]}
                self.assertLessEqual(set(match["labels"]), labels)


if __name__ == "__main__":
    unittest.main()
