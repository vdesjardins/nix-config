---
name: hunk-split
description: Open a new Hunk review split for the current worktree in Rex or Herdr and collect the reviewer’s inline feedback. For an already-running review use hunk-review instead.
---

# Open a Hunk review

Run `hunk-split` in the worktree (or `hunk-split /path/to/worktree`). Keep the
returned `sessionId`. Ask the reviewer to leave Hunk open and tell you in chat
when finished. Pane exit loses the live session; it is not a completion signal.

On their signal, use **hunk-review** with that exact ID:

```sh
hunk session review <sessionId> --include-notes --json
hunk session comment list <sessionId> --type all --json
```

Summarize the feedback before proceeding. Leave the pane for the reviewer to
close. For manual launch, use **Hunk: Review Current Diff** in Rex’s palette.
Herdr 0.9.5 provides custom command keybindings rather than Rex-style palette
actions; use `prefix+alt+h`.
