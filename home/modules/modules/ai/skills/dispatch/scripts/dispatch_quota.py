"""Tokscale-only quota policy for dispatch --agent auto."""

from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path

POOLS = {"pi": "codex", "codex": "codex", "claude": "claude", "agy": "agy"}
CLAUDE_MODELS = {"Opus", "Sonnet", "Fable"}
AGY_GROUPS = {
    **dict.fromkeys(
        (
            "Gemini Neon",
            "Gemini Carbon",
            "Gemini Helium",
            "Gemini Hydrogen",
            "Orchestrator (Neon)",
            "Orchestrator (Carbon)",
        ),
        "gemini-models",
    ),
    **dict.fromkeys(("Claude Opus 5.5", "Claude Sonnet 5.5"), "claude-and-gpt-models"),
}


def is_percent(value):
    return type(value) in (int, float) and 0 <= value <= 100


@dataclass
class AutoPolicy:
    candidates: list[str]
    mode: str
    minimum: float
    models: dict[str, str]
    state_path: Path

    @classmethod
    def from_config(cls, config, environ):
        raw = config.get("auto_agent", {})
        if not isinstance(raw, dict):
            raise ValueError("auto_agent must be an object.")
        candidates = raw.get("candidates")
        if (
            not isinstance(candidates, list)
            or not candidates
            or any(
                not isinstance(agent, str) or agent not in POOLS for agent in candidates
            )
            or len(set(candidates)) != len(candidates)
        ):
            raise ValueError(
                "auto_agent.candidates must list distinct pi, codex, claude or agy agents."
            )
        mode = raw.get("mode", "shadow")
        if mode not in ("shadow", "enforce"):
            raise ValueError("auto_agent.mode must be shadow or enforce.")
        minimum = raw.get("minimum_remaining_percent", 20)
        if not is_percent(minimum):
            raise ValueError(
                "auto_agent.minimum_remaining_percent must be between 0 and 100."
            )
        models = raw.get("models", {})
        if not isinstance(models, dict) or any(
            not isinstance(model, str)
            or not (
                (agent == "claude" and model in CLAUDE_MODELS)
                or (agent == "agy" and agy_group(model))
            )
            for agent, model in models.items()
        ):
            raise ValueError(
                "auto_agent.models must specify supported Claude or Antigravity models."
            )
        home = Path(environ.get("HOME") or Path.home())
        state = Path(environ.get("XDG_STATE_HOME") or home / ".local/state")
        return cls(candidates, mode, minimum, models, state / "dispatch/rotation.json")

    def rotation(self):
        try:
            data = json.loads(self.state_path.read_text(encoding="utf-8"))
        except (OSError, ValueError, RecursionError):
            return {}
        return data if isinstance(data, dict) else {}

    def record_launch(self, agent):
        pool = POOLS[agent]
        rotation = self.rotation()
        state = {
            p: rotation[p]
            for p in set(POOLS.values()) & rotation.keys()
            if rotation[p] in [a for a in POOLS if POOLS[a] == p]
        }
        state.update({"last_pool": pool, pool: agent})
        self.state_path.parent.mkdir(parents=True, exist_ok=True)
        temp = tempfile.NamedTemporaryFile(
            mode="w", encoding="utf-8", dir=self.state_path.parent, delete=False
        )
        path = Path(temp.name)
        try:
            with temp:
                json.dump(state, temp)
            path.replace(self.state_path)
        finally:
            path.unlink(missing_ok=True)

    def select(self, rows, environ, now):
        pools = list(dict.fromkeys(POOLS[a] for a in self.candidates))
        rotation = self.rotation()
        ordered = after(pools, rotation.get("last_pool"))
        scores = {
            p: quota_score(rows, p, self.models.get(p), environ, now, self.minimum)
            for p in ordered
        }
        eligible = [p for p in ordered if scores[p][0] == "eligible"]
        unknown = [p for p in ordered if scores[p][0] == "unknown"]
        selected = None
        if eligible:
            pool = max(eligible, key=lambda p: scores[p][1])
            reason = "highest_headroom"
        elif unknown:
            pool = unknown[0]
            reason = "unknown_fallback"
        else:
            pool = None
            reason = "all_known_low"
        if pool is not None:
            selected = after(
                [a for a in self.candidates if POOLS[a] == pool], rotation.get(pool)
            )[0]
        return {
            "mode": self.mode,
            "selected": selected,
            "reason": reason,
            "pools": {
                p: {"status": status, "remaining_percent": percent}
                for p, (status, percent) in scores.items()
            },
        }

    def launch_args(self, agent):
        model = self.models.get(agent)
        return (
            ["--model", model.lower() if agent == "claude" else model] if model else []
        )


