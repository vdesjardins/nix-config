# Flake Stable-Release Input Updates

This guide documents the operator policy, annotation syntax, CLI usage, Dagu
workflow integration, failure recovery, and controlled Pi rollout plan for
automatically advancing stable-release GitHub flake inputs in `flake.nix`.

For the low-level implementation contract and JSON schemas, see
[FLAKE_RELEASE_UPDATES_SPEC.md](./FLAKE_RELEASE_UPDATES_SPEC.md).

---

## 1. Policy Overview

The repository uses a single unified update pipeline
([nix-update.yaml](../hosts/modules/linux/shared/dagu/dags/nix-update.yaml))
that produces one pull request. Do **not** add Renovate, a second updater
pipeline, or a duplicate per-repository registry file.

- **Single source of truth**: `flake.nix` is the sole source of truth for
  repository identity (`owner`, `repo`) and configured `ref`. `flake.lock` is
  read only for advisory corroboration (`lock_corroboration`) and never
  overrides `flake.nix`.
- **No Nix evaluation for discovery**: Inputs are parsed structurally with
  `tree-sitter-nix` (`nix eval` is never used). Edits replace only the exact
  literal `<ref>` byte span inside `flake.nix`.

### Auto-Discovered Eligibility

Only literal double-quoted GitHub flake URLs in the top-level `inputs` attrset
with a single-segment `<ref>` (`github:<owner>/<repo>/<ref>` with optional
allowed query parameters `dir`, `shallow`, or `submodules`) are eligible for
release advancement.

| Input Form / Ref | Classification | Remote Check? | Edited? |
| --- | --- | --- | --- |
| `# nix-update: skip` present | `skipped_by_annotation` | No | No |
| Dynamic/interpolated URL (`"${ver}"`, variable) | `dynamic_url` | No | No |
| Non-GitHub, multi-segment ref, or disallowed query param (`ref=`, `rev=`, `narHash=`, `host=`) | `unsupported_url_form` | No | No |
| `github:<owner>/<repo>` (no ref) | `no_ref` | No | No |
| 40-hex commit SHA (`^[0-9a-fA-F]{40}$`) | `commit_pin` | No | No |
| `# nix-update: version-regex=...` present | `candidate_custom_regex` | Yes | If newer stable release exists |
| Strict stable SemVer ref (`v1.7.0`, `1.7.0`, `v1.7.0+meta`) | `candidate_semver` | Yes | If newer stable release exists |
| Branch or non-SemVer ref (`nixos-unstable`, `master`, `nixos-26.05`, `v1.0.0-rc.1`) | `branch_or_non_semver` | No | No |

### Default SemVer & Release Selection Rules

- **Default version grammar**: strict stable SemVer with optional lowercase `v`
  prefix and optional `+build` metadata:
  `^v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$`
- **Highest-version, not newest-published**: Candidates are compared by numeric
  tuple `(major, minor, patch)`, never by lexical string order or GitHub
  `published_at` timestamps. A backported patch release published later than a
  higher minor/major release will not cause a downgrade.
- **Required GitHub Release objects**: Candidates come exclusively from
  `GET /repos/{owner}/{repo}/releases?per_page=100` (up to 10 pages / 1000
  releases). There is **no** fallback to arbitrary git tags or the default
  branch; repositories with no eligible GitHub Releases report
  `no_stable_releases` (non-error, no edit). Truncated pagination beyond 10
  pages fails closed as `api_error`.
- **Stable flags**: Any release with `draft == true` or `prerelease == true` is
  always excluded. Under the default grammar, any SemVer prerelease identifier
  (`-alpha`, `-rc.1`, etc.) is also excluded. Under a custom `version-regex`,
  prerelease checking applies to the **captured `version` group**, not the
  surrounding wrapper text—write patterns that match only trusted stable
  wrappers, not arbitrary suffixes that could admit an unflagged `-rc.1` tag.
- **Authoritative tag identity checks**: The current `<ref>` is verified via
  `GET /repos/{owner}/{repo}/git/matching-refs/tags/{ref}` and
  `GET /repos/{owner}/{repo}/git/matching-refs/heads/{ref}`.
  - A branch named like a version (`refs/heads/v1.7.0` without a tag) is
    classified as `branch_ref_detected` and never rewritten.
  - A name that exists as both a branch and a tag is classified as
    `ambiguous_ref_collision` and never rewritten.
  - A missing current tag (`current_ref_missing`) is reported without editing.
  - If the highest eligible release is older than (`current_newer_than_latest`)
    or equal in `(major, minor, patch)` precedence to (`up_to_date`) the current
    ref, the resolver returns immediately without verifying a target ref.
  - Only when a strictly higher candidate wins is the winning target `tag_name`
    verified (among strictly higher equal-precedence candidates, the
    lexicographically smallest `tag_name` wins for determinism). Missing or
    colliding target refs (`target_ref_missing`, `target_ref_collision`) are
    reported without silent fallback to older releases.
