#!/usr/bin/env python3
"""Interactive GTK3 + gtk-layer-shell popover for Waybar custom/ai-usage."""

from __future__ import annotations

import argparse
import datetime
import fcntl
import html
import importlib.util
import math
import os
import pathlib
import shlex
import signal
import subprocess
import sys
import tempfile
import threading
import time
from typing import Any

PERIOD_TABS: tuple[tuple[str, str], ...] = (
    ("today", "Today"),
    ("week", "Week"),
    ("month", "Month"),
    ("all", "All-time"),
)

BREAKDOWN_ITEMS: tuple[tuple[str, str, str], ...] = (
    ("cacheRead", "cache R", "#7aa2f7"),
    ("cacheWrite", "W", "#b48ead"),
    ("input", "in", "#7dcfff"),
    ("output", "out", "#9ece6a"),
)


def _load_ai_usage():
    env_path = os.environ.get("AI_USAGE_SCRIPT")
    script = (
        pathlib.Path(env_path)
        if env_path
        else pathlib.Path(__file__).resolve().with_name("ai-usage.py")
    )
    spec = importlib.util.spec_from_file_location("waybar_ai_usage", script)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"Could not load {script}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


ai = _load_ai_usage()


def default_lock_path() -> pathlib.Path:
    runtime = os.environ.get("XDG_RUNTIME_DIR")
    base = pathlib.Path(runtime) if runtime else pathlib.Path(tempfile.gettempdir())
    return base / "waybar-ai-usage-popover.lock"


