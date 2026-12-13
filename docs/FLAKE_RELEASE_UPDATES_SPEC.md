# Flake Stable-Release Input Updater Specification

This document is the shared contract for epic `nix-dsm` (authored under
`nix-dsm.1`). It defines discovery, annotation grammar, stable-version
resolution, schemas, exit codes, fail-closed guarantees, Dagu handoff
boundaries, and file ownership so downstream stories (`nix-dsm.2` through
`nix-dsm.9`) can be implemented independently without guessing semantics.

The unified Dagu workflow (`hosts/modules/linux/shared/dagu/dags/nix-update.yaml`)
remains the single orchestrator producing one update PR. Do not add Renovate or
a duplicate repository registry.

---

## 1. Runtime, Parser, and Pinned-Source Feasibility

### Selected Stack

- **Language**: Python 3 (`pkgs.python3`, pinned `3.14.10` in `flake.lock`).
- **Nix CST Parser**: `pkgs.python3Packages.tree-sitter` (`0.25.2`) with
  `pkgs.tree-sitter-grammars.tree-sitter-nix` (`0.3.0-unstable-2025-12-03`).
  Provides exact UTF-8 byte spans (`[start_byte, end_byte)`), 1-based line and
  UTF-8 byte column positions, and comment nodes without evaluating Nix
  (`nix eval` is never used for discovery).
- **Regex Engine**: `pkgs.python3Packages.google-re2` (RE2 linear-time engine).
  Eliminates catastrophic backtracking (ReDoS) over remote tag strings and
  natively supports both `(?<version>...)` and `(?P<version>...)` named capture
  groups.
- **Schema Validation & Tests**: `pkgs.python3Packages.jsonschema` and
  `pkgs.python3Packages.pytest` (offline fixture tests).
- **HTTP Client**: Python standard library (`urllib.request`, `ssl`, `json`)
  against trusted `https://api.github.com` endpoints only.

### Pinned Feasibility Evidence

Verified against the repository's pinned `nixpkgs`
(`rev: 2bfc080955153be0be56724be6fa5477b4eefabb`) without updating any flake
inputs or adding custom derivations:

- `tree-sitter-grammars.tree-sitter-nix` exposes a shared library at
  `<out>/parser` loadable via `ctypes.CDLL` and
  `tree_sitter.Language(lib.tree_sitter_nix())`.
- Parsing a sample flake with `# nix-update: skip` and
  `pi.url = "github:earendil-works/pi/v1.7.0";` succeeds with
  `root_node.type == "source_code"`, `has_error == False`, exact comment node
  detection, and exact byte-slice extraction of the URL and ref.
- `re2.fullmatch` succeeds on both
  `^release-(?P<version>[0-9]+\.[0-9]+\.[0-9]+)$` and
  `^release-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$`, extracting `"1.2.3"` from
  `"release-1.2.3"`.

---

## 2. File Ownership Map

To avoid merge conflicts across parallel stories, each story owns distinct
files:

| Path | Owner Story | Responsibility |
| --- | --- | --- |
| `docs/FLAKE_RELEASE_UPDATES_SPEC.md` | `nix-dsm.1` | Shared contract (this document) |
| `scripts/flake-release-updater/schemas/*.schema.json` | `nix-dsm.1` | Versioned JSON schemas (`1.0`) |
| `scripts/flake-release-updater/flake_release_updater/__init__.py` | `nix-dsm.1` | Public package facade for shared types |
| `scripts/flake-release-updater/flake_release_updater/models.py` | `nix-dsm.1` | Shared enums, dataclasses, invariant validators |
| `scripts/flake-release-updater/tests/test_contracts.py` | `nix-dsm.1` | Positive/negative contract & feasibility tests |
| `scripts/flake-release-updater/flake_release_updater/discovery.py` | `nix-dsm.2` | Structural `flake.nix` CST discovery & lock corroboration |
| `scripts/flake-release-updater/flake_release_updater/annotations.py` | `nix-dsm.3` | Adjacent `# nix-update:` comment parsing & RE2 validation |
| `scripts/flake-release-updater/flake_release_updater/github_resolver.py` | `nix-dsm.4` | Read-only GitHub release & authoritative tag resolver |
| `scripts/flake-release-updater/flake_release_updater/planner.py` | `nix-dsm.5` | Pure plan builder & human/JSON formatting |
| `scripts/flake-release-updater/flake_release_updater/editor.py` | `nix-dsm.5` | Transactional byte-span source editor |
| `scripts/flake-release-updater/flake_release_updater/cli.py` | `nix-dsm.6` | CLI entry point (`discover`, `plan`, `apply`) |
| `infra.nu`, `flake.nix` (`devShells.default`) | `nix-dsm.6` | `infra.nu` subcommand & devShell runtime wiring |
| `hosts/modules/linux/shared/dagu/dags/nix-update.yaml` | `nix-dsm.7` | Unified Dagu workflow integration & reporting |
| `scripts/flake-release-updater/tests/test_adversarial_*.py` | `nix-dsm.8` | Adversarial regression & orchestration coverage |
| `docs/FLAKE_RELEASE_UPDATES.md` | `nix-dsm.9` | Operator policy docs & controlled Pi plan validation |

