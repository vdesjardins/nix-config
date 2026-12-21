#!/usr/bin/env python3
"""Waybar custom/ai-usage status script combining ccusage and tokscale."""

from __future__ import annotations

import concurrent.futures
import datetime
import html
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
from typing import Any


def cache_path() -> pathlib.Path:
    base = os.environ.get("XDG_CACHE_HOME")
    if base:
        return pathlib.Path(base) / "waybar-ai-usage.json"
    return pathlib.Path.home() / ".cache" / "waybar-ai-usage.json"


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
    binary = shutil.which("ccusage")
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


def _normalize_agents(raw_agents: Any) -> list[dict[str, Any]]:
    if not isinstance(raw_agents, list):
        return []
    agents = [
        {
            "agent": str(a.get("agent") or "unknown"),
            "totalCost": float(a.get("totalCost") or 0.0),
            "totalTokens": int(a.get("totalTokens") or 0),
        }
        for a in raw_agents
        if isinstance(a, dict)
    ]
    agents.sort(
        key=lambda a: (a["totalCost"], a["totalTokens"], a["agent"]),
        reverse=True,
    )
    return agents


def _extract_breakdown(entry: dict[str, Any]) -> dict[str, int]:
    return {
        "input": int(entry.get("inputTokens") or 0),
        "output": int(entry.get("outputTokens") or 0),
        "cacheRead": int(entry.get("cacheReadTokens") or 0),
        "cacheWrite": int(entry.get("cacheCreationTokens") or 0),
    }