- **No-downgrade, equal aliases, and exact tag preservation**:
  - If the highest eligible release is older than the current ref, the updater
    reports `current_newer_than_latest` (no edit).
  - Equal `(major, minor, patch)` aliases (e.g. `v1.7.0` vs `1.7.0` or
    different `+build` metadata) report `up_to_date` (no churn).
  - When advancing, the exact upstream `tag_name` from the selected GitHub
    Release is written to `flake.nix`.
- **Historical pins & major-version behavior**: By default, an eligible
  SemVer-tagged input advances to the highest eligible stable release, including
  major-version upgrades (e.g. `v1.x` -> `v2.0.0`). To stay on a historical
  pin, add `# nix-update: skip`. To constrain upgrades to a specific `v`-prefixed
  major line (for example, `v1.x`), use
  `# nix-update: version-regex=^v(?<version>1\.[0-9]+\.[0-9]+)$` (note that
  unlike the default grammar, this explicit pattern requires the `v` prefix).

---

## 2. Copyable Annotation Examples

Both **dotted URL** and **nested attrset** declarations are supported.
`# nix-update:` directives must be single-line `#` comments (not `/* ... */`)
placed either in a contiguous comment block immediately above the input or its
`url =` binding (with no blank lines in between), or as a trailing inline
comment on the `url =` line.

Malformed, unknown, duplicate, conflicting, or orphaned `# nix-update:`
comments fail closed with `annotation_error` (exit code `3`).

### Default SemVer URL (No Annotation Needed)

Dotted declaration:

```nix
{
  inputs = {
    tool-dotted.url = "github:example-org/tool-dotted/v1.7.0";
  };
}
```

Nested attrset declaration:

```nix
{
  inputs = {
    tool-nested = {
      url = "github:example-org/tool-nested/v1.7.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}
```

### Custom `version-regex`

Use `version-regex=` when an upstream repository uses non-default single-segment
release tags (such as `release-1.2.3` or `pkg-2.0.1`). Custom regexes **cannot**
expand the URL/ref grammar: both the current `<ref>` and remote `tag_name` must
still be single-segment refs matching `^[A-Za-z0-9._+-]+$` (no `/` slashes)
before RE2 runs. Rules:

- Executed with `google-re2` (`re2.fullmatch` across the entire `tag_name`).
- Maximum pattern length: `256` characters.
- Must define **exactly one** named capture group named `version`, using either
  `(?<version>...)` or `(?P<version>...)` (both are native to RE2).
- Backslashes in `#` comments are literal regex escapes (e.g. `\.` matches a
  literal dot; do **not** double-escape as `\\.`).
- The input's **current** `<ref>` must match the regex and capture a strict
  stable SemVer; otherwise discovery fails closed with `annotation_error`.

Dotted declaration with `(?<version>...)`:

```nix
{
  inputs = {
    # nix-update: version-regex=^release-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$
    custom-dotted.url = "github:example-org/custom-dotted/release-1.2.0";
  };
}
```

Nested attrset declaration with `(?P<version>...)`:

```nix
{
  inputs = {
    custom-nested = {
      # nix-update: version-regex=^pkg-(?P<version>[0-9]+\.[0-9]+\.[0-9]+)$
      url = "github:example-org/custom-nested/pkg-2.0.1";
      flake = false;
    };
  };
}
```

### Explicit Opt-Out (`# nix-update: skip`)

> [!IMPORTANT]
> `# nix-update: skip` freezes **source-ref advancement** in `flake.nix` and
> suppresses GitHub API calls for that input. It is **not** a total
> `flake.lock` freeze: an intentional downstream `nix flake update` will still
> refresh `flake.lock` for the currently configured ref if that ref moves
> upstream.

Dotted declaration (preceding comment):

```nix
{
  inputs = {
    # nix-update: skip
    pinned-dotted.url = "github:example-org/pinned-dotted/v1.0.0";
  };
}
```

Nested attrset declaration (trailing inline comment):

