# Agent Skills Audit: Deterministic Scripting & Robustness Opportunities

**Beads Issue:** `nix-ypv`
**Date:** 2026-12-15
**Scope:** Read-only audit of all discovered agent skills across `nix-config`
and active local skill directories.

## 1. Discovery Method & Complete Inventory

### Commands Executed

```bash
# Repository skill sources
find . -name "SKILL.md" -not -path "./.git/*" | sort
find . -maxdepth 4 -iname "*skill*" -not -path "./.git/*" | sort

# Active skill directories (symlink resolution and counts)
# Inspected: ~/.pi/agent/skills, ~/.gemini/antigravity-cli/skills,
# ~/.gemini/antigravity-cli/builtin/skills, ~/.claude/skills,
# ~/.agents/skills, ~/.codex/skills, ~/.config/opencode/skills
```

### Active Directory Summary

| Directory | Real Path | Entries | Notes |
| --- | --- | ---: | --- |
| `~/.pi/agent/skills` | `~/.pi/agent/skills` | 41 | Primary Home Manager skill target |
| `~/.gemini/antigravity-cli/skills` | `~/.pi/agent/skills` | 41 | Symlink to `~/.pi/agent/skills` |
| `~/.gemini/antigravity-cli/builtin/skills` | `~/.gemini/antigravity-cli/builtin/skills` | 20 | Antigravity CLI built-ins (excluded) |
| `~/.claude/skills` | `~/.claude/skills` | 42 | 41 skills + `claude-code-home-manager` plugin dir |
| `~/.agents/skills` | `~/.agents/skills` | 41 | Cross-runtime alias managed by Home Manager |
| `~/.codex/skills` | `~/.config/opencode/skills` | 18 | Symlink to `~/.config/opencode/skills` |
| `~/.config/opencode/skills` | `~/.config/opencode/skills` | 18 | Curated collection + `herdr*` (plus `.system`) |

**Total discovered:** **62** unique entries across active directories + **2**
repo-packaged but currently disabled skills (`skill-timewarrior-efficient-entry`,
`skill-tmux`) = **64** distinct skill entities accounted for.

### Ownership Classification & Explicit Exclusions

| Category | Count | Skills / Sources | Audit Disposition |
| --- | ---: | --- | --- |
| **First-Party Maintained (`nix-config`)** | **8** | `dispatch`, `wrap-up`, `ship-it`, `conventional-commits`, `beads`, `land-it`, `flux`, `timewarrior-efficient-entry` (disabled) | **In-scope** — full 6-point audit below |
| **Repo-Packaged Upstream / Vendor** | **35** | `curated-agent-skills` (14: mattpocock 7, pstack 5, addy 2), `parallel-agent-skills` (9), `crit-skills` (3), `herdr` (3), `skill-agent-browser` (1), `skill-creator` (1), `skill-reviewer` (1), `writing-skills` (1), `hunk-review` (1), `skill-tmux` (1, disabled) | **Excluded from local rewrites** — upstream-owned |
| **Runtime Built-ins & Non-Skill Dirs** | **21** | 20 Antigravity CLI built-ins in `~/.gemini/antigravity-cli/builtin/skills/*`; 1 Home Manager plugin dir (`claude-code-home-manager`) | **Excluded** — runtime/harness-managed |

---

## 2. Per-Skill Audit Matrix (First-Party Maintained Skills)

Evaluated against `skill-creator`, `skill-reviewer`, `writing-skills`, and
`writing-for-agents` guidance (progressive disclosure, low-freedom exact steps
for fragile operations, no mechanical rules left to prose when a small stdlib
validator/script eliminates failure modes, preserving human approval gates and
domain judgment).

