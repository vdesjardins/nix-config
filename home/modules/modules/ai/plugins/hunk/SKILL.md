---
name: hunk-split
description: Open a new Hunk review split for the current worktree in Rex or Herdr and collect the reviewer’s inline feedback. For an already-running review use hunk-review instead.
---

# Open a Hunk review

Run `hunk-split` in the worktree (or `hunk-split /path/to/worktree`). The
launcher picks the staged diff if the index has changes, otherwise the
working-tree diff. To review both layers, open separate panes with
`hunk-split --staged` and `hunk-split --worktree`.

Split reviews refresh automatically without switching layers:

- **Staged:** shows the index versus `HEAD`. Edits and new files appear
  once staged. When auto-selecting this view, the launcher warns if it is
  leaving out unstaged or untracked changes.
- **Working tree:** shows changes relative to the index, including untracked
  files and `git add -N`. Staging a change removes it from this view unless
  there are further unstaged edits.

Collect feedback before changing or staging away the lines under review.
Hunk can keep selection and comments when their anchors remain, but a comment
may stay on a line whose text changed, and a removed hunk can take its
selection and comments with it. To pause auto-refresh, launch with
`hunk-split --no-watch --worktree` (or `--no-watch --staged`).

Use `hunk show <commit>` or `hunk diff <from> <to>` for committed changes;
`hunk-split` only opens live views. Saving files does not change a review
between two fixed commits. A watched comparison using moving refs can change
when those refs move.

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
