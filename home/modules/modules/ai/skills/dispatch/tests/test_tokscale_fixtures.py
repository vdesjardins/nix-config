import json
import os
import re
import subprocess
import sys
import unittest
from datetime import UTC, datetime
from pathlib import Path
from unittest.mock import patch

script = Path(
    os.environ.get(
        "DISPATCH_SCRIPT_PATH",
        Path(__file__).resolve().parent.parent / "scripts/dispatch_worktree.py",
    )
)
sys.path.insert(0, str(script.resolve().parent.parent))

from scripts.dispatch_quota import POOLS, AutoPolicy, quota_score, read_quota  # noqa: E402

NOW = datetime(2030, 1, 1, tzinfo=UTC)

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

    def test_production_mapping(self):
        for case in self.data["cases"]:
            with self.subTest(case["name"]):
                target = case["target"]
                score = quota_score(
                    case["rows"],
                    POOLS[target["agent"]],
                    target.get("model"),
                    {},
                    NOW,
                    20,
                )
                match = case["match"]
                if match is None:
                    self.assertEqual(score, ("unknown", None))
                    continue
                metrics = case["rows"][match["row"]]["metrics"]
                expected = min(
                    m["remaining_percent"]
                    for m in metrics
                    if m["label"] in match["labels"]
                )
                self.assertEqual(
                    score, ("low" if expected < 20 else "eligible", expected)
                )

    def test_partial_expired_and_invalid_windows(self):
        row = {
            "provider": "Codex",
            "metrics": [
                {"label": "Weekly", "remaining_percent": 20, "resets_at": None},
                {"label": "5h", "remaining_percent": 95, "resets_at": None},
            ],
        }

        def score():
            return quota_score([row], "codex", None, {}, NOW, 20)

        self.assertEqual(score(), ("eligible", 20))
        row["metrics"][1]["resets_at"] = NOW.isoformat()
        self.assertEqual(score(), ("unknown", None))
        row["metrics"][0]["remaining_percent"] = 19
        self.assertEqual(score(), ("low", 19))
        for value in [True, float("nan"), 101, "10", None]:
            row["metrics"][0]["remaining_percent"] = value
            self.assertEqual(score(), ("unknown", None))

    def test_missing_command_and_all_unknown(self):
        policy = AutoPolicy.from_config(
            {"auto_agent": {"candidates": ["pi", "claude"]}}, {"HOME": "/nonexistent"}
        )
        self.assertEqual(policy.mode, "shadow")
        rows = read_quota({"PATH": "/nonexistent"})
        result = policy.select(rows, {}, NOW)
        self.assertEqual(result["selected"], "pi")
        self.assertEqual(result["reason"], "unknown_fallback")

    def test_malformed_feed_uses_unknown_fallback(self):
        for payload in [b"invalid private payload", b'{"rows": []}', b"\xff"]:
            with (
                self.subTest(payload=payload),
                patch("scripts.dispatch_quota.subprocess.run") as run,
            ):
                run.return_value = subprocess.CompletedProcess([], 0, stdout=payload)
                self.assertEqual(read_quota({}), [])
                self.assertEqual(
                    run.call_args.args[0],
                    ["tokscale", "usage", "--json", "--no-spinner"],
                )
                self.assertEqual(run.call_args.kwargs["stderr"], subprocess.DEVNULL)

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
