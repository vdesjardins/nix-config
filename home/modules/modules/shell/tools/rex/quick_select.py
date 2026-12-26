"""Label matches on a Rex pane's screen and copy the one whose hint is typed."""

import argparse
import base64
import json
import os
import re
import shutil
import subprocess
import sys
import termios
import time
import tty
import unicodedata

ALPHABET = "asdfqwerzxcvjklmiuopghtybn"
MATCH_STYLE = "\x1b[33m"
HINT_STYLE = "\x1b[30;43m"
RESET = "\x1b[0m"
ESCAPE, CTRL_C, BACKSPACE = "\x1b", "\x03", "\x7f"


def find_matches(lines, patterns):
    """Return (line, start, end, text) tuples; the earliest, longest match wins."""
    matches = []
    for row, line in enumerate(lines):
        found = []
        for order, pattern in enumerate(patterns):
            for hit in pattern.finditer(line):
                group = "match" if "match" in pattern.groupindex else 0
                if hit.group(group):
                    found.append((hit.start(), -hit.end(), order, hit, group))
        covered = 0
        for start, negated_end, _, hit, group in sorted(found, key=lambda f: f[:3]):
            if start >= covered:
                covered = -negated_end
                matches.append((row, *hit.span(group), hit.group(group)))
    return matches


def make_hints(count, alphabet=ALPHABET):
    """Equal-length hints, so that none is a prefix of another."""
    width = 1
    while len(alphabet) ** width < count:
        width += 1
    hints = []
    for index in range(count):
        hint = ""
        for _ in range(width):
            index, digit = divmod(index, len(alphabet))
            hint = alphabet[digit] + hint
        hints.append(hint)
    return hints


def assign_hints(matches):
    """Map each distinct matched text to a hint, the bottom of the screen first."""
    texts = list(dict.fromkeys(match[3] for match in reversed(matches)))
    return dict(zip(make_hints(len(texts)), texts, strict=True))


def cell_width(char):
    if unicodedata.combining(char):
        return 0
    return 2 if unicodedata.east_asian_width(char) in "WF" else 1


def render(lines, matches, hints, typed, columns, rows):
    """Lay the screen out as the source pane wraps it, with hints over matches."""
    hint_of = {text: hint for hint, text in hints.items()}
    screen = []
    for number, line in enumerate(lines):
        cells = [[char, ""] for char in line]
        for row, start, end, text in matches:
            hint = hint_of[text]
            if row != number or not hint.startswith(typed):
                continue
            for cell in cells[start:end]:
                cell[1] = MATCH_STYLE
            for offset, char in enumerate(hint[len(typed) :]):
                if start + offset < len(cells):
                    cells[start + offset] = [char, HINT_STYLE]
                else:
                    cells.append([char, HINT_STYLE])
        wrapped, used = [[]], 0
        for char, style in cells:
            width = cell_width(char)
            if used + width > columns:
                wrapped.append([])
                used = 0
            wrapped[-1].append((char, style))
            used += width
        screen.extend(wrapped)
    # A shorter overlay keeps the bottom, where the newest output is.
    return [
        "".join(f"{style}{char}{RESET}" if style else char for char, style in cells)
        for cells in screen[-rows:]
    ]


def read_hint(keys, hints, redraw):
    """Return (text, paste) for a completed hint, or None when cancelled."""
    typed = ""
    for key in keys:
        if key in (ESCAPE, CTRL_C, ""):
            return None
        if key == BACKSPACE:
            typed = typed[:-1]
        else:
            candidate = typed + key.lower()
            if candidate in hints:
                return hints[candidate], key.isupper()
            if not any(hint.startswith(candidate) for hint in hints):
                continue
            typed = candidate
        redraw(typed)
    return None


def osc52(text):
    return f"\x1b]52;c;{base64.b64encode(text.encode()).decode()}\x07"


class Rex:
    def __init__(self, binary, session, block):
        self.command = [binary, "--autostart=false", "block", "call"]
        self.command += ["-s", session, "-b", block]

    def call(self, method, args=None):
        output = subprocess.run(
            [*self.command, method, json.dumps(args or {})],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
        return json.loads(output)

    def screen(self):
        area = {"from": {"tag": "active", "x": 0, "y": 0}}
        content = self.call("format", {"area": area, "unwrap": True})["content"]
        return content.rstrip("\n").split("\n"), self.call("size")["columns"]

    def paste(self, text):
        self.call("input", {"parts": [{"paste": text}]})


def pick(lines, matches, columns):
    hints = assign_hints(matches)

    def redraw(typed):
        rows = shutil.get_terminal_size().lines
        screen = render(lines, matches, hints, typed, columns, rows)
        sys.stdout.write("\x1b[H\x1b[2J" + "\r\n".join(screen))
        sys.stdout.flush()

    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    try:
        tty.setraw(fd)
        # Autowrap off: rows are already wrapped, and the last must not scroll.
        sys.stdout.write("\x1b[?7l\x1b[?25l")
        redraw("")
        keys = iter(lambda: os.read(fd, 1).decode(errors="replace"), None)
        return read_hint(keys, hints, redraw)
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)
        sys.stdout.write("\x1b[?7h\x1b[?25h")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rex", default="rex")
    parser.add_argument("--session", required=True, help="session of --source")
    parser.add_argument("--source", required=True, help="block to read")
    parser.add_argument("--patterns", required=True, help="JSON pattern list")
    args = parser.parse_args(argv)

    with open(args.patterns, encoding="utf-8") as handle:
        patterns = [re.compile(entry["regex"]) for entry in json.load(handle)]
    rex = Rex(args.rex, args.session, args.source)
    lines, columns = rex.screen()
    matches = find_matches(lines, patterns)
    if not matches:
        print("quick-select: no matches", flush=True)
        time.sleep(1)
        return
    selection = pick(lines, matches, columns)
    if selection is None:
        return
    text, paste = selection
    sys.stdout.write(osc52(text))
    sys.stdout.flush()
    if paste:
        rex.paste(text)
    # Let the server read the clipboard sequence before the pane closes.
    time.sleep(0.1)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        # A quick failing exit keeps the pane open, so the reason stays readable.
        sys.exit(f"quick-select: {error.stderr.strip() or error}")
