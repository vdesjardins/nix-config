"""Compositor-agnostic Rofi -dmenu renderer for declarative shortcut catalogs."""

import argparse
import html
import json
import subprocess
import sys
from collections import defaultdict


def sanitize_meta(text: str) -> str:
    """Strip control characters that would break Rofi's NUL/US metadata protocol."""
    return text.replace("\x00", " ").replace("\x1f", " ").replace("\n", " ").replace("\r", " ")


def build_rows(catalog: dict) -> list[str]:
    entries = catalog.get("entries", [])
    category_order = catalog.get("categoryOrder", [])

    grouped: dict[str, list[dict]] = defaultdict(list)
    for entry in entries:
        if entry.get("hidden", False):
            continue
        category = entry.get("category") or "Other"
        grouped[category].append(entry)

    if not grouped:
        return []

    ordered_categories: list[str] = []
    seen: set[str] = set()
    for cat in category_order:
        if cat in grouped and cat not in seen:
            ordered_categories.append(cat)
            seen.add(cat)

    remaining = sorted(c for c in grouped if c not in seen and c != "Other")
    ordered_categories.extend(remaining)
    if "Other" in grouped and "Other" not in seen:
        ordered_categories.append("Other")

    max_key_len = min(
        max((len(e.get("key", "")) for cat in ordered_categories for e in grouped[cat]), default=16),
        28,
    )
    key_width = max(max_key_len, 16)

    rows: list[str] = []
    for cat in ordered_categories:
        cat_escaped = html.escape(cat, quote=False)
        rows.append(
            f"<span weight='bold' foreground='#7AA2F7'>── {cat_escaped} ──</span>\x00nonselectable\x1ftrue"
        )

        cat_entries = sorted(
            grouped[cat],
            key=lambda e: ((e.get("title") or e.get("key") or "").lower(), (e.get("key") or "").lower()),
        )
        for entry in cat_entries:
            key = entry.get("key") or ""
            title = entry.get("title") or key
            keywords = entry.get("keywords") or []

            padded_key = key.ljust(key_width)
            key_escaped = html.escape(padded_key, quote=False)
            title_escaped = html.escape(title, quote=False)

            meta_parts = [key, title, cat, *keywords]
            meta = sanitize_meta(" ".join(p for p in meta_parts if p))

            row = (
                f"<tt><b>{key_escaped}</b></tt>  {title_escaped}"
                f"  <span alpha='65%'>[{cat_escaped}]</span>"
                f"\x00meta\x1f{meta}"
            )
            rows.append(row)

    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description="Render a searchable Rofi shortcut overlay.")
    parser.add_argument("--catalog", required=True, help="Path to JSON shortcut catalog.")
    parser.add_argument("--prompt", default="Shortcuts", help="Rofi prompt text.")
    parser.add_argument("--rofi", help="Path to rofi executable.")
    parser.add_argument("--theme-str", default="", help="Optional Rofi -theme-str override.")
    parser.add_argument(
        "--dump",
        action="store_true",
        help="Print generated Rofi -dmenu rows to stdout instead of launching Rofi.",
    )
    args = parser.parse_args()

    with open(args.catalog, encoding="utf-8") as f:
        catalog = json.load(f)

    rows = build_rows(catalog)
    payload = "\n".join(rows) + ("\n" if rows else "")

    if args.dump:
        sys.stdout.write(payload)
        return 0

    if not args.rofi:
        parser.error("--rofi is required unless --dump is specified")

    cmd = [
        args.rofi,
        "-dmenu",
        "-i",
        "-markup-rows",
        "-matching",
        "fuzzy",
        "-no-custom",
        "-no-show-icons",
        "-p",
        args.prompt,
    ]
    if args.theme_str:
        cmd.extend(["-theme-str", args.theme_str])

    # Discovery-only v1: ignore selection and normal Esc/Enter exit codes.
    subprocess.run(cmd, input=payload, text=True, check=False, stdout=subprocess.DEVNULL)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