```nix
{
  inputs = {
    pinned-nested = {
      url = "github:example-org/pinned-nested/v1.0.0"; # nix-update: skip
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}
```

### Adding Unusual Formats Without Duplicate Registries

When a new input uses an unusual tag format (e.g. `v1.2.3-stable` or
`app_1.2.3`), add an adjacent `# nix-update: version-regex=...` comment directly
next to that input in `flake.nix`. Do not add a separate YAML/JSON/Nix registry
of repositories or versions. If a tag format cannot be mapped to strict stable
SemVer, leave it unannotated (it will be classified as `branch_or_non_semver`
and preserved) or mark it with `# nix-update: skip`.

### Input Overrides (`follows`, `flake = false`, Query Parameters)

- `inputs.<dep>.follows = "..."` and nested dependency overrides are never
  treated as top-level release-tracked inputs.
- `flake = false;` is preserved and does not disqualify a literal GitHub
  release-tagged input.
- Allowed query parameters (`dir`, `shallow`, `submodules`) are preserved
  byte-for-byte when `<ref>` is updated.

---

## 3. CLI Usage (Dry-Run and Apply)

### Read-Only Local Commands & Shell Wrapper Caveat

Always run the CLI through `nix develop -c` so the pinned Python,
`tree-sitter-nix`, and `google-re2` runtime is active. The read-only
guarantees below belong to the updater itself, not to `nix develop`: if
`flake.lock` is stale, `nix develop` may refresh it unless
`--no-update-lock-file` is passed, and the devShell hook may emit setup output
before JSON. For strict read-only runs and clean JSON capture, pass
`--no-update-lock-file` and redirect stdout **inside** the shell:

```bash
# 1. Read-only local discovery (no network calls, no file writes)
nix develop --no-update-lock-file -c \
  ./infra.nu flake-release-update discover --format human

# 2. Read-only dry-run plan (local discovery + GitHub API lookup, no writes)
nix develop --no-update-lock-file -c \
  ./infra.nu flake-release-update plan --format human
# 'dry-run' is an alias for 'plan' (capture clean JSON inside the shell):
nix develop --no-update-lock-file -c bash -c \
  './infra.nu flake-release-update dry-run --format json > /tmp/plan.json'

# 3. Transactional apply (edits literal ref spans in flake.nix only)
nix develop -c \
  ./infra.nu flake-release-update apply --format json --token-env GH_TOKEN
```

### File Mutation Boundaries

- `discover`: Read-only local inspection of `flake.nix` (and optional
  `flake.lock`). No network calls, no file writes.
- `plan` / `dry-run`: Read-only discovery plus read-only GitHub API resolution.
  Never modifies `flake.nix` or `flake.lock`, never runs `nix flake update`,
  and never deploys.
- `apply`: Atomically updates literal `<ref>` spans in `flake.nix` only. Never
  modifies `flake.lock`, never runs `nix flake update`, and never deploys host
  or user configurations.

### Exit Codes (Precedence `2 > 3 > 1 > 0`)

| Exit Code | Meaning |
| --- | --- |
| `0` | Success (updates planned/applied, or clean no-op with only non-error statuses) |
| `1` | Operational failure (`api_error`, `edit_conflict`, `io_error`, missing runtime dependency) |
| `2` | CLI usage error or schema/contract violation (`schema_error`) |
| `3` | Configuration/source error (`annotation_error`, `discovery_error`) |

---

## 4. Unified Dagu Workflow Integration

In [nix-update.yaml](../hosts/modules/linux/shared/dagu/dags/nix-update.yaml),
stable-input advancement runs inside the existing scheduled workflow:

1. `prepare_repo`: Resets `/var/lib/nix-auto-update/repo` to `origin/main` on
   branch `chore/nix-update` and cleans transient artifacts under
   `/var/lib/dagu/`.
2. `check_beads`: Queries Beads, retrying with backoff for about two minutes.
   If it stays unreachable, the run stops before changing anything, and the
   Discord failure notification carries the reason
   (`/var/lib/dagu/beads-failure.txt`). `research_upgrades` repeats the check
   before and after its agent and adds a warning to the success notification.
   Dagu strips host variables from steps, so the `BEADS_*` settings reach `bd`
   only through `DAGU_ENV_PASSTHROUGH_PREFIXES` on the Dagu service.
