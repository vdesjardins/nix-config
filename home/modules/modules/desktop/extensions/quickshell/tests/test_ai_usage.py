import datetime
import importlib.util
import os
import pathlib
import tempfile
import unittest
from unittest import mock


def _load_module():
    scripts_dir = pathlib.Path(
        os.environ.get(
            "QUICKSHELL_SCRIPTS_DIR",
            str(pathlib.Path(__file__).resolve().parent.parent / "scripts"),
        )
    )
    script = scripts_dir / "ai-usage.py"
    spec = importlib.util.spec_from_file_location("quickshell_ai_usage", script)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


ai = _load_module()


class AiUsageCollectorTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime.datetime(2026, 4, 15, 14, 30, tzinfo=datetime.UTC)
        self.today = datetime.date(2026, 4, 15)
        self.sample_sections = {
            "daily": [
                {
                    "period": "2026-04-15",
                    "totalCost": 12.5,
                    "totalTokens": 2_500_000,
                    "inputTokens": 500_000,
                    "outputTokens": 250_000,
                    "cacheReadTokens": 1_500_000,
                    "cacheCreationTokens": 250_000,
                    "agents": [
                        {"agent": "codex", "totalCost": 2.5, "totalTokens": 500_000},
                        {
                            "agent": "claude",
                            "totalCost": 10.0,
                            "totalTokens": 2_000_000,
                        },
                    ],
                }
            ],
            "weekly": [
                {
                    "period": "2026-04-13",
                    "totalCost": 45.0,
                    "totalTokens": 8_000_000,
                    "agents": [
                        {
                            "agent": "claude",
                            "totalCost": 45.0,
                            "totalTokens": 8_000_000,
                        },
                    ],
                }
            ],
            "monthly": [
                {
                    "period": "2026-04",
                    "totalCost": 120.0,
                    "totalTokens": 25_000_000,
                    "agents": [
                        {
                            "agent": "claude",
                            "totalCost": 100.0,
                            "totalTokens": 20_000_000,
                        },
                        {"agent": "codex", "totalCost": 20.0, "totalTokens": 5_000_000},
                    ],
                }
            ],
            "totals": {
                "totalCost": 200.0,
                "totalTokens": 40_000_000,
                "inputTokens": 10_000_000,
                "outputTokens": 5_000_000,
                "cacheReadTokens": 20_000_000,
                "cacheCreationTokens": 5_000_000,
            },
        }
        self.sample_quotas = [
            {
                "provider": "Anthropic",
                "plan": "Max",
                "freshness": {"stale": False},
                "metrics": [
                    {
                        "label": "Weekly",
                        "used_percent": 40.0,
                        "resets_at": "2026-04-20T00:00:00Z",
                    },
                    {
                        "label": "5h",
                        "used_percent": 82.0,
                        "resets_at": "2026-04-15T16:45:00Z",
                    },
                ],
                "reset_credits": {
                    "available_count": 2,
                    "credits": [{"expires_at": "2026-05-01T00:00:00Z"}],
                },
            }
        ]

    def test_extract_periods_and_breakdown(self):
        periods = ai.extract_periods(self.sample_sections, self.today)
        today = periods["today"]
        self.assertEqual(today["costFormatted"], "$12.50")
        self.assertEqual(today["tokensFormatted"], "2.5M")
        self.assertEqual([a["agent"] for a in today["agents"]], ["claude", "codex"])
        self.assertEqual(today["agents"][0]["sharePercent"], "80%")
        self.assertEqual(len(today["breakdownSegments"]), 4)
        self.assertAlmostEqual(
            sum(s["fraction"] for s in today["breakdownSegments"]), 1.0
        )
        self.assertEqual(periods["week"]["costFormatted"], "$45.00")
        self.assertEqual(periods["month"]["costFormatted"], "$120.00")
        self.assertEqual(periods["all"]["costFormatted"], "$200.00")

    def test_build_payload_sorts_quotas_and_sets_severity(self):
        periods = ai.extract_periods(self.sample_sections, self.today)
        payload = ai.build_payload(periods, self.sample_quotas, now=self.now)
        self.assertTrue(payload["available"])
        self.assertEqual(payload["text"], "$12.50")
        self.assertEqual(payload["statusClass"], "warning")
        self.assertEqual(payload["maxUsedPercent"], 82.0)

        metrics = payload["quotas"][0]["metrics"]
        self.assertEqual([m["label"] for m in metrics], ["5h", "Weekly"])
        self.assertEqual(metrics[0]["severity"], "warning")
        self.assertEqual(metrics[0]["resetText"], "resets 2h 15m")
        self.assertEqual(payload["quotas"][0]["credits"]["count"], 2)

    def test_unavailable_payload(self):
        payload = ai.build_payload(None, None, now=self.now)
        self.assertFalse(payload["available"])
        self.assertEqual(payload["text"], "--")
        self.assertEqual(payload["statusClass"], "unavailable")

    def test_cache_fallback_and_cached_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            cpath = pathlib.Path(tmp) / "cache.json"
            with (
                mock.patch.object(
                    ai, "fetch_ccusage_sections", return_value=self.sample_sections
                ),
                mock.patch.object(
                    ai, "fetch_tokscale_usage", return_value=self.sample_quotas
                ),
            ):
                live = ai.collect_payload(now=self.now, cpath=cpath)
            self.assertTrue(live["available"])
            self.assertFalse(live["cached"])
            self.assertTrue(cpath.is_file())

            cached_only = ai.collect_payload(
                now=self.now, cpath=cpath, cached_only=True
            )
            self.assertTrue(cached_only["available"])
            self.assertTrue(cached_only["cached"])

            with (
                mock.patch.object(ai, "fetch_ccusage_sections", return_value=None),
                mock.patch.object(ai, "fetch_tokscale_usage", return_value=None),
            ):
                fallback = ai.collect_payload(now=self.now, cpath=cpath)
            self.assertTrue(fallback["available"])
            self.assertTrue(fallback["cached"])


if __name__ == "__main__":
    unittest.main()