| Skill | Authoritative Path & Assets | Judgment vs. Deterministic Split | Concrete Failure Modes | Recommendation | Priority / Effort |
| --- | --- | --- | --- | --- | --- |
| **`dispatch`** | `home/modules/modules/ai/skills/dispatch/SKILL.md` (no scripts; inline shell example only) | **Judgment:** clarifying missing task/repo, choosing slug, trusting `.envrc`, crafting prompt. **Deterministic:** multiplexer detection, `settings.json` parsing, `~` expansion, slug sanitization, `git pull --ff-only`, `git worktree add`, `.envrc` check, JSON `--argv` for `herdr-app`, `rex` launch. | Shell quoting bugs in `$TASK` / spaces in paths; silent `jq` fallback on malformed `settings.json`; accidental `direnv allow` without review; forgetting `--focus=false`; passing `--task` with `direnv exec` in `herdr-app`; orphaned worktree on launch failure; ambiguous multiplexer when both Rex and Herdr env vars are set. | **Add small script:** `scripts/dispatch_worktree.py` (stdlib Python) with `--dry-run` and JSON output. Keep `.envrc` trust approval and missing-info prompts in `SKILL.md`. | **P1 / Medium** |
| **`wrap-up`** | `home/modules/modules/ai/skills/wrap-up/SKILL.md` (`scripts/wait-for-pr-checks.py`, `references/check-policy.md`, `tests/`) | **Judgment:** merge strategy when ambiguous, ticket update summary. **Deterministic:** Step 1 check-wait (**already scripted**), Step 2 merge-state re-verification (`MERGED`), dirty check, linked worktree detection, `git worktree remove` + `git branch -d/-D`, active-CWD handling, Step 3 ticket-ID extraction. | Premature worktree/branch deletion if `gh pr view` re-check is skipped or merge-queue `OPEN` is misread; deleting dirty worktree; failing mid-cleanup when CWD is inside the worktree; `git branch -d` failing on squashed/rebased PRs. | **Add small script:** `scripts/cleanup_worktree.py` (stdlib Python) for Step 2 safe cleanup with `--dry-run` and JSON output. | **P1 / Small–Medium** |
| **`timewarrior-efficient-entry`** | `packages/skill-timewarrior-efficient-entry/SKILL.md` (`scripts/tag_*.py` + `tests/`, currently **unused** by `SKILL.md`) | **Judgment:** activity descriptions, deciding whether to backfill gaps. **Deterministic:** querying existing tags, detecting duplicates/typos, extracting recent tags from `timew export` JSON. | `SKILL.md` instructs `timew export :day \| grep -o '"tags":\[[^]]*\]'` and `grep -o '"dev"'` — brittle regex scraping of JSON; bundled tested Python scripts sit unused; missing `timew` dependency check. | **Tighten instructions & wire existing scripts:** Update `SKILL.md` to invoke `scripts/tag_*.py` via `python3` instead of `grep` scraping. | **P2 / Small** |
| **`conventional-commits`** | `home/modules/modules/ai/skills/conventional-commits/SKILL.md` (`references/full-spec.md`, `references/common-patterns.md`, no scripts) | **Judgment:** choosing commit type, scope, and *why* in body; splitting disjoint changes. **Deterministic:** Conventional Commits 1.0.0 grammar, subject length, lowercase description, no trailing period, body wrap, emoji-prefix policy, VCS detection (`.jj/` vs `.git/`). | Headers exceeding length limits, capitalized description, trailing periods, or emoji prefixes when repo `commitizen` config forbids them (`AGENTS.md` forbids emojis while `SKILL.md` table shows emojis); shell `!` history expansion. | **Add small validator + tighten instructions:** Add zero-dep `scripts/validate_commit_msg.py` (stdin/file, JSON, exit 0/2) and align emoji guidance with `AGENTS.md`. | **P2 / Small** |
| **`flux`** | `packages/skill-flux/SKILL.md` (`references/*.md`, no scripts) | **Judgment:** root-cause diagnosis of Kubernetes/Flux reconciliation failures, remediation. **Deterministic:** listing Flux CRDs, reading `.status.conditions` and `lastObservedGeneration`. | `SKILL.md` recommends `kubectl get fluxcd.io` (invalid kubectl resource alias; should be `flux get all -A` or explicit CRDs); `kubectl logs ... -f` hangs non-interactive agent shells. | **Tighten instructions:** Fix invalid `kubectl get fluxcd.io` and hanging `-f` flag; prefer bounded `--tail=100` / `-o json`. | **P3 / Small** |
| **`land-it`** | `packages/skill-land-it/SKILL.md` (`scripts/land_rebase.py`, `references/rebase-workflow.md`, `tests/test_land_rebase.py`) | **Judgment:** resolving rebase conflicts, curating `AGENTS.md`/docs, splitting commits, PR summary. **Deterministic:** preflight, fetch, rebase, safe `--force-with-lease=<branch>:<oid>` push-plan (**already scripted**). | Well-hardened for Git; Jujutsu repos fail-closed with prose fallback (`jj_repository`). | **Leave unchanged** (already meets deterministic bar). | **P3 / None** |
| **`ship-it`** | `home/modules/modules/ai/skills/ship-it/SKILL.md` (`tests/default.nix`) | **Judgment:** honoring user boundary limits, synthesizing final summary. **Deterministic:** delegated entirely to `land-it` and `wrap-up` scripts. | Low risk — pure two-phase router with explicit phase gates. Wrapping both skills in a meta-script would bypass `land-it` curation/conflict steps. | **Leave unchanged** (pure orchestration skill). | **None** |
| **`beads`** | `home/modules/modules/ai/tools/beads/SKILL.md` (no scripts; wraps `bd` CLI) | **Judgment:** deciding what belongs in Beads vs local checklist, decomposing tasks, acceptance criteria. **Deterministic:** handled natively by `bd` CLI (`--claim`, `--json`, `bd where`, `bd ready`). | Minimal — `SKILL.md` forbids interactive `bd edit` and recommends `--json`. | **Leave unchanged** (`bd` CLI is already deterministic). | **None** |

