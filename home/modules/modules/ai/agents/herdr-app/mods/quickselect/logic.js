// Matching and hints, free of app imports so that it can be tested alone.
// Mirrors the Rex picker in shell/tools/rex/quick_select.py.

export const ALPHABET = "asdfqwerzxcvjklmiuopghtybn";

// The shared patterns spell named groups the Python/Rust way.
export function compile(patterns) {
  return patterns.map((p) => new RegExp(p.regex.replaceAll("(?P<", "(?<"), "gd"));
}

/** Screen rows joined as the terminal wrapped them; `cells[i]` is where `text[i]` sits. */
export function logicalLines(rows) {
  const lines = [];
  let line = null;
  rows.forEach((row, y) => {
    line ??= { text: "", cells: [] };
    row.cells.forEach((cell, x) => {
      const text = cell.text || " ";
      line.text += text;
      for (let i = 0; i < text.length; i++) line.cells.push([y, x]);
    });
    if (!row.wrapped || y === rows.length - 1) {
      line.text = line.text.trimEnd();
      line.cells.length = line.text.length;
      lines.push(line);
      line = null;
    }
  });
  return lines;
}

/** Drops the unused rows below the output, which would push it out of view. */
export function trimBlankTail(rows) {
  let end = rows.length;
  while (end > 0 && rows[end - 1].cells.every((cell) => !cell.text.trim())) end--;
  return rows.slice(0, end);
}

/** The earliest, longest match wins. */
export function findMatches(lines, regexes) {
  const matches = [];
  lines.forEach((line, index) => {
    const found = [];
    regexes.forEach((regex, order) => {
      for (const hit of line.text.matchAll(regex)) {
        const group = hit.groups && "match" in hit.groups;
        const text = group ? hit.groups.match : hit[0];
        if (!text) continue;
        const [start, end] = group ? hit.indices.groups.match : hit.indices[0];
        found.push({ from: hit.index, to: hit.index + hit[0].length, order, start, end, text });
      }
    });
    found.sort((a, b) => a.from - b.from || b.to - a.to || a.order - b.order);
    let covered = 0;
    for (const { from, to, start, end, text } of found) {
      if (from < covered) continue;
      covered = to;
      matches.push({ line: index, start, end, text });
    }
  });
  return matches;
}

/** Equal-length hints, so that none is a prefix of another. */
export function makeHints(count) {
  let width = 1;
  while (ALPHABET.length ** width < count) width++;
  return Array.from({ length: count }, (_, n) => {
    let hint = "";
    for (let i = 0; i < width; i++) {
      hint = ALPHABET[n % ALPHABET.length] + hint;
      n = Math.floor(n / ALPHABET.length);
    }
    return hint;
  });
}

/** Maps each hint to a distinct matched text, the bottom of the screen first. */
export function assignHints(matches) {
  const texts = [...new Set(matches.map((m) => m.text).reverse())];
  const hints = makeHints(texts.length);
  return new Map(texts.map((text, i) => [hints[i], text]));
}

/** Each row as runs of { text, style }, style being null, "match" or "hint". */
export function paint(rows, lines, matches, hints, typed) {
  const screen = rows.map((row) =>
    row.cells.map((cell) => ({ text: cell.text || " ", style: null }))
  );
  const hintOf = new Map([...hints].map(([hint, text]) => [text, hint]));
  for (const match of matches) {
    const hint = hintOf.get(match.text);
    if (!hint.startsWith(typed)) continue;
    const { cells } = lines[match.line];
    for (let i = match.start; i < match.end; i++) screen[cells[i][0]][cells[i][1]].style = "match";
    [...hint.slice(typed.length)].forEach((char, offset) => {
      const at = cells[match.start + offset];
      if (at) screen[at[0]][at[1]] = { text: char, style: "hint" };
    });
  }
  return screen.map((cells) => {
    const runs = [];
    for (const { text, style } of cells) {
      const last = runs[runs.length - 1];
      if (last && last.style === style) last.text += text;
      else runs.push({ text, style });
    }
    return runs;
  });
}

/** What a typed letter does: completes a hint, extends the prefix, or nothing. */
export function type(hints, typed, letter) {
  const candidate = typed + letter.toLowerCase();
  if (hints.has(candidate)) return { text: hints.get(candidate) };
  return { typed: [...hints.keys()].some((h) => h.startsWith(candidate)) ? candidate : typed };
}
