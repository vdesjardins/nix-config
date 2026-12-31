#!/usr/bin/env python3
"""Pure-JSON AI usage collector for Quickshell combining ccusage and tokscale."""

from __future__ import annotations

import argparse
import concurrent.futures
import datetime
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
from typing import Any

AGENT_COLORS: dict[str, str] = {
    "claude": "#7aa2f7",
    "codex": "#73daca",
    "opencode": "#bb9af7",
    "gemini": "#e0af68",
    "antigravity": "#7dcfff",
    "amp": "#ff9e64",
}

BREAKDOWN_ITEMS: tuple[tuple[str, str, str], ...] = (
    ("cacheRead", "cache R", "#7aa2f7"),
    ("cacheWrite", "W", "#bb9af7"),
    ("input", "in", "#7dcfff"),
    ("output", "out", "#9ece6a"),
)


def cache_path() -> pathlib.Path:
    base = os.environ.get("XDG_CACHE_HOME")
    if base:
        return pathlib.Path(base) / "quickshell-ai-usage.json"
    return pathlib.Path.home() / ".cache" / "quickshell-ai-usage.json"


def format_tokens(count: int | float) -> str:
    value = float(count)
    if value >= 1_000_000_000:
        return f"{value / 1_000_000_000:.2f}B"
    if value >= 1_000_000:
        return f"{value / 1_000_000:.1f}M"
    if value >= 1_000:
        return f"{value / 1_000:.1f}K"
    return str(int(value))


def format_cost(amount: int | float) -> str:
    return f"${float(amount):,.2f}"


def agent_color(name: str) -> str:
    return AGENT_COLORS.get(name.lower(), "#7aa2f7")


def severity_for_percent(used: float) -> str:
    if used >= 90.0:
        return "critical"
    if used >= 75.0:
        return "warning"
    return "normal"


def run_json(cmd: list[str], timeout: int = 25) -> Any | None:
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if proc.returncode != 0 or not proc.stdout.strip():
        return None
    try:
        return json.loads(proc.stdout)
    except json.JSONDecodeError:
        return None


def fetch_ccusage_sections() -> dict[str, Any] | None:
    binary = os.environ.get("QUICKSHELL_CCUSAGE_BIN") or shutil.which("ccusage")
    if not binary:
        return None
    data = run_json(
        [
            binary,
            "--sections",
            "daily,weekly,monthly",
            "--json",
            "--by-agent",
            "--offline",
        ]
    )
    if not isinstance(data, dict):
        return None
    if not any(
        isinstance(data.get(key), list) for key in ("daily", "weekly", "monthly")
    ):
        return None
    return data


def fetch_tokscale_usage() -> list[dict[str, Any]] | None:
    binary = os.environ.get("QUICKSHELL_TOKSCALE_BIN") or shutil.which("tokscale")
    if not binary:
        return None
    data = run_json([binary, "usage", "--json", "--no-spinner"])
    if not isinstance(data, list):
        return None
    return [item for item in data if isinstance(item, dict)]


def parse_time(value: Any) -> datetime.datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        parsed = datetime.datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=datetime.UTC)
    return parsed


def format_reset(resets_at: Any, now: datetime.datetime) -> str:
    target = parse_time(resets_at)
    if target is None:
        return ""
    seconds = int((target - now).total_seconds())
    if seconds <= 0:
        return "resets now"
    minutes = seconds // 60
    days, rem = divmod(minutes, 1440)
    hours, mins = divmod(rem, 60)
    if days:
        return f"resets {days}d {hours}h"
    if hours:
        return f"resets {hours}h {mins}m"
    return f"resets {max(mins, 1)}m"


def quota_order(metric: dict[str, Any]) -> tuple[bool, datetime.datetime]:
    """Shortest reset window first, weekly always last."""
    weekly = "week" in str(metric.get("label") or "").lower()
    target = parse_time(metric.get("resets_at")) or datetime.datetime.min.replace(
        tzinfo=datetime.UTC
    )
    return weekly, target


