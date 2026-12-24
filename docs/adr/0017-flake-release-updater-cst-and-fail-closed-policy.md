---
area: automation
status: accepted
date: 2026-12-23
---

# CST-only fail-closed flake release updater inside the Dagu nix-update DAG

`scripts/flake-release-updater` discovers and edits `flake.nix` inputs strictly
through a `tree-sitter-nix` CST and byte-span replacement (never `nix eval`),
validates custom `# nix-update: version-regex=` patterns with `google-re2`,
resolves upgrades only from non-draft, non-prerelease GitHub Releases verified
via `git/matching-refs`, and runs inside the existing Dagu `nix-update` workflow
so all updates land in a single PR.

## Considered Options

- **Renovate or a separate update bot/registry** — splits flake updates across
  competing PRs and duplicates update policy outside `flake.nix`.
- **`nix eval` or regex-based `flake.nix` rewriting** — evaluates Nix code for
  discovery or risks corrupting comments, formatting, and dynamic URLs.
- **Falling back to raw git tags or `published_at` timestamps** — risks
  promoting prereleases, branches, or backdated tags; `matching-refs` returns
  HTTP `200 []` on a missing ref, eliminating `404` ambiguity between a missing
  ref and a repository/API error.
- **Routing updater failures to AI repair (`pi_fix_*`) in Dagu** — unsafe for
  annotation, schema, or API policy errors; failures must be terminal.

## Consequences

- **Fail-closed transactional edits**: any malformed or orphaned `# nix-update:`
  annotation, truncated release pagination (>1000 releases), API error, or span
  conflict aborts before writing `flake.nix`; proposed edits are reparsed with
  `tree-sitter-nix` and SHA-256-checked before atomic `os.replace`.
- **Source-of-truth precedence**: `flake.nix` is authoritative and `flake.lock`
  is advisory corroboration only; equal-precedence aliases (`v1.7.0` vs `1.7.0`)
  and downgrades produce no edit.
- **Artifact hygiene**: Dagu stores plan artifacts under `/var/lib/dagu/`
  outside the git checkout so `git add -A` never stages them.
- **Fail-loud Beads availability gate**: `nix-update` probes `bd` with backoff
  in `check_beads` before modifying the repo (and again around
  `research_upgrades`, which otherwise exits `0` when Beads is down), relying on
  `DAGU_ENV_PASSTHROUGH_PREFIXES` on `systemd.services.dagu` because Dagu strips
  host environment variables from step processes.
