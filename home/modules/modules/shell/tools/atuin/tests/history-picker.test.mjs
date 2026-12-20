import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, it } from "node:test";
import { pathToFileURL } from "node:url";

const piPickerSource = process.env.PI_PICKER_PATH;
const opencodePickerSource = process.env.OPENCODE_PICKER_PATH;

assert.ok(piPickerSource, "PI_PICKER_PATH must be set");
assert.ok(opencodePickerSource, "OPENCODE_PICKER_PATH must be set");

function makeFakePicker(dir, { exitCode = 0, stderr = "", queryFile, argsFile, recordedFile }) {
  const id = Math.random().toString(36).slice(2);
  const stderrFile = join(dir, `stderr-${id}.txt`);
  writeFileSync(stderrFile, stderr, "utf8");
  const scriptPath = join(dir, `fake-picker-${id}`);
  const script = `#!/bin/sh
if [ "$1" = "record" ]; then
  cat > ${JSON.stringify(recordedFile ?? join(dir, `rec-${id}.txt`))}
  exit 0
fi
printf '%s' "$*" > ${JSON.stringify(argsFile ?? join(dir, `args-${id}.txt`))}
printf '%s' "$ATUIN_QUERY" > ${JSON.stringify(queryFile)}
cat ${JSON.stringify(stderrFile)} >&2
exit ${exitCode}
`;
  writeFileSync(scriptPath, script, "utf8");
  chmodSync(scriptPath, 0o755);
  return scriptPath;
}

async function loadWithPicker(sourcePath, dir, name, pickerBin) {
  const target = join(dir, `${name}.ts`);
  const content = readFileSync(sourcePath, "utf8").replace(
    /const PICKER = "\/nix\/store\/[^"]+-atuin-prompt-picker";/,
    `const PICKER = ${JSON.stringify(pickerBin)};`
  );
  assert.ok(
    content.includes(`const PICKER = ${JSON.stringify(pickerBin)};`),
    "PICKER Nix store path replacement failed"
  );
  writeFileSync(target, content, "utf8");
  return import(pathToFileURL(target).href);
}

describe("parseAtuinSelection", () => {
  it("strips accept prefix and single trailing newline while preserving multiline prompts", async () => {
    const piMod = await import(pathToFileURL(piPickerSource).href);
    const ocMod = await import(pathToFileURL(opencodePickerSource).href);

    for (const parse of [piMod.parseAtuinSelection, ocMod.parseAtuinSelection]) {
      assert.equal(parse("Refactor auth\n"), "Refactor auth");
      assert.equal(parse("__atuin_accept__:Refactor auth\n"), "Refactor auth");
      assert.equal(parse("__atuin_accept__:Refactor auth\r\n"), "Refactor auth");
      assert.equal(parse("line 1\nline 2\n"), "line 1\nline 2");
      assert.equal(parse(""), undefined);
      assert.equal(parse("\n"), undefined);
      assert.equal(parse("__atuin_accept__:\n"), undefined);
    }
  });
});

