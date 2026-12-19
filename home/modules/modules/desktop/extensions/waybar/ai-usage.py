#!/usr/bin/env python3
"""Waybar custom/ai-usage status script combining ccusage and tokscale."""

from __future__ import annotations

import concurrent.futures
import datetime
import html
import json
import os
import pathlib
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


def build_payload(
    ccusage_day: dict[str, Any] | None,
    quotas: list[dict[str, Any]] | None,
) -> dict[str, str]:
    if ccusage_day is None and quotas is None:
        return {
            "text": "󰚩 --",
            "tooltip": "<b>AI Agent Usage</b>\nNo usage data available (ccusage/tokscale unavailable)",
            "class": "unavailable",
        }

    max_used = 0.0
    lines: list[str] = []

    if ccusage_day is not None:
        total_cost = float(ccusage_day.get("totalCost") or 0.0)
        total_tokens = int(ccusage_day.get("totalTokens") or 0)
        if total_cost > 0:
            text = f"󰚩 ${total_cost:.2f}"
        elif total_tokens > 0:
            text = f"󰚩 {format_tokens(total_tokens)}"
        else:
            text = "󰚩 $0.00"

        lines.append("<b>AI Agent Usage (Today)</b>")
        lines.append(
            f"Total: <b>${total_cost:.2f}</b> ({format_tokens(total_tokens)} tokens)"
        )

        agents = ccusage_day.get("agents")
        if isinstance(agents, list) and agents:
            sorted_agents = sorted(
                (a for a in agents if isinstance(a, dict)),
                key=lambda a: (
                    float(a.get("totalCost") or 0.0),
                    int(a.get("totalTokens") or 0),
                ),
                reverse=True,
            )
            for agent in sorted_agents:
                name = html.escape(str(agent.get("agent") or "unknown"))
                cost = float(agent.get("totalCost") or 0.0)
                tokens = int(agent.get("totalTokens") or 0)
                lines.append(f"  {name}: ${cost:.2f} ({format_tokens(tokens)})")
        else:
            lines.append("  No agent activity today")
    else:
        text = "󰚩 AI"

    if quotas:
        if lines:
            lines.append("")
        lines.append("<b>Provider Quotas</b>")
        for entry in quotas:
            provider = str(entry.get("provider") or "Unknown")
            account = (
                entry.get("account") if isinstance(entry.get("account"), dict) else {}
            )
            plan = entry.get("plan")
            suffix = account.get("label") or plan
            header = f"{provider} ({suffix})" if suffix else provider
            metrics = entry.get("metrics")
            if not isinstance(metrics, list) or not metrics:
                continue
            metric_parts: list[str] = []
            for metric in metrics:
                if not isinstance(metric, dict):
                    continue
                label = html.escape(str(metric.get("label") or ""))
                used = float(metric.get("used_percent") or 0.0)
                if used > max_used:
                    max_used = used
                color = pct_color(used)
                metric_parts.append(f'{label} <span color="{color}">{used:.0f}%</span>')
            if metric_parts:
                lines.append(f"  {html.escape(header)}: {' | '.join(metric_parts)}")

    if lines:
        lines.append("")
    lines.append(
        '<span size="small" alpha="70%">Left-click: tokscale TUI | Right-click: refresh</span>'
    )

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
    }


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
            print(json.dumps(cached))
            return 0

    payload = build_payload(ccusage_day, quotas)
    if ccusage_day is not None or quotas is not None:
        write_cache(cpath, payload)

    print(json.dumps(payload))
    return 0


if __name__ == "__main__":
    sys.exit(main())
