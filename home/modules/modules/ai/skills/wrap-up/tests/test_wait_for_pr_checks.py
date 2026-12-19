#!/usr/bin/env python3
"""Deterministic fixture tests for wrap-up's wait-for-pr-checks.py helper."""

from __future__ import annotations

import importlib.util
import json
import sys
import unittest
from pathlib import Path
from typing import Any

SCRIPT_PATH = (
    Path(__file__).resolve().parent.parent / "scripts" / "wait-for-pr-checks.py"
)
SPEC = importlib.util.spec_from_file_location("wait_for_pr_checks", SCRIPT_PATH)
assert SPEC and SPEC.loader
MOD = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = MOD
SPEC.loader.exec_module(MOD)


def make_pr(
    *,
    number: int = 42,
    state: str = "OPEN",
    head_sha: str = "abc1234567890def",
    base_ref: str = "main",
    merge_state: str = "CLEAN",
    mergeable: str = "MERGEABLE",
    review_decision: str = "APPROVED",
    is_draft: bool = False,
    rollup: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    return {
        "number": number,
        "url": f"https://github.com/org/repo/pull/{number}",
        "state": state,
        "isDraft": is_draft,
        "mergeable": mergeable,
        "mergeStateStatus": merge_state,
        "reviewDecision": review_decision,
        "headRefName": "feat/test",
        "headRefOid": head_sha,
        "baseRefName": base_ref,
        "baseRefOid": "base000000000000",
        "statusCheckRollup": rollup if rollup is not None else [],
        "autoMergeRequest": None,
        "title": "Test PR",
        "body": "",
    }


def make_check(name: str, state: str, bucket: str) -> dict[str, Any]:
    return {
        "name": name,
        "state": state,
        "bucket": bucket,
        "workflow": "CI",
        "link": f"https://github.com/org/repo/runs/{name}",
    }


class FakeClock:
    def __init__(self) -> None:
        self.now = 0.0
        self.sleeps: list[float] = []

    def __call__(self) -> float:
        return self.now

    def sleep(self, seconds: float) -> None:
        self.sleeps.append(seconds)
        self.now += seconds


class SequencedRunner:
    """Deterministic mock for `gh` CLI calls."""

    def __init__(self, responses: list[MOD.CommandResult]) -> None:
        self._responses = list(responses)
        self.calls: list[list[str]] = []

    def __call__(self, args: list[str]) -> MOD.CommandResult:
        self.calls.append(args)
        if not self._responses:
            raise AssertionError(f"Unexpected extra CLI call: {args}")
        return self._responses.pop(0)


def ok_json(data: Any) -> MOD.CommandResult:
    return MOD.CommandResult(0, json.dumps(data), "")


def err_res(code: int, stderr: str) -> MOD.CommandResult:
    return MOD.CommandResult(code, "", stderr)


class WaitForPrChecksTests(unittest.TestCase):
    def test_already_merged_is_idempotent(self) -> None:
        runner = SequencedRunner([ok_json(make_pr(state="MERGED"))])
        clock = FakeClock()
        code, payload = MOD.wait_for_pr_checks(
            runner, clock=clock, sleeper=clock.sleep, log=lambda _: None
        )
        self.assertEqual(code, 0)
        self.assertEqual(payload["status"], "already_merged")
        self.assertEqual(len(runner.calls), 1)

    def test_delayed_success_with_backoff_and_pre_merge_recheck(self) -> None:
        pr_pending = make_pr(merge_state="BLOCKED")
        pr_clean = make_pr(merge_state="CLEAN")
        policy = {"required_status_checks": {"contexts": ["ci/test"]}}

        runner = SequencedRunner(
            [
                # Poll 1: pending
                ok_json(pr_pending),
                ok_json([make_check("ci/test", "IN_PROGRESS", "pending")]),
                ok_json(policy),
                # Poll 2: pass
                ok_json(pr_clean),
                ok_json([make_check("ci/test", "SUCCESS", "pass")]),
                ok_json(policy),
                # Immediate pre-merge recheck: still pass + same head
                ok_json(pr_clean),
                ok_json([make_check("ci/test", "SUCCESS", "pass")]),
                ok_json(policy),
            ]
        )
        clock = FakeClock()
        code, payload = MOD.wait_for_pr_checks(
            runner,
            timeout_seconds=120,
            initial_interval=10,
            max_interval=60,
            clock=clock,
            sleeper=clock.sleep,
            log=lambda _: None,
        )
        self.assertEqual(code, 0)
        self.assertEqual(payload["status"], "ready_to_merge")
        self.assertEqual(payload["head_sha"], "abc1234567890def")
        self.assertEqual(clock.sleeps, [10])

    def test_failure_and_cancellation_stop_immediately(self) -> None:
        for state, bucket in [
            ("FAILURE", "fail"),
            ("CANCELLED", "cancel"),
            ("STALE", "fail"),
        ]:
            with self.subTest(state=state):
                runner = SequencedRunner(
                    [
                        ok_json(make_pr(merge_state="BLOCKED")),
                        ok_json([make_check("ci/build", state, bucket)]),
                        err_res(1, "HTTP 404: Branch not protected"),
                    ]
                )
                clock = FakeClock()
                code, payload = MOD.wait_for_pr_checks(
                    runner, clock=clock, sleeper=clock.sleep, log=lambda _: None
                )
                self.assertEqual(code, 2)
                self.assertEqual(payload["status"], "blocked")
                self.assertEqual(payload["reason"], "checks_failed")
                self.assertEqual(payload["failed_checks"], ["ci/build"])
                self.assertEqual(clock.sleeps, [])

    def test_missing_required_check_times_out_never_succeeds(self) -> None:
        pr = make_pr(merge_state="CLEAN")
        policy = {"required_status_checks": {"contexts": ["ci/test", "ci/security"]}}
        # 2 polls: t=0 (sleep 10), t=10 (timeout reached)
        runner = SequencedRunner(
            [
                ok_json(pr),
                ok_json([make_check("ci/test", "SUCCESS", "pass")]),
                ok_json(policy),
                ok_json(pr),
                ok_json([make_check("ci/test", "SUCCESS", "pass")]),
                ok_json(policy),
            ]
        )
        clock = FakeClock()
        code, payload = MOD.wait_for_pr_checks(
            runner,
            timeout_seconds=10,
            initial_interval=10,
            clock=clock,
            sleeper=clock.sleep,
            log=lambda _: None,
        )
        self.assertEqual(code, 3)
        self.assertEqual(payload["status"], "timeout")
        self.assertEqual(payload["reason"], "timeout_missing_required_checks")
        self.assertEqual(payload["missing_checks"], ["ci/security"])

    def test_api_error_retries_then_fails_never_succeeds(self) -> None:
        runner = SequencedRunner(
            [
                err_res(1, "HTTP 429: API rate limit exceeded"),
                err_res(1, "HTTP 429: API rate limit exceeded"),
                err_res(1, "HTTP 429: API rate limit exceeded"),
            ]
        )
        clock = FakeClock()
        code, payload = MOD.wait_for_pr_checks(
            runner,
            timeout_seconds=300,
            initial_interval=5,
            max_interval=20,
            max_api_errors=3,
            clock=clock,
            sleeper=clock.sleep,
            log=lambda _: None,
        )
        self.assertEqual(code, 4)
        self.assertEqual(payload["status"], "error")
        self.assertEqual(payload["reason"], "api_error")
        self.assertEqual(clock.sleeps, [5, 10])

    def test_head_change_during_pre_merge_recheck_invalidates_prior_results(
        self,
    ) -> None:
        pr_old = make_pr(head_sha="sha_old_11111111", merge_state="CLEAN")
        pr_new = make_pr(head_sha="sha_new_22222222", merge_state="CLEAN")
        runner = SequencedRunner(
            [
                # Initial poll passes on sha_old
                ok_json(pr_old),
                ok_json([make_check("ci/test", "SUCCESS", "pass")]),
                err_res(1, "HTTP 404: Branch not protected"),
                # Pre-merge recheck sees sha_new
                ok_json(pr_new),
                ok_json([make_check("ci/test", "SUCCESS", "pass")]),
                err_res(1, "HTTP 404: Branch not protected"),
            ]
        )
        clock = FakeClock()
        code, payload = MOD.wait_for_pr_checks(
            runner, clock=clock, sleeper=clock.sleep, log=lambda _: None
        )
        self.assertEqual(code, 2)
        self.assertEqual(payload["status"], "blocked")
        self.assertEqual(payload["reason"], "head_changed")

    def test_policy_change_mid_wait_blocks_merge(self) -> None:
        pr_clean = make_pr(merge_state="CLEAN")
        pr_blocked = make_pr(merge_state="BLOCKED")
        runner = SequencedRunner(
            [
                # Initial poll passes
                ok_json(pr_clean),
                ok_json([make_check("ci/test", "SUCCESS", "pass")]),
                err_res(1, "HTTP 404: Branch not protected"),
                # Pre-merge recheck sees policy became BLOCKED
                ok_json(pr_blocked),
                ok_json([make_check("ci/test", "SUCCESS", "pass")]),
                err_res(1, "HTTP 404: Branch not protected"),
            ]
        )
        clock = FakeClock()
        code, payload = MOD.wait_for_pr_checks(
            runner, clock=clock, sleeper=clock.sleep, log=lambda _: None
        )
        self.assertEqual(code, 2)
        self.assertEqual(payload["status"], "blocked")
        self.assertEqual(payload["reason"], "blocked_by_policy")

    def test_empty_checks_with_unavailable_policy_respects_merge_state(self) -> None:
        # 403 policy + empty checks + CLEAN -> allowed
        runner_clean = SequencedRunner(
            [
                ok_json(make_pr(merge_state="CLEAN")),
                err_res(1, "no required checks reported"),
                err_res(1, "HTTP 403: Forbidden"),
                # Pre-merge recheck
                ok_json(make_pr(merge_state="CLEAN")),
                err_res(1, "no required checks reported"),
                err_res(1, "HTTP 403: Forbidden"),
            ]
        )
        clock = FakeClock()
        code, payload = MOD.wait_for_pr_checks(
            runner_clean, clock=clock, sleeper=clock.sleep, log=lambda _: None
        )
        self.assertEqual(code, 0)
        self.assertEqual(payload["reason"], "ready_no_required_checks")

        # 403 policy + empty checks + BLOCKED -> refused
        runner_blocked = SequencedRunner(
            [
                ok_json(make_pr(merge_state="BLOCKED")),
                err_res(1, "no required checks reported"),
                err_res(1, "HTTP 403: Forbidden"),
            ]
        )
        code2, payload2 = MOD.wait_for_pr_checks(
            runner_blocked,
            clock=FakeClock(),
            sleeper=lambda _: None,
            log=lambda _: None,
        )
        self.assertEqual(code2, 2)
        self.assertEqual(payload2["reason"], "missing_check_evidence")

    def test_skipped_neutral_allowed_only_when_clean(self) -> None:
        pr_clean = make_pr(merge_state="CLEAN")
        ev_clean = MOD.evaluate_snapshot(
            pr_clean,
            [make_check("ci/optional", "SKIPPED", "skipping")],
            MOD.PolicyInfo(source="none"),
        )
        self.assertEqual(ev_clean.decision, "ready")

        pr_unstable = make_pr(merge_state="UNSTABLE")
        ev_unstable = MOD.evaluate_snapshot(
            pr_unstable,
            [make_check("ci/optional", "NEUTRAL", "skipping")],
            MOD.PolicyInfo(source="none"),
        )
        self.assertEqual(ev_unstable.decision, "blocked")
        self.assertEqual(ev_unstable.reason, "non_success_checks_not_permitted")

    def test_merge_prerequisites_block_immediately(self) -> None:
        cases = [
            (make_pr(is_draft=True), "draft"),
            (make_pr(mergeable="CONFLICTING", merge_state="DIRTY"), "conflicts"),
            (make_pr(review_decision="CHANGES_REQUESTED"), "changes_requested"),
            (make_pr(review_decision="REVIEW_REQUIRED"), "review_required"),
            (make_pr(merge_state="BEHIND"), "behind_base"),
            (make_pr(state="CLOSED"), "pr_not_open"),
        ]
        for pr, expected_reason in cases:
            with self.subTest(reason=expected_reason):
                ev = MOD.evaluate_snapshot(pr, [], MOD.PolicyInfo(source="none"))
                self.assertEqual(ev.decision, "blocked")
                self.assertEqual(ev.reason, expected_reason)


if __name__ == "__main__":
    unittest.main()
