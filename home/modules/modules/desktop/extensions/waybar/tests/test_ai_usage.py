import datetime
import importlib.util
import json
import os
import pathlib
import tempfile
import unittest

SCRIPT = pathlib.Path(
    os.environ.get("AI_USAGE_SCRIPT")
    or pathlib.Path(__file__).resolve().parent.parent / "ai-usage.py"
)
spec = importlib.util.spec_from_file_location("ai_usage", SCRIPT)
ai = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ai)

NOW = datetime.datetime(2026, 12, 19, 19, 38, tzinfo=datetime.UTC)
DAY = {
    "totalCost": 12.40,
    "totalTokens": 48_200_000,
    "agents": [
        {"agent": "codex", "totalCost": 2.55, "totalTokens": 10_100_000},
        {"agent": "claude", "totalCost": 9.85, "totalTokens": 38_100_000},
    ],
}
QUOTAS = [
    {
        "provider": "Claude",
        "plan": "Pro",
        "metrics": [
            {
                "label": "Session",
                "used_percent": 11.0,
                "resets_at": "2026-12-19T23:50:00+00:00",
            },
            {
                "label": "Weekly",
                "used_percent": 8.0,
                "resets_at": "2026-12-21T07:00:00+00:00",
            },
        ],
        "freshness": {"stale": False},
    },
    {
        "provider": "Codex",
        "plan": "Plus",
        "metrics": [
            {"label": "5h", "used_percent": 0.0},
            {
                "label": "Weekly",
                "used_percent": 100.0,
                "resets_at": "2026-12-24T03:23:58+00:00",
            },
        ],
        "reset_credits": {
            "available_count": 1,
            "credits": [{"expires_at": "2026-12-26T12:00:00Z"}],
        },
    },
]


class BarTests(unittest.TestCase):
    def test_bounds(self):
        self.assertEqual(ai.bar(0, 10), "░" * 10)
        self.assertEqual(ai.bar(1, 10), "█" * 10)
        self.assertEqual(ai.bar(5, 10), "█" * 10)
        self.assertEqual(ai.bar(-1, 10), "░" * 10)

    def test_nonzero_shows_one_cell(self):
        self.assertEqual(ai.bar(0.001, 10), "█" + "░" * 9)

    def test_width_constant(self):
        for f in (0, 0.3, 0.794, 1):
            self.assertEqual(len(ai.bar(f, 18)), 18)


class FormatResetTests(unittest.TestCase):
    def reset(self, **delta):
        return ai.format_reset((NOW + datetime.timedelta(**delta)).isoformat(), NOW)

    def test_ranges(self):
        self.assertEqual(self.reset(days=1, hours=17, minutes=3), "resets 1d 17h")
        self.assertEqual(self.reset(hours=4, minutes=12), "resets 4h 12m")
        self.assertEqual(self.reset(minutes=42), "resets 42m")
        self.assertEqual(self.reset(seconds=10), "resets 1m")

    def test_past_and_invalid(self):
        self.assertEqual(self.reset(minutes=-5), "resets now")
        self.assertEqual(ai.format_reset(None, NOW), "")
        self.assertEqual(ai.format_reset("garbage", NOW), "")

    def test_zulu_suffix(self):
        self.assertEqual(ai.format_reset("2026-12-19T21:38:00Z", NOW), "resets 2h 0m")


