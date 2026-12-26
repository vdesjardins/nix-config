// Quick select: labels matches on the focused terminal's screen. Typing a hint
// copies the match; typing it in uppercase also pastes it. Escape cancels.

import { View, div } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import {
  appHome,
  closeOverlay,
  focused,
  notify,
  panes,
  props,
  readTextFile,
  run,
  settings,
  terminalRows,
  theme,
} from "herdr";
import {
  assignHints,
  compile,
  findMatches,
  logicalLines,
  paint,
  trimBlankTail,
  type,
} from "./logic.js";

// The most terminalRows() returns in one read.
const MAX_ROWS = 128;

export default class QuickSelect extends View {
  init(_props, cx) {
    this.handle = cx.focus_handle();
    this.handle.focus();
    this.typed = "";
    this.message = "";
    this.rows = [];
    this.lines = [];
    this.matches = [];
    this.hints = new Map();

    const target = focused();
    this.terminal = target?.terminal ?? null;
    const scroll = panes().find((p) => p.pane === target?.pane)?.scroll;
    const screen = this.terminal && this.read(scroll);
    if (!screen) {
      this.message = "No terminal to read";
      return;
    }
    this.rows = trimBlankTail(screen.rows);
    cx.spawn(async (cx) => {
      try {
        const patterns = JSON.parse(
          await readTextFile(`${appHome()}/mods/quickselect/patterns.json`)
        );
        this.lines = logicalLines(this.rows);
        this.matches = findMatches(this.lines, compile(patterns));
        this.hints = assignHints(this.matches);
        if (!this.matches.length) this.message = "No matches";
      } catch (error) {
        this.message = `Cannot read the patterns: ${error}`;
      }
      cx.notify();
    });
  }

  // The rows on show: scrolled back or, on the alternate screen, the last ones.
  read(scroll) {
    if (scroll) return terminalRows(this.terminal, scroll.offset, Math.min(scroll.len, MAX_ROWS));
    const total = terminalRows(this.terminal, 0, 0)?.total;
    if (total === undefined) return null;
    return terminalRows(this.terminal, Math.max(0, total - MAX_ROWS), MAX_ROWS);
  }

  key(event, cx) {
    cx.stop_propagation();
    const { key, modifiers } = event;
    if (key === "escape" || (modifiers.control && key === "c"))
      return closeOverlay(props().overlay);
    if (key === "backspace") this.typed = this.typed.slice(0, -1);
    else if (/^[a-z]$/i.test(key) && !modifiers.control && !modifiers.alt) {
      const result = type(this.hints, this.typed, key);
      if (result.text !== undefined) return this.pick(result.text, modifiers.shift, cx);
      this.typed = result.typed;
    } else return;
    cx.notify();
  }

  pick(text, paste, cx) {
    const terminal = this.terminal;
    cx.write_to_clipboard(text);
    closeOverlay(props().overlay);
    if (paste) run("terminal.paste", { terminal });
    else notify({ title: "Copied", body: text, timeout: 2000 });
  }

  render() {
    const t = theme();
    const { font_family, font_size } = settings();
    const run_ = ({ text, style }) => {
      const span = div().child(text);
      if (style === "hint") return span.bg(t.ansi3).text_color(t.background).font_bold();
      return style === "match" ? span.text_color(t.ansi3) : span;
    };
    const screen = paint(this.rows, this.lines, this.matches, this.hints, this.typed);
    return v_flex()
      .id("quickselect")
      .track_focus(this.handle)
      .on_key_down((e, cx) => this.key(e, cx))
      .size_full()
      .min_h(0)
      .p(12)
      .gap(8)
      .rounded(8)
      .bg(t.background)
      .text_color(t.foreground)
      .child(
        h_flex()
          .flex_none()
          .text_size(12)
          .text_color(t.dim)
          .child(
            div()
              .flex_1()
              .child(this.message || "Type a hint to copy, in uppercase to paste too")
          )
          .child("Esc")
      )
      .child(
        // The spacer keeps a short screen at the top; a taller one is anchored to
        // the bottom, so that the newest output stays.
        v_flex()
          .flex_1()
          .min_h(0)
          .overflow_hidden()
          .justify_end()
          .font_family(font_family ?? "JetBrains Mono")
          .text_size(font_size)
          .children(
            screen.map((runs) =>
              h_flex()
                .flex_none()
                .whitespace_nowrap()
                .children(runs.length ? runs.map(run_) : [div().child(" ")])
            )
          )
          .child(div().flex_1())
      );
  }
}
