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
        return f"{value / 1_000_000_000:.1f}B"
    if value >= 1_000_000:
        return f"{value / 1_000_000:.1f}M"
    if value >= 1_000:
        return f"{value / 1_000:.1f}K"
    return str(int(value))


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


def fetch_ccusage(today: str) -> dict[str, Any] | None:
    binary = shutil.which("ccusage")
    if not binary:
        return None
    data = run_json(
        [binary, "daily", "--json", "--by-agent", "--offline", "--since", today]
    )
    if not isinstance(data, dict):
        return None
    daily = data.get("daily")
    if not isinstance(daily, list):
        return None
    for entry in daily:
        if isinstance(entry, dict) and entry.get("period") == today:
            return entry
    return {"period": today, "totalCost": 0.0, "totalTokens": 0, "agents": []}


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


TODAY_BAR_WIDTH = 18
QUOTA_BAR_WIDTH = 10
RULE_WIDTH = 32
RESET_GAP = 5
DIM = "#565f89"
BLUE = "#7aa2f7"
PURPLE = "#b48ead"
CYAN = "#7dcfff"
AMBER = "#e0af68"


def span(text: str, color: str) -> str:
    return f'<span color="{color}">{text}</span>'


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
        return f"{span(f'{stamp} (cached)', AMBER)}"
    if stale:
        return f"{span(f'{stamp} (stale)', AMBER)}"
    return span(stamp, DIM)


def visible_width(markup: str) -> int:
    return len(html.unescape(re.sub(r"<[^>]+>", "", markup)))


def title_line(header: str, width: int) -> str:
    title = span("<b>\U000f06a9 AI usage</b>", BLUE)
    gap = max(width - visible_width(title) - visible_width(header), 2)
    return f"{title}{' ' * gap}{header}"


def rule(width: int) -> str:
    return " " + span("\u2500" * max(width - 2, 1), "#3b4261") + " "


def render_today(day: dict[str, Any]) -> list[str]:
    total_cost = float(day.get("totalCost") or 0.0)
    total_tokens = int(day.get("totalTokens") or 0)
    agents = [a for a in day.get("agents") or [] if isinstance(a, dict)]
    agents.sort(
        key=lambda a: (
            float(a.get("totalCost") or 0.0),
            int(a.get("totalTokens") or 0),
        ),
        reverse=True,
    )
    total = f"${total_cost:.2f}"
    if not agents:
        gap = max(RULE_WIDTH - 5 - len(total), 1)
        return [
            f"<b>Today</b>{' ' * gap}<b>{total}</b>",
            span("  No agent activity today", DIM),
        ]

    names = [str(a.get("agent") or "unknown") for a in agents]
    costs = [f"${float(a.get('totalCost') or 0.0):.2f}" for a in agents]
    tokens = [format_tokens(int(a.get("totalTokens") or 0)) for a in agents]
    name_w, tok_w = (max(len(col) for col in cols) for cols in (names, tokens))
    cost_w = max(len(total), *(len(c) for c in costs))
    cost_end = 2 + name_w + 2 + TODAY_BAR_WIDTH + 2 + cost_w
    gap = max(cost_end - 5 - len(total), 1)
    lines = [f"<b>Today</b>{' ' * gap}<b>{total}</b>"]
    for name, cost, tok, agent in zip(names, costs, tokens, agents, strict=True):
        share = (
            float(agent.get("totalCost") or 0.0) / total_cost if total_cost > 0 else 0.0
        )
        lines.append(
            f"  {html.escape(name.ljust(name_w))}  {span(bar(share, TODAY_BAR_WIDTH), BLUE)}"
            f"  {cost.rjust(cost_w)}  {tok.rjust(tok_w)}"
        )
    noun = "agent" if len(agents) == 1 else "agents"
    lines.append(
        span(f"  {format_tokens(total_tokens)} tokens \u00b7 {len(agents)} {noun}", DIM)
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
    for entry, metrics in groups:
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
    ccusage_day: dict[str, Any] | None,
    quotas: list[dict[str, Any]] | None,
    now: datetime.datetime | None = None,
) -> dict[str, str]:
    if ccusage_day is None and quotas is None:
        return {
            "text": "\U000f06a9 --",
            "tooltip": "<b>AI Agent Usage</b>\nNo usage data available (ccusage/tokscale unavailable)",
            "class": "unavailable",
        }

    now = now or datetime.datetime.now(datetime.UTC)
    updated = now.astimezone().strftime("%H:%M")
    stale = any(
        isinstance(q.get("freshness"), dict) and bool(q["freshness"].get("stale"))
        for q in quotas or []
    )

    if ccusage_day is not None:
        total_cost = float(ccusage_day.get("totalCost") or 0.0)
        total_tokens = int(ccusage_day.get("totalTokens") or 0)
        if total_cost > 0:
            text = f"\U000f06a9 ${total_cost:.2f}"
        elif total_tokens > 0:
            text = f"\U000f06a9 {format_tokens(total_tokens)}"
        else:
            text = "\U000f06a9 $0.00"
    else:
        text = "\U000f06a9 AI"

    body: list[str] = []
    max_used = 0.0
    if ccusage_day is not None:
        body.extend(render_today(ccusage_day))
    if quotas:
        quota_lines, max_used = render_quotas(quotas, now)
        if quota_lines:
            if ccusage_day is not None:
                body.append("")
            body.append("<b>Quotas</b>")
            body.extend(quota_lines)
    footer = span("\U000f037d tokscale TUI   \U000f037d refresh", DIM).replace(
        "<span", '<span size="small"', 1
    )
    header = render_header(updated, stale=stale)
    width = max(
        [RULE_WIDTH, visible_width(title_line(header, 0))]
        + [visible_width(line) for line in body + [footer]]
    )
    lines = [title_line(header, width), rule(width), *body, rule(width), footer]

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
    }


def mark_cached(payload: dict[str, str]) -> dict[str, str]:
    """Rewrite the header of a cached payload so it reads as cached."""
    head, sep, rest = payload["tooltip"].partition("\n")
    if not sep or "AI usage" not in head:
        return payload
    header = render_header(str(payload.get("updated") or ""), cached=True)
    return {**payload, "tooltip": f"{title_line(header, visible_width(head))}\n{rest}"}


def write_cache(path: pathlib.Path, payload: dict[str, str]) -> None:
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


def read_cache(path: pathlib.Path) -> dict[str, str] | None:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict) and "text" in data and "tooltip" in data:
            return data
    except (OSError, json.JSONDecodeError):
        pass
    return None


def main() -> int:
    today = datetime.date.today().isoformat()
    cpath = cache_path()

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        cc_future = pool.submit(fetch_ccusage, today)
        ts_future = pool.submit(fetch_tokscale_usage)
        ccusage_day = cc_future.result()
        quotas = ts_future.result()

    if ccusage_day is None and quotas is None:
        cached = read_cache(cpath)
        if cached is not None:
            print(json.dumps(mark_cached(cached)))
            return 0

    payload = build_payload(ccusage_day, quotas)
    if ccusage_day is not None or quotas is not None:
        write_cache(cpath, payload)

    print(json.dumps(payload))
    return 0


if __name__ == "__main__":
    sys.exit(main())