class RenderTodayTests(unittest.TestCase):
    def test_sorted_with_bars_and_footer(self):
        lines = ai.render_today(DAY)
        self.assertIn("$12.40", lines[0])
        self.assertIn("claude", lines[1])
        self.assertIn("codex", lines[2])
        self.assertIn("$9.85", lines[1])
        self.assertIn("38.1M", lines[1])
        self.assertIn("48.2M tokens · 2 agents", lines[3])
        self.assertEqual(lines[1].count("█") + lines[1].count("░"), 18)

    def test_total_right_aligned_with_agent_costs(self):
        import re

        lines = [re.sub(r"<[^>]+>", "", line) for line in ai.render_today(DAY)]
        self.assertEqual(
            lines[0].index("$") + len("$12.40"), lines[1].index("$9.85") + len("$9.85")
        )
        wide = dict(DAY, totalCost=123.45)
        lines = [re.sub(r"<[^>]+>", "", line) for line in ai.render_today(wide)]
        self.assertEqual(len(lines[0].rstrip()), len(lines[1].split("  38.1M")[0]))

    def test_empty(self):
        lines = ai.render_today({"totalCost": 0, "totalTokens": 0, "agents": []})
        self.assertIn("No agent activity today", lines[1])
        self.assertEqual(len(lines), 2)

    def test_zero_cost_agents_do_not_divide_by_zero(self):
        lines = ai.render_today(
            {
                "totalCost": 0,
                "totalTokens": 5,
                "agents": [{"agent": "a", "totalTokens": 5}],
            }
        )
        self.assertIn("░" * 18, lines[1])
        self.assertIn("1 agent", lines[2])

    def test_agent_name_escaped(self):
        lines = ai.render_today(
            {
                "totalCost": 1,
                "totalTokens": 1,
                "agents": [{"agent": "<x>", "totalCost": 1}],
            }
        )
        self.assertIn("&lt;x&gt;", lines[1])


class RenderQuotasTests(unittest.TestCase):
    def test_rows_and_max(self):
        lines, max_used = ai.render_quotas(QUOTAS, NOW)
        text = "\n".join(lines)
        self.assertEqual(max_used, 100.0)
        self.assertIn("Claude", text)
        self.assertIn("resets 4h 12m", text)
        self.assertIn("resets 1d 11h", text)
        self.assertIn("█" * 10, text)
        self.assertIn("100%", text)
        self.assertIn("1 reset credit", text)
        self.assertIn("expires Dec 26", text)

    def test_columns_aligned_across_providers(self):
        import re

        lines, _ = ai.render_quotas(
            QUOTAS
            + [
                {
                    "provider": "Z",
                    "metrics": [{"label": "weekly long", "used_percent": 5}],
                }
            ],
            NOW,
        )
        rows = [re.sub(r"<[^>]+>", "", line) for line in lines if "%" in line]
        self.assertEqual(len({r.index("%") for r in rows}), 1)
        self.assertEqual(
            len({r.index("█") if "█" in r else r.index("░") for r in rows}), 1
        )

    def test_row_without_reset_omits_countdown(self):
        lines, _ = ai.render_quotas(QUOTAS, NOW)
        row = next(line for line in lines if "5h" in line)
        self.assertNotIn("resets", row)

    def test_colors_follow_thresholds(self):
        lines, _ = ai.render_quotas(
            [
                {
                    "provider": "P",
                    "metrics": [
                        {"label": "a", "used_percent": 80},
                        {"label": "b", "used_percent": 95},
                    ],
                }
            ],
            NOW,
        )
        self.assertIn("#e0af68", lines[1])
        self.assertIn("#f7768e", lines[2])

    def test_rows_sorted_by_reset_window_weekly_last(self):
        import copy
        import re

        shuffled = copy.deepcopy(QUOTAS)
        for entry in shuffled:
            entry["metrics"].reverse()
        shuffled.append(
            {
                "provider": "Multi",
                "metrics": [
                    {
                        "label": "Weekly",
                        "used_percent": 1,
                        "resets_at": "2026-12-20T00:00:00Z",
                    },
                    {
                        "label": "Day",
                        "used_percent": 2,
                        "resets_at": "2026-12-19T22:00:00Z",
                    },
                    {
                        "label": "Hour",
                        "used_percent": 3,
                        "resets_at": "2026-12-19T20:00:00Z",
                    },
                ],
            }
        )
        lines = [
            re.sub(r"<[^>]+>", "", line) for line in ai.render_quotas(shuffled, NOW)[0]
        ]
        labels = [line.split()[0] for line in lines if "%" in line]
        self.assertEqual(
            labels, ["Session", "Weekly", "5h", "Weekly", "Hour", "Day", "Weekly"]
        )

    def test_skips_provider_without_metrics(self):
        lines, max_used = ai.render_quotas(
            [{"provider": "X", "metrics": []}, {"provider": "Y"}], NOW
        )
        self.assertEqual((lines, max_used), ([], 0.0))

    def test_credits_plural_and_zero(self):
        entry = {
            "provider": "C",
            "metrics": [{"label": "w", "used_percent": 1}],
            "reset_credits": {"available_count": 2},
        }
        self.assertIn("2 reset credits", "\n".join(ai.render_quotas([entry], NOW)[0]))
        entry["reset_credits"]["available_count"] = 0
        self.assertNotIn("credit", "\n".join(ai.render_quotas([entry], NOW)[0]))


