#!/usr/bin/env python3
"""Wait for required GitHub PR checks and verify merge readiness before merging.

Deterministic helper for the wrap-up skill. Uses the pinned `gh` CLI (no
external Python dependencies) to:
  1. Resolve the exact PR and initial head commit SHA (`headRefOid`).
  2. Short-circuit idempotently if the PR is already `MERGED`.
  3. Inspect branch protection / ruleset required checks when permissions allow.
  4. Poll required checks and PR mergeability at most once a minute, for up to
     45 minutes by default, reporting progress every five minutes.
  5. If `headRefOid` changes, discard prior evidence and restart the timeout.
  6. Re-verify head SHA, required checks, and mergeability immediately before
     reporting `ready_to_merge` (and never bypass protections or use `--admin`).

Exit codes:
  0: PR is ready to merge (`ready_to_merge`) or already merged (`already_merged`)
  2: Blocked by non-transient state (failed/cancelled/stale checks, conflicts,
     draft, missing review, closed PR, policy block, no PR)
  3: Timed out waiting for pending or missing required checks
  4: Provider CLI/API error or rate limit exhausted
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
import time
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import Any, Protocol

PR_VIEW_FIELDS = (
    "number,url,state,isDraft,mergeable,mergeStateStatus,reviewDecision,"
    "headRefName,headRefOid,baseRefName,baseRefOid,statusCheckRollup,"
    "autoMergeRequest,title,body"
)

PR_CHECKS_FIELDS = (
    "bucket,completedAt,description,event,link,name,startedAt,state,workflow"
)

PENDING_STATES = frozenset(
    {"QUEUED", "IN_PROGRESS", "PENDING", "EXPECTED", "WAITING", "REQUESTED"}
)
PASS_STATES = frozenset({"SUCCESS"})
CONDITIONAL_OK_STATES = frozenset({"SKIPPED", "NEUTRAL"})
FAIL_STATES = frozenset(
    {
        "FAILURE",
        "ERROR",
        "TIMED_OUT",
        "ACTION_REQUIRED",
        "STARTUP_FAILURE",
        "CANCELLED",
        "STALE",
    }
)
CLEAN_MERGE_STATES = frozenset({"CLEAN", "HAS_HOOKS"})

DEFAULT_TIMEOUT_SECONDS = 45 * 60.0
POLL_INTERVAL_SECONDS = 60.0
PROGRESS_INTERVAL_SECONDS = 5 * 60.0
DURATION_RE = re.compile(r"(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?")


def parse_duration(text: str) -> float:
    """Parse `90m`, `1h30m`, `45s`, or a bare number of seconds."""
    if text.isdecimal():
        seconds = int(text)
    else:
        match = DURATION_RE.fullmatch(text)
        hours, minutes, secs = match.groups() if match else (None, None, None)
        seconds = int(hours or 0) * 3600 + int(minutes or 0) * 60 + int(secs or 0)
    if seconds <= 0:
        raise argparse.ArgumentTypeError(
            f"invalid duration {text!r}: use e.g. 90m, 1h30m, 45s, or seconds"
        )
    return float(seconds)


def build_resume_command(
    *,
    script: str,
    worktree: str,
    pr_ref: str,
    repo: str | None = None,
    timeout: str | None = None,
) -> str:
    args = [script]
    if timeout:
        args.extend(["--timeout", timeout])
    if repo:
        args.extend(["-R", repo])
    args.append(pr_ref)
    return f"cd {shlex.quote(worktree)} && {shlex.join(args)}"


@dataclass
class CommandResult:
    returncode: int
    stdout: str
    stderr: str


class CommandRunner(Protocol):
    def __call__(self, args: list[str]) -> CommandResult: ...


def default_runner(args: list[str]) -> CommandResult:
    proc = subprocess.run(args, capture_output=True, text=True, check=False)
    return CommandResult(proc.returncode, proc.stdout, proc.stderr)


@dataclass
class PolicyInfo:
    source: str  # "branch_protection" | "unavailable" | "none" | "error"
    required_contexts: set[str] = field(default_factory=set)
    error: str | None = None


@dataclass
class Evaluation:
    decision: str  # "already_merged" | "ready" | "wait" | "blocked" | "error"
    reason: str
    message: str
    head_sha: str | None = None
    pr_number: int | None = None
    pr_url: str | None = None
    merge_state: str | None = None
    pending_checks: list[str] = field(default_factory=list)
    failed_checks: list[str] = field(default_factory=list)
    missing_checks: list[str] = field(default_factory=list)
    passed_checks: list[str] = field(default_factory=list)
    skipped_or_neutral_checks: list[str] = field(default_factory=list)


def _gh_cmd(
    runner: CommandRunner,
    args: list[str],
    repo: str | None = None,
) -> CommandResult:
    cmd = ["gh", *args]
    if repo:
        cmd.extend(["-R", repo])
    return runner(cmd)


def fetch_pr(
    runner: CommandRunner,
    pr_ref: str | None = None,
    repo: str | None = None,
) -> tuple[dict[str, Any] | None, str | None, bool]:
    """Return (pr_json, error_message, is_not_found)."""
    args = ["pr", "view"]
    if pr_ref:
        args.append(pr_ref)
    args.extend(["--json", PR_VIEW_FIELDS])
    res = _gh_cmd(runner, args, repo=repo)
    if res.returncode != 0:
        err = (res.stderr or res.stdout).strip()
        lower = err.lower()
        if (
            "no pull requests found" in lower
            or "could not resolve to a pull request" in lower
        ):
            return None, err or "No pull request found for branch", True
        return None, err or f"gh pr view failed with exit code {res.returncode}", False
    try:
        data = json.loads(res.stdout)
    except json.JSONDecodeError as exc:
        return None, f"Invalid JSON from gh pr view: {exc}", False
    if not isinstance(data, dict):
        return None, "Unexpected non-object JSON from gh pr view", False
    return data, None, False


def fetch_required_checks(
    runner: CommandRunner,
    pr_number: int,
    repo: str | None = None,
) -> tuple[list[dict[str, Any]] | None, str | None]:
    """Return (checks_list, error_message)."""
    args = ["pr", "checks", str(pr_number), "--required", "--json", PR_CHECKS_FIELDS]
    res = _gh_cmd(runner, args, repo=repo)
    # `gh pr checks` exits 0 (pass), 1 (fail), or 8 (pending) when checks exist.
    # It may exit 1 with "no required checks reported" when none are required.
    stdout = res.stdout.strip()
    stderr = res.stderr.strip()
    if stdout:
        try:
            data = json.loads(stdout)
            if isinstance(data, list):
                return data, None
        except json.JSONDecodeError:
            pass
    combined = f"{stderr}\n{stdout}".strip()
    lower = combined.lower()
    if "no required checks" in lower or "no checks reported" in lower:
        return [], None
    if res.returncode == 0 and not stdout:
        return [], None
    return None, combined or f"gh pr checks failed with exit code {res.returncode}"


def fetch_branch_policy(
    runner: CommandRunner,
    base_ref: str,
    repo: str | None = None,
) -> PolicyInfo:
    """Query GitHub branch protection for required status check contexts."""
    endpoint = f"repos/{{owner}}/{{repo}}/branches/{base_ref}/protection"
    if repo:
        endpoint = f"repos/{repo}/branches/{base_ref}/protection"
    res = runner(["gh", "api", endpoint])
    if res.returncode == 0:
        try:
            data = json.loads(res.stdout)
        except json.JSONDecodeError as exc:
            return PolicyInfo(
                source="error", error=f"Invalid JSON from branch protection API: {exc}"
            )
        contexts: set[str] = set()
        rsc = data.get("required_status_checks") if isinstance(data, dict) else None
        if isinstance(rsc, dict):
            for ctx in rsc.get("contexts") or []:
                if isinstance(ctx, str) and ctx:
                    contexts.add(ctx)
            for chk in rsc.get("checks") or []:
                if (
                    isinstance(chk, dict)
                    and isinstance(chk.get("context"), str)
                    and chk["context"]
                ):
                    contexts.add(chk["context"])
        return PolicyInfo(source="branch_protection", required_contexts=contexts)

    err = (res.stderr or res.stdout).strip()
    lower = err.lower()
    if "404" in lower or "branch not protected" in lower:
        return PolicyInfo(source="none")
    if "403" in lower or "forbidden" in lower or "must have admin rights" in lower:
        return PolicyInfo(source="unavailable", error=err)
    return PolicyInfo(
        source="error", error=err or f"gh api failed with exit code {res.returncode}"
    )


def _classify_check(check: dict[str, Any]) -> tuple[str, str]:
    """Return (name, category) where category is pass|pending|fail|conditional_ok|unknown."""
    name = str(
        check.get("name")
        or check.get("context")
        or check.get("workflow")
        or "<unnamed-check>"
    )
    state = str(
        check.get("state") or check.get("conclusion") or check.get("status") or ""
    ).upper()
    bucket = str(check.get("bucket") or "").lower()

    if state in FAIL_STATES or bucket in {"fail", "cancel"}:
        return name, "fail"
    if state in PENDING_STATES or bucket == "pending":
        return name, "pending"
    if state in PASS_STATES or bucket == "pass":
        return name, "pass"
    if state in CONDITIONAL_OK_STATES or bucket == "skipping":
        return name, "conditional_ok"
    return name, "unknown"


def evaluate_snapshot(
    pr: dict[str, Any],
    required_checks: list[dict[str, Any]],
    policy: PolicyInfo,
    expected_head_sha: str | None = None,
) -> Evaluation:
    """Pure, deterministic evaluation of a single PR + checks + policy snapshot."""
    pr_number = pr.get("number")
    pr_url = pr.get("url")
    state = str(pr.get("state") or "").upper()
    head_sha = pr.get("headRefOid")
    merge_state = str(pr.get("mergeStateStatus") or "").upper()
    mergeable = str(pr.get("mergeable") or "").upper()
    review_decision = str(pr.get("reviewDecision") or "").upper()
    is_draft = bool(pr.get("isDraft"))

    base_kwargs = {
        "head_sha": head_sha,
        "pr_number": pr_number,
        "pr_url": pr_url,
        "merge_state": merge_state,
    }

    if state == "MERGED":
        return Evaluation(
            decision="already_merged",
            reason="already_merged",
            message=f"PR #{pr_number} is already merged.",
            **base_kwargs,
        )

    if state != "OPEN":
        return Evaluation(
            decision="blocked",
            reason="pr_not_open",
            message=f"PR #{pr_number} is in state {state or 'UNKNOWN'}, not OPEN.",
            **base_kwargs,
        )

    if not head_sha:
        return Evaluation(
            decision="error",
            reason="missing_head_sha",
            message=f"PR #{pr_number} response did not include headRefOid.",
            **base_kwargs,
        )

    if expected_head_sha and head_sha != expected_head_sha:
        return Evaluation(
            decision="blocked",
            reason="head_changed",
            message=(
                f"PR #{pr_number} head commit changed from {expected_head_sha} "
                f"to {head_sha}; prior check evidence is invalid."
            ),
            **base_kwargs,
        )

    if is_draft or merge_state == "DRAFT":
        return Evaluation(
            decision="blocked",
            reason="draft",
            message=f"PR #{pr_number} is a draft and cannot be merged.",
            **base_kwargs,
        )

    if mergeable == "CONFLICTING" or merge_state == "DIRTY":
        return Evaluation(
            decision="blocked",
            reason="conflicts",
            message=f"PR #{pr_number} has merge conflicts (mergeable={mergeable}, mergeStateStatus={merge_state}).",
            **base_kwargs,
        )

    if review_decision == "CHANGES_REQUESTED":
        return Evaluation(
            decision="blocked",
            reason="changes_requested",
            message=f"PR #{pr_number} has requested changes.",
            **base_kwargs,
        )

    if review_decision == "REVIEW_REQUIRED":
        return Evaluation(
            decision="blocked",
            reason="review_required",
            message=f"PR #{pr_number} requires approving review before merging.",
            **base_kwargs,
        )

    if merge_state == "BEHIND":
        return Evaluation(
            decision="blocked",
            reason="behind_base",
            message=f"PR #{pr_number} is behind its base branch and must be updated first.",
            **base_kwargs,
        )

    if policy.source == "error":
        return Evaluation(
            decision="error",
            reason="policy_api_error",
            message=f"Failed to read branch protection policy: {policy.error}",
            **base_kwargs,
        )

    # Determine which checks to evaluate:
    # 1. Always evaluate `required_checks` returned by `gh pr checks --required`.
    # 2. If `required_checks` is empty and policy could not confirm zero required
    #    checks (e.g., policy unavailable), also inspect `statusCheckRollup` so
    #    pending/failing checks are never silently ignored.
    checks_to_eval = list(required_checks)
    rollup = pr.get("statusCheckRollup")
    if (
        not checks_to_eval
        and policy.source != "none"
        and isinstance(rollup, list)
        and rollup
    ):
        checks_to_eval = list(rollup)

    passed: list[str] = []
    pending: list[str] = []
    failed: list[str] = []
    conditional_ok: list[str] = []
    unknown: list[str] = []
    seen_names: set[str] = set()

    for chk in checks_to_eval:
        if not isinstance(chk, dict):
            continue
        name, cat = _classify_check(chk)
        seen_names.add(name)
        if cat == "pass":
            passed.append(name)
        elif cat == "pending":
            pending.append(name)
        elif cat == "fail":
            failed.append(name)
        elif cat == "conditional_ok":
            conditional_ok.append(name)
        else:
            unknown.append(name)

    missing = sorted(ctx for ctx in policy.required_contexts if ctx not in seen_names)

    check_kwargs = {
        **base_kwargs,
        "pending_checks": sorted(pending),
        "failed_checks": sorted(failed),
        "missing_checks": missing,
        "passed_checks": sorted(passed),
        "skipped_or_neutral_checks": sorted(conditional_ok),
    }

    if failed:
        return Evaluation(
            decision="blocked",
            reason="checks_failed",
            message=f"Required checks failed/cancelled/stale: {', '.join(sorted(failed))}.",
            **check_kwargs,
        )

    if unknown:
        return Evaluation(
            decision="blocked",
            reason="unknown_check_state",
            message=f"Checks reported unrecognized state: {', '.join(sorted(unknown))}.",
            **check_kwargs,
        )

    if pending or missing:
        parts = []
        if pending:
            parts.append(f"pending={', '.join(sorted(pending))}")
        if missing:
            parts.append(f"missing={', '.join(missing)}")
        return Evaluation(
            decision="wait",
            reason="checks_pending" if pending else "missing_required_checks",
            message=f"Waiting for required checks ({'; '.join(parts)}).",
            **check_kwargs,
        )

    if merge_state == "UNKNOWN" or mergeable == "UNKNOWN":
        return Evaluation(
            decision="wait",
            reason="mergeability_unknown",
            message="GitHub is still computing PR mergeability (UNKNOWN).",
            **check_kwargs,
        )

    # Conditional conclusions (SKIPPED/NEUTRAL) are only acceptable when GitHub's
    # own branch policy confirms the PR is mergeable (`CLEAN` / `HAS_HOOKS`).
    if conditional_ok and merge_state not in CLEAN_MERGE_STATES:
        return Evaluation(
            decision="blocked",
            reason="non_success_checks_not_permitted",
            message=(
                f"Checks finished with skipped/neutral ({', '.join(sorted(conditional_ok))}) "
                f"and mergeStateStatus is {merge_state} (not CLEAN)."
            ),
            **check_kwargs,
        )

    # Empty check list handling:
    # Only permit when either policy confirms zero required checks OR policy is
    # unavailable AND GitHub reports mergeStateStatus in CLEAN_MERGE_STATES.
    if not checks_to_eval:
        if merge_state in CLEAN_MERGE_STATES and policy.source in {
            "none",
            "branch_protection",
            "unavailable",
        }:
            return Evaluation(
                decision="ready",
                reason="ready_no_required_checks",
                message=(
                    f"PR #{pr_number} at {head_sha[:12]} has no required checks "
                    f"(policy={policy.source}) and mergeStateStatus={merge_state}."
                ),
                **check_kwargs,
            )
        return Evaluation(
            decision="blocked",
            reason="missing_check_evidence",
            message=(
                f"No check evidence found for PR #{pr_number} and mergeStateStatus={merge_state} "
                f"(policy={policy.source}); refusing to treat empty checks as success."
            ),
            **check_kwargs,
        )

    # UNSTABLE means only that some non-passing check is not required.
    mergeable_states = CLEAN_MERGE_STATES
    if required_checks:
        mergeable_states = CLEAN_MERGE_STATES | {"UNSTABLE"}
    if merge_state not in mergeable_states:
        return Evaluation(
            decision="blocked",
            reason="blocked_by_policy",
            message=(
                f"PR #{pr_number} checks passed but mergeStateStatus={merge_state} "
                f"prevents merging without bypassing protections."
            ),
            **check_kwargs,
        )

    return Evaluation(
        decision="ready",
        reason="ready_to_merge",
        message=(
            f"PR #{pr_number} at {head_sha[:12]} passed all required checks "
            f"({len(passed)} passed, {len(conditional_ok)} skipped/neutral) "
            f"and mergeStateStatus={merge_state}."
        ),
        **check_kwargs,
    )


def wait_for_pr_checks(
    runner: CommandRunner = default_runner,
    *,
    pr_ref: str | None = None,
    repo: str | None = None,
    timeout_seconds: float = DEFAULT_TIMEOUT_SECONDS,
    poll_interval: float = POLL_INTERVAL_SECONDS,
    max_api_errors: int = 3,
    clock: Callable[[], float] = time.monotonic,
    sleeper: Callable[[float], None] = time.sleep,
    log: Callable[[str], None] = lambda msg: print(msg, file=sys.stderr),
) -> tuple[int, dict[str, Any]]:
    """Poll until PR is ready to merge, already merged, blocked, timed out, or errored."""
    start = clock()
    # A new head restarts the timeout; `start` still measures the whole run.
    wait_start = start
    next_progress = 0.0
    had_checks = False
    expected_head_sha: str | None = None
    consecutive_errors = 0
    last_eval: Evaluation | None = None

    def _result(
        code: int, ev: Evaluation | None, status: str, reason: str, message: str
    ) -> tuple[int, dict[str, Any]]:
        payload: dict[str, Any] = {
            "status": status,
            "reason": reason,
            "message": message,
            "elapsed_seconds": round(max(0.0, clock() - start), 2),
        }
        if ev is not None:
            payload.update(
                {
                    "pr_number": ev.pr_number,
                    "pr_url": ev.pr_url,
                    "head_sha": ev.head_sha,
                    "merge_state": ev.merge_state,
                    "passed_checks": ev.passed_checks,
                    "pending_checks": ev.pending_checks,
                    "failed_checks": ev.failed_checks,
                    "missing_checks": ev.missing_checks,
                    "skipped_or_neutral_checks": ev.skipped_or_neutral_checks,
                }
            )
        return code, payload

    def _snapshot() -> tuple[Evaluation | None, str | None, bool]:
        pr, err, not_found = fetch_pr(runner, pr_ref=pr_ref, repo=repo)
        if not_found:
            return (
                Evaluation(
                    decision="blocked", reason="no_pr", message=err or "No PR found."
                ),
                None,
                False,
            )
        if err or pr is None:
            return None, err or "Failed to fetch PR", True

        pr_state = str(pr.get("state") or "").upper()
        if pr_state == "MERGED":
            return (
                Evaluation(
                    decision="already_merged",
                    reason="already_merged",
                    message=f"PR #{pr.get('number')} is already merged.",
                    head_sha=pr.get("headRefOid"),
                    pr_number=pr.get("number"),
                    pr_url=pr.get("url"),
                    merge_state=str(pr.get("mergeStateStatus") or "").upper(),
                ),
                None,
                False,
            )

        pr_num = pr.get("number")
        if not isinstance(pr_num, int):
            return None, "PR response missing integer number", True

        req_checks, chk_err = fetch_required_checks(runner, pr_num, repo=repo)
        if chk_err or req_checks is None:
            return None, chk_err or "Failed to fetch required checks", True

        base_ref = str(pr.get("baseRefName") or "")
        policy = (
            fetch_branch_policy(runner, base_ref, repo=repo)
            if base_ref
            else PolicyInfo(source="unavailable")
        )
        if policy.source == "error":
            return None, policy.error or "Failed to fetch branch policy", True

        ev = evaluate_snapshot(
            pr, req_checks, policy, expected_head_sha=expected_head_sha
        )
        return ev, None, False

    def _restart_if_head_changed(ev: Evaluation) -> Evaluation:
        nonlocal expected_head_sha, wait_start, next_progress
        if ev.reason != "head_changed":
            return ev
        log(f"[wrap-up] {ev.message} Restarting evaluation.")
        expected_head_sha = ev.head_sha
        wait_start = clock()
        next_progress = 0.0
        return Evaluation(
            decision="wait",
            reason="head_changed",
            message=f"Re-evaluating PR #{ev.pr_number} at its new head.",
            head_sha=ev.head_sha,
            pr_number=ev.pr_number,
            pr_url=ev.pr_url,
            merge_state=ev.merge_state,
        )

    def _require_reported_checks(ev: Evaluation) -> Evaluation:
        # A fresh push can look CLEAN before its checks are registered.
        if had_checks and ev.reason == "ready_no_required_checks":
            ev.decision = "wait"
            ev.reason = "checks_not_yet_reported"
            ev.message = "Waiting for checks to be reported on the new head."
        return ev

    def _sleep_until_next_poll() -> bool:
        """Return False once the timeout leaves no room for another poll."""
        remaining = timeout_seconds - (clock() - wait_start)
        if remaining <= 0:
            return False
        sleeper(min(poll_interval, remaining))
        return remaining >= poll_interval

    def _timed_out(ev: Evaluation) -> tuple[int, dict[str, Any]]:
        log(f"[wrap-up] Timed out after {clock() - wait_start:.0f}s: {ev.message}")
        return _result(
            3,
            ev,
            "timeout",
            f"timeout_{ev.reason}",
            f"Timed out after {timeout_seconds:.0f}s: {ev.message}",
        )

    while True:
        ev, api_err, is_transient = _snapshot()
        if is_transient or api_err:
            consecutive_errors += 1
            log(
                f"[wrap-up] API/CLI error ({consecutive_errors}/{max_api_errors}): {api_err}"
            )
            if consecutive_errors >= max_api_errors:
                return _result(
                    4, last_eval, "error", "api_error", api_err or "API error"
                )
            if not _sleep_until_next_poll():
                return _result(
                    4, last_eval, "error", "api_error_timeout", api_err or "API error"
                )
            continue

        assert ev is not None
        consecutive_errors = 0
        if expected_head_sha is None and ev.head_sha:
            expected_head_sha = ev.head_sha
        ev = _require_reported_checks(_restart_if_head_changed(ev))

        if ev.decision == "ready":
            # Perform an immediate final recheck before declaring ready_to_merge
            # so head changes or policy updates right before merge are caught.
            final_ev, final_err, final_transient = _snapshot()
            if final_transient or final_err or final_ev is None:
                return _result(
                    4,
                    ev,
                    "error",
                    "pre_merge_recheck_failed",
                    f"Pre-merge recheck failed: {final_err}",
                )
            ev = _require_reported_checks(_restart_if_head_changed(final_ev))
            if ev.decision == "ready":
                log(f"[wrap-up] Ready: {ev.message}")
                return _result(0, ev, "ready_to_merge", ev.reason, ev.message)

        last_eval = ev
        had_checks = had_checks or bool(
            ev.passed_checks or ev.pending_checks or ev.skipped_or_neutral_checks
        )

        if ev.decision == "already_merged":
            log(f"[wrap-up] {ev.message}")
            return _result(0, ev, "already_merged", ev.reason, ev.message)

        if ev.decision == "blocked":
            log(f"[wrap-up] Blocked ({ev.reason}): {ev.message}")
            return _result(2, ev, "blocked", ev.reason, ev.message)

        if ev.decision == "error":
            log(f"[wrap-up] Error ({ev.reason}): {ev.message}")
            return _result(4, ev, "error", ev.reason, ev.message)

        # Decision is "wait"
        elapsed = clock() - wait_start
        if elapsed >= timeout_seconds:
            return _timed_out(ev)
        if elapsed >= next_progress:
            log(
                f"[wrap-up] {ev.message} (elapsed={elapsed / 60:.0f}m "
                f"of {timeout_seconds / 60:.0f}m)"
            )
            next_progress += PROGRESS_INTERVAL_SECONDS
        if not _sleep_until_next_poll():
            return _timed_out(ev)


def _git_toplevel(runner: CommandRunner = default_runner) -> str:
    res = runner(["git", "rev-parse", "--show-toplevel"])
    return res.stdout.strip() if res.returncode == 0 else os.getcwd()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Wait for required GitHub PR checks and verify merge readiness."
    )
    parser.add_argument(
        "pr", nargs="?", default=None, help="Optional PR number, URL, or branch."
    )
    parser.add_argument(
        "-R", "--repo", default=None, help="Optional [HOST/]OWNER/REPO."
    )
    parser.add_argument(
        "--timeout",
        default=None,
        help="Max wait, e.g. 90m, 1h30m, 45s, or seconds (default: 45m).",
    )
    parser.add_argument(
        "--max-api-errors",
        type=int,
        default=3,
        help="Max consecutive API/CLI errors before failing.",
    )
    args = parser.parse_args(argv)
    try:
        timeout_seconds = (
            parse_duration(args.timeout) if args.timeout else DEFAULT_TIMEOUT_SECONDS
        )
    except argparse.ArgumentTypeError as exc:
        parser.error(str(exc))

    code, payload = wait_for_pr_checks(
        pr_ref=args.pr,
        repo=args.repo,
        timeout_seconds=timeout_seconds,
        max_api_errors=args.max_api_errors,
    )
    if payload["status"] == "timeout" or payload["reason"] == "api_error_timeout":
        worktree = _git_toplevel()
        pr_ref = str(payload.get("pr_number") or args.pr or "")
        payload["worktree_path"] = worktree
        payload["resume_command"] = build_resume_command(
            script=os.path.abspath(sys.argv[0]),
            worktree=worktree,
            pr_ref=pr_ref,
            repo=args.repo,
            timeout=args.timeout,
        )
        print(f"[wrap-up] Resume with: {payload['resume_command']}", file=sys.stderr)
    print(json.dumps(payload, indent=2))
    return code


if __name__ == "__main__":
    raise SystemExit(main())