class SingletonLock:
    """Flock-backed singleton lock that toggles an already-open popover closed."""

    def __init__(self, path: pathlib.Path) -> None:
        self.path = path
        self._fd: int | None = None

    def try_acquire_or_toggle(self) -> bool:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            pid = self._read_pid_with_retry(fd)
            os.close(fd)
            if pid is not None and pid != os.getpid():
                try:
                    os.kill(pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
            return False

        os.ftruncate(fd, 0)
        os.lseek(fd, 0, os.SEEK_SET)
        os.write(fd, f"{os.getpid()}\n".encode("ascii"))
        os.fsync(fd)
        self._fd = fd
        return True

    @staticmethod
    def _read_pid_with_retry(fd: int) -> int | None:
        for _ in range(5):
            os.lseek(fd, 0, os.SEEK_SET)
            raw = os.read(fd, 64).decode("ascii", errors="ignore").strip()
            if raw.isdigit():
                return int(raw)
            time.sleep(0.02)
        return None

    def release(self) -> None:
        if self._fd is not None:
            try:
                fcntl.flock(self._fd, fcntl.LOCK_UN)
            except OSError:
                pass
            try:
                os.close(self._fd)
            except OSError:
                pass
            self._fd = None


CARD_WIDTH = 460
ANCHOR_POINTER_OFFSET = 45
EDGE_MARGIN = 16


def compute_anchor_x(
    pointer_x: float | None,
    pointer_y: float | None,
    win_width: int,
    win_height: int,
    *,
    card_width: int = CARD_WIDTH,
    fallback_margin_right: int = EDGE_MARGIN,
    bar_band_height: int = 100,
    pointer_offset: int = ANCHOR_POINTER_OFFSET,
    edge_margin: int = EDGE_MARGIN,
) -> int:
    """Compute left margin so the popover aligns with the clicked Waybar module.

    When pointer coordinates arrive from the bottom Waybar band, align the
    popover's left edge near the start of the clicked pill, clamped inside the
    output. Otherwise fall back to right-edge anchoring.
    """
    max_x = max(win_width - card_width - edge_margin, 0)
    if (
        pointer_x is not None
        and pointer_y is not None
        and pointer_y >= win_height - bar_band_height
    ):
        desired = int(round(pointer_x)) - pointer_offset
        return max(edge_margin, min(desired, max_x))
    return max(win_width - card_width - fallback_margin_right, 0)


def parse_hex_color(value: str) -> tuple[float, float, float]:
    hex_str = value.lstrip("#")
    if len(hex_str) != 6:
        return (0.48, 0.64, 0.97)
    return (
        int(hex_str[0:2], 16) / 255.0,
        int(hex_str[2:4], 16) / 255.0,
        int(hex_str[4:6], 16) / 255.0,
    )


def load_snapshot(cache_file: pathlib.Path) -> dict[str, Any] | None:
    payload = ai.read_cache(cache_file)
    if not isinstance(payload, dict):
        return None
    snapshot = payload.get("snapshot")
    if isinstance(snapshot, dict):
        return snapshot
    return None


def format_stamp(snapshot: dict[str, Any] | None) -> tuple[str, bool]:
    if snapshot is None:
        return "loading\u2026", False
    updated = str(snapshot.get("updated") or "")
    stamp = f"updated {updated}" if updated else "updated"
    if snapshot.get("cached"):
        return f"{stamp} (cached)", True
    if snapshot.get("stale"):
        return f"{stamp} (stale)", True
    return stamp, False


def compute_breakdown_segments(
    breakdown: dict[str, Any] | None,
) -> list[dict[str, Any]]:
    if not isinstance(breakdown, dict):
        return []
    values = [max(int(breakdown.get(key) or 0), 0) for key, _, _ in BREAKDOWN_ITEMS]
    total = sum(values)
    if total <= 0:
        return []
    segments: list[dict[str, Any]] = []
    for (key, label, color), value in zip(BREAKDOWN_ITEMS, values, strict=True):
        segments.append(
            {
                "key": key,
                "label": label,
                "color": color,
                "value": value,
                "fraction": value / total,
                "formatted": ai.format_tokens(value),
            }
        )
    return segments


def compute_agent_rows(period: dict[str, Any] | None) -> list[dict[str, Any]]:
    if not isinstance(period, dict):
        return []
    total_cost = float(period.get("totalCost") or 0.0)
    total_tokens = int(period.get("totalTokens") or 0)
    agents = period.get("agents")
    if not isinstance(agents, list):
        return []
    rows: list[dict[str, Any]] = []
    for raw in agents:
        if not isinstance(raw, dict):
            continue
        name = str(raw.get("agent") or "unknown")
        cost = float(raw.get("totalCost") or 0.0)
        tokens = int(raw.get("totalTokens") or 0)
        if total_cost > 0:
            share = cost / total_cost
        elif total_tokens > 0:
            share = tokens / total_tokens
        else:
            share = 0.0
        rows.append(
            {
                "agent": name,
                "color": ai.agent_color(name),
                "fraction": max(min(share, 1.0), 0.02) if share > 0 else 0.0,
                "tokens": ai.format_tokens(tokens),
                "cost": ai.format_cost(cost),
            }
        )
    return rows


def compute_quota_groups(
    quotas: list[dict[str, Any]] | None,
    now: datetime.datetime | None = None,
) -> list[dict[str, Any]]:
    if not isinstance(quotas, list):
        return []
    now = now or datetime.datetime.now(datetime.UTC)
    result: list[dict[str, Any]] = []
    for entry in quotas:
        if not isinstance(entry, dict):
            continue
        raw_metrics = [m for m in entry.get("metrics") or [] if isinstance(m, dict)]
        if not raw_metrics:
            continue
        account = entry.get("account") if isinstance(entry.get("account"), dict) else {}
        plan = str(entry.get("plan") or account.get("label") or "")
        metrics: list[dict[str, Any]] = []
        for metric in sorted(raw_metrics, key=ai.quota_order):
            used = float(metric.get("used_percent") or 0.0)
            metrics.append(
                {
                    "label": str(metric.get("label") or ""),
                    "used": used,
                    "fraction": min(max(used / 100.0, 0.0), 1.0),
                    "color": ai.pct_color(used),
                    "pct": f"{used:.0f}%",
                    "reset": ai.format_reset(metric.get("resets_at"), now),
                }
            )
        credits_info: dict[str, str] | None = None
        credits = entry.get("reset_credits")
        if isinstance(credits, dict):
            count = int(credits.get("available_count") or 0)
            if count > 0:
                noun = "reset credit" if count == 1 else "reset credits"
                expiries = [
                    t
                    for t in (
                        ai.parse_time(c.get("expires_at"))
                        for c in credits.get("credits") or []
                        if isinstance(c, dict)
                    )
                    if t is not None and t > now
                ]
                expiry_str = ""
                if expiries:
                    earliest = min(expiries).astimezone()
                    expiry_str = f"expires {earliest:%b} {earliest.day}"
                credits_info = {
                    "label": f"\U000f006f {count} {noun}",
                    "expires": expiry_str,
                }
        result.append(
            {
                "provider": str(entry.get("provider") or "Unknown"),
                "plan": plan,
                "metrics": metrics,
                "credits": credits_info,
            }
        )
    return result


def sanitize_child_env(env: dict[str, str] | None = None) -> dict[str, str]:
    """Return an environment with gtk-layer-shell removed from LD_PRELOAD.

    Child processes such as Ghostty (GTK4) abort if they inherit GTK3's
    libgtk-layer-shell.so via LD_PRELOAD.
    """
    cleaned = dict(os.environ if env is None else env)
    preload = cleaned.get("LD_PRELOAD")
    if preload:
        parts = [
            entry
            for entry in preload.replace(":", " ").split()
            if "libgtk-layer-shell" not in entry
        ]
        if parts:
            cleaned["LD_PRELOAD"] = ":".join(parts)
        else:
            cleaned.pop("LD_PRELOAD", None)
    return cleaned


def launch_tokscale(cmd: str) -> bool:
    args = shlex.split(cmd)
    if not args:
        return False
    try:
        subprocess.Popen(
            args,
            env=sanitize_child_env(),
            start_new_session=True,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return True
    except OSError:
        return False


def signal_waybar(pkill_bin: str, signal_num: int) -> None:
    try:
        subprocess.run(
            [pkill_bin, f"-RTMIN+{signal_num}", "waybar"],
            env=sanitize_child_env(),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=2,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        pass


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    default_css = pathlib.Path(__file__).resolve().with_name("ai-usage-popover.css")
    parser = argparse.ArgumentParser(description="Waybar AI usage layer-shell popover")
    parser.add_argument("--css", type=pathlib.Path, default=default_css)
    parser.add_argument("--font", default="mononoki Nerd Font")
    parser.add_argument("--signal", type=int, default=10)
    parser.add_argument(
        "--tokscale-cmd",
        default="ghostty --class=org.my.tokscale -e tokscale tui",
    )
    parser.add_argument("--pkill", default="pkill")
    parser.add_argument("--cache", type=pathlib.Path, default=None)
    parser.add_argument("--lock-file", type=pathlib.Path, default=None)
    parser.add_argument("--margin-bottom", type=int, default=68)
    parser.add_argument("--margin-right", type=int, default=16)
    parser.add_argument(
        "--tab",
        choices=[key for key, _ in PERIOD_TABS],
        default="today",
    )
    parser.add_argument("--no-fetch", action="store_true")
    return parser.parse_args(argv)


def _run_gui(args: argparse.Namespace) -> int:
    import gi

    gi.require_version("Gtk", "3.0")
    gi.require_version("Gdk", "3.0")
    gi.require_version("GtkLayerShell", "0.1")
    from gi.repository import Gdk, GLib, GLibUnix, Gtk, GtkLayerShell, Pango

    class SegmentBar(Gtk.DrawingArea):
        """Crisp Cairo-rendered rounded horizontal bar supporting 1..N segments."""

        def __init__(
            self,
            segments: list[tuple[float, str]],
            *,
            height: int = 7,
            track_color: str = "#1a1b26",
            gap_px: float = 1.0,
        ) -> None:
            super().__init__()
            self._segments = segments
            self._track = parse_hex_color(track_color)
            self._gap = gap_px
            self.set_size_request(-1, height)
            self.set_hexpand(True)
            self.set_valign(Gtk.Align.CENTER)
            self.connect("draw", self._on_draw)

        @staticmethod
        def _rounded_rect(cr: Any, x: float, y: float, w: float, h: float, r: float):
            r = min(r, w / 2.0, h / 2.0)
            cr.new_sub_path()
            cr.arc(x + w - r, y + r, r, -math.pi / 2, 0)
            cr.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
            cr.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
            cr.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
            cr.close_path()

        def _on_draw(self, _widget: Gtk.Widget, cr: Any) -> bool:
            alloc = self.get_allocation()
            w = float(alloc.width)
            h = float(alloc.height)
            if w <= 0 or h <= 0:
                return False

            radius = h / 2.0
            self._rounded_rect(cr, 0, 0, w, h, radius)
            cr.clip()

            cr.set_source_rgb(*self._track)
            cr.rectangle(0, 0, w, h)
            cr.fill()

            active = [(frac, col) for frac, col in self._segments if frac > 0]
            if not active:
                return False

            if len(active) == 1:
                frac, col = active[0]
                fill_w = max(min(frac, 1.0) * w, 0.0)
                if fill_w > 0:
                    cr.set_source_rgb(*parse_hex_color(col))
                    self._rounded_rect(cr, 0, 0, fill_w, h, radius)
                    cr.fill()
                return False

            total_gap = self._gap * (len(active) - 1)
            usable = max(w - total_gap, 1.0)
            cursor = 0.0
            for idx, (frac, col) in enumerate(active):
                seg_w = (
                    (w - cursor) if idx == len(active) - 1 else max(frac * usable, 1.0)
                )
                cr.set_source_rgb(*parse_hex_color(col))
                cr.rectangle(cursor, 0, seg_w, h)
                cr.fill()
                cursor += seg_w + self._gap
            return False

    class UsagePopover:
        def __init__(self, cfg: argparse.Namespace) -> None:
            self.cfg = cfg
            self.cache_file = cfg.cache or ai.cache_path()
            self.active_tab = cfg.tab
            self.snapshot = load_snapshot(self.cache_file)
            self._closing = False
            self._mapped = False
            self._positioned = False
            self._pending_pointer: tuple[float, float] | None = None
            self._refreshing = False

            self._load_css()
            self.window = self._build_window()
            self._tab_buttons: dict[str, Gtk.Button] = {}
            self._build_layout()
            self._render()

            if self.snapshot is None and not self.cfg.no_fetch:
                self._start_refresh(signal_bar=False)

        def _load_css(self) -> None:
            screen = Gdk.Screen.get_default()
            if screen is None:
                return
            if self.cfg.css.is_file():
                provider = Gtk.CssProvider()
                provider.load_from_path(str(self.cfg.css))
                Gtk.StyleContext.add_provider_for_screen(
                    screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
                )
            if self.cfg.font:
                safe_font = self.cfg.font.replace("\\", "\\\\").replace('"', '\\"')
                font_css = Gtk.CssProvider()
                font_css.load_from_data(
                    f'.lp-card, .lp-card * {{ font-family: "{safe_font}", "mononoki Nerd Font", monospace; }}'.encode()
                )
                Gtk.StyleContext.add_provider_for_screen(
                    screen, font_css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1
                )

        def _build_window(self) -> Gtk.Window:
            win = Gtk.Window(type=Gtk.WindowType.TOPLEVEL)
            win.set_decorated(False)
            win.set_app_paintable(True)
            win.get_style_context().add_class("ai-usage-backdrop")
            screen = win.get_screen()
            visual = screen.get_rgba_visual() if screen is not None else None
            if visual is not None:
                win.set_visual(visual)

            # Fullscreen transparent overlay captures outside clicks (including
            # re-clicking the Waybar pill) without focus-out/on-click re-open races.
            GtkLayerShell.init_for_window(win)
            GtkLayerShell.set_namespace(win, "waybar-ai-usage")
            GtkLayerShell.set_layer(win, GtkLayerShell.Layer.OVERLAY)
            GtkLayerShell.set_exclusive_zone(win, -1)
            for edge in (
                GtkLayerShell.Edge.TOP,
                GtkLayerShell.Edge.BOTTOM,
                GtkLayerShell.Edge.LEFT,
                GtkLayerShell.Edge.RIGHT,
            ):
                GtkLayerShell.set_anchor(win, edge, True)
            GtkLayerShell.set_keyboard_mode(win, GtkLayerShell.KeyboardMode.EXCLUSIVE)

            win.add_events(
                Gdk.EventMask.BUTTON_PRESS_MASK
                | Gdk.EventMask.KEY_PRESS_MASK
                | Gdk.EventMask.FOCUS_CHANGE_MASK
                | Gdk.EventMask.ENTER_NOTIFY_MASK
                | Gdk.EventMask.POINTER_MOTION_MASK
            )
            win.connect("map-event", self._on_map)
            win.connect("size-allocate", self._on_size_allocate)
            win.connect("enter-notify-event", self._on_pointer_anchor)
            win.connect("motion-notify-event", self._on_pointer_anchor)
            win.connect("button-press-event", self._on_button_press)
            win.connect("key-press-event", self._on_key_press)
            win.connect("focus-out-event", self._on_focus_out)
            win.connect("delete-event", lambda *_: self.dismiss() or True)
            return win

        def _build_layout(self) -> None:
            backdrop = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
            backdrop.set_hexpand(True)
            backdrop.set_vexpand(True)
            self.window.add(backdrop)

            self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
            self.card.get_style_context().add_class("lp-card")
            self.card.set_halign(Gtk.Align.START)
            self.card.set_valign(Gtk.Align.END)
            self.card.set_hexpand(True)
            self.card.set_vexpand(True)
            self.card.set_margin_bottom(self.cfg.margin_bottom)
            self.card.set_size_request(CARD_WIDTH, -1)
            self.card.set_opacity(0.0)
            backdrop.pack_start(self.card, True, True, 0)

            # Header
            header = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            header.get_style_context().add_class("lp-header")
            title = Gtk.Label(label="\U000f06a9  AI Usage")
            title.get_style_context().add_class("lp-title")
            title.set_halign(Gtk.Align.START)
            self.stamp_label = Gtk.Label()
            self.stamp_label.get_style_context().add_class("lp-stamp")
            self.stamp_label.set_halign(Gtk.Align.END)
            header.pack_start(title, True, True, 0)
            header.pack_end(self.stamp_label, False, False, 0)
            self.card.pack_start(header, False, False, 0)

            # Period Tabs
            tabs = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
            tabs.set_homogeneous(True)
            tabs.get_style_context().add_class("lp-tabs")
            for key, label in PERIOD_TABS:
                btn = Gtk.Button(label=label)
                btn.get_style_context().add_class("lp-tab")
                btn.set_can_focus(False)
                btn.connect("clicked", self._on_tab_clicked, key)
                tabs.pack_start(btn, True, True, 0)
                self._tab_buttons[key] = btn
            self.card.pack_start(tabs, False, False, 0)

            # Body container
            body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
            body.get_style_context().add_class("lp-body")
            self.card.pack_start(body, True, True, 0)

            # Hero KPI card
            self.hero_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
            self.hero_box.get_style_context().add_class("lp-hero")
            body.pack_start(self.hero_box, False, False, 0)

            # By Agent section
            self.agent_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
            self.agent_box.get_style_context().add_class("lp-section")
            body.pack_start(self.agent_box, False, False, 0)

            # Provider Quotas section
            self.quota_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
            self.quota_box.get_style_context().add_class("lp-section")
            body.pack_start(self.quota_box, False, False, 0)

            # Footer actions
            footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            footer.get_style_context().add_class("lp-footer")

            self.tui_btn = Gtk.Button(label="\U000f018d tokscale TUI")
            self.tui_btn.get_style_context().add_class("lp-action-btn")
            self.tui_btn.set_can_focus(False)
            self.tui_btn.connect("clicked", self._on_tokscale_clicked)

            self.refresh_btn = Gtk.Button(label="\U000f0450 Refresh")
            self.refresh_btn.get_style_context().add_class("lp-action-btn")
            self.refresh_btn.set_can_focus(False)
            self.refresh_btn.connect("clicked", self._on_refresh_clicked)

            footer.pack_start(self.tui_btn, False, False, 0)
            footer.pack_end(self.refresh_btn, False, False, 0)
            self.card.pack_start(footer, False, False, 0)

        @staticmethod
        def _clear_box(box: Gtk.Box) -> None:
            for child in list(box.get_children()):
                box.remove(child)

        def _render(self) -> None:
            stamp, is_warn = format_stamp(self.snapshot)
            self.stamp_label.set_text(stamp)
            ctx = self.stamp_label.get_style_context()
            if is_warn:
                ctx.add_class("warn")
            else:
                ctx.remove_class("warn")

            for key, btn in self._tab_buttons.items():
                bctx = btn.get_style_context()
                if key == self.active_tab:
                    bctx.add_class("active")
                else:
                    bctx.remove_class("active")

            periods = (
                self.snapshot.get("periods")
                if isinstance(self.snapshot, dict)
                else None
            )
            period = periods.get(self.active_tab) if isinstance(periods, dict) else None
            quotas = (
                self.snapshot.get("quotas") if isinstance(self.snapshot, dict) else None
            )

            self._render_hero(period, periods is not None)
            self._render_agents(period, periods is not None)
            self._render_quotas(quotas)
            self.card.show_all()
            self.window.queue_resize()

        def _render_hero(
            self, period: dict[str, Any] | None, has_periods: bool
        ) -> None:
            self._clear_box(self.hero_box)
            top = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            top.set_margin_bottom(6)

            if period is not None:
                short = str(period.get("short") or self.active_tab.upper())
                agents = period.get("agents") or []
                count = len(agents) if isinstance(agents, list) else 0
                noun = "agent" if count == 1 else "agents"
                pill_text = f"{count} {noun}" if count > 0 else "no activity"
                cost_text = ai.format_cost(float(period.get("totalCost") or 0.0))
                tok_val = int(period.get("totalTokens") or 0)
                tok_text = ai.format_tokens(tok_val)
                cost_sub = "Estimated USD spend"
                tok_sub = "Total tokens"
            else:
                short = dict(PERIOD_TABS).get(self.active_tab, "TODAY").upper()
                pill_text = "loading" if self._refreshing else "unavailable"
                cost_text = "--"
                tok_text = "--"
                cost_sub = (
                    "Fetching ccusage\u2026"
                    if self._refreshing
                    else "ccusage unavailable"
                )
                tok_sub = "Total tokens"
                tok_val = 0

            lbl = Gtk.Label(label=short)
            lbl.get_style_context().add_class("lp-hero-label")
            lbl.set_halign(Gtk.Align.START)
            lbl.set_xalign(0.0)
            pill = Gtk.Label(label=pill_text)
            pill.get_style_context().add_class("lp-hero-pill")
            pill.set_halign(Gtk.Align.END)
            top.pack_start(lbl, True, True, 0)
            top.pack_end(pill, False, False, 0)
            self.hero_box.pack_start(top, False, False, 0)

            kpis = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
            kpis.set_homogeneous(True)

            left = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
            cost_lbl = Gtk.Label(label=cost_text)
            cost_lbl.get_style_context().add_class("lp-kpi-cost")
            cost_lbl.set_halign(Gtk.Align.START)
            cost_sub_lbl = Gtk.Label(label=cost_sub)
            cost_sub_lbl.get_style_context().add_class("lp-kpi-sub")
            cost_sub_lbl.set_halign(Gtk.Align.START)
            left.pack_start(cost_lbl, False, False, 0)
            left.pack_start(cost_sub_lbl, False, False, 0)

            right = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
            tok_lbl = Gtk.Label(label=tok_text)
            tok_lbl.get_style_context().add_class("lp-kpi-tokens")
            tok_lbl.set_halign(Gtk.Align.END)
            tok_sub_lbl = Gtk.Label(label=tok_sub)
            tok_sub_lbl.get_style_context().add_class("lp-kpi-sub")
            tok_sub_lbl.set_halign(Gtk.Align.END)
            right.pack_start(tok_lbl, False, False, 0)
            right.pack_start(tok_sub_lbl, False, False, 0)

            kpis.pack_start(left, True, True, 0)
            kpis.pack_start(right, True, True, 0)
            self.hero_box.pack_start(kpis, False, False, 0)

            segments = (
                compute_breakdown_segments(period.get("breakdown"))
                if has_periods and period is not None and tok_val > 0
                else []
            )
            if segments:
                comp = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=5)
                comp.get_style_context().add_class("lp-comp-wrap")
                bar_widget = SegmentBar(
                    [(s["fraction"], s["color"]) for s in segments],
                    height=6,
                    track_color="#16161e",
                    gap_px=1.0,
                )
                comp.pack_start(bar_widget, False, False, 0)

                legend = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
                for idx, seg in enumerate(segments):
                    item = Gtk.Label()
                    item.get_style_context().add_class("lp-comp-legend")
                    item.set_markup(
                        f'<span color="{seg["color"]}">\u25cf</span> '
                        f"{html.escape(seg['label'])} {html.escape(seg['formatted'])}"
                    )
                    if idx == 0:
                        item.set_halign(Gtk.Align.START)
                    elif idx == len(segments) - 1:
                        item.set_halign(Gtk.Align.END)
                    else:
                        item.set_halign(Gtk.Align.CENTER)
                    legend.pack_start(item, True, True, 0)
                comp.pack_start(legend, False, False, 0)
                self.hero_box.pack_start(comp, False, False, 0)

        def _render_agents(
            self, period: dict[str, Any] | None, has_periods: bool
        ) -> None:
            self._clear_box(self.agent_box)
            period_label = (
                str(period.get("label") or "")
                if period is not None
                else dict(PERIOD_TABS).get(self.active_tab, "Today")
            )
            head_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            head_row.get_style_context().add_class("lp-sec-head-row")
            head = Gtk.Label(label=f"By Agent ({period_label})")
            head.get_style_context().add_class("lp-sec-head")
            head.set_halign(Gtk.Align.START)
            head.set_xalign(0.0)
            head_row.pack_start(head, True, True, 0)
            self.agent_box.pack_start(head_row, False, False, 0)

            rows = compute_agent_rows(period)
            if not rows:
                msg = (
                    "Loading usage data\u2026"
                    if self._refreshing and not has_periods
                    else (
                        "No agent activity in this period."
                        if has_periods
                        else "Usage history unavailable (ccusage not found or failed)."
                    )
                )
                empty = Gtk.Label(label=msg)
                empty.get_style_context().add_class("lp-empty")
                empty.set_halign(Gtk.Align.START)
                empty.set_xalign(0.0)
                self.agent_box.pack_start(empty, False, False, 0)
                return

            name_sg = Gtk.SizeGroup(mode=Gtk.SizeGroupMode.HORIZONTAL)
            tok_sg = Gtk.SizeGroup(mode=Gtk.SizeGroupMode.HORIZONTAL)
            cost_sg = Gtk.SizeGroup(mode=Gtk.SizeGroupMode.HORIZONTAL)

            col_head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            col_head.get_style_context().add_class("lp-col-head")
            h_agent = Gtk.Label(label="AGENT")
            h_agent.set_halign(Gtk.Align.FILL)
            h_agent.set_xalign(0.0)
            h_agent.set_size_request(116, -1)
            name_sg.add_widget(h_agent)
            h_share = Gtk.Label(label="SHARE")
            h_share.set_halign(Gtk.Align.FILL)
            h_share.set_xalign(0.0)
            h_tok = Gtk.Label(label="TOKENS")
            h_tok.set_halign(Gtk.Align.FILL)
            h_tok.set_xalign(1.0)
            h_tok.set_size_request(56, -1)
            tok_sg.add_widget(h_tok)
            h_cost = Gtk.Label(label="COST")
            h_cost.set_halign(Gtk.Align.FILL)
            h_cost.set_xalign(1.0)
            h_cost.set_size_request(74, -1)
            cost_sg.add_widget(h_cost)
            col_head.pack_start(h_agent, False, False, 0)
            col_head.pack_start(h_share, True, True, 0)
            col_head.pack_start(h_tok, False, False, 0)
            col_head.pack_start(h_cost, False, False, 0)
            self.agent_box.pack_start(col_head, False, False, 0)

            list_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=7)
            for row in rows:
                rbox = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
                name_lbl = Gtk.Label()
                name_lbl.get_style_context().add_class("lp-agent-name")
                name_lbl.set_markup(
                    f'<span color="{row["color"]}">\u25cf</span> '
                    f"{html.escape(row['agent'])}"
                )
                name_lbl.set_halign(Gtk.Align.FILL)
                name_lbl.set_xalign(0.0)
                name_lbl.set_ellipsize(Pango.EllipsizeMode.END)
                name_sg.add_widget(name_lbl)

                bar_widget = SegmentBar(
                    [(row["fraction"], row["color"])],
                    height=7,
                    track_color="#1a1b26",
                )

                tok_lbl = Gtk.Label(label=row["tokens"])
                tok_lbl.get_style_context().add_class("lp-agent-tok")
                tok_lbl.set_halign(Gtk.Align.FILL)
                tok_lbl.set_xalign(1.0)
                tok_sg.add_widget(tok_lbl)

                cost_lbl = Gtk.Label(label=row["cost"])
                cost_lbl.get_style_context().add_class("lp-agent-cost")
                cost_lbl.set_halign(Gtk.Align.FILL)
                cost_lbl.set_xalign(1.0)
                cost_sg.add_widget(cost_lbl)

                rbox.pack_start(name_lbl, False, False, 0)
                rbox.pack_start(bar_widget, True, True, 0)
                rbox.pack_start(tok_lbl, False, False, 0)
                rbox.pack_start(cost_lbl, False, False, 0)
                list_box.pack_start(rbox, False, False, 0)

            # Avoid wrapping moderate agent lists in a ScrolledWindow so tab
            # switches resize cleanly to show every agent without scrolling.
            if len(rows) > 12:
                scroll = Gtk.ScrolledWindow()
                scroll.get_style_context().add_class("lp-scroll")
                scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
                scroll.set_propagate_natural_height(True)
                scroll.set_min_content_height(320)
                scroll.set_max_content_height(360)
                scroll.add(list_box)
                self.agent_box.pack_start(scroll, False, False, 0)
            else:
                self.agent_box.pack_start(list_box, False, False, 0)

        def _render_quotas(self, quotas: list[dict[str, Any]] | None) -> None:
            self._clear_box(self.quota_box)
            head_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            head_row.get_style_context().add_class("lp-sec-head-row")
            head = Gtk.Label(label="Provider Quotas")
            head.get_style_context().add_class("lp-sec-head")
            head.set_halign(Gtk.Align.START)
            head.set_xalign(0.0)
            live_lbl = Gtk.Label(label="Live limits")
            live_lbl.get_style_context().add_class("lp-sec-sub")
            live_lbl.set_halign(Gtk.Align.END)
            live_lbl.set_xalign(1.0)
            head_row.pack_start(head, True, True, 0)
            head_row.pack_end(live_lbl, False, False, 0)
            self.quota_box.pack_start(head_row, False, False, 0)

            groups = compute_quota_groups(quotas)
            if not groups:
                msg = (
                    "Loading provider quotas\u2026"
                    if self._refreshing and self.snapshot is None
                    else "No provider quota data available."
                )
                empty = Gtk.Label(label=msg)
                empty.get_style_context().add_class("lp-empty")
                empty.set_halign(Gtk.Align.START)
                empty.set_xalign(0.0)
                self.quota_box.pack_start(empty, False, False, 0)
                return

            label_sg = Gtk.SizeGroup(mode=Gtk.SizeGroupMode.HORIZONTAL)
            pct_sg = Gtk.SizeGroup(mode=Gtk.SizeGroupMode.HORIZONTAL)
            reset_sg = Gtk.SizeGroup(mode=Gtk.SizeGroupMode.HORIZONTAL)

            col_head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            col_head.get_style_context().add_class("lp-col-head")
            h_win = Gtk.Label(label="WINDOW")
            h_win.set_halign(Gtk.Align.FILL)
            h_win.set_xalign(0.0)
            h_win.set_size_request(68, -1)
            label_sg.add_widget(h_win)
            h_use = Gtk.Label(label="USAGE")
            h_use.set_halign(Gtk.Align.FILL)
            h_use.set_xalign(0.0)
            h_pct = Gtk.Label(label="USED")
            h_pct.set_halign(Gtk.Align.FILL)
            h_pct.set_xalign(1.0)
            h_pct.set_size_request(38, -1)
            pct_sg.add_widget(h_pct)
            h_res = Gtk.Label(label="RESETS")
            h_res.set_halign(Gtk.Align.FILL)
            h_res.set_xalign(1.0)
            h_res.set_size_request(100, -1)
            reset_sg.add_widget(h_res)
            col_head.pack_start(h_win, False, False, 0)
            col_head.pack_start(h_use, True, True, 0)
            col_head.pack_start(h_pct, False, False, 0)
            col_head.pack_start(h_res, False, False, 0)
            self.quota_box.pack_start(col_head, False, False, 0)

            for idx, group in enumerate(groups):
                gbox = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
                if idx > 0:
                    gbox.set_margin_top(7)

                p_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
                p_lbl = Gtk.Label(label=group["provider"])
                p_lbl.get_style_context().add_class("lp-quota-provider")
                p_lbl.set_halign(Gtk.Align.START)
                p_lbl.set_xalign(0.0)
                p_row.pack_start(p_lbl, False, False, 0)
                if group["plan"]:
                    plan_lbl = Gtk.Label(label=group["plan"])
                    plan_lbl.get_style_context().add_class("lp-quota-plan")
                    plan_lbl.set_halign(Gtk.Align.START)
                    plan_lbl.set_xalign(0.0)
                    p_row.pack_start(plan_lbl, False, False, 0)
                gbox.pack_start(p_row, False, False, 0)

                for metric in group["metrics"]:
                    mrow = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
                    mlbl = Gtk.Label(label=metric["label"])
                    mlbl.get_style_context().add_class("lp-quota-label")
                    mlbl.set_halign(Gtk.Align.FILL)
                    mlbl.set_xalign(0.0)
                    label_sg.add_widget(mlbl)

                    mbar = SegmentBar(
                        [(metric["fraction"], metric["color"])],
                        height=7,
                        track_color="#1a1b26",
                    )

                    mpct = Gtk.Label()
                    mpct.get_style_context().add_class("lp-quota-pct")
                    mpct.set_markup(
                        f'<span color="{metric["color"]}">'
                        f"{html.escape(metric['pct'])}</span>"
                    )
                    mpct.set_halign(Gtk.Align.FILL)
                    mpct.set_xalign(1.0)
                    pct_sg.add_widget(mpct)

                    mres = Gtk.Label(label=metric["reset"])
                    mres.get_style_context().add_class("lp-quota-reset")
                    mres.set_halign(Gtk.Align.FILL)
                    mres.set_xalign(1.0)
                    reset_sg.add_widget(mres)

                    mrow.pack_start(mlbl, False, False, 0)
                    mrow.pack_start(mbar, True, True, 0)
                    mrow.pack_start(mpct, False, False, 0)
                    mrow.pack_start(mres, False, False, 0)
                    gbox.pack_start(mrow, False, False, 0)

                credits = group.get("credits")
                if credits:
                    pill = Gtk.Label()
                    pill.get_style_context().add_class("lp-credit-pill")
                    pill.set_halign(Gtk.Align.START)
                    pill.set_xalign(0.0)
                    if credits["expires"]:
                        pill.set_markup(
                            f"{html.escape(credits['label'])} \u00b7 "
                            f'<span color="#7882ad">'
                            f"{html.escape(credits['expires'])}</span>"
                        )
                    else:
                        pill.set_text(credits["label"])
                    gbox.pack_start(pill, False, False, 0)

                self.quota_box.pack_start(gbox, False, False, 0)

        def _apply_anchor_position(
            self,
            pointer_x: float | None = None,
            pointer_y: float | None = None,
            *,
            force: bool = False,
        ) -> bool:
            if self._positioned or self._closing:
                return False
            alloc = self.window.get_allocation()
            win_w = alloc.width
            win_h = alloc.height
            if not force and (win_w <= CARD_WIDTH + 32 or win_h <= 100):
                if pointer_x is not None and pointer_y is not None:
                    self._pending_pointer = (pointer_x, pointer_y)
                return False
            if pointer_x is None and self._pending_pointer is not None:
                pointer_x, pointer_y = self._pending_pointer
            self._positioned = True
            target_x = compute_anchor_x(
                pointer_x,
                pointer_y,
                max(win_w, CARD_WIDTH),
                max(win_h, 100),
                card_width=CARD_WIDTH,
                fallback_margin_right=self.cfg.margin_right,
            )
            self.card.set_margin_start(target_x)
            self.card.set_opacity(1.0)
            self.window.queue_resize()
            return False

        def _on_map(self, *_args: Any) -> bool:
            self._mapped = True
            GLib.timeout_add(
                50, lambda: self._apply_anchor_position(force=True) or False
            )
            return False

        def _on_size_allocate(self, *_args: Any) -> None:
            if not self._positioned and self._pending_pointer is not None:
                self._apply_anchor_position(*self._pending_pointer)

        def _on_pointer_anchor(self, _widget: Gtk.Widget, event: Any) -> bool:
            if not self._positioned and event.window == self.window.get_window():
                self._apply_anchor_position(event.x, event.y)
            return False

        def _on_tab_clicked(self, _btn: Gtk.Button, key: str) -> None:
            if self.active_tab != key:
                self.active_tab = key
                self._render()

        def _on_tokscale_clicked(self, _btn: Gtk.Button) -> None:
            launch_tokscale(self.cfg.tokscale_cmd)
            self.dismiss()

        def _on_refresh_clicked(self, _btn: Gtk.Button) -> None:
            self._start_refresh(signal_bar=True)

        def _start_refresh(self, *, signal_bar: bool) -> None:
            if self._refreshing:
                return
            self._refreshing = True
            self.refresh_btn.set_sensitive(False)
            self.refresh_btn.set_label("\U000f0450 Refreshing\u2026")

            def worker() -> None:
                payload, _ = ai.collect_payload(cpath=self.cache_file)
                if signal_bar:
                    signal_waybar(self.cfg.pkill, self.cfg.signal)
                GLib.idle_add(self._finish_refresh, payload)

            threading.Thread(target=worker, daemon=True).start()

        def _finish_refresh(self, payload: dict[str, Any]) -> bool:
            self._refreshing = False
            if self._closing:
                return False
            snapshot = payload.get("snapshot") if isinstance(payload, dict) else None
            if isinstance(snapshot, dict):
                self.snapshot = snapshot
            self.refresh_btn.set_sensitive(True)
            self.refresh_btn.set_label("\U000f012c Refreshed")
            GLib.timeout_add(1200, self._reset_refresh_label)
            self._render()
            return False

        def _reset_refresh_label(self) -> bool:
            if not self._closing and not self._refreshing:
                self.refresh_btn.set_label("\U000f0450 Refresh")
            return False

        @staticmethod
        def _is_descendant(widget: Gtk.Widget | None, ancestor: Gtk.Widget) -> bool:
            cur = widget
            while cur is not None:
                if cur is ancestor:
                    return True
                cur = cur.get_parent()
            return False

        def _on_button_press(self, _widget: Gtk.Widget, event: Gdk.EventButton) -> bool:
            if self._is_descendant(Gtk.get_event_widget(event), self.card):
                return False
            alloc = self.card.get_allocation()
            if event.window == self.window.get_window() and (
                alloc.x <= event.x <= alloc.x + alloc.width
                and alloc.y <= event.y <= alloc.y + alloc.height
            ):
                return False
            self.dismiss()
            return True

        def _on_key_press(self, _widget: Gtk.Widget, event: Gdk.EventKey) -> bool:
            keyval = event.keyval
            if keyval == Gdk.KEY_Escape:
                self.dismiss()
                return True
            tab_keys = {
                Gdk.KEY_1: "today",
                Gdk.KEY_2: "week",
                Gdk.KEY_3: "month",
                Gdk.KEY_4: "all",
            }
            if keyval in tab_keys:
                self._on_tab_clicked(
                    self._tab_buttons[tab_keys[keyval]], tab_keys[keyval]
                )
                return True
            if keyval in (Gdk.KEY_r, Gdk.KEY_F5):
                self._start_refresh(signal_bar=True)
                return True
            return False

        def _on_focus_out(self, *_args: Any) -> bool:
            if self._mapped:
                self.dismiss()
            return False

        def dismiss(self) -> None:
            if self._closing:
                return
            self._closing = True
            self.window.destroy()
            Gtk.main_quit()

        def run(self) -> None:
            GLibUnix.signal_add(
                GLib.PRIORITY_DEFAULT, signal.SIGTERM, lambda: self.dismiss() or False
            )
            GLibUnix.signal_add(
                GLib.PRIORITY_DEFAULT, signal.SIGINT, lambda: self.dismiss() or False
            )
            self.window.show_all()
            Gtk.main()

    popover = UsagePopover(args)
    popover.run()
    return 0


def main(argv: list[str] | None = None) -> int:
    # Strip libgtk-layer-shell.so from LD_PRELOAD now that ld-linux has loaded
    # it into this process, so child processes (e.g. GTK4 Ghostty) stay clean.
    clean_env = sanitize_child_env()
    if "LD_PRELOAD" in clean_env:
        os.environ["LD_PRELOAD"] = clean_env["LD_PRELOAD"]
    else:
        os.environ.pop("LD_PRELOAD", None)

    args = parse_args(argv)
    lock = SingletonLock(args.lock_file or default_lock_path())
    if not lock.try_acquire_or_toggle():
        return 0
    try:
        return _run_gui(args)
    finally:
        lock.release()


if __name__ == "__main__":
    sys.exit(main())
