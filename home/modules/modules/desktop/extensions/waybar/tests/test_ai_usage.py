import copy
import datetime
import importlib.util
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(
    os.environ.get("AI_USAGE_SCRIPT")
    or pathlib.Path(__file__).resolve().parent.parent / "ai-usage.py"
)
POPOVER_SCRIPT = pathlib.Path(
    os.environ.get("AI_USAGE_POPOVER_SCRIPT")
    or pathlib.Path(__file__).resolve().parent.parent / "ai-usage-popover.py"
)

os.environ.setdefault("AI_USAGE_SCRIPT", str(SCRIPT))


def _load(name: str, path: pathlib.Path):
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


ai = _load("ai_usage", SCRIPT)
pop = _load("ai_usage_popover", POPOVER_SCRIPT)

NOW = datetime.datetime(2026, 12, 23, 19, 38, tzinfo=datetime.UTC)
TODAY = datetime.date(2026, 12, 23)  # Wednesday; Monday of this week is 2026-12-21

SECTIONS = {
    "daily": [
        {
            "period": "2026-12-22",
            "totalCost": 4.00,
            "totalTokens": 12_000_000,
            "inputTokens": 500_000,
            "outputTokens": 200_000,
            "cacheReadTokens": 10_500_000,
            "cacheCreationTokens": 800_000,
            "agents": [
                {"agent": "claude", "totalCost": 4.00, "totalTokens": 12_000_000}
            ],
        },
        {
            "period": "2026-12-23",
            "totalCost": 12.40,
            "totalTokens": 48_200_000,
            "inputTokens": 2_100_000,
            "outputTokens": 900_000,
            "cacheReadTokens": 42_000_000,
            "cacheCreationTokens": 3_200_000,
            "agents": [
                {"agent": "codex", "totalCost": 2.55, "totalTokens": 10_100_000},
                {"agent": "claude", "totalCost": 9.85, "totalTokens": 38_100_000},
            ],
        },
    ],
    "weekly": [
        {
            "period": "2026-12-14",
            "totalCost": 30.00,
            "totalTokens": 100_000_000,
            "inputTokens": 5_000_000,
            "outputTokens": 2_000_000,
            "cacheReadTokens": 88_000_000,
            "cacheCreationTokens": 5_000_000,
            "agents": [
                {"agent": "claude", "totalCost": 30.00, "totalTokens": 100_000_000}
            ],
        },
        {
            "period": "2026-12-21",
            "totalCost": 16.40,
            "totalTokens": 60_200_000,
            "inputTokens": 2_600_000,
            "outputTokens": 1_100_000,
            "cacheReadTokens": 52_500_000,
            "cacheCreationTokens": 4_000_000,
            "agents": [
                {"agent": "claude", "totalCost": 13.85, "totalTokens": 50_100_000},
                {"agent": "codex", "totalCost": 2.55, "totalTokens": 10_100_000},
            ],
        },
    ],
    "monthly": [
        {
            "period": "2026-11",
            "totalCost": 100.00,
            "totalTokens": 400_000_000,
            "inputTokens": 20_000_000,
            "outputTokens": 8_000_000,
            "cacheReadTokens": 350_000_000,
            "cacheCreationTokens": 22_000_000,
            "agents": [
                {"agent": "claude", "totalCost": 80.00, "totalTokens": 320_000_000},
                {"agent": "opencode", "totalCost": 20.00, "totalTokens": 80_000_000},
            ],
        },
        {
            "period": "2026-12",
            "totalCost": 46.40,
            "totalTokens": 160_200_000,
            "inputTokens": 7_600_000,
            "outputTokens": 3_100_000,
            "cacheReadTokens": 140_500_000,
            "cacheCreationTokens": 9_000_000,
            "agents": [
                {"agent": "claude", "totalCost": 43.85, "totalTokens": 150_100_000},
                {"agent": "codex", "totalCost": 2.55, "totalTokens": 10_100_000},
            ],
        },
    ],
    "totals": {
        "totalCost": 146.40,
        "totalTokens": 560_200_000,
        "inputTokens": 27_600_000,
        "outputTokens": 11_100_000,
        "cacheReadTokens": 490_500_000,
        "cacheCreationTokens": 31_000_000,
    },
}

PERIODS = ai.extract_periods(SECTIONS, TODAY)
DAY = PERIODS["today"]