def _normalize_period(
    entry: dict[str, Any] | None, *, key: str, label: str, short: str
) -> dict[str, Any]:
    if not isinstance(entry, dict):
        return {
            "key": key,
            "label": label,
            "short": short,
            "totalCost": 0.0,
            "totalTokens": 0,
            "breakdown": {"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0},
            "agents": [],
        }
    return {
        "key": key,
        "label": label,
        "short": short,
        "totalCost": float(entry.get("totalCost") or 0.0),
        "totalTokens": int(entry.get("totalTokens") or 0),
        "breakdown": _extract_breakdown(entry),
        "agents": _normalize_agents(entry.get("agents")),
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

    agents = sorted(
        by_agent.values(),
        key=lambda a: (a["totalCost"], a["totalTokens"], a["agent"]),
        reverse=True,
    )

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
        "breakdown": breakdown,
        "agents": agents,
    }


def extract_periods(
    data: dict[str, Any], today: datetime.date
) -> dict[str, dict[str, Any]]:
    """Extract normalized Today / Week (Monday-start) / Month / All-time rollups."""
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


def fetch_tokscale_usage() -> list[dict[str, Any]] | None:
    binary = shutil.which("tokscale")
    if not binary:
        return None
    data = run_json([binary, "usage", "--json", "--no-spinner"])
    if not isinstance(data, list):
        return None
    return [item for item in data if isinstance(item, dict)]


def pct_color(used: float) -> str:
    if used >= 90.0:
        return "#f7768e"
    if used >= 75.0:
        return "#e0af68"
    return "#9ece6a"


AGENT_BAR_WIDTH = 12
QUOTA_BAR_WIDTH = 10
MIN_TOOLTIP_WIDTH = 46
RESET_GAP = 5
SMALL_GAP = '<span size="x-small"> </span>'

FG = "#c0caf5"
BRIGHT = "#e6ecff"
DIM = "#565f89"
MUTED = "#7882ad"
RULE = "#3b4261"
BLUE = "#7aa2f7"
PURPLE = "#b48ead"
CYAN = "#7dcfff"
GREEN = "#9ece6a"
AMBER = "#e0af68"
RED = "#f7768e"
TEAL = "#73daca"
ORANGE = "#ff9e64"

AGENT_COLORS: dict[str, str] = {
    "claude": BLUE,
    "codex": TEAL,
    "opencode": PURPLE,
    "gemini": AMBER,
    "antigravity": CYAN,
    "amp": ORANGE,
}


def agent_color(name: str) -> str:
    return AGENT_COLORS.get(name.lower(), BLUE)


def span(
    text: str,
    color: str,
    *,
    bg: str | None = None,
    bold: bool = False,
    size: str | None = None,
) -> str:
    attrs = [f'color="{color}"']
    if bg:
        attrs.append(f'background="{bg}"')
    if bold:
        attrs.append('weight="bold"')
    if size:
        attrs.append(f'size="{size}"')
    return f"<span {' '.join(attrs)}>{text}</span>"


def bar(fraction: float, width: int) -> str:
    fraction = min(max(fraction, 0.0), 1.0)
    filled = round(fraction * width)
    if fraction > 0 and filled == 0:
        filled = 1
    return "\u2588" * filled + "\u2591" * (width - filled)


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


def render_header(updated: str, *, cached: bool = False, stale: bool = False) -> str:
    stamp = f"updated {updated}" if updated else "updated"
    if cached:
        return span(f"{stamp} (cached)", AMBER)
    if stale:
        return span(f"{stamp} (stale)", AMBER)
    return span(stamp, DIM)


def visible_width(markup: str) -> int:
    return len(html.unescape(re.sub(r"<[^>]+>", "", markup)))


def title_line(header: str, width: int) -> str:
    title = span("\U000f06a9 AI usage", BLUE, bold=True)
    gap = max(width - visible_width(title) - visible_width(header), 2)
    return f"{title}{' ' * gap}{header}"


def rule(width: int) -> str:
    return " " + span("\u2500" * max(width - 2, 1), RULE) + " "


def render_today(day: dict[str, Any], width: int | None = None) -> list[str]:
    total_cost = float(day.get("totalCost") or 0.0)
    total_tokens = int(day.get("totalTokens") or 0)
    agents = _normalize_agents(day.get("agents"))
    total_cost_str = format_cost(total_cost)
    total_tok_str = format_tokens(total_tokens)
    noun = "agent" if len(agents) == 1 else "agents"
    badge = f"{len(agents)} {noun}" if agents else "idle"
    left_label = f"{span('Today', FG, bold=True)}  {span(badge, DIM)}"

    if not agents:
        summary_right = (
            f"{span(total_cost_str, BRIGHT, bold=True)}  "
            f"{span(total_tok_str, CYAN, bold=True)}"
        )
        row_w = max(
            width or 0,
            MIN_TOOLTIP_WIDTH,
            visible_width(left_label) + 2 + visible_width(summary_right),
        )
        gap = max(row_w - visible_width(left_label) - visible_width(summary_right), 2)
        return [
            f"{left_label}{' ' * gap}{summary_right}",
            SMALL_GAP,
            span("  No agent activity today", DIM),
        ]

    names = [a["agent"] for a in agents]
    costs = [format_cost(a["totalCost"]) for a in agents]
    tokens = [format_tokens(a["totalTokens"]) for a in agents]
    name_w = max(8, *(len(n) for n in names))
    cost_w = max(6, len(total_cost_str), *(len(c) for c in costs))
    tok_w = max(6, len(total_tok_str), *(len(t) for t in tokens))
    pct_w = 4

    header_row = span(
        f"  {'AGENT'.ljust(name_w + 2)}  "
        f"{'SHARE'.ljust(AGENT_BAR_WIDTH + 1 + pct_w)}  "
        f"{'COST'.rjust(cost_w)}  {'TOKENS'.rjust(tok_w)}",
        DIM,
    )
    table_w = visible_width(header_row)
    summary_right = (
        f"{span(total_cost_str.rjust(cost_w), BRIGHT, bold=True)}  "
        f"{span(total_tok_str.rjust(tok_w), CYAN, bold=True)}"
    )
    gap = max(table_w - visible_width(left_label) - visible_width(summary_right), 2)
    lines = [
        f"{left_label}{' ' * gap}{summary_right}",
        SMALL_GAP,
        header_row,
    ]
    for name, cost, tok, agent in zip(names, costs, tokens, agents, strict=True):
        if total_cost > 0:
            share = agent["totalCost"] / total_cost
        elif total_tokens > 0:
            share = agent["totalTokens"] / total_tokens
        else:
            share = 0.0
        pct_str = f"{round(share * 100)}%".rjust(pct_w)
        col = agent_color(name)
        lines.append(
            f"  {span('\u25aa', col)} {html.escape(name.ljust(name_w))}  "
            f"{span(bar(share, AGENT_BAR_WIDTH), col)} {span(pct_str, MUTED)}  "
            f"{span(cost.rjust(cost_w), BRIGHT, bold=True)}  "
            f"{span(tok.rjust(tok_w), CYAN)}"
        )
    return lines


def render_credits(entry: dict[str, Any], now: datetime.datetime) -> str | None:
    credits = entry.get("reset_credits")
    if not isinstance(credits, dict):
        return None
    count = int(credits.get("available_count") or 0)
    if count <= 0:
        return None
    noun = "reset credit" if count == 1 else "reset credits"
    text = span(f"\U000f006f {count} {noun}", CYAN)
    expiries = [
        t
        for t in (
            parse_time(c.get("expires_at"))
            for c in credits.get("credits") or []
            if isinstance(c, dict)
        )
        if t is not None and t > now
    ]
    if expiries:
        earliest = min(expiries).astimezone()
        text += " " + span(f"expires {earliest:%b} {earliest.day}", DIM)
    return f"  {text}"


def quota_order(metric: dict[str, Any]) -> tuple[bool, datetime.datetime]:
    """Sort key: shortest reset window first, weekly always last.

    A window with no reset time is idle (its clock has not started), so it
    sorts as the shortest rather than being guessed from its label.
    """
    weekly = "week" in str(metric.get("label") or "").lower()
    target = parse_time(metric.get("resets_at")) or datetime.datetime.min.replace(
        tzinfo=datetime.UTC
    )
    return weekly, target


def render_quotas(
    quotas: list[dict[str, Any]], now: datetime.datetime
) -> tuple[list[str], float]:
    lines: list[str] = []
    max_used = 0.0
    groups = [
        (entry, [m for m in entry.get("metrics") or [] if isinstance(m, dict)])
        for entry in quotas
    ]
    groups = [(entry, metrics) for entry, metrics in groups if metrics]
    label_w = max(
        (len(str(m.get("label") or "")) for _, metrics in groups for m in metrics),
        default=0,
    )
    for idx, (entry, metrics) in enumerate(groups):
        if idx > 0:
            lines.append(SMALL_GAP)
        account = entry.get("account") if isinstance(entry.get("account"), dict) else {}
        plan = entry.get("plan") or account.get("label")
        provider = span(html.escape(str(entry.get("provider") or "Unknown")), PURPLE)
        lines.append(
            f"{provider} {span(html.escape(str(plan)), DIM)}" if plan else provider
        )
        for metric in sorted(metrics, key=quota_order):
            label = str(metric.get("label") or "")
            used = float(metric.get("used_percent") or 0.0)
            max_used = max(max_used, used)
            color = pct_color(used)
            reset = format_reset(metric.get("resets_at"), now)
            row = (
                f"  {html.escape(label.ljust(label_w))} "
                f"{span(bar(used / 100.0, QUOTA_BAR_WIDTH), color)}  "
                f"{span(f'{used:.0f}%'.rjust(4), color)}"
            )
            if reset:
                row += f"{' ' * RESET_GAP}{span(reset, DIM)}"
            lines.append(row)
        credits = render_credits(entry, now)
        if credits:
            lines.append(credits)
    return lines, max_used


def build_payload(
    periods: dict[str, dict[str, Any]] | None,
    quotas: list[dict[str, Any]] | None,
    now: datetime.datetime | None = None,
) -> dict[str, Any]:
    now = now or datetime.datetime.now(datetime.UTC)
    if periods is None and quotas is None:
        return {
            "text": "\U000f06a9 --",
            "tooltip": (
                "<b>AI Agent Usage</b>\n"
                "No usage data available (ccusage/tokscale unavailable)"
            ),
            "class": "unavailable",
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
            text = f"\U000f06a9 {format_cost(total_cost)}"
        elif total_tokens > 0:
            text = f"\U000f06a9 {format_tokens(total_tokens)}"
        else:
            text = "\U000f06a9 $0.00"
    else:
        text = "\U000f06a9 AI"

    today_lines = render_today(today) if today is not None else []
    quota_lines: list[str] = []
    max_used = 0.0
    if quotas:
        quota_lines, max_used = render_quotas(quotas, now)

    header = render_header(updated, stale=stale)
    measure_lines = [title_line(header, 0), *today_lines, *quota_lines]
    width = max([MIN_TOOLTIP_WIDTH] + [visible_width(line) for line in measure_lines])

    if today is not None and not _normalize_agents(today.get("agents")):
        today_lines = render_today(today, width=width)

    body: list[str] = []
    if today_lines:
        body.extend(today_lines)
    if quota_lines:
        if today_lines:
            body.append("")
        body.append(span("Quotas", FG, bold=True))
        body.append(SMALL_GAP)
        body.extend(quota_lines)

    lines = [title_line(header, width), rule(width), *body]

    if max_used >= 90.0:
        css_class = "critical"
    elif max_used >= 75.0:
        css_class = "warning"
    else:
        css_class = "normal"

    return {
        "text": text,
        "tooltip": "\n".join(lines),
        "class": css_class,
        "updated": updated,
        "snapshot": {
            "updated": updated,
            "updated_at": now.isoformat(),
            "stale": stale,
            "cached": False,
            "periods": periods,
            "quotas": quotas,
        },
    }


def waybar_output(payload: dict[str, Any]) -> dict[str, str]:
    return {
        "text": str(payload.get("text") or ""),
        "tooltip": str(payload.get("tooltip") or ""),
        "class": str(payload.get("class") or ""),
    }


def mark_cached(payload: dict[str, Any]) -> dict[str, Any]:
    """Rewrite the header of a cached payload so it reads as cached."""
    head, sep, rest = str(payload.get("tooltip") or "").partition("\n")
    result = dict(payload)
    if isinstance(payload.get("snapshot"), dict):
        result["snapshot"] = {**payload["snapshot"], "cached": True}
    if not sep or "AI usage" not in head:
        return result
    header = render_header(str(payload.get("updated") or ""), cached=True)
    result["tooltip"] = f"{title_line(header, visible_width(head))}\n{rest}"
    return result


def write_cache(path: pathlib.Path, payload: dict[str, Any]) -> None:
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(
            prefix=".waybar-ai-usage-", dir=str(path.parent)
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
        if isinstance(data, dict) and "text" in data and "tooltip" in data:
            return data
    except (OSError, json.JSONDecodeError):
        pass
    return None


def collect_payload(
    *,
    now: datetime.datetime | None = None,
    cpath: pathlib.Path | None = None,
) -> tuple[dict[str, Any], bool]:
    now = now or datetime.datetime.now(datetime.UTC)
    today = now.astimezone().date()
    cpath = cpath or cache_path()

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        cc_future = pool.submit(fetch_ccusage_sections)
        ts_future = pool.submit(fetch_tokscale_usage)
        sections = cc_future.result()
        quotas = ts_future.result()

    periods = extract_periods(sections, today) if sections is not None else None
    if periods is None and quotas is None:
        cached = read_cache(cpath)
        if cached is not None:
            return mark_cached(cached), True

    payload = build_payload(periods, quotas, now=now)
    if periods is not None or quotas is not None:
        write_cache(cpath, payload)
    return payload, False


def main() -> int:
    payload, _ = collect_payload()
    print(json.dumps(waybar_output(payload)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