describe("Pi AI prompt history picker extension", () => {
  it("registers ctrl+r, records interactive prompts, inserts selection without executing, and preserves draft on cancel", async () => {
    const dir = mkdtempSync(join(tmpdir(), "atuin-pi-test-"));
    try {
      const queryFile = join(dir, "query.txt");
      const argsFile = join(dir, "args.txt");
      const recordedFile = join(dir, "recorded.txt");

      const fakeSelect = makeFakePicker(dir, {
        exitCode: 0,
        stderr: "__atuin_accept__:Explain the Nix module graph\n",
        queryFile,
        argsFile,
        recordedFile,
      });
      const modSelect = await loadWithPicker(piPickerSource, dir, "pi-select", fakeSelect);

      const shortcuts = new Map();
      const handlers = new Map();
      modSelect.default({
        on(event, fn) {
          handlers.set(event, fn);
        },
        registerShortcut(key, opts) {
          shortcuts.set(key, opts);
        },
      });
      assert.ok(shortcuts.has("ctrl+r"), "ctrl+r shortcut must be registered");
      assert.ok(handlers.has("input"), "input handler must be registered");

      // Interactive input triggers prompt recording
      const inputRes = handlers.get("input")(
        { source: "interactive", text: "Add tests for prompt picker" },
        { cwd: dir }
      );
      assert.deepEqual(inputRes, { action: "continue" });
      await new Promise((r) => setTimeout(r, 150));
      assert.equal(readFileSync(recordedFile, "utf8"), "Add tests for prompt picker");

      const events = [];
      let editorText = "Explain the";
      let setCalls = 0;
      const ctx = {
        hasUI: true,
        mode: "tui",
        cwd: dir,
        ui: {
          getEditorText: () => editorText,
          setEditorText: (t) => {
            setCalls += 1;
            editorText = t;
          },
          custom: async (factory) => {
            let resolved;
            factory(
              {
                stop: () => events.push("stop"),
                start: () => events.push("start"),
                requestRender: (full) => events.push(`render:${full}`),
              },
              {},
              {},
              (val) => {
                resolved = val;
              }
            );
            return resolved;
          },
        },
      };

      await shortcuts.get("ctrl+r").handler(ctx);
      assert.deepEqual(events, ["stop", "start", "render:true"]);
      assert.equal(readFileSync(argsFile, "utf8"), "pick");
      assert.equal(readFileSync(queryFile, "utf8"), "Explain the");
      assert.equal(setCalls, 1);
      assert.equal(editorText, "Explain the Nix module graph");

      // Non-TUI mode is ignored
      let customCalled = false;
      await shortcuts.get("ctrl+r").handler({
        ...ctx,
        mode: "rpc",
        ui: { ...ctx.ui, custom: async () => (customCalled = true) },
      });
      assert.equal(customCalled, false);

      // Cancel preserves draft
      const fakeCancel = makeFakePicker(dir, {
        exitCode: 0,
        stderr: "\n",
        queryFile,
      });
      const modCancel = await loadWithPicker(piPickerSource, dir, "pi-cancel", fakeCancel);
      const cancelShortcuts = new Map();
      modCancel.default({
        on: () => {},
        registerShortcut: (k, o) => cancelShortcuts.set(k, o),
      });

      editorText = "keep my draft";
      setCalls = 0;
      await cancelShortcuts.get("ctrl+r").handler(ctx);
      assert.equal(setCalls, 0);
      assert.equal(editorText, "keep my draft");

      // Non-zero exit preserves draft
      const fakeErr = makeFakePicker(dir, {
        exitCode: 1,
        stderr: "atuin error\n",
        queryFile,
      });
      const modErr = await loadWithPicker(piPickerSource, dir, "pi-err", fakeErr);
      const errShortcuts = new Map();
      modErr.default({
        on: () => {},
        registerShortcut: (k, o) => errShortcuts.set(k, o),
      });

      editorText = "still keep draft";
      setCalls = 0;
      await errShortcuts.get("ctrl+r").handler(ctx);
      assert.equal(setCalls, 0);
      assert.equal(editorText, "still keep draft");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("OpenCode v2 AI prompt history picker TUI plugin", () => {
  it("registers ctrl+r keymap layer, inserts selection without executing, and preserves draft on cancel", async () => {
    const dir = mkdtempSync(join(tmpdir(), "atuin-oc-test-"));
    try {
      const queryFile = join(dir, "query.txt");
      const argsFile = join(dir, "args.txt");

      const fakeSelect = makeFakePicker(dir, {
        exitCode: 0,
        stderr: "__atuin_accept__:Summarize the failing checks\n",
        queryFile,
        argsFile,
      });
      const modSelect = await loadWithPicker(opencodePickerSource, dir, "oc-select", fakeSelect);
      assert.equal(modSelect.default.id, "atuin-history");

      let layerFactory;
      const events = [];
      let editorText = "Summarize";
      let setCalls = 0;
      let gotoEndCalls = 0;
      const editor = {
        isDestroyed: false,
        get plainText() {
          return editorText;
        },
        setText(t) {
          setCalls += 1;
          editorText = t;
        },
        gotoBufferEnd() {
          gotoEndCalls += 1;
        },
      };

      const renderer = {
        currentFocusedEditor: null,
        suspend: async () => events.push("suspend"),
        resume: async () => events.push("resume"),
      };

      modSelect.default.setup({
        location: { directory: dir },
        renderer,
        keymap: {
          layer(factory) {
            layerFactory = factory;
          },
        },
      });

      assert.ok(layerFactory, "keymap layer must be registered");
      const layer = layerFactory();
      assert.equal(layer.priority, 10);
      assert.equal(layer.enabled(), false, "disabled when no editor is focused");
      renderer.currentFocusedEditor = editor;
      assert.equal(layer.enabled(), true, "enabled when editor is focused");
      assert.equal(layer.commands.length, 1);
      assert.equal(layer.commands[0].bind, "ctrl+r");

      await layer.commands[0].run();
      assert.deepEqual(events, ["suspend", "resume"]);
      assert.equal(readFileSync(argsFile, "utf8"), "pick");
      assert.equal(readFileSync(queryFile, "utf8"), "Summarize");
      assert.equal(setCalls, 1);
      assert.equal(gotoEndCalls, 1);
      assert.equal(editorText, "Summarize the failing checks");

      // Cancel preserves draft
      const fakeCancel = makeFakePicker(dir, {
        exitCode: 0,
        stderr: "\n",
        queryFile,
      });
      const modCancel = await loadWithPicker(opencodePickerSource, dir, "oc-cancel", fakeCancel);
      let cancelFactory;
      modCancel.default.setup({
        location: { directory: dir },
        renderer,
        keymap: { layer: (f) => (cancelFactory = f) },
      });
      editorText = "preserve draft";
      setCalls = 0;
      await cancelFactory().commands[0].run();
      assert.equal(setCalls, 0);
      assert.equal(editorText, "preserve draft");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
