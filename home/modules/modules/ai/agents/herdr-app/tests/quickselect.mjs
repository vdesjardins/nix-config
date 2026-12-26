import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const { assignHints, compile, findMatches, logicalLines, makeHints, paint, trimBlankTail, type } =
  await import(process.env.LOGIC);
const regexes = compile(JSON.parse(readFileSync(process.env.PATTERNS, "utf8")));

const row = (text, wrapped = false, width = 40) => ({
  wrapped,
  cells: [...text.padEnd(width, " ")].map((c) => ({ text: c === " " ? "" : c, wide: false })),
});
const matched = (...rows) => findMatches(logicalLines(rows), regexes).map((m) => m.text);

test("finds the shared patterns", () => {
  assert.deepEqual(matched(row("see https://example.com/a?b=1 now")), [
    "https://example.com/a?b=1",
  ]);
  assert.deepEqual(matched(row("commit e7b0f3f1 on 10.1.2.3")), ["e7b0f3f1", "10.1.2.3"]);
  assert.deepEqual(matched(row('msg "hello world"')), ["hello world"]);
});

test("trailing blank cells are not part of a match", () => {
  assert.deepEqual(matched(row("modified:   a/b.nix")), ["a/b.nix"]);
});

test("a wrapped URL is one match", () => {
  const rows = [row("https://example.com/", true, 20), row("long/path", false, 20)];
  assert.deepEqual(matched(...rows), ["https://example.com/long/path"]);
});

test("hints never prefix each other and start at the bottom", () => {
  const hints = makeHints(30);
  assert.equal(new Set(hints).size, 30);
  assert.ok(hints.every((h) => h.length === 2));
  const rows = [row("1111 2222"), row("3333 1111")];
  const lines = logicalLines(rows);
  assert.deepEqual(
    [...assignHints(findMatches(lines, regexes))],
    [
      ["a", "1111"],
      ["s", "3333"],
      ["d", "2222"],
    ]
  );
});

test("paints hints over matches", () => {
  const rows = [row("id 12345", false, 8)];
  const lines = logicalLines(rows);
  const matches = findMatches(lines, regexes);
  assert.deepEqual(paint(rows, lines, matches, assignHints(matches), ""), [
    [
      { text: "id ", style: null },
      { text: "a", style: "hint" },
      { text: "2345", style: "match" },
    ],
  ]);
});

test("typing narrows, completes and ignores unknown letters", () => {
  const hints = new Map([
    ["aa", "one"],
    ["as", "two"],
  ]);
  assert.deepEqual(type(hints, "", "z"), { typed: "" });
  assert.deepEqual(type(hints, "", "a"), { typed: "a" });
  assert.deepEqual(type(hints, "a", "S"), { text: "two" });
});

test("drops only the blank rows below the output", () => {
  const rows = [row("a"), row(""), row("b"), row(""), row("")];
  assert.equal(trimBlankTail(rows).length, 3);
  assert.deepEqual(trimBlankTail([row("")]), []);
});