3. `update_flake_releases` *(gated on `UPDATE_FLAKE == "true"`)*: Runs
   `./infra.nu flake-release-update apply` against
   `/var/lib/nix-auto-update/repo` (`--format json --token-env GH_TOKEN`),
   then validates and summarizes the JSON report in a second `nix develop`
   invocation before publishing `/var/lib/dagu/flake-release-update.json` and
   `/var/lib/dagu/flake-release-update-summary.txt` (outside the git worktree
   so `git add -A` never stages them). Failures are **terminal** and are never
   routed to `pi_fix_*`. Note that because the second `nix develop` evaluates
   the newly edited `flake.nix`, a lock-resolution failure can occur here
   before `update_flake` runs (leaving the raw updater output in
   `/var/lib/dagu/flake-release-update.json.tmp` without publishing the final
   report or running `update_flake`'s lock-failure diagnostic; inspect the Dagu
   step log in that case).
4. `update_flake` *(gated on `UPDATE_FLAKE == "true"`)*: Runs
   `nix flake update`. If this fails after `update_flake_releases` advanced
   `flake.nix`, `workflow_report --lock-failure-diagnostic` emits an explicit
   diagnostic to stderr and `/var/lib/dagu/lock-failure-diagnostic.txt` (also
   surfaced in the Discord failure notification).
5. `update_packages` *(gated on `UPDATE_PACKAGES == "true"`)*: Runs
   `./infra.nu nix-update`.
6. `check_changes` -> `validate` (`prek run -a`, `falcon`/`v` NixOS and
   Home Manager builds, and `checks.x86_64-linux.module-tests`) ->
   `pi_fix_1..3` (only on validation/package issues) ->
   `assert_clean` -> `generate_commit_msg` -> `commit_and_pr` ->
   `notify_discord`. Validation first stages every change (`git add --all`):
   flake builds omit untracked files, so inspect fix attempts with `git diff HEAD`.
   The failure notification names the targets that still fail validation.

---

## 5. API Credentials, Rate Limits, Errors, Retry, and Rollback

### Credentials & Rate Limits

- By default, the CLI reads `GITHUB_TOKEN` and then `GH_TOKEN` if set. Use
  `--token-env <VAR>` to require a specific variable (fails closed if unset or
  empty) or `--no-token` to force unauthenticated requests.
- Unauthenticated GitHub API requests are limited to 60 requests/hour per IP;
  authenticated requests allow 5,000 requests/hour. Dagu passes
  `--token-env GH_TOKEN` from `/var/lib/dagu/env`.
- Tokens and `Authorization` headers are never logged to stdout, stderr, plans,
  or error messages, and are never forwarded across off-origin redirects.

### Transport Bounds & Retries

- Requests are restricted to `https://api.github.com/repos/{owner}/{repo}/...`.
- Socket operations are bounded to a 15-second per-operation timeout (not a
  wall-clock request deadline); transient `5xx` and network errors retry at
  most twice. Single responses are capped at 10 MiB, release pagination is
  capped at 10 pages (1000 releases), and each run has a default per-run
  budget of **200 requests**.
- On HTTP `403`/`429`, rate-limit reset or `Retry-After` details are surfaced
  in the error message; wait until reset or configure an authenticated token
  before retrying. Repeating an identical `pagination_truncated` or
  `request_budget_exceeded` run will not resolve the error.

### Failure Recovery & Rollback

- **Pre-write abort vs. post-replace `fsync` error**: `apply` performs all
  discovery, annotation validation, GitHub resolution, in-memory editing,
  `tree-sitter-nix` re-parsing, and `flake.nix` SHA-256 verification before
  replacing `flake.nix` (assuming a cooperating single writer).
  - Exit `2`: CLI usage error or unset/empty explicit `--token-env` variable
    (pre-write abort; `flake.nix` is untouched), or a `schema_error` contract
    violation. Because final `updated` report validation runs after
    `os.replace`, inspect `git diff flake.nix` before retrying after an
    unexpected `schema_error`.
  - Exit `3` (`annotation_error` / `discovery_error`): fix the offending
    `# nix-update:` comment or `flake.nix` syntax and re-run `discover`.
    `flake.nix` is untouched.
  - Exit `1` (`api_error`, `edit_conflict`, `io_error`): usually a pre-write
    abort, **except** when `os.replace` succeeded and the subsequent parent
    directory `fsync` failed (`io_error` reporting the new `flake_sha256`).
    Always inspect `git diff flake.nix` before retrying after exit `1`.
  - In Dagu, a failed `update_flake_releases` step exits before publishing
    `/var/lib/dagu/flake-release-update.json` or the summary; inspect
    `/var/lib/dagu/flake-release-update.json.tmp` and
    `/var/lib/dagu/flake-release-update-stderr.log` before the next
    `prepare_repo` run deletes them.