---

## 3. Structural Flake Input Discovery

### Supported Declaration Forms & Spans

Discovery inspects only the top-level `inputs` attrset of `flake.nix` using
`tree-sitter-nix`:

1. **Dotted URL declarations**:
   `inputs.pi.url = "github:earendil-works/pi/v1.7.0";`
   (or `pi.url = "...";` inside `inputs = { ... };`)

2. **Nested input attrsets**:

   ```nix
   pi = {
     url = "github:earendil-works/pi/v1.7.0";
     flake = false;
     inputs.nixpkgs.follows = "nixpkgs";
   };
   ```

3. **Quoted attribute names**:
   `"my-input".url = "github:owner/repo/v1.0.0";` or
   `"my-input" = { url = "..."; };`

All `ByteSpan` records use half-open UTF-8 byte offsets `[start_byte, end_byte)`
with `start_byte < end_byte`, and 1-based `start_line` / UTF-8 byte `start_col`
(matching `tree-sitter` `point + 1`):

- `binding_span`: the outer top-level input binding (`pi = { ... };` or
  `pi.url = "...";`), enabling `nix-dsm.3` to resolve comments attached to the
  outer binding as well as the inner `url` binding.
- `url_span`: the full `url` RHS AST node (including quotes for literal strings,
  or the full expression for `dynamic_url`).
- `ref_span`: the exact raw byte slice of `<ref>` inside the literal string
  (present only for editable GitHub URLs with a `<ref>`).

### Non-Inputs and Exclusions

- `follows` declarations (`inputs.nixpkgs.follows = "nixpkgs";`) and nested
  dependency overrides (`inputs.bun2nix.inputs.systems.follows = ...`) are
  **never** treated as top-level inputs.
- `flake = false;` is recorded as `is_flake = false` metadata on the input
  record; it does not disqualify a literal GitHub release-tagged input.
- Dynamic, interpolated, or computed `url` expressions (e.g.,
  `"github:o/r/${ver}"`, `url = someVar;`) are classified as `dynamic_url`
  without evaluating Nix and are never edited.

### Supported GitHub URL Forms & Query Allowlist

Only literal double-quoted strings without Nix escape sequences in the ref
segment matching the GitHub flake URL scheme are eligible for advancement:

- **Editable release-ref form**:
  `github:<owner>/<repo>/<ref>` with optional query string (`?<query>`), where:
  - `<owner>` and `<repo>` match `^[A-Za-z0-9_.-]+$`
  - `<ref>` is a single path segment matching `^[A-Za-z0-9._+-]+$` (no `/`, `?`,
    `#`, quotes, backslashes, whitespace, or `${`)
  - **Query parameter allowlist**: only understood non-identity parameters
    (`dir`, `shallow`, `submodules`) are allowed and preserved byte-for-byte.
    `dir` is also exposed as `github.subdir`. Any identity-overriding or
    unrecognized query parameter (e.g. `ref=`, `rev=`, `narHash=`, `host=`)
    causes classification as `unsupported_url_form` (no edit).
- **No-ref GitHub form**:
  `github:<owner>/<repo>` (including legacy leading-slash
  `github:/<owner>/<repo>` as seen in `tmux-tokyo-night`) with optional query
  string -> classified as `no_ref`. Kept on ordinary `nix flake update`
  behavior.
- **Unsupported URL forms**:
  `path:...`, `https://...`, `git+https://...`, `gitlab:...`, `sourcehut:...`,
  `tarball`, multi-segment refs (`github:o/r/heads/main`), or malformed
  `github:` URLs -> classified as `unsupported_url_form` (non-error, never
  edited).

### Source vs `flake.lock` Precedence

- `flake.nix` is the **sole source of truth** for repository identity (`owner`,
  `repo`) and configured `ref`.
- `flake.lock` is read only for advisory corroboration (`lock_corroboration`).
  Lookup **must** follow `nodes[root].inputs[input_name]` (e.g. in this repo,
  `nixpkgs` maps to `nixpkgs_6`, not `nodes.nixpkgs`).