def _extract_breakdown(entry: dict[str, Any]) -> dict[str, int]:
    return {
        "input": max(int(entry.get("inputTokens") or 0), 0),
        "output": max(int(entry.get("outputTokens") or 0), 0),
        "cacheRead": max(int(entry.get("cacheReadTokens") or 0), 0),
        "cacheWrite": max(int(entry.get("cacheCreationTokens") or 0), 0),
    }


def _compute_breakdown_segments(breakdown: dict[str, int]) -> list[dict[str, Any]]:
    values = [max(int(breakdown.get(key) or 0), 0) for key, _, _ in BREAKDOWN_ITEMS]
    total = sum(values)
    if total <= 0:
        return []
    return [
        {
            "key": key,
            "label": label,
            "color": color,
            "value": value,
            "fraction": value / total,
            "formatted": format_tokens(value),
        }
        for (key, label, color), value in zip(BREAKDOWN_ITEMS, values, strict=True)
    ]


def _normalize_agents(
    raw_agents: Any, total_cost: float, total_tokens: int
) -> list[dict[str, Any]]:
    if not isinstance(raw_agents, list):
        return []
    parsed = [
        {
            "agent": str(a.get("agent") or "unknown"),
            "totalCost": float(a.get("totalCost") or 0.0),
            "totalTokens": int(a.get("totalTokens") or 0),
        }
        for a in raw_agents
        if isinstance(a, dict)
    ]
    parsed.sort(
        key=lambda a: (a["totalCost"], a["totalTokens"], a["agent"]),
        reverse=True,
    )
    rows: list[dict[str, Any]] = []
    for item in parsed:
        if total_cost > 0:
            share = item["totalCost"] / total_cost
        elif total_tokens > 0:
            share = item["totalTokens"] / total_tokens
        else:
            share = 0.0
        rows.append(
            {
                "agent": item["agent"],
                "color": agent_color(item["agent"]),
                "totalCost": item["totalCost"],
                "totalTokens": item["totalTokens"],
                "costFormatted": format_cost(item["totalCost"]),
                "tokensFormatted": format_tokens(item["totalTokens"]),
                "share": min(max(share, 0.0), 1.0),
                "sharePercent": f"{round(min(max(share, 0.0), 1.0) * 100)}%",
            }
        )
    return rows