---

## 3. Ranked Shortlist & Illustrative Script Contracts

### Rank 1 (P1): `dispatch` — `scripts/dispatch_worktree.py`

- **Steps replaced:** Steps 1–5 of `dispatch/SKILL.md` (env detection,
  `settings.json` parsing, slug sanitization, `git pull --ff-only`,
  `git worktree add`, `.envrc` check, multiplexer launch).

- **Approval gates preserved:** Missing task/repo clarification and `.envrc`
  trust approval remain explicit agent/human gates. When `.envrc` is present
  and `--allow-envrc` is **not** passed, the script stops with exit code `2`
  and `status: "envrc_approval_required"` listing the `.envrc` path so the
  agent can inspect and ask the user.

- **Interface:**

  ```bash
  python3 scripts/dispatch_worktree.py \
    --repo <path> --name <slug> --task <prompt> \
    [--agent pi] [--multiplexer auto|rex|herdr-app] \
    [--focus] [--allow-envrc] [--dry-run]
  ```

  The shipped helper also takes `--ticket <ref>` and `--tracker` (adapters in
  `trackers/`): it claims the ticket before launch and reports `claimed` and
  `claim_reason` in its JSON.

- **JSON Output:** `{"ok": bool, "status": "dispatched"|"dry_run"|
  "envrc_approval_required"|"blocked"|"error", "multiplexer": "rex"|"herdr-app",
  "worktree_path": "...", "branch": "...", "envrc_path": "..."|null,
  "launch_result": {...}, "message": "..."}`

- **Exit codes:** `0` success/dry-run, `2` blocked (dirty/diverged pull,
  ambiguous multiplexer, untrusted `.envrc`), `3` missing dependency (`git`,
  `rex`, `herdr-app`, `direnv`), `4` runtime/launch error.

- **Dependencies:** Python 3 stdlib only (no `jq` required).

- **Tests needed:** Fixtures for Rex env, Herdr env, ambiguous both-set env,
  paths with spaces, malformed `settings.json`, existing vs new branch,
  `.envrc` present without `--allow-envrc` (must not run `direnv allow`),
  `--dry-run` (zero side effects), rollback/reporting on launch failure.

- **Measurable before/after reliability criteria:** 0 shell-quoting or
  JSON-escaping failures on prompts containing quotes/newlines/backticks; 100%
  deterministic fail-closed behavior on untrusted `.envrc` and ambiguous
  multiplexer state.

### Rank 2 (P1): `wrap-up` — `scripts/cleanup_worktree.py`

- **Steps replaced:** Step 2 of `wrap-up/SKILL.md` (post-merge worktree removal
  and local branch deletion).

- **Approval gates preserved:** Never deletes dirty worktrees or unmerged PRs;
  if CWD is inside the worktree, emits exact cleanup command instead of
  failing.

- **Interface:**

  ```bash
  python3 scripts/cleanup_worktree.py \
    --pr <number> [--repo <owner/name>] [--prune] [--dry-run]
  ```

- **JSON Output:** `{"ok": bool, "status": "cleaned"|"manual_cwd_required"|
  "dry_run"|"blocked"|"error", "pr_state": "MERGED"|...,
  "worktree_path": "..."|null, "branch": "...", "manual_commands": [...],
  "message": "..."}`

- **Exit codes:** `0` cleaned/dry-run/manual-commands-emitted, `2` blocked
  (`state != MERGED`, dirty worktree, protected branch), `4` `gh`/`git` error.

- **Dependencies:** Python 3 stdlib + `git` + `gh`.

- **Tests needed:** Mocked `gh` returning `OPEN`/`CLOSED`/`MERGED`; dirty
  worktree; linked worktree with CWD outside vs inside; squashed/rebased branch
  requiring `-D` after `MERGED`; paths with spaces; repeat/idempotent runs
  after already cleaned.

- **Measurable before/after reliability criteria:** 0 premature worktree/branch
  deletions when PR is `OPEN` (including merge queue); 100% clean handling of
  in-worktree CWD sessions.

### Rank 3 (P2): `timewarrior-efficient-entry` — Wire Bundled Scripts

- **Steps replaced:** Fragile `timew export ... | grep -o ...` pipelines in
  Steps 2 and 5 of `SKILL.md`.
