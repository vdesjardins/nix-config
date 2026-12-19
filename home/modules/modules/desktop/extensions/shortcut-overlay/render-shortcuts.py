"""Compositor-agnostic Rofi -dmenu renderer for declarative shortcut catalogs."""

import argparse
import html
import json
import subprocess
import sys
from collections import defaultdict


def sanitize_meta(text: str) -> str:
    """Strip control characters that would break Rofi's NUL/US metadata protocol."""
    return (
        text.replace("\x00", " ")
        .replace("\x1f", " ")
        .replace("\n", " ")
        .replace("\r", " ")
    )


def build_rows(catalog: dict) -> tuple[list[str], list[dict | None]]:
    entries = catalog.get("entries", [])
    category_order = catalog.get("categoryOrder", [])

    grouped: dict[str, list[dict]] = defaultdict(list)
    for entry in entries:
        if entry.get("hidden", False):
            continue
        category = entry.get("category") or "Other"
        grouped[category].append(entry)

    if not grouped:
        return [], []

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
        max(
            (len(e.get("key", "")) for cat in ordered_categories for e in grouped[cat]),
            default=16,
        ),
        28,
    )
    key_width = max(max_key_len, 16)

    rows: list[str] = []
    row_entries: list[dict | None] = []
    for cat in ordered_categories:
        cat_escaped = html.escape(cat, quote=False)
        rows.append(
            f"<span weight='bold' foreground='#7AA2F7'>── {cat_escaped} ──</span>\x00nonselectable\x1ftrue"
        )
        row_entries.append(None)

        cat_entries = sorted(
            grouped[cat],
            key=lambda e: (
                (e.get("title") or e.get("key") or "").lower(),
                (e.get("key") or "").lower(),
            ),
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
            row_entries.append(entry)

    return rows, row_entries


def select_entry(row_entries: list[dict | None], raw_index: str) -> dict | None:
    """Map a 0-based Rofi -format i index back to its catalog entry, ignoring headers and invalid indices."""
    text = raw_index.strip()
    if not text:
        return None
    try:
        idx = int(text)
    except ValueError:
        return None
    if 0 <= idx < len(row_entries):
        return row_entries[idx]
    return None


def execute_entry(entry: dict) -> bool:
    """Spawn the selected entry's exec argv or shell command detached from the overlay process."""
    exec_argv = entry.get("exec")
    shell_cmd = entry.get("shell")

    if isinstance(exec_argv, list) and exec_argv:
        cmd = [str(arg) for arg in exec_argv]
    elif isinstance(shell_cmd, str) and shell_cmd:
        cmd = ["sh", "-c", shell_cmd]
    else:
        return False

    subprocess.Popen(
        cmd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return True


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Render a searchable Rofi shortcut overlay."
    )
    parser.add_argument(
        "--catalog", required=True, help="Path to JSON shortcut catalog."
    )
    parser.add_argument("--prompt", default="Shortcuts", help="Rofi prompt text.")
    parser.add_argument("--rofi", help="Path to rofi executable.")
    parser.add_argument(
        "--theme-str", default="", help="Optional Rofi -theme-str override."
    )
    parser.add_argument(
        "--dump",
        action="store_true",
        help="Print generated Rofi -dmenu rows to stdout instead of launching Rofi.",
    )
    args = parser.parse_args()

    with open(args.catalog, encoding="utf-8") as f:
        catalog = json.load(f)

    rows, row_entries = build_rows(catalog)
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
        "-format",
        "i",
        "-p",
        args.prompt,
    ]
    if args.theme_str:
        cmd.extend(["-theme-str", args.theme_str])

    result = subprocess.run(
        cmd, input=payload, text=True, check=False, stdout=subprocess.PIPE
    )
    if result.returncode != 0:
        return 0

    entry = select_entry(row_entries, result.stdout)
    if entry is not None:
        execute_entry(entry)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
