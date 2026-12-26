"""Usage: quick_select_test.py SCRIPT PATTERNS_JSON"""

import importlib.util
import json
import re
import sys
import unittest

SCRIPT, PATTERNS_FILE = sys.argv[1:3]
spec = importlib.util.spec_from_file_location("quick_select", SCRIPT)
qs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(qs)

with open(PATTERNS_FILE, encoding="utf-8") as handle:
    PATTERNS = [re.compile(entry["regex"]) for entry in json.load(handle)]


def texts(line):
    return [match[3] for match in qs.find_matches([line], PATTERNS)]


class Patterns(unittest.TestCase):
    def test_default_categories(self):
        for line, expected in [
            ("see https://example.com/a?b=1 now", "https://example.com/a?b=1"),
            ("open ./lib/quick-select.nix", "./lib/quick-select.nix"),
            ("in /nix/store/abc-rex-1.1/bin", "/nix/store/abc-rex-1.1/bin"),
            ("commit 67b0f3f1 done", "67b0f3f1"),
            ("sha256:" + "ab" * 32, "ab" * 32),
            ("host 10.1.2.3 up", "10.1.2.3"),
            ("addr fe80::1ff:fe23:4567", "fe80::1ff:fe23:4567"),
            (
                "id 01a2b06d-6104-7a39-9cad-146e0a1566c7",
                "01a2b06d-6104-7a39-9cad-146e0a1566c7",
            ),
            ("port 8443 open", "8443"),
            ('say "hello world"', "hello world"),
            ("run 'make all' then", "make all"),
            ("run `make all` then", "make all"),
            ("kubectl get pod/web-1", "pod/web-1"),
            ("\tmodified:   flake.nix", "flake.nix"),
            ("+++ b/flake.nix", "flake.nix"),
        ]:
            with self.subTest(line=line):
                self.assertIn(expected, texts(line))

    def test_apostrophes_in_prose_are_not_quotes(self):
        self.assertEqual(texts("don't stop, it's fine"), [])

    def test_overlaps_keep_the_earliest_longest_match(self):
        self.assertEqual(texts("https://h.io/10.1.2.3"), ["https://h.io/10.1.2.3"])


class Hints(unittest.TestCase):
    def test_hints_are_distinct_and_prefix_free(self):
        for count in (1, 26, 27, 700):
            hints = qs.make_hints(count)
            self.assertEqual(len(set(hints)), count)
            self.assertEqual(len({len(hint) for hint in hints}), 1)

    def test_repeated_text_shares_a_hint_and_bottom_comes_first(self):
        matches = qs.find_matches(["1111", "2222", "1111"], PATTERNS)
        self.assertEqual(qs.assign_hints(matches), {"a": "1111", "s": "2222"})

    def test_typing(self):
        hints = {"aa": "one", "as": "two"}
        for keys, expected in [
            ("as", ("two", False)),
            ("aS", ("two", True)),
            ("azs", ("two", False)),
            ("a\x7faa", ("one", False)),
            ("a\x1b", None),
            ("\x03", None),
        ]:
            with self.subTest(keys=keys):
                self.assertEqual(
                    qs.read_hint(keys, hints, lambda typed: None), expected
                )


class Render(unittest.TestCase):
    def test_wraps_like_the_source_and_labels_a_wrapped_match_once(self):
        lines = ["x https://example.com/abcdef"]
        matches = qs.find_matches(lines, PATTERNS)
        rows = qs.render(lines, matches, qs.assign_hints(matches), "", 10, 24)
        plain = [re.sub(r"\x1b\[[0-9;]*m", "", row) for row in rows]
        self.assertEqual(matches[0][3], "https://example.com/abcdef")
        self.assertEqual(plain, ["x attps://", "example.co", "m/abcdef"])

    def test_wide_characters_and_short_panes(self):
        rows = qs.render(["top", "日本語日本"], [], {}, "", 4, 3)
        self.assertEqual(rows, ["日本", "語日", "本"])

    def test_clipboard_sequence(self):
        self.assertEqual(qs.osc52("hello"), "\x1b]52;c;aGVsbG8=\x07")


if __name__ == "__main__":
    unittest.main(argv=sys.argv[:1])