- **Post-apply lock or build failure**:
  - **Locally**: Run `apply` only from a clean, isolated working tree (or after
    recording a clean baseline). If `nix flake update` or a build fails after
    `apply`, inspect `git diff flake.nix flake.lock` and revert only the
    updater-owned changes (or `git checkout -- flake.nix flake.lock` if and
    only if both files were clean before running `apply` and changes are
    unstaged).
  - **In Dagu**: A `update_flake` (`nix flake update`) failure is terminal and
    aborts before pushing; the next `prepare_repo` resets the checkout cleanly.
    By contrast, `validate` has `continue_on: failure: true` and routes build
    or lint failures into up to three `pi_fix_*` agent repair attempts; if a
    repair succeeds, `assert_clean` passes and `commit_and_pr` still opens or
    updates the PR.
  - **After a PR is merged**: Revert the PR commit with `git revert <sha>`.

---

## 6. Controlled Pi Update Plan & Compatibility Override Audit

### Live Read-Only Dry-Run Evidence (2026-12-15, Excerpt with Summarized Counts)

Executed read-only against `flake.nix` prior to advancing `pi` (no files
modified, no lock update, no build/deployment):

```text
$ nix develop -c ./infra.nu flake-release-update discover --format human
Inputs discovered: 28 | Errors: 0
  - pi: [candidate_semver] (v1.7.0)
  # (27 other inputs: 21 no_ref, 4 branch_or_non_semver, 2 unsupported_url_form)

$ nix develop -c ./infra.nu flake-release-update plan --format human
Summary: total=28 updates=1 up_to_date=0 skipped=27 errors=0
Dry-run: no source or lock files were modified.
  - pi: [update_planned] v1.7.0 -> v1.10.0 - stable release v1.10.0 (1.10.0) available
```

### Pi Compatibility Override Audit (`home/modules/modules/ai/agents/pi/default.nix`)

Prior to `nix-71i`,
[home/modules/modules/ai/agents/pi/default.nix](../home/modules/modules/ai/agents/pi/default.nix#L32-L36)
carried a version-specific `importNpmLock` override originally added for Pi
`1.5.0` that replaced `"node_modules/@earendil-works/pi-schema"` with a
hardcoded `pi-schema-1.5.0.tgz` whenever `packageSourceOverrides` was present.

Inspection of upstream `earendil-works/pi` at both `v1.7.0` and `v1.10.0`
(`nix/package.nix`, locking `packages/coding-agent/install-lock/package-lock.json`)
confirmed that upstream already packs `packages/schema` and sets
`"node_modules/@earendil-works/pi-schema" = workspacePackages + "/schema.tgz"`.
The old `1.5.0` override was therefore actively replacing upstream's bundled
`schema.tgz` with `1.5.0`. Under `nix-71i`, the obsolete override was removed
and `pi` was advanced to `v1.10.0` with targeted validation of the Home
Manager-selected `modules.ai.agents.pi.package`.

### Operational Gate & Controlled Rollout Prerequisites

Because `nix-update.yaml` defaults `UPDATE_FLAKE="true"` and
`UPDATE_PACKAGES="true"` and runs `apply` across all eligible inputs, any
unannotated SemVer-tagged input (including `pi`) will be included in the
scheduled broad update PR unless held.

- **Holding an input pending review**: Add `# nix-update: skip` above the input
  in `flake.nix` (or temporarily run Dagu with `UPDATE_FLAKE="false"`) until a
  targeted upgrade bead (such as `nix-71i`) is validated.
- **Targeted upgrade checklist**:
  1. Advance the input on an isolated branch rather than piggybacking on an
     unrelated broad flake update.
  2. Audit any local Nix overrides against the target tag's upstream build
     files and lockfiles.
  3. Run `nix flake lock --update-input <name>`, `nix develop -c prek run -a`,
     and build the **Home Manager-selected** package (e.g.
     `modules.ai.agents.pi.package`) and affected host/user targets.
  4. **Live Dagu verification**: After deploying the updated `nix-update.yaml`
     on `falcon`, run a controlled Dagu execution and verify `/var/lib/dagu/env`
     provides `GH_TOKEN` and the generated PR body separates release
     advancements, lock/package updates, and other modified files. For an
     AI-assisted run, compare the **AI Fix Summary** with the failed validation
     and the final diff. A missing-notes notice means no structured rationale
     was recorded; it does not mean validation passed without repairs.