- Corroboration statuses:
  - `not_applicable`: non-GitHub input (`path`, `tarball`, `dynamic_url`).
  - `matched`: lock node exists and `original.owner`/`original.repo` match
    `flake.nix` (case-insensitive for GitHub owner/repo, e.g., `nixos` vs
    `NixOS`) and `original.ref` matches `flake.nix` ref.
  - `missing_lock_file`: `flake.lock` does not exist.
  - `malformed_lock`: `flake.lock` is not valid JSON or lacks `root`/`nodes`.
  - `missing_node`: input is absent from `nodes[root].inputs`.
  - `repo_mismatch`: lock `original.owner`/`repo` differs from `flake.nix`
    (takes precedence over `stale_ref` when both disagree).
  - `stale_ref`: lock `original.ref` differs from `flake.nix` ref.
- Lock corroboration is **informational**: it never overrides `flake.nix`,
  never blocks release discovery, and never assumes `locked.rev` implies a tag.

### Conservative Ref Classification & Precedence

Annotation validation runs **before** ref classification: a malformed or
conflicting `# nix-update:` directive on any input (including a `commit_pin` or
`no_ref` input) always fails closed with `annotation_error`.

| Condition | Classification | Remote Check? |
| --- | --- | --- |
| `# nix-update: skip` annotation present | `skipped_by_annotation` | No |
| Dynamic/interpolated URL | `dynamic_url` | No |
| Non-GitHub or unsupported URL form | `unsupported_url_form` | No |
| GitHub URL without `<ref>` | `no_ref` | No |
| `<ref>` matches `^[0-9a-fA-F]{40}$` (40-hex commit SHA) | `commit_pin` | No |
| Custom `version-regex` annotation present | `candidate_custom_regex` | Yes |
| `<ref>` matches default strict stable SemVer (`^v?(0\|[1-9][0-9]*)\.(0\|[1-9][0-9]*)\.(0\|[1-9][0-9]*)(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$`) | `candidate_semver` | Yes |
| Any other `<ref>` (e.g., `nixos-unstable`, `master`, `nixos-26.05`, `v1.0.0-rc.1`) | `branch_or_non_semver` | No |

---

## 4. Adjacent `# nix-update:` Annotation Grammar

### Syntax

Detect the reserved directive prefix **before** validating the body:

```text
^#\s*nix-update:(?P<raw_body>.*)$
```

Trim horizontal whitespace on `raw_body`. Empty `raw_body` is an
`annotation_error`. Supported directive bodies (case-sensitive keys):

1. **Explicit skip**:

   ```nix
   # nix-update: skip
   ```

   Freezes source-ref advancement for this input and suppresses all GitHub API
   calls for it. It does **not** prevent a downstream `nix flake update` from
   refreshing the lock file for the currently configured ref.

2. **Custom version regex**:

   ```nix
   # nix-update: version-regex=^release-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$
   ```

   (Both `(?<version>...)` and `(?P<version>...)` are accepted natively by RE2.)

### Regex Validation Rules

- Executed with `google-re2` (`re2.fullmatch`), guaranteeing linear-time
  execution.
- Maximum pattern length: `256` characters.
- Must compile under RE2 without error.
- Must define **exactly one** named capture group named `version` (checked via
  `re2.compile(pat).groupindex` and rejecting duplicate `(?<version>` /
  `(?P<version>` declarations). Additional unnamed groups are permitted.
- Must match the **entire** tag string (`fullmatch` semantics).
- The input's **current** `<ref>` must match the `version-regex` and capture a
  valid strict **stable** SemVer (no prerelease suffix); otherwise fail closed
  with `annotation_error` so typos are caught immediately.
- Every remote release `tag_name` candidate must also match `fullmatch` and
  capture strict **stable** SemVer; non-matching or prerelease-capturing remote
  tags are excluded as ineligible candidates.
- Backslashes in `#` comments are literal regex escapes (no Nix string
  unescaping).

### Comment Adjacency & Association Rules

Only single-line `#` comments inside the top-level `inputs` attrset (or
immediately above top-level `inputs.<name>` bindings) are scanned. Block
comments (`/* ... */`) are not supported for directives.

A `# nix-update:` comment attaches to an input if and only if it is in one of
these unambiguous positions:

1. **Preceding contiguous comment-only block** immediately above:
   - `binding_span` (`inputs.<name>.url = "...";` or `<name> = { ... };`)
   - `url = "...";` inside `<name> = { ... };`
   Every line in the preceding block must be a comment-only line (no code on
   the same line). A trailing comment on input A **never** starts a preceding
   block for input B. Any blank or whitespace-only line breaks association.
