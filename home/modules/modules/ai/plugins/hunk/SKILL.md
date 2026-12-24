---
name: hunk-split
description: Open a new Hunk review split for the current worktree in Rex or Herdr and collect the reviewer’s inline feedback. For an already-running review use hunk-review instead.
---

# Open a Hunk review

Run `hunk-split` in the worktree (or `hunk-split /path/to/worktree`). If
there are staged changes, Hunk opens the staged diff. Staging new files is
fine: they appear in that review. With no staged changes, Hunk opens the
working-tree diff, including untracked files. `git add -N` counts as a
working-tree change.

If the staged review leaves out working-tree changes, `hunk-split` prints a
note on stderr, including that later edits to staged files are omitted. To
review both layers, open separate panes with `hunk-split --staged` and
`hunk-split --worktree`. The working-tree view shows changes relative to the
index, not the staged patch.

Keep the returned `sessionId` for each pane. Ask the reviewer to leave Hunk
open and tell you in chat when finished. Pane exit loses the live session;
it is not a completion signal.

On their signal, use **hunk-review** with that exact ID:

```sh
hunk session review <sessionId> --include-notes --json
hunk session comment list <sessionId> --type all --json
```

Summarize the feedback before proceeding. Leave the pane for the reviewer to
close. For manual launch, use **Hunk: Review Current Diff** in Rex’s palette.
Herdr 0.9.5 provides custom command keybindings rather than Rex-style palette
actions; use `prefix+alt+h`.