QUOTAS = [
    {
        "provider": "Claude",
        "plan": "Pro",
        "metrics": [
            {
                "label": "Session",
                "used_percent": 11.0,
                "resets_at": "2026-12-23T23:50:00+00:00",
            },
            {
                "label": "Weekly",
                "used_percent": 8.0,
                "resets_at": "2026-12-25T07:00:00+00:00",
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
                "resets_at": "2026-12-28T03:23:58+00:00",
            },
        ],
        "reset_credits": {
            "available_count": 1,
            "credits": [{"expires_at": "2026-12-30T12:00:00Z"}],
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
            self.assertEqual(len(ai.bar(f, 12)), 12)


class FormattingTests(unittest.TestCase):
    def test_format_tokens(self):
        self.assertEqual(ai.format_tokens(4_271_000_000), "4.27B")
        self.assertEqual(ai.format_tokens(64_800_000), "64.8M")
        self.assertEqual(ai.format_tokens(2_500), "2.5K")
        self.assertEqual(ai.format_tokens(42), "42")

    def test_format_cost(self):
        self.assertEqual(ai.format_cost(18.42), "$18.42")
        self.assertEqual(ai.format_cost(1302.5), "$1,302.50")
        self.assertEqual(ai.format_cost(0), "$0.00")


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
        self.assertEqual(ai.format_reset("2026-12-23T21:38:00Z", NOW), "resets 2h 0m")


class ExtractPeriodsTests(unittest.TestCase):
    def test_extracts_all_four_periods(self):
        periods = ai.extract_periods(SECTIONS, TODAY)
        self.assertEqual(set(periods.keys()), {"today", "week", "month", "all"})
        self.assertAlmostEqual(periods["today"]["totalCost"], 12.40)
        self.assertEqual(periods["today"]["totalTokens"], 48_200_000)
        self.assertEqual(
            [a["agent"] for a in periods["today"]["agents"]], ["claude", "codex"]
        )

        # Wednesday 2026-12-23 matches Monday-start weekly period 2026-12-21
        self.assertAlmostEqual(periods["week"]["totalCost"], 16.40)
        self.assertEqual(periods["week"]["totalTokens"], 60_200_000)

        self.assertAlmostEqual(periods["month"]["totalCost"], 46.40)
        self.assertEqual(periods["month"]["totalTokens"], 160_200_000)

        # All-time matches totals and aggregates per-agent totals across months
        all_p = periods["all"]
        self.assertAlmostEqual(all_p["totalCost"], 146.40)
        self.assertEqual(all_p["totalTokens"], 560_200_000)
        self.assertEqual(
            [a["agent"] for a in all_p["agents"]], ["claude", "opencode", "codex"]
        )
        self.assertAlmostEqual(
            sum(a["totalCost"] for a in all_p["agents"]), all_p["totalCost"]
        )
        self.assertEqual(
            sum(a["totalTokens"] for a in all_p["agents"]), all_p["totalTokens"]
        )
        self.assertEqual(
            all_p["breakdown"],
            {
                "input": 27_600_000,
                "output": 11_100_000,
                "cacheRead": 490_500_000,
                "cacheWrite": 31_000_000,
            },
        )

    def test_missing_periods_default_to_zero(self):
        periods = ai.extract_periods({"daily": [], "weekly": [], "monthly": []}, TODAY)
        for key in ("today", "week", "month", "all"):
            self.assertEqual(periods[key]["totalCost"], 0.0)
            self.assertEqual(periods[key]["totalTokens"], 0)
            self.assertEqual(periods[key]["agents"], [])

    def test_all_time_fallback_without_totals_or_monthly(self):
        only_daily = {"daily": SECTIONS["daily"]}
        periods = ai.extract_periods(only_daily, TODAY)
        self.assertAlmostEqual(periods["all"]["totalCost"], 16.40)
        self.assertEqual(periods["all"]["totalTokens"], 60_200_000)
        self.assertEqual(len(periods["all"]["agents"]), 2)


class RenderTodayTests(unittest.TestCase):
    def test_summary_header_and_sorted_agent_table(self):
        lines = ai.render_today(DAY)
        plain = [re.sub(r"<[^>]+>", "", line) for line in lines]
        joined = "\n".join(lines)
        self.assertNotIn("GRAND TOTAL", joined)
        self.assertIn("Today", plain[0])
        self.assertIn("2 agents", plain[0])
        self.assertIn("$12.40", plain[0])
        self.assertIn("48.2M", plain[0])
        # Total tokens sits to the right of total cost and aligns with table columns
        self.assertLess(plain[0].index("$12.40"), plain[0].index("48.2M"))
        self.assertEqual(lines[1], ai.SMALL_GAP)
        self.assertIn("AGENT", plain[2])
        self.assertIn("SHARE", plain[2])
        self.assertIn("COST", plain[2])
        self.assertIn("TOKENS", plain[2])
        self.assertLess(plain[2].index("COST"), plain[2].index("TOKENS"))
        claude_line = next(line for line in lines if "claude" in line)
        codex_line = next(line for line in lines if "codex" in line)
        self.assertLess(lines.index(claude_line), lines.index(codex_line))
        self.assertIn("$9.85", claude_line)
        self.assertIn("38.1M", claude_line)
        self.assertIn("79%", claude_line)
        self.assertEqual(claude_line.count("█") + claude_line.count("░"), 12)
        # Cost and token totals align cleanly with the right edges of the columns
        claude_plain = re.sub(r"<[^>]+>", "", claude_line)
        self.assertEqual(
            plain[0].index("$12.40") + len("$12.40"),
            claude_plain.index("$9.85") + len("$9.85"),
        )
        self.assertEqual(
            plain[0].index("48.2M") + len("48.2M"),
            claude_plain.index("38.1M") + len("38.1M"),
        )

    def test_empty(self):
        lines = ai.render_today({"totalCost": 0, "totalTokens": 0, "agents": []})
        joined = "\n".join(lines)
        self.assertIn("idle", joined)
        self.assertIn("$0.00", joined)
        self.assertIn("No agent activity today", joined)

    def test_zero_cost_agents_use_token_share_without_div_zero(self):
        lines = ai.render_today(
            {
                "totalCost": 0,
                "totalTokens": 5,
                "agents": [{"agent": "a", "totalTokens": 5}],
            }
        )
        joined = "\n".join(lines)
        self.assertIn("1 agent", joined)
        self.assertIn("█" * 12, joined)
        self.assertIn("100%", joined)

    def test_agent_name_escaped(self):
        lines = ai.render_today(
            {
                "totalCost": 1,
                "totalTokens": 1,
                "agents": [{"agent": "<x>", "totalCost": 1, "totalTokens": 1}],
            }
        )
        self.assertIn("&lt;x&gt;", "\n".join(lines))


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
        self.assertIn("expires Dec 30", text)
        # Small visual gap separates providers under Quotas
        self.assertIn(ai.SMALL_GAP, lines)

    def test_columns_aligned_across_providers(self):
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
                        "resets_at": "2026-12-24T00:00:00Z",
                    },
                    {
                        "label": "Day",
                        "used_percent": 2,
                        "resets_at": "2026-12-23T22:00:00Z",
                    },
                    {
                        "label": "Hour",
                        "used_percent": 3,
                        "resets_at": "2026-12-23T20:00:00Z",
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
    def test_bar_text_class_and_today_only_tooltip_without_footer(self):
        payload = ai.build_payload(PERIODS, QUOTAS, NOW)
        self.assertEqual(payload["text"], "󰚩 $12.40")
        self.assertEqual(payload["class"], "critical")
        self.assertIn("Today", payload["tooltip"])
        self.assertNotIn("GRAND TOTAL", payload["tooltip"])
        self.assertIn("Quotas", payload["tooltip"])
        # Non-clickable hover tooltip omits old bottom footer and multi-period tabs
        self.assertNotIn("tokscale TUI", payload["tooltip"])
        self.assertNotIn("refresh", payload["tooltip"])
        self.assertNotIn("All-time", payload["tooltip"])
        # Snapshot retains all 4 periods and quotas for Design C popover
        self.assertEqual(
            set(payload["snapshot"]["periods"].keys()),
            {"today", "week", "month", "all"},
        )
        self.assertEqual(payload["snapshot"]["quotas"], QUOTAS)
        self.assertFalse(payload["snapshot"]["cached"])
        # Waybar stdout projection contains only Waybar keys
        self.assertEqual(
            set(ai.waybar_output(payload).keys()), {"text", "tooltip", "class"}
        )

    def test_header_and_top_rule_span_widest_line(self):
        tooltip_lines = ai.build_payload(PERIODS, QUOTAS, NOW)["tooltip"].split("\n")
        widths = [ai.visible_width(line) for line in tooltip_lines]
        width = max(widths)
        self.assertEqual(widths[0], width)
        self.assertEqual(widths[1], width)
        self.assertTrue(tooltip_lines[1].startswith(" "))

    def test_warning_and_normal_classes(self):
        q = [{"provider": "P", "metrics": [{"label": "a", "used_percent": 80}]}]
        self.assertEqual(ai.build_payload(PERIODS, q, NOW)["class"], "warning")
        q[0]["metrics"][0]["used_percent"] = 10
        self.assertEqual(ai.build_payload(PERIODS, q, NOW)["class"], "normal")

    def test_stale_header_and_snapshot_flag(self):
        q = [
            {
                "provider": "P",
                "metrics": [{"label": "a", "used_percent": 1}],
                "freshness": {"stale": True},
            }
        ]
        payload = ai.build_payload(PERIODS, q, NOW)
        head = payload["tooltip"].split("\n")[0]
        self.assertIn("(stale)", head)
        self.assertIn(ai.AMBER, head)
        self.assertTrue(payload["snapshot"]["stale"])

    def test_fresh_header_is_dim(self):
        head = ai.build_payload(PERIODS, QUOTAS, NOW)["tooltip"].split("\n")[0]
        self.assertNotIn("(stale)", head)
        self.assertNotIn("(cached)", head)

    def test_only_quotas(self):
        payload = ai.build_payload(None, QUOTAS, NOW)
        self.assertEqual(payload["text"], "󰚩 AI")
        self.assertNotIn("Today", payload["tooltip"])
        self.assertIsNone(payload["snapshot"]["periods"])

    def test_only_ccusage(self):
        payload = ai.build_payload(PERIODS, None, NOW)
        self.assertNotIn("Quotas", payload["tooltip"])
        self.assertEqual(payload["class"], "normal")
        self.assertIsNone(payload["snapshot"]["quotas"])

    def test_unavailable(self):
        self.assertEqual(ai.build_payload(None, None)["class"], "unavailable")

    def test_tokens_only_text(self):
        p = copy.deepcopy(PERIODS)
        p["today"] = {
            "key": "today",
            "label": "Today",
            "short": "TODAY",
            "totalCost": 0.0,
            "totalTokens": 2500,
            "breakdown": {"input": 2500, "output": 0, "cacheRead": 0, "cacheWrite": 0},
            "agents": [],
        }
        self.assertEqual(ai.build_payload(p, None, NOW)["text"], "󰚩 2.5K")


class CachedHeaderTests(unittest.TestCase):
    def test_mark_cached(self):
        payload = ai.build_payload(PERIODS, QUOTAS, NOW)
        marked = ai.mark_cached(payload)
        head, *rest = marked["tooltip"].split("\n")
        self.assertIn(f"updated {payload['updated']} (cached)", head)
        self.assertIn(ai.AMBER, head)
        self.assertEqual(rest, payload["tooltip"].split("\n")[1:])
        self.assertTrue(marked["snapshot"]["cached"])
        self.assertFalse(payload["snapshot"]["cached"])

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
            payload = ai.build_payload(PERIODS, QUOTAS, NOW)
            ai.write_cache(path, payload)
            self.assertEqual(json.loads(path.read_text()), payload)
            self.assertEqual(ai.read_cache(path), payload)


class PopoverLogicTests(unittest.TestCase):
    def test_load_snapshot_and_stamp(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "cache.json"
            self.assertIsNone(pop.load_snapshot(path))
            self.assertEqual(pop.format_stamp(None), ("loading…", False))

            payload = ai.build_payload(PERIODS, QUOTAS, NOW)
            ai.write_cache(path, payload)
            snap = pop.load_snapshot(path)
            self.assertIsNotNone(snap)
            stamp, warn = pop.format_stamp(snap)
            self.assertIn(payload["updated"], stamp)
            self.assertFalse(warn)

            cached_snap = ai.mark_cached(payload)["snapshot"]
            cstamp, cwarn = pop.format_stamp(cached_snap)
            self.assertIn("(cached)", cstamp)
            self.assertTrue(cwarn)

    def test_compute_breakdown_segments(self):
        segs = pop.compute_breakdown_segments(DAY["breakdown"])
        self.assertEqual(len(segs), 4)
        self.assertAlmostEqual(sum(s["fraction"] for s in segs), 1.0)
        self.assertEqual(segs[0]["key"], "cacheRead")
        self.assertEqual(segs[0]["formatted"], "42.0M")
        self.assertEqual(pop.compute_breakdown_segments({}), [])
        self.assertEqual(pop.compute_breakdown_segments(None), [])

    def test_compute_agent_rows(self):
        rows = pop.compute_agent_rows(DAY)
        self.assertEqual([r["agent"] for r in rows], ["claude", "codex"])
        self.assertEqual(rows[0]["color"], ai.BLUE)
        self.assertEqual(rows[1]["color"], ai.TEAL)
        self.assertEqual(rows[0]["tokens"], "38.1M")
        self.assertEqual(rows[0]["cost"], "$9.85")
        self.assertGreater(rows[0]["fraction"], rows[1]["fraction"])

        tiny = {
            "totalCost": 100.0,
            "totalTokens": 1000,
            "agents": [{"agent": "amp", "totalCost": 0.01, "totalTokens": 1}],
        }
        self.assertAlmostEqual(pop.compute_agent_rows(tiny)[0]["fraction"], 0.02)
        self.assertEqual(pop.compute_agent_rows(None), [])

    def test_compute_quota_groups(self):
        groups = pop.compute_quota_groups(QUOTAS, NOW)
        self.assertEqual([g["provider"] for g in groups], ["Claude", "Codex"])
        self.assertEqual(
            [m["label"] for m in groups[0]["metrics"]], ["Session", "Weekly"]
        )
        self.assertEqual([m["label"] for m in groups[1]["metrics"]], ["5h", "Weekly"])
        self.assertEqual(groups[1]["metrics"][1]["color"], "#f7768e")
        self.assertEqual(groups[1]["credits"]["label"], "󰁯 1 reset credit")
        self.assertEqual(groups[1]["credits"]["expires"], "expires Dec 30")
        self.assertEqual(pop.compute_quota_groups(None, NOW), [])

    def test_singleton_lock_toggles_running_instance(self):
        with tempfile.TemporaryDirectory() as tmp:
            lock_file = pathlib.Path(tmp) / "popover.lock"
            helper = (
                "import fcntl, os, sys, time\n"
                "fd = os.open(sys.argv[1], os.O_CREAT | os.O_RDWR, 0o600)\n"
                "fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)\n"
                "os.ftruncate(fd, 0)\n"
                "os.write(fd, f'{os.getpid()}\\n'.encode())\n"
                "os.fsync(fd)\n"
                "print('ready', flush=True)\n"
                "time.sleep(30)\n"
            )
            with subprocess.Popen(
                [sys.executable, "-c", helper, str(lock_file)],
                stdout=subprocess.PIPE,
                text=True,
            ) as proc:
                try:
                    assert proc.stdout is not None
                    self.assertEqual(proc.stdout.readline().strip(), "ready")
                    toggler = pop.SingletonLock(lock_file)
                    self.assertFalse(toggler.try_acquire_or_toggle())
                    rc = proc.wait(timeout=5)
                    self.assertNotEqual(rc, 0)
                finally:
                    if proc.poll() is None:
                        proc.kill()
                        proc.wait(timeout=5)

            fresh = pop.SingletonLock(lock_file)
            self.assertTrue(fresh.try_acquire_or_toggle())
            fresh.release()

    def test_compute_anchor_x(self):
        # Pointer inside bottom Waybar band aligns card left edge near pill start
        self.assertEqual(pop.compute_anchor_x(3070, 2050, 3628, 2079), 3025)
        # Clamped at left and right screen margins
        self.assertEqual(pop.compute_anchor_x(10, 2050, 1920, 1080), 16)
        self.assertEqual(pop.compute_anchor_x(1900, 1060, 1920, 1080), 1920 - 460 - 16)
        # Pointer outside bottom bar band falls back to right margin
        self.assertEqual(pop.compute_anchor_x(500, 300, 1920, 1080), 1920 - 460 - 16)
        self.assertEqual(pop.compute_anchor_x(None, None, 1920, 1080), 1920 - 460 - 16)

    def test_sanitize_child_env_strips_layer_shell_preload(self):
        env = {
            "PATH": "/usr/bin",
            "LD_PRELOAD": "/nix/store/abc-gtk-layer-shell/lib/libgtk-layer-shell.so",
        }
        cleaned = pop.sanitize_child_env(env)
        self.assertNotIn("LD_PRELOAD", cleaned)
        self.assertEqual(cleaned["PATH"], "/usr/bin")

        multi = {
            "LD_PRELOAD": "/nix/store/abc/lib/libgtk-layer-shell.so:/lib/libother.so"
        }
        self.assertEqual(
            pop.sanitize_child_env(multi)["LD_PRELOAD"], "/lib/libother.so"
        )

    def test_parse_args(self):
        args = pop.parse_args(
            [
                "--font",
                "Test Mono",
                "--signal",
                "12",
                "--margin-bottom",
                "72",
                "--margin-right",
                "20",
                "--tab",
                "all",
            ]
        )
        self.assertEqual(args.font, "Test Mono")
        self.assertEqual(args.signal, 12)
        self.assertEqual(args.margin_bottom, 72)
        self.assertEqual(args.margin_right, 20)
        self.assertEqual(args.tab, "all")


if __name__ == "__main__":
    unittest.main()