2. **Trailing inline comment** on the same line as `url = "...";` or on the
   closing line of a one-line nested binding
   (`a = { url = "..."; }; # nix-update: skip`).

### Malformed & Ambiguous Directives (Fail-Closed)

The following conditions **must** produce an `annotation_error` with file path,
line number, and input name (if known), and **must never** be silently ignored:

- Empty or unknown directive key (`# nix-update:`, `# nix-update: foo=bar`).
- Duplicate directive on the same input (including directives on both
  `binding_span` and inner `url =`).
- Conflicting directives on the same input (`skip` + `version-regex=`).
- Orphaned `# nix-update:` comment separated by a blank line or not adjacent to
  any input declaration.
- `# nix-update:` comment attached to a `follows` binding or nested
  `inputs.<subinput>`.
- Invalid RE2 syntax, pattern length > 256, missing/duplicate `version` group,
  or `version-regex` failing to match the input's own current ref.

---

## 5. Stable-Version Policy & Resolution Rules

### Candidate Discovery & Pagination

- Fetch GitHub Release objects from
  `GET /repos/{owner}/{repo}/releases?per_page=100` with pagination up to a
  maximum of 10 pages (1000 releases) per repository per run.
- **Truncated pagination is fail-closed**: if page 10 still advertises a `next`
  page, enumeration is incomplete -> report `api_error` (`pagination_truncated`)
  rather than claiming `up_to_date`, `no_stable_releases`, or a false highest
  release.
- **No tag-list or default-branch fallback**: if complete enumeration yields
  zero eligible stable releases, report `no_stable_releases` (non-error, no
  edit).
- Exclude any release where:
  - `draft == true`, OR
  - `prerelease == true`, OR
  - `tag_name` fails the safe literal ref grammar (`^[A-Za-z0-9._+-]+$`), OR
  - `tag_name` does not match the active version grammar, OR
  - extracted version contains a SemVer prerelease identifier (`-alpha`,
    `-rc.1`, etc.).

### Authoritative Ref Verification (No 404 Ambiguity)

- Use `GET /repos/{owner}/{repo}/git/matching-refs/tags/{ref}` and
  `GET /repos/{owner}/{repo}/git/matching-refs/heads/{ref}` (URL-encoded
  `{ref}`), filtering the returned array for exact `ref == "refs/tags/{ref}"`
  and `ref == "refs/heads/{ref}"`.
- Because `matching-refs` returns HTTP `200` with `[]` when a ref does not
  exist, HTTP `404` unambiguously indicates a repository/endpoint failure
  (`api_error`), never a normal ref miss.
- **Current ref outcomes**:
  - Exists only as tag -> eligible for upgrade comparison.
  - Exists only as branch -> `branch_ref_detected` (non-error, no edit).
  - Exists as both branch and tag -> `ambiguous_ref_collision` (non-error, no
    edit).
  - Exists as neither -> `current_ref_missing` (non-error, no edit).
- **Winning target ref outcomes** (no silent fallback to older releases):
  - Must exist as exact `refs/tags/{target}` and must not exist as
    `refs/heads/{target}`.
  - Missing target tag -> `target_ref_missing` (non-error, no edit).
  - Branch+tag collision on target -> `target_ref_collision` (non-error, no
    edit).

### Comparison, Build Metadata, Equal Aliases, and No-Downgrade

- Compare versions strictly by numeric tuple `(major, minor, patch)`. Never use
  lexical string sorting or GitHub `published_at` timestamps.
- **Build metadata (`+...`)**: per SemVer 2.0.0, build metadata does not affect
  precedence.
- **No-downgrade**: if highest eligible `(major, minor, patch)` < current
  `(major, minor, patch)`, report `current_newer_than_latest` (non-error, no
  edit).
- **Equal-version aliases**: if highest eligible `(major, minor, patch)` ==
  current `(major, minor, patch)` (e.g., `v1.7.0` vs `1.7.0` or `v1.7.0+a` vs
  `v1.7.0+b`), report `up_to_date` (no churn).
- **Tie-breaking among strictly higher equal-precedence candidates**: select
  the lexicographically smallest `tag_name` for deterministic output.
- **Exact tag preservation**: rewrite the source ref span to the exact upstream
  `tag_name` returned by the selected GitHub release (already validated against
  `^[A-Za-z0-9._+-]+$`).

### Error Handling, Transport Security & Bounds

- Trusted origin only: `https://api.github.com/repos/{owner}/{repo}/...` with
  URL-encoded validated path segments.
