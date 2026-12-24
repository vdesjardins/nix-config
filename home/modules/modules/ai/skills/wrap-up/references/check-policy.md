# Check Policy & Provider Reference

Detailed rules implemented by `scripts/wait-for-pr-checks.py` for GitHub (`gh`).

## Check State Classification

| Category | GitHub States / Buckets | Action |
| --- | --- | --- |
| **Pass** | `SUCCESS` (`bucket: pass`) | Satisfies check |
| **Pending** | `QUEUED`, `IN_PROGRESS`, `PENDING`, `EXPECTED`, `WAITING`, `REQUESTED` (`bucket: pending`) | Keep polling until timeout |
| **Fail** | `FAILURE`, `ERROR`, `TIMED_OUT`, `ACTION_REQUIRED`, `STARTUP_FAILURE`, `CANCELLED`, `STALE` (`bucket: fail`, `cancel`) | Stop immediately (`blocked`) |
| **Conditional** | `SKIPPED`, `NEUTRAL` (`bucket: skipping`) | Allowed only when `mergeStateStatus` is `CLEAN` or `HAS_HOOKS`; otherwise `blocked` |
| **Missing** | Required context from branch protection absent from reported checks | Keep polling until timeout; never treated as success |

## Empty Check Lists & Policy Permissions

- **Branch protection readable (HTTP 200)**: Required status check contexts are
  enforced. Any missing context keeps polling until timeout.
- **No branch protection (HTTP 404)**: Empty check list is permitted only when
  `mergeStateStatus` is `CLEAN` or `HAS_HOOKS`.
- **Policy permissions unavailable (HTTP 403)**: Fall back to `gh pr checks
  --required` and `statusCheckRollup`. If checks exist in `statusCheckRollup`,
  they are evaluated rather than ignored. If no checks exist at all, proceed
  only when `mergeStateStatus` is `CLEAN` or `HAS_HOOKS`.
- **CLI/API errors or rate limits**: Retried up to `--max-api-errors` (default
  3) one minute apart, then fail with exit code 4. Never treated as
  success.

## Head Revision & Pre-Merge Recheck

- The initial `headRefOid` is recorded on the first snapshot.
- If `headRefOid` changes on any subsequent poll or during the immediate
  pre-merge recheck, prior check evidence is discarded and the new head is
  evaluated from scratch. The overall deadline does not reset.
- `gh pr merge` must include `--match-head-commit <head_sha>` to prevent a
  race between the final recheck and merge execution.

## Merge Prerequisites & Merge Queues

- Drafts (`isDraft`), merge conflicts (`CONFLICTING` / `DIRTY`), requested
  changes (`CHANGES_REQUESTED`), missing reviews (`REVIEW_REQUIRED`), behind
  base (`BEHIND`), and policy blocks (`BLOCKED`) stop immediately without
  merging. `UNSTABLE` is mergeable only when GitHub reports required checks and
  all of them passed.
- Never pass `--admin` to `gh pr merge`.
- On merge-queue branches, `gh pr merge` enqueues the PR rather than merging
  immediately; Step 2 cleanup runs only after `gh pr view` confirms
  `state == "MERGED"`.
