// Pane focus-follows-mouse mod for herdr-app.
// Mounted as a hover-revealed pane header covering the pane so pointer entry
// focuses the pane without blocking terminal clicks or text selection.

import { View, div } from "gpui-kit";
import { focused, props, run, window } from "herdr";

export default class HoverFocus extends View {
  render() {
    const pane = props()?.pane;
    if (!pane) return div();
    return div()
      .id(`hoverfocus-${pane}`)
      .size_full()
      .on_hover((hovered) => {
        if (!hovered) return;
        if (!window()?.active) return;
        if (focused()?.pane === pane) return;
        run("pane.focus", { pane });
      });
  }
}
