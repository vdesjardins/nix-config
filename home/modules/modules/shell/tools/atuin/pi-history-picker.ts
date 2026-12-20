/**
 * Interactive Atuin AI prompt history picker extension for pi.
 *
 * Binds Ctrl+R at the prompt to open the Atuin interactive picker backed by
 * a dedicated AI prompt-history database (not shell command history), using
 * the current draft as the initial query. Selecting an entry replaces the
 * editor text without submitting it; cancelling preserves the existing draft.
 */

import { spawn, spawnSync } from "node:child_process";
import type { ExtensionAPI, ExtensionContext } from "@mariozechner/pi-coding-agent";

// Replaced with the Nix store path of prompt-history-picker at install time.
const PICKER = "atuin-prompt-picker";
const ACCEPT_PREFIX = "__atuin_accept__:";
const RECORD_TIMEOUT_MS = 5_000;

export function parseAtuinSelection(raw: string): string | undefined {
  let text = raw.replace(/\r?\n$/, "");
  if (text.startsWith(ACCEPT_PREFIX)) {
    text = text.slice(ACCEPT_PREFIX.length);
  }
  return text.length > 0 ? text : undefined;
}

function recordSubmittedPrompt(cwd: string, text: string): void {
  if (!text.trim()) return;
  try {
    const child = spawn(PICKER, ["record", "--agent", "pi", "--cwd", cwd], {
      cwd,
      stdio: ["pipe", "ignore", "ignore"],
    });
    const timer = setTimeout(() => child.kill("SIGKILL"), RECORD_TIMEOUT_MS);
    const clear = () => clearTimeout(timer);
    child.on("error", clear);
    child.on("close", clear);
    child.stdin?.on("error", () => {});
    child.stdin?.end(text);
  } catch {
    // Never block prompt submission on history recording failures.
  }
}

export default function atuinHistoryPickerExtension(pi: ExtensionAPI) {
  pi.on("input", (event, ctx: ExtensionContext) => {
    if (event.source === "interactive" && typeof event.text === "string") {
      recordSubmittedPrompt(ctx.cwd, event.text);
    }
    return { action: "continue" as const };
  });

  pi.registerShortcut("ctrl+r", {
    description: "Search Atuin AI prompt history",
    handler: async (ctx: ExtensionContext) => {
      if (!ctx.hasUI || ctx.mode !== "tui") return;

      const draft = ctx.ui.getEditorText();
      const query = draft.replace(/\r?\n/g, " ");

      const selected = await ctx.ui.custom<string | undefined>((tui, _theme, _kb, done) => {
        tui.stop();
        let picked: string | undefined;
        try {
          const result = spawnSync(PICKER, ["pick"], {
            cwd: ctx.cwd,
            stdio: ["inherit", "inherit", "pipe"],
            encoding: "utf8",
            env: {
              ...process.env,
              ATUIN_QUERY: query,
            },
          });
          if (result.status === 0 && typeof result.stderr === "string") {
            picked = parseAtuinSelection(result.stderr);
          }
        } finally {
          tui.start();
          tui.requestRender(true);
        }

        done(picked);
        return { render: () => [], invalidate: () => {} };
      });

      if (selected !== undefined) {
        ctx.ui.setEditorText(selected);
      }
    },
  });
}
