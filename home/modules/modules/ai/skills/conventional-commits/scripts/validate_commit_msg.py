"""Check a draft commit message without invoking Git or Commitizen."""

import argparse
import json
import re
import sys
from pathlib import Path

HEADER = re.compile(r"[A-Za-z][A-Za-z0-9-]*(?:\([^()\s]+\))?!?: \S.*")
BREAKING_FOOTER = re.compile(r"^BREAKING[ -]CHANGE(?::|$)")
# Approximate emoji without a dependency on the Unicode emoji data tables.
EMOJI = re.compile(
    r"[\U0001f300-\U0001faff\U0001f1e6-\U0001f1ff\u2600-\u27bf\ufe0f]|[#*0-9]\ufe0f?\u20e3"
)


def report(errors):
    print(json.dumps({"valid": not errors, "errors": errors}))
    return 2 if errors else 0


class ArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        raise SystemExit(report([message]))


def positive_int(value):
    number = int(value)
    if number < 1:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return number


def validate(message, max_subject, max_body_line, no_emoji):
    if not message.strip():
        return ["empty commit message"]

    subject, *body = message.splitlines()
    errors = []
    if not HEADER.fullmatch(subject):
        errors.append(
            "line 1: expected type(scope)!: description (scope and ! are optional)"
        )
    if len(subject) > max_subject:
        errors.append(f"line 1: subject exceeds {max_subject} characters")
    if body and body[0].strip():
        errors.append(
            "line 2: separate the subject from the body or footers with a blank line"
        )
    for line_number, line in enumerate(body, start=2):
        if len(line) > max_body_line:
            errors.append(f"line {line_number}: exceeds {max_body_line} characters")
        if BREAKING_FOOTER.match(line) and not re.match(
            r"BREAKING[ -]CHANGE: \S", line
        ):
            errors.append(f"line {line_number}: expected BREAKING CHANGE: description")
    if no_emoji:
        for line_number, line in enumerate([subject, *body], start=1):
            if EMOJI.search(line):
                errors.append(f"line {line_number}: emoji is not allowed")
    return errors


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument(
        "file", nargs="?", default="-", help="UTF-8 message file (default: stdin)"
    )
    parser.add_argument(
        "--max-subject",
        type=positive_int,
        default=50,
        help="subject limit (default: 50)",
    )
    parser.add_argument(
        "--max-body-line",
        type=positive_int,
        default=72,
        help="body and footer line limit (default: 72)",
    )
    parser.add_argument(
        "--no-emoji",
        action="store_true",
        help="reject common Unicode emoji anywhere in the message",
    )
    args = parser.parse_args()
    try:
        if args.file == "-":
            message = sys.stdin.buffer.read().decode("utf-8")
        else:
            message = Path(args.file).read_text(encoding="utf-8")
    except (OSError, UnicodeError) as error:
        return report([f"cannot read commit message: {error}"])
    return report(
        validate(message, args.max_subject, args.max_body_line, args.no_emoji)
    )


if __name__ == "__main__":
    sys.exit(main())