def _normalize_period(
    entry: dict[str, Any] | None, *, key: str, label: str, short: str
) -> dict[str, Any]:
    if not isinstance(entry, dict):
        breakdown = {"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0}
        return {
            "key": key,
            "label": label,
            "short": short,
            "totalCost": 0.0,
            "totalTokens": 0,
            "costFormatted": format_cost(0.0),
            "tokensFormatted": format_tokens(0),
            "breakdown": breakdown,
            "breakdownSegments": [],
            "agents": [],
        }
    total_cost = float(entry.get("totalCost") or 0.0)
    total_tokens = int(entry.get("totalTokens") or 0)
    breakdown = _extract_breakdown(entry)
    return {
        "key": key,
        "label": label,
        "short": short,
        "totalCost": total_cost,
        "totalTokens": total_tokens,
        "costFormatted": format_cost(total_cost),
        "tokensFormatted": format_tokens(total_tokens),
        "breakdown": breakdown,
        "breakdownSegments": _compute_breakdown_segments(breakdown),
        "agents": _normalize_agents(entry.get("agents"), total_cost, total_tokens),
    }


def _find_period_entry(entries: Any, period_id: str) -> dict[str, Any] | None:
    if not isinstance(entries, list):
        return None
    for entry in entries:
        if isinstance(entry, dict) and entry.get("period") == period_id:
            return entry
    return None


def _build_all_time_period(data: dict[str, Any]) -> dict[str, Any]:
    monthly = [e for e in (data.get("monthly") or []) if isinstance(e, dict)]
    source = (
        monthly
        if monthly
        else [e for e in (data.get("daily") or []) if isinstance(e, dict)]
    )

    by_agent: dict[str, dict[str, Any]] = {}
    for entry in source:
        for raw in entry.get("agents") or []:
            if not isinstance(raw, dict):
                continue
            name = str(raw.get("agent") or "unknown")
            acc = by_agent.setdefault(
                name, {"agent": name, "totalCost": 0.0, "totalTokens": 0}
            )
            acc["totalCost"] += float(raw.get("totalCost") or 0.0)
            acc["totalTokens"] += int(raw.get("totalTokens") or 0)

    totals = data.get("totals")
    if isinstance(totals, dict):
        total_cost = float(totals.get("totalCost") or 0.0)
        total_tokens = int(totals.get("totalTokens") or 0)
        breakdown = _extract_breakdown(totals)
    else:
        total_cost = sum(float(e.get("totalCost") or 0.0) for e in source)
        total_tokens = sum(int(e.get("totalTokens") or 0) for e in source)
        breakdown = {
            "input": sum(int(e.get("inputTokens") or 0) for e in source),
            "output": sum(int(e.get("outputTokens") or 0) for e in source),
            "cacheRead": sum(int(e.get("cacheReadTokens") or 0) for e in source),
            "cacheWrite": sum(int(e.get("cacheCreationTokens") or 0) for e in source),
        }

    return {
        "key": "all",
        "label": "All-time",
        "short": "ALL-TIME",
        "totalCost": total_cost,
        "totalTokens": total_tokens,
        "costFormatted": format_cost(total_cost),
        "tokensFormatted": format_tokens(total_tokens),
        "breakdown": breakdown,
        "breakdownSegments": _compute_breakdown_segments(breakdown),
        "agents": _normalize_agents(list(by_agent.values()), total_cost, total_tokens),
    }


def extract_periods(
    data: dict[str, Any], today: datetime.date
) -> dict[str, dict[str, Any]]:
    today_id = today.isoformat()
    week_start_id = (today - datetime.timedelta(days=today.weekday())).isoformat()
    month_id = today.strftime("%Y-%m")

    return {
        "today": _normalize_period(
            _find_period_entry(data.get("daily"), today_id),
            key="today",
            label="Today",
            short="TODAY",
        ),
        "week": _normalize_period(
            _find_period_entry(data.get("weekly"), week_start_id),
            key="week",
            label="This week",
            short="THIS WEEK",
        ),
        "month": _normalize_period(
            _find_period_entry(data.get("monthly"), month_id),
            key="month",
            label="This month",
            short="THIS MONTH",
        ),
        "all": _build_all_time_period(data),
    }


def normalize_quotas(
    quotas: list[dict[str, Any]] | None,
    now: datetime.datetime,
) -> tuple[list[dict[str, Any]], float]:
    if not isinstance(quotas, list):
        return [], 0.0
    groups: list[dict[str, Any]] = []
    max_used = 0.0
    for entry in quotas:
        if not isinstance(entry, dict):
            continue
        raw_metrics = [m for m in entry.get("metrics") or [] if isinstance(m, dict)]
        if not raw_metrics:
            continue
        account = entry.get("account") if isinstance(entry.get("account"), dict) else {}
        plan = str(entry.get("plan") or account.get("label") or "")
        metrics: list[dict[str, Any]] = []
        for metric in sorted(raw_metrics, key=quota_order):
            used = float(metric.get("used_percent") or 0.0)
            max_used = max(max_used, used)
            metrics.append(
                {
                    "label": str(metric.get("label") or ""),
                    "usedPercent": used,
                    "fraction": min(max(used / 100.0, 0.0), 1.0),
                    "severity": severity_for_percent(used),
                    "pctFormatted": f"{used:.0f}%",
                    "resetText": format_reset(metric.get("resets_at"), now),
                }
            )
        credits_info: dict[str, Any] | None = None
        credits = entry.get("reset_credits")
        if isinstance(credits, dict):
            count = int(credits.get("available_count") or 0)
            if count > 0:
                noun = "reset credit" if count == 1 else "reset credits"
                expiries = [
                    t
                    for t in (
                        parse_time(c.get("expires_at"))
                        for c in credits.get("credits") or []
                        if isinstance(c, dict)
                    )
                    if t is not None and t > now
                ]
                expires = ""
                if expiries:
                    earliest = min(expiries).astimezone()
                    expires = f"expires {earliest:%b} {earliest.day}"
                credits_info = {
                    "count": count,
                    "label": f"{count} {noun}",
                    "expires": expires,
                }
        groups.append(
            {
                "provider": str(entry.get("provider") or "Unknown"),
                "plan": plan,
                "metrics": metrics,
                "credits": credits_info,
            }
        )
    return groups, max_used


def build_payload(
    periods: dict[str, dict[str, Any]] | None,
    quotas: list[dict[str, Any]] | None,
    *,
    now: datetime.datetime | None = None,
) -> dict[str, Any]:
    now = now or datetime.datetime.now(datetime.UTC)
    if periods is None and quotas is None:
        return {
            "available": False,
            "text": "--",
            "statusClass": "unavailable",
            "maxUsedPercent": 0.0,
            "updated": "",
            "updatedAt": now.isoformat(),
            "stale": False,
            "cached": False,
            "periods": None,
            "quotas": [],
        }

    today = periods.get("today") if isinstance(periods, dict) else None
    updated = now.astimezone().strftime("%H:%M")
    stale = any(
        isinstance(q.get("freshness"), dict) and bool(q["freshness"].get("stale"))
        for q in quotas or []
    )

    if today is not None:
        total_cost = float(today.get("totalCost") or 0.0)
        total_tokens = int(today.get("totalTokens") or 0)
        if total_cost > 0:
            text = format_cost(total_cost)
        elif total_tokens > 0:
            text = format_tokens(total_tokens)
        else:
            text = "$0.00"
    else:
        text = "AI"

    quota_groups, max_used = normalize_quotas(quotas, now)
    status_class = severity_for_percent(max_used)

    return {
        "available": True,
        "text": text,
        "statusClass": status_class,
        "maxUsedPercent": max_used,
        "updated": updated,
        "updatedAt": now.isoformat(),
        "stale": stale,
        "cached": False,
        "periods": periods,
        "quotas": quota_groups,
    }


def write_cache(path: pathlib.Path, payload: dict[str, Any]) -> None:
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(
            prefix=".quickshell-ai-usage-", dir=str(path.parent)
        )
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump(payload, handle)
            os.replace(tmp_name, path)
        except Exception:
            try:
                os.unlink(tmp_name)
            except OSError:
                pass
    except OSError:
        pass


def read_cache(path: pathlib.Path) -> dict[str, Any] | None:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict) and "available" in data and "text" in data:
            return data
    except (OSError, json.JSONDecodeError):
        pass
    return None