- **Interface:** Reuse existing `scripts/tag_analyzer.py`,
  `scripts/tag_fuzzy_search.py`, and `scripts/tag_report.py` via
  `python3 scripts/<name>.py`.
- **Tests needed:** Existing pytest suite in
  `packages/skill-timewarrior-efficient-entry/tests/` plus verification that
  every command in `SKILL.md` matches the actual script CLI flags and works
  under Nix-store symlinked installation.
- **Measurable before/after reliability criteria:** 0 `grep`-over-JSON commands
  in `SKILL.md`; 100% of tag-discovery and duplicate-detection steps backed by
  tested JSON parsers.

### Rank 4 (P2): `conventional-commits` — `scripts/validate_commit_msg.py`

- **Steps replaced:** Manual Quality Checks checklist in `SKILL.md`.

- **Interface:**

  ```bash
  printf '%s\n' "$MSG" | python3 scripts/validate_commit_msg.py \
    [--max-subject 50] [--max-body-line 72] [--no-emoji]
  ```

- **JSON Output:** `{"ok": bool, "errors": [...], "warnings": [...],
  "parsed": {"type": "...", "scope": "..."|null, "breaking": bool,
  "description": "..."}}`

- **Exit codes:** `0` valid, `2` validation failed.

- **Dependencies:** Python 3 stdlib only.

- **Tests needed:** Valid/invalid headers, breaking `!` and `BREAKING CHANGE:`
  footer, emoji rejection with `--no-emoji`, body wrapping, multi-line footers,
  empty input.

- **Measurable before/after reliability criteria:** 100% of generated commit
  messages pass `commitizen` pre-commit checks on first attempt.

---

## 4. Shared Helper Opportunities & Overengineering Risks

- **Observed cross-skill patterns:**
  1. Git repository / worktree / dirty-status inspection (`land-it`, `wrap-up`,
     `dispatch`).
  2. Standard JSON output envelope (`ok`, `status`, `message`) and exit-code
     conventions (`0` ok, `2` blocked, `3` timeout/missing dep, `4` runtime
     error).
- **Recommendation — avoid a shared Python framework:**
  - Each skill in `nix-config` is packaged independently into the Nix store
    (`builtins.path` or `stdenvNoCC`) and must remain self-contained and
    portable.
  - Introducing a shared Python library across skills would add Nix packaging
    coupling, break module independence (`AGENTS.md`), and complicate testing
    for ~20–40 lines of stdlib `subprocess` code.
  - Instead, standardize on the **convention** (stdlib-only Python 3,
    `--dry-run`, JSON stdout, exit codes `0`/`2`/`3`/`4`, unit tests in
    `tests/`) while keeping each script self-contained.

---

## 5. Upstream / External Repository Scope

The following 35 packaged skills are upstream-owned and must **not** be
rewritten locally:

- `curated-agent-skills` (`packages/mattpocock-skills`,
  `packages/pstack-skills`, `packages/addy-agent-skills`) — pure prose/process
  skills; changes belong in their respective upstream repos.
- `parallel-agent-skills` (`packages/parallel-agent-skills`) — upstream
  Parallel CLI skills.
- `crit-skills`, `hunk-review`, `herdr*` — tool-bundled skills shipped by their
  upstream flakes/packages.
- `skill-agent-browser`, `skill-creator`, `skill-reviewer`, `writing-skills`,
  `skill-tmux` — upstream community/vendor skills.

---

## 6. Execution Strategy for Independent Agents

Follow-up implementation beads are partitioned by **source ownership** so
independent agents can execute in parallel worktrees with zero file conflicts:

1. **Track A (`home/modules/modules/ai/skills/dispatch/`):** Implement
   `scripts/dispatch_worktree.py`, unit tests, and `SKILL.md` update.
2. **Track B (`home/modules/modules/ai/skills/wrap-up/`):** Implement
   `scripts/cleanup_worktree.py`, unit tests, and `SKILL.md` Step 2 update.
3. **Track C (`packages/skill-timewarrior-efficient-entry/`):** Wire existing
   `scripts/tag_*.py` into `SKILL.md` and remove `grep`-over-JSON pipelines.
4. **Track D (`home/modules/modules/ai/skills/conventional-commits/`):** Add
   `scripts/validate_commit_msg.py`, unit tests, and align emoji guidance with
   `AGENTS.md`.
5. **Track E (`packages/skill-flux/`):** Fix invalid `kubectl get fluxcd.io`
   and hanging `kubectl logs -f` in `SKILL.md`.
6. **Final Completeness Review:** Run `nix develop -c prek run -a`, targeted
   skill unit tests, and Home Manager symlink-layout checks
   (`checks/skillspector-local-skills.nix` / module tests) before closing each
   bead.