def after(items, previous):
    if previous not in items:
        return items
    start = items.index(previous) + 1
    return items[start:] + items[:start]


def agy_group(model):
    return AGY_GROUPS.get(re.sub(r" \((Low|Medium|High|Minimal)\)$", "", model))


def read_quota(env):
    try:
        proc = subprocess.run(
            ["tokscale", "usage", "--json", "--no-spinner"],
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=15,
            check=True,
        )
        rows = json.loads(proc.stdout)
    except (OSError, subprocess.SubprocessError, ValueError, RecursionError):
        return []
    return rows if isinstance(rows, list) else []


def fresh_percent(metrics, label, now):
    matches = [m for m in metrics if isinstance(m, dict) and m.get("label") == label]
    if len(matches) != 1:
        return None
    metric = matches[0]
    value = metric.get("remaining_percent")
    reset = metric.get("resets_at")
    if not is_percent(value) or "resets_at" not in metric:
        return None
    if reset is not None:
        if not isinstance(reset, str):
            return None
        try:
            reset_at = datetime.fromisoformat(reset.replace("Z", "+00:00"))
            if reset_at.tzinfo is None or reset_at <= now:
                return None
        except (ValueError, OverflowError):
            return None
    return value


def quota_score(rows, pool, model, environ, now, minimum):
    unknown = ("unknown", None)
    provider, labels = {
        "claude": ("Claude", ["Session", "Weekly"]),
        "codex": ("Codex", ["5h", "Weekly"]),
        "agy": ("Antigravity", ["5h", "weekly"]),
    }[pool]
    matches = [r for r in rows if isinstance(r, dict) and r.get("provider") == provider]
    if pool == "agy":
        group = agy_group(model) if model else None
        if group is None:
            return unknown
        matches = [
            r
            for r in matches
            if isinstance(r.get("account"), dict) and r["account"].get("id") == group
        ]
    if len(matches) != 1:
        return unknown
    row = matches[0]
    freshness = row.get("freshness")
    if "freshness" in row and (
        not isinstance(freshness, dict) or freshness.get("stale") is not False
    ):
        return unknown
    if pool == "codex" and row.get("credential_source") is not None:
        return unknown
    if pool == "claude" and any(
        environ.get(key)
        for key in (
            "ANTHROPIC_API_KEY",
            "ANTHROPIC_AUTH_TOKEN",
            "ANTHROPIC_BASE_URL",
            "CLAUDE_CODE_USE_BEDROCK",
            "CLAUDE_CODE_USE_VERTEX",
            "CLAUDE_CODE_USE_FOUNDRY",
        )
    ):
        return unknown
    metrics = row.get("metrics")
    if not isinstance(metrics, list):
        return unknown
    uncertain_model = False
    if pool == "claude":
        caps = {
            name
            for name in CLAUDE_MODELS
            if any(isinstance(m, dict) and m.get("label") == name for m in metrics)
        }
        if model in caps:
            labels.append(model)
        uncertain_model = model is None and bool(caps)
    values = [fresh_percent(metrics, label, now) for label in labels]
    headroom = min((v for v in values if v is not None), default=None)
    # An incomplete row can prove a low limit, but cannot prove eligibility.
    if headroom is not None and headroom < minimum:
        return "low", headroom
    if None in values or uncertain_model:
        return unknown
    return "eligible", headroom


def observe(policy, env):
    rows = read_quota(env)
    return policy.select(rows, os.environ if env is None else env, datetime.now(UTC))
