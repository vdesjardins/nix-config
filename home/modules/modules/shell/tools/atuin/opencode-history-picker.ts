/**
 * Interactive Atuin AI prompt history picker TUI plugin for OpenCode v2.
 *
 * Binds Ctrl+R while the prompt editor is focused to suspend the TUI, open
 * the Atuin interactive picker backed by the dedicated AI prompt-history
 * database (not shell command history), and insert the selected prompt into
 * the editor without executing it. Cancelling preserves the existing draft.
 */

import { spawnSync } from "node:child_process";

// Replaced with the Nix store path of prompt-history-picker at install time.
const PICKER = "atuin-prompt-picker";
const ACCEPT_PREFIX = "__atuin_accept__:";

interface FocusedEditor {
  isDestroyed?: boolean;
  plainText?: string;
  value?: string;
  setText?: (text: string) => void;
  gotoBufferEnd?: () => void;
}

interface OpenCodeTuiApi {
  location?: { directory?: string };
  renderer: {
    currentFocusedEditor: FocusedEditor | null;
    suspend: () => Promise<void>;
    resume: () => Promise<void>;
  };
  keymap: {
    layer: (
      factory: () => {
        priority?: number;
        enabled?: () => boolean;
        commands: Array<{
          id: string;
          bind: string;
          title: string;
          group: string;
          run: () => void | Promise<void>;
        }>;
      }
    ) => void;
  };
}

export function parseAtuinSelection(raw: string): string | undefined {
  let text = raw.replace(/\r?\n$/, "");
  if (text.startsWith(ACCEPT_PREFIX)) {
    text = text.slice(ACCEPT_PREFIX.length);
  }
  return text.length > 0 ? text : undefined;
}

function readEditorText(editor: FocusedEditor): string {
  if (typeof editor.plainText === "string") return editor.plainText;
  if (typeof editor.value === "string") return editor.value;
  return "";
}

function writeEditorText(editor: FocusedEditor, text: string): void {
  if (typeof editor.setText === "function") {
    editor.setText(text);
    editor.gotoBufferEnd?.();
  } else {
    editor.value = text;
  }
}

function setup(api: OpenCodeTuiApi) {
  let running = false;

  api.keymap.layer(() => ({
    priority: 10,
    enabled: () => !running && Boolean(api.renderer.currentFocusedEditor),
    commands: [
      {
        id: "atuin.history.search",
        bind: "ctrl+r",
        title: "Search Atuin AI prompt history",
        group: "Prompt",
        run: async () => {
          const editor = api.renderer.currentFocusedEditor;
          if (!editor || editor.isDestroyed || running) return;
          running = true;

          const draft = readEditorText(editor);
          const query = draft.replace(/\r?\n/g, " ");
          const cwd = api.location?.directory || process.cwd();
          let selected: string | undefined;

          try {
            await api.renderer.suspend();
            try {
              const result = spawnSync(PICKER, ["pick"], {
                cwd,
                stdio: ["inherit", "inherit", "pipe"],
                encoding: "utf8",
                env: {
                  ...process.env,
                  ATUIN_QUERY: query,
                },
              });
              if (result.status === 0 && typeof result.stderr === "string") {
                selected = parseAtuinSelection(result.stderr);
              }
            } finally {
              await api.renderer.resume();
            }

            if (selected !== undefined && !editor.isDestroyed) {
              writeEditorText(editor, selected);
            }
          } finally {
            running = false;
          }
        },
      },
    ],
  }));
}

export default { id: "atuin-history", setup };