- **Redirect & pagination safety**: validate every redirect and `Link` next URL
  stays on `https://api.github.com` for the expected repository path; never
  forward `Authorization` headers off-origin.
- Optional bearer token via `GITHUB_TOKEN` or `GH_TOKEN`; never log tokens or
  `Authorization` headers in stdout, stderr, plans, or error messages.
- Bounded timeouts (15s connect/read), bounded retries (max 2 retries on
  transient `5xx`/network errors), bounded single response size (10 MiB), and
  bounded per-run request count.
- Require `tag_name` (str), `draft` (bool), and `prerelease` (bool) on every
  release object; missing or wrong-typed fields produce `api_error`.
- HTTP `401`, `403`, `404`, `429`, `5xx`, network errors, and malformed JSON
  produce `api_error` and **never** masquerade as `up_to_date`.

---

## 6. Fail-Closed Editing, CLI & Dagu Handoff Boundary

### Transactional Source Editing

- **No partial edits**: if any input has a required error (`annotation_error`,
  `discovery_error`, `api_error`, `schema_error`, `edit_conflict`, `io_error`),
  `apply` aborts before writing `flake.nix`.
- **Span & pre-replacement verification**: reject reversed, out-of-range,
  overlapping, or misattributed spans (`edit_conflict`). Apply all edits to an
  in-memory buffer, **reparse the proposed buffer with `tree-sitter-nix`** to
  verify zero syntax errors and that every edited input resolves to the exact
  intended owner/repo/query/target ref, re-verify `flake.nix` SHA-256 against
  the planned digest, then write to a same-directory temp file with preserved
  permissions and atomically replace via `os.replace`.
- **Concurrency assumption**: POSIX `os.replace` is atomic for readers, not a
  hardware CAS against uncooperative concurrent writers. Single-writer /
  cooperating-writer execution (as in Dagu's isolated repo checkout) is
  assumed; digest re-verification catches drift prior to replacement.

### Machine Output, Ordering & Exit Codes

- `discover` emits `inventory.schema.json` on stdout; `plan` and `apply` emit
  `plan.schema.json` on stdout. Human diagnostics go to stderr.
- On pre-inventory I/O failure (e.g. unreadable `flake.nix`), `flake_sha256` is
  `null` and `errors` contains an `io_error` entry.
- Deterministic ordering: `inputs`/`entries` sorted by `input_name`, `errors`
  sorted by `(line or 0, input_name or "", code)`.
- Normal non-editable statuses are NOT errors (exit `0`).
- **Exit-code precedence** (highest wins on mixed failures): `2` > `3` > `1` >
  `0`.

| Exit Code | Meaning |
| --- | --- |
| `0` | Success (updates planned/applied, or clean no-op with only non-error statuses) |
| `1` | Operational failure (`api_error`, `edit_conflict`, `io_error`) |
| `2` | CLI usage error or schema/invariant error (`schema_error`) |
| `3` | Configuration/source error (`annotation_error`, `discovery_error`) |

### Dagu (`nix-dsm.7`) & CLI (`nix-dsm.6`) Boundary

- Release advancement runs in `nix-update.yaml` after `prepare_repo` and before
  `update_flake`, gated by `UPDATE_FLAKE == "true"`.
- Release-updater failures (non-zero exit) are **terminal** (do not set
  `continue_on: failure: true`, and never route them to `pi_fix_*` AI repair).
- Store JSON/human plan artifacts outside the git checkout under
  `/var/lib/dagu/` (e.g. `/var/lib/dagu/release-update-plan.json`), cleaned in
  `prepare_repo`, so `git add -A` in `commit_and_pr` never stages them.
- If release advancement succeeds and edits `flake.nix`, but the subsequent
  `nix flake update` fails, report explicitly that `flake.nix` was advanced
  while lock refresh failed.
- Existing `./infra.nu nix-update [packages...]` remains strictly for package
  updates; expose release updates via a distinct subcommand.

---

## 7. Shared Schemas (`schema_version: "1.0"`)

Machine-readable JSON schemas live in `scripts/flake-release-updater/schemas/`:

- `inventory.schema.json`: output of `discover` (`flake_path`, `flake_sha256`,
  `inputs[]`, `errors[]`).
- `candidate.schema.json`: per-input release candidate record (`tag_name`,
  `version`, `major`, `minor`, `patch`, `build_metadata`, `release_id`,
  `html_url`, `published_at`).
- `plan.schema.json`: output of `plan` and `apply` (`schema_version`, `mode`,
  `flake_path`, `flake_sha256`, `summary`, `entries[]`, `errors[]`).