def collect_payload(
    *,
    now: datetime.datetime | None = None,
    cpath: pathlib.Path | None = None,
    cached_only: bool = False,
) -> dict[str, Any]:
    now = now or datetime.datetime.now(datetime.UTC)
    cpath = cpath or cache_path()

    if cached_only:
        cached = read_cache(cpath)
        if cached is not None:
            return {**cached, "cached": True}
        return build_payload(None, None, now=now)

    today = now.astimezone().date()
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        cc_future = pool.submit(fetch_ccusage_sections)
        ts_future = pool.submit(fetch_tokscale_usage)
        sections = cc_future.result()
        quotas = ts_future.result()

    periods = extract_periods(sections, today) if sections is not None else None
    if periods is None and quotas is None:
        cached = read_cache(cpath)
        if cached is not None:
            return {**cached, "cached": True}

    payload = build_payload(periods, quotas, now=now)
    if periods is not None or quotas is not None:
        write_cache(cpath, payload)
    return payload


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Quickshell pure-JSON AI usage collector"
    )
    parser.add_argument("--cached-only", action="store_true")
    parser.add_argument("--cache", type=pathlib.Path, default=None)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    payload = collect_payload(cpath=args.cache, cached_only=args.cached_only)
    print(json.dumps(payload))
    return 0


if __name__ == "__main__":
    sys.exit(main())