class BuildPayloadTests(unittest.TestCase):
    def test_bar_text_and_class_unchanged(self):
        payload = ai.build_payload(DAY, QUOTAS, NOW)
        self.assertEqual(payload["text"], "󰚩 $12.40")
        self.assertEqual(payload["class"], "critical")
        self.assertIn("Quotas", payload["tooltip"])
        self.assertIn("tokscale TUI", payload["tooltip"])
        self.assertIn("refresh", payload["tooltip"])

    def test_rules_and_header_span_widest_line(self):
        lines = [
            ai.visible_width(line)
            for line in ai.build_payload(DAY, QUOTAS, NOW)["tooltip"].split("\n")
        ]
        width = max(lines)
        self.assertEqual(lines[0], width)
        self.assertEqual(lines[1], width)
        self.assertEqual(lines[-2], width)
        self.assertTrue(
            ai.build_payload(DAY, QUOTAS, NOW)["tooltip"].split("\n")[1].startswith(" ")
        )

    def test_warning_and_normal_classes(self):
        q = [{"provider": "P", "metrics": [{"label": "a", "used_percent": 80}]}]
        self.assertEqual(ai.build_payload(DAY, q, NOW)["class"], "warning")
        q[0]["metrics"][0]["used_percent"] = 10
        self.assertEqual(ai.build_payload(DAY, q, NOW)["class"], "normal")

    def test_stale_header(self):
        q = [
            {
                "provider": "P",
                "metrics": [{"label": "a", "used_percent": 1}],
                "freshness": {"stale": True},
            }
        ]
        head = ai.build_payload(DAY, q, NOW)["tooltip"].split("\n")[0]
        self.assertIn("(stale)", head)
        self.assertIn(ai.AMBER, head)

    def test_fresh_header_is_dim(self):
        head = ai.build_payload(DAY, QUOTAS, NOW)["tooltip"].split("\n")[0]
        self.assertNotIn("(stale)", head)
        self.assertNotIn("(cached)", head)

    def test_only_quotas(self):
        payload = ai.build_payload(None, QUOTAS, NOW)
        self.assertEqual(payload["text"], "󰚩 AI")
        self.assertNotIn("Today", payload["tooltip"])

    def test_only_ccusage(self):
        payload = ai.build_payload(DAY, None, NOW)
        self.assertNotIn("Quotas", payload["tooltip"])
        self.assertEqual(payload["class"], "normal")

    def test_unavailable(self):
        self.assertEqual(ai.build_payload(None, None)["class"], "unavailable")

    def test_tokens_only_text(self):
        day = {"totalCost": 0, "totalTokens": 2500, "agents": []}
        self.assertEqual(ai.build_payload(day, None, NOW)["text"], "󰚩 2.5K")


class CachedHeaderTests(unittest.TestCase):
    def test_mark_cached(self):
        payload = ai.build_payload(DAY, QUOTAS, NOW)
        marked = ai.mark_cached(payload)
        head, *rest = marked["tooltip"].split("\n")
        self.assertIn(f"updated {payload['updated']} (cached)", head)
        self.assertIn(ai.AMBER, head)
        self.assertEqual(rest, payload["tooltip"].split("\n")[1:])

    def test_mark_cached_legacy_payload_untouched(self):
        legacy = {
            "text": "t",
            "tooltip": "<b>AI Agent Usage (Today)</b>\nx",
            "class": "normal",
        }
        self.assertEqual(ai.mark_cached(legacy), legacy)

    def test_cache_round_trip(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "c.json"
            payload = ai.build_payload(DAY, QUOTAS, NOW)
            ai.write_cache(path, payload)
            self.assertEqual(json.loads(path.read_text()), payload)
            self.assertEqual(ai.read_cache(path), payload)


if __name__ == "__main__":
    unittest.main()
