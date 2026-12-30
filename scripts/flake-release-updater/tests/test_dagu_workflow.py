"""Workflow and report tests for the Dagu nix-update integration (nix-dsm.7)."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path
from typing import Any

import pytest
from flake_release_updater import validate_diagnostics, workflow_report

REPO_ROOT = Path(__file__).resolve().parents[3]
DAG_PATH = (
    REPO_ROOT
    / "hosts"
    / "modules"
    / "linux"
    / "shared"
    / "dagu"
    / "dags"
    / "nix-update.yaml"
)
DAGU_NIX_PATH = (
    REPO_ROOT / "hosts" / "modules" / "linux" / "shared" / "dagu" / "default.nix"
)


def _load_dag_docs() -> list[dict[str, Any]]:
    """Parse multi-document YAML using Nushell's built-in YAML parser."""
    cmd = [
        "nu",
        "-c",
        f'open --raw "{DAG_PATH}" | split row "\\n---\\n" | each {{ from yaml }} | to json',
    ]
    proc = subprocess.run(cmd, check=True, capture_output=True, text=True)
    docs = json.loads(proc.stdout)
    assert isinstance(docs, list) and len(docs) == 2
    return docs


def _step_map(dag: dict[str, Any]) -> dict[str, dict[str, Any]]:
    return {step["name"]: step for step in dag["steps"]}


def _simulate_dag(
    dag: dict[str, Any],
    *,
    params: dict[str, str],
    step_outcomes: dict[str, str],
    has_changes: bool = True,
) -> tuple[dict[str, str], bool]:
    """Simulate Dagu execution semantics (depends, preconditions, continue_on).

    step_outcomes maps step name -> 'success' | 'failure' (default: 'success').
    Returns (status_by_step, dag_failed).
    """
    env = dict(params)
    statuses: dict[str, str] = {}
    dag_failed = False

    for step in dag["steps"]:
        name = step["name"]
        deps = step.get("depends") or []

        blocked = False
        for dep in deps:
            dep_status = statuses.get(dep)
            dep_continue = _step_map(dag)[dep].get("continue_on") or {}
            if dep_status == "failure" and not dep_continue.get("failure", False):
                blocked = True
                break
            if dep_status == "skipped" and not dep_continue.get("skipped", False):
                blocked = True
                break
            if dep_status == "not_run":
                blocked = True
                break

        if blocked:
            statuses[name] = "not_run"
            continue

        preconditions_met = True
        for cond in step.get("preconditions") or []:
            expr = cond["condition"]
            expected = cond.get("expected")
            if expected is not None:
                rendered = expr
                for k, v in env.items():
                    rendered = rendered.replace(f"${{{k}}}", v)
                if rendered != expected:
                    preconditions_met = False
                    break
            elif "validate-issues.txt" in expr:
                if step_outcomes.get("_has_validate_issues") != "true":
                    preconditions_met = False
                    break

        if not preconditions_met:
            statuses[name] = "skipped"
            continue

        outcome = step_outcomes.get(name, "success")
        statuses[name] = outcome
        if name == "check_changes" and outcome == "success":
            env["HAS_CHANGES"] = "true" if has_changes else "false"

        if outcome == "failure":
            cont = step.get("continue_on") or {}
            if not cont.get("failure", False):
                dag_failed = True
                # Remaining steps do not run once a fatal step fails
                for rem in dag["steps"]:
                    if rem["name"] not in statuses:
                        statuses[rem["name"]] = "not_run"
                break

    return statuses, dag_failed


def test_dag_structure_ordering_and_gating() -> None:
    main_dag, fix_dag = _load_dag_docs()
    steps = _step_map(main_dag)

    assert fix_dag["name"] == "fix-and-validate"
    assert "update_flake_releases" in steps
    assert steps["check_beads"]["depends"] == ["prepare_repo"]
    assert steps["update_flake_releases"]["depends"] == ["check_beads"]
    assert steps["update_flake"]["depends"] == ["update_flake_releases"]
    assert steps["update_packages"]["depends"] == ["update_flake"]

    # Gated on UPDATE_FLAKE and never swallows failures
    for step_name in ("update_flake_releases", "update_flake"):
        step = steps[step_name]
        assert step["preconditions"] == [
            {"condition": "${UPDATE_FLAKE}", "expected": "true"}
        ]
        cont = step.get("continue_on") or {}
        assert cont.get("skipped") is True
        assert not cont.get("failure", False), f"{step_name} must not swallow failures"

    # Artifact cleanup on next run
    prepare_run = steps["prepare_repo"]["run"]
    assert any(
        line.strip().startswith("rm -f ")
        and "/var/lib/dagu/ai-fix-notes.md" in line.split()
        for line in prepare_run.splitlines()
    )
    for artifact in (
        "/var/lib/dagu/flake-release-update.json",
        "/var/lib/dagu/flake-release-update.json.tmp",
        "/var/lib/dagu/flake-release-update-summary.txt",
        "/var/lib/dagu/flake-release-update-stderr.log",
        "/var/lib/dagu/lock-failure-diagnostic.txt",
        "/var/lib/dagu/changed-files.txt",
        "/var/lib/dagu/pr-body.md",
        "/var/lib/dagu/last-update-result.json",
        "/var/lib/dagu/last-update-result.json.tmp",
    ):
        assert artifact in prepare_run

    # Secret reuse verified against default.nix; no token printing
    dagu_nix = DAGU_NIX_PATH.read_text(encoding="utf-8")
    assert "GH_TOKEN=$GITHUB_PAT" in dagu_nix
    rel_run = steps["update_flake_releases"]["run"]
    assert "--token-env GH_TOKEN" in rel_run
    assert "$GH_TOKEN" not in rel_run
    assert "${GH_TOKEN}" not in rel_run
    # Redirect happens inside nix develop -c bash -c so devShell stdout cannot corrupt JSON
    assert "nix develop -c bash -c" in rel_run
    assert "--validate-only" in rel_run

    # Fail-before-push, safe PR query, and SIGPIPE-free first-line extraction
    commit_run = steps["commit_and_pr"]["run"]
    assert (
        "--ai-fix-notes-file /var/lib/dagu/ai-fix-notes.md"
        in commit_run.split("--pr-body-out")[0]
    )
    assert commit_run.index("--pr-body-out") < commit_run.index("git push --force")
    assert "gh pr list --head chore/nix-update --state open" in commit_run
    assert "FIRST=\"${MSG%%$'\\n'*}\"" in commit_run
    assert "head -n 1" not in commit_run
    assert "passed all checks" not in commit_run
    assert ", ".join(validate_diagnostics.DEFAULT_TARGETS) in commit_run

    # check_changes fails closed on git status error
    check_run = steps["check_changes"]["run"]
    assert "set -euo pipefail" in check_run
    assert "STATUS=$(git status --porcelain)" in check_run

    # AI repair guardrail
    pi_fix_prompt = _step_map(fix_dag)["pi_fix"]["with"]["prompt"]
    for required in (
        "append",
        "Attempt ${ATTEMPT}/3",
        "/var/lib/dagu/ai-fix-notes.md",
        "Triggering failure",
        "Root cause",
        "Changes made",
    ):
        assert required in pi_fix_prompt
    assert "unsupported or ambiguous release refs" in pi_fix_prompt
    assert "checks.x86_64-linux.module-tests" in pi_fix_prompt
    assert "Fix failing tests" in pi_fix_prompt


def test_dag_simulation_pi_release_and_lock_success() -> None:
    main_dag, _ = _load_dag_docs()
    statuses, failed = _simulate_dag(
        main_dag,
        params={"UPDATE_FLAKE": "true", "UPDATE_PACKAGES": "true"},
        step_outcomes={},
        has_changes=True,
    )
    assert not failed
    assert statuses["update_flake_releases"] == "success"
    assert statuses["update_flake"] == "success"
    assert statuses["update_packages"] == "success"
    assert statuses["commit_and_pr"] == "success"
    assert statuses["notify_discord"] == "success"


def test_dag_simulation_update_flake_false_package_only() -> None:
    main_dag, _ = _load_dag_docs()
    statuses, failed = _simulate_dag(
        main_dag,
        params={"UPDATE_FLAKE": "false", "UPDATE_PACKAGES": "true"},
        step_outcomes={},
        has_changes=True,
    )
    assert not failed
    assert statuses["update_flake_releases"] == "skipped"
    assert statuses["update_flake"] == "skipped"
    assert statuses["update_packages"] == "success"
    assert statuses["commit_and_pr"] == "success"


def test_dag_simulation_update_packages_false() -> None:
    main_dag, _ = _load_dag_docs()
    statuses, failed = _simulate_dag(
        main_dag,
        params={"UPDATE_FLAKE": "true", "UPDATE_PACKAGES": "false"},
        step_outcomes={},
        has_changes=True,
    )
    assert not failed
    assert statuses["update_flake_releases"] == "success"
    assert statuses["update_flake"] == "success"
    assert statuses["update_packages"] == "skipped"
    assert statuses["commit_and_pr"] == "success"


def test_dag_simulation_noop_skips_pr() -> None:
    main_dag, _ = _load_dag_docs()
    statuses, failed = _simulate_dag(
        main_dag,
        params={"UPDATE_FLAKE": "true", "UPDATE_PACKAGES": "true"},
        step_outcomes={},
        has_changes=False,
    )
    assert not failed
    assert statuses["update_flake_releases"] == "success"
    assert statuses["check_changes"] == "success"
    assert statuses["validate"] == "skipped"
    assert statuses["commit_and_pr"] == "not_run"


@pytest.mark.parametrize("failing_step", ["update_flake_releases", "update_flake"])
def test_dag_simulation_fatal_failures_block_downstream_and_ai_fix(
    failing_step: str,
) -> None:
    main_dag, _ = _load_dag_docs()
    statuses, failed = _simulate_dag(
        main_dag,
        params={"UPDATE_FLAKE": "true", "UPDATE_PACKAGES": "true"},
        step_outcomes={failing_step: "failure"},
        has_changes=True,
    )
    assert failed is True
    assert statuses[failing_step] == "failure"
    assert statuses["validate"] == "not_run"
    assert statuses["pi_fix_1"] == "not_run"
    assert statuses["commit_and_pr"] == "not_run"
    assert statuses["notify_discord"] == "not_run"


def test_workflow_report_separates_release_and_lock_package_changes(
    tmp_path: Path,
) -> None:
    release_report = tmp_path / "flake-release-update.json"
    release_report.write_text(
        json.dumps(
            {
                "schema_version": "1.0",
                "mode": "apply",
                "flake_path": "/repo/flake.nix",
                "flake_sha256": "abc123",
                "summary": {
                    "total": 3,
                    "updates": 1,
                    "up_to_date": 1,
                    "skipped": 1,
                    "errors": 0,
                },
                "entries": [
                    {
                        "input_name": "pi",
                        "status": "updated",
                        "reason": "updated v1.7.0 -> v1.8.0",
                        "current_ref": "v1.7.0",
                        "target_ref": "v1.8.0",
                    },
                    {
                        "input_name": "nixpkgs",
                        "status": "branch_or_non_semver",
                        "reason": "branch-tracked input",
                        "current_ref": "nixos-unstable",
                    },
                    {
                        "input_name": "other",
                        "status": "up_to_date",
                        "reason": "already latest",
                        "current_ref": "v2.0.0",
                    },
                ],
                "errors": [],
            }
        ),
        encoding="utf-8",
    )
    commit_msg = tmp_path / "commit-msg.txt"
    commit_msg.write_text(
        "chore(nix): update pi to v1.8.0 and refresh locks\n", encoding="utf-8"
    )
    changed_files = tmp_path / "changed-files.txt"
    changed_files.write_text(
        "flake.nix\nflake.lock\npackages/foo/default.nix\n", encoding="utf-8"
    )

    pr_body_out = tmp_path / "pr-body.md"
    result_json_out = tmp_path / "last-update-result.json"

    rc = workflow_report.main(
        [
            "--release-report",
            str(release_report),
            "--status",
            "pr_ready",
            "--pr-url",
            "https://github.com/vdesjardins/nix-config/pull/999",
            "--summary",
            "Clean update passed all checks",
            "--ai-assisted",
            "false",
            "--commit-msg-file",
            str(commit_msg),
            "--changed-files-file",
            str(changed_files),
            "--pr-body-out",
            str(pr_body_out),
            "--result-json-out",
            str(result_json_out),
        ]
    )
    assert rc == 0

    pr_body = pr_body_out.read_text(encoding="utf-8")
    assert "### AI Fix Summary" not in pr_body
    assert "### Release Input Changes" in pr_body
    assert "`pi`: `v1.7.0` -> `v1.8.0`" in pr_body
    assert "`nixpkgs` (`branch_or_non_semver`)" in pr_body
    assert "### Lock & Package Changes" in pr_body
    assert "- `flake.lock`" in pr_body
    assert "- `packages/foo/default.nix`" in pr_body
    # flake.nix is tracked under Release Input Changes, not Lock & Package Changes
    assert "- `flake.nix`" not in pr_body

    result = json.loads(result_json_out.read_text(encoding="utf-8"))
    assert result["status"] == "pr_ready"
    assert result["pr_url"] == "https://github.com/vdesjardins/nix-config/pull/999"
    assert result["ai_assisted"] is False
    assert result["release_updates"]["ran"] is True
    assert result["release_updates"]["updated"] == [
        {"input_name": "pi", "current_ref": "v1.7.0", "target_ref": "v1.8.0"}
    ]
    assert result["lock_and_package_files"] == [
        "flake.lock",
        "packages/foo/default.nix",
    ]


@pytest.mark.parametrize(
    "notes",
    [
        None,
        "  \n",
        "#### Attempt 1/3\n- **Root cause**: LuaJIT mismatch",
        "<tag>\x00" + "x" * 15_000,
    ],
)
def test_ai_fix_summary(tmp_path: Path, notes: str | None) -> None:
    path = tmp_path / "notes.md"
    if notes is not None:
        path.write_text(notes)
    changed = tmp_path / "files"
    changed.write_text("flake.lock\npackages/pkg/patch.diff\ntests/example.py\n")
    out = tmp_path / "body"
    assert (
        workflow_report.main(
            [
                "--update-flake-enabled",
                "false",
                "--summary",
                "Repaired",
                "--ai-assisted",
                "true",
                "--ai-fix-notes-file",
                str(path),
                "--pr-body-out",
                str(out),
                "--changed-files-file",
                str(changed),
            ]
        )
        == 0
    )
    summary, files = (
        out.read_text()
        .split("### AI Fix Summary")[1]
        .split("### Lock & Package Changes")
    )
    if not notes or not notes.strip():
        assert "no structured fix notes were recorded" in summary
    elif notes.startswith("<"):
        assert "&lt;tag>" in summary and "\x00" not in summary
        assert "(notes truncated)" in summary and len(summary) < len(notes)
    else:
        assert summary.strip() == notes
    packages, other = files.split("### Other Modified Files")
    assert "`flake.lock`" in packages and "`packages/pkg/patch.diff`" in packages
    assert "tests/example.py" not in packages and "`tests/example.py`" in other


def test_workflow_report_when_update_flake_skipped(tmp_path: Path) -> None:
    commit_msg = tmp_path / "commit-msg.txt"
    commit_msg.write_text("chore(packages): update foo\n", encoding="utf-8")
    changed_files = tmp_path / "changed-files.txt"
    changed_files.write_text("packages/foo/default.nix\n", encoding="utf-8")
    pr_body_out = tmp_path / "pr-body.md"
    result_json_out = tmp_path / "last-update-result.json"

    rc = workflow_report.main(
        [
            "--update-flake-enabled",
            "false",
            "--release-report",
            str(tmp_path / "nonexistent.json"),
            "--summary",
            "Clean update passed all checks",
            "--commit-msg-file",
            str(commit_msg),
            "--changed-files-file",
            str(changed_files),
            "--pr-body-out",
            str(pr_body_out),
            "--result-json-out",
            str(result_json_out),
        ]
    )
    assert rc == 0
    assert "Skipped (`UPDATE_FLAKE=false`)." in pr_body_out.read_text(encoding="utf-8")
    result = json.loads(result_json_out.read_text(encoding="utf-8"))
    assert result["release_updates"]["ran"] is False
    assert result["release_updates"]["updated"] == []


@pytest.mark.parametrize(
    "payload",
    [
        None,  # missing file
        "",  # empty file
        "pre-commit installed at .pre-commit-config.yaml\n{}",  # devShell stdout contamination
        "{}",  # missing schema_version / mode / summary
        json.dumps(
            {
                "schema_version": "1.0",
                "mode": "plan",
                "summary": {
                    "total": 1,
                    "updates": 1,
                    "up_to_date": 0,
                    "skipped": 0,
                    "errors": 0,
                },
                "entries": [
                    {
                        "input_name": "pi",
                        "status": "update_planned",
                        "reason": "planned",
                    }
                ],
                "errors": [],
            }
        ),
        json.dumps(
            {
                "schema_version": "1.0",
                "mode": "apply",
                "summary": {
                    "total": 1,
                    "updates": 0,
                    "up_to_date": 0,
                    "skipped": 0,
                    "errors": 1,
                },
                "entries": [
                    {"input_name": "pi", "status": "error", "reason": "api error"}
                ],
                "errors": [{"code": "api_error", "input_name": "pi", "message": "503"}],
            }
        ),
    ],
)
def test_workflow_report_rejects_invalid_or_missing_apply_report_when_enabled(
    tmp_path: Path, payload: str | None
) -> None:
    report_path = tmp_path / "flake-release-update.json"
    if payload is not None:
        report_path.write_text(payload, encoding="utf-8")

    rc = workflow_report.main(
        [
            "--update-flake-enabled",
            "true",
            "--validate-only",
            "--release-report",
            str(report_path),
        ]
    )
    assert rc == 1


def test_lock_failure_diagnostic_reports_partial_update(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    report_path = tmp_path / "flake-release-update.json"
    report_path.write_text(
        json.dumps(
            {
                "schema_version": "1.0",
                "mode": "apply",
                "summary": {
                    "total": 1,
                    "updates": 1,
                    "up_to_date": 0,
                    "skipped": 0,
                    "errors": 0,
                },
                "entries": [
                    {
                        "input_name": "pi",
                        "status": "updated",
                        "reason": "updated",
                        "current_ref": "v1.7.0",
                        "target_ref": "v1.8.0",
                    }
                ],
                "errors": [],
            }
        ),
        encoding="utf-8",
    )
    rc = workflow_report.main(
        ["--lock-failure-diagnostic", "--release-report", str(report_path)]
    )
    assert rc == 0
    out = capsys.readouterr().out
    assert "PARTIAL UPDATE FAILURE" in out
    assert "pi (v1.7.0 -> v1.8.0)" in out


def test_reconciles_reverted_flake_edit_and_escapes_markdown(tmp_path: Path) -> None:
    report_path = tmp_path / "flake-release-update.json"
    report_path.write_text(
        json.dumps(
            {
                "schema_version": "1.0",
                "mode": "apply",
                "summary": {
                    "total": 1,
                    "updates": 1,
                    "up_to_date": 0,
                    "skipped": 0,
                    "errors": 0,
                },
                "entries": [
                    {
                        "input_name": "pi",
                        "status": "updated",
                        "reason": "updated",
                        "current_ref": "v1.7.0",
                        "target_ref": "v1.8.0",
                    }
                ],
                "errors": [],
            }
        ),
        encoding="utf-8",
    )
    # Final flake.nix reverted back to v1.7.0 during repair
    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(
        'inputs.pi.url = "github:earendil-works/pi/v1.7.0";\n', encoding="utf-8"
    )

    commit_msg = tmp_path / "commit-msg.txt"
    commit_msg.write_text(
        "chore(nix): update\n\n```\ncode block in msg\n```\n", encoding="utf-8"
    )
    changed_files = tmp_path / "changed-files.txt"
    changed_files.write_text("flake.nix\npackages/a`b/default.nix\n", encoding="utf-8")
    pr_body_out = tmp_path / "pr-body.md"
    result_json_out = tmp_path / "last-update-result.json"
    agent_summary_out = tmp_path / "agent-summary.txt"

    rc = workflow_report.main(
        [
            "--update-flake-enabled",
            "true",
            "--release-report",
            str(report_path),
            "--flake-path",
            str(flake_path),
            "--summary",
            "AI-assisted update passed all checks",
            "--ai-assisted",
            "true",
            "--commit-msg-file",
            str(commit_msg),
            "--changed-files-file",
            str(changed_files),
            "--agent-summary-out",
            str(agent_summary_out),
            "--pr-body-out",
            str(pr_body_out),
            "--result-json-out",
            str(result_json_out),
        ]
    )
    assert rc == 0
    pr_body = pr_body_out.read_text(encoding="utf-8")
    assert "Reverted / modified after repair" in pr_body
    assert "- `flake.nix`" in pr_body
    assert "``packages/a`b/default.nix``" in pr_body
    # Outer fence must be longer than ``` inside commit message
    assert "\n````\nchore(nix): update" in pr_body
    result = json.loads(result_json_out.read_text(encoding="utf-8"))
    assert len(result["release_updates"]["reverted_or_modified"]) == 1
    assert "flake.nix" in result["lock_and_package_files"]


def test_inner_redirect_isolates_devshell_stdout_and_secret_stderr(
    tmp_path: Path,
) -> None:
    """Simulate a devShell wrapper that emits a stdout banner and a secret marker on stderr."""
    out_json = tmp_path / "out.json"
    raw_err = tmp_path / "raw.err"
    agent_summary = tmp_path / "summary.txt"
    secret_marker = "SYNTHETIC_SECRET_TOKEN_DO_NOT_LEAK"

    valid_report = json.dumps(
        {
            "schema_version": "1.0",
            "mode": "apply",
            "summary": {
                "total": 1,
                "updates": 1,
                "up_to_date": 0,
                "skipped": 0,
                "errors": 0,
            },
            "entries": [
                {
                    "input_name": "pi",
                    "status": "updated",
                    "reason": "updated",
                    "current_ref": "v1.7.0",
                    "target_ref": "v1.8.0",
                }
            ],
            "errors": [],
        }
    )

    # Outer shell prints a devShell banner to stdout, inner command redirects its own stdout/stderr
    cmd = [
        "bash",
        "-c",
        (
            'echo "pre-commit installed at .pre-commit-config.yaml"; '
            'printf "%s" "$3" > "$1"; '
            'printf "debug: %s\\n" "$4" > "$2"'
        ),
        "_",
        str(out_json),
        str(raw_err),
        valid_report,
        secret_marker,
    ]
    proc = subprocess.run(cmd, check=True, capture_output=True, text=True)
    assert "pre-commit installed" in proc.stdout

    rc = workflow_report.main(
        [
            "--update-flake-enabled",
            "true",
            "--validate-only",
            "--release-report",
            str(out_json),
            "--agent-summary-out",
            str(agent_summary),
        ]
    )
    assert rc == 0
    summary_text = agent_summary.read_text(encoding="utf-8")
    assert "pi: v1.7.0 -> v1.8.0" in summary_text
    assert secret_marker not in summary_text


def test_validate_diagnostics_extracts_buried_error_and_drv_from_noisy_log(
    tmp_path: Path,
) -> None:
    """Ensure errors buried more than 150 lines before EOF are still surfaced."""
    drv = "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-broken-pkg-1.0.drv"
    parent_drv = "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-home-manager-path.drv"
    noisy_lines = [
        f"copying path '/nix/store/{i:032x}-dep-{i}' from cache..." for i in range(250)
    ]
    log_content = "\n".join(
        [
            "building '/nix/store/cccccccccccccccccccccccccccccccc-other.drv'...",
            f"error: builder for '{drv}' failed with exit code 1;",
            "       last 10 log lines:",
            "       > fatal: missing header foo.h",
            f"       For full logs, run: nix log {drv}",
            f"error: 1 dependencies of derivation '{parent_drv}' failed to build",
            *noisy_lines,
        ]
    )
    step_log = tmp_path / "validate-step-vince-v-home.log"
    step_log.write_text(log_content, encoding="utf-8")

    drvs = validate_diagnostics.extract_failing_derivations(log_content)
    assert drvs == [drv]

    report = validate_diagnostics.format_failure_report(
        step_id="vince-v-home",
        command='nix build .#homeConfigurations."vince@v".activationPackage',
        step_log_path=step_log,
        combined_log_path=tmp_path / "validate.log",
        fetch_drv_logs=False,
    )
    assert "FAILED STEP: vince-v-home" in report
    assert "=== EXTRACTED ERROR LINES ===" in report
    assert f"builder for '{drv}' failed with exit code 1" in report
    assert f"For full logs, run: nix log {drv}" in report
    assert "=== FAILING DERIVATIONS ===" in report
    assert f"- {drv}" in report
    assert "=== STEP LOG TAIL" in report


def test_validate_diagnostics_handles_nix_multiline_cannot_build_format(
    tmp_path: Path,
) -> None:
    """Match the real Nix 2.28+ multi-line error format observed on falcon."""
    root_drv = "/nix/store/9h6nfh7qwxvmbgkhab9dgykdr3qsk7wa-openshell-0.1.12.drv"
    hm_drv = "/nix/store/29cwnwi37pfyl7dhlhmc70cdskjjh7ah-home-manager-path.drv"
    noisy_lines = [
        f"building '/nix/store/{i:032x}-bun-pkg-{i}.drv'..." for i in range(600)
    ]
    log_content = "\n".join(
        [
            f"error: Cannot build '{root_drv}'.",
            "       Reason: builder failed with exit code 101.",
            "       Output paths:",
            "         /nix/store/b1z6d2jlcc8qwfwaqwxzfbw0nfi882f1-openshell-0.1.12",
            "       Last 25 log lines:",
            "       > error: test failed, to rerun pass `-p openshell-prover --test runtime_parity`",
            "       For full logs, run:",
            f"         nix log {root_drv}",
            *noisy_lines,
            f"error: Cannot build '{hm_drv}'.",
            "       Reason: 1 dependency failed.",
        ]
    )
    step_log = tmp_path / "validate-step-vince-v-home.log"
    step_log.write_text(log_content, encoding="utf-8")

    # Direct builder failure must be prioritized ahead of downstream dependency failures.
    drvs = validate_diagnostics.extract_failing_derivations(log_content)
    assert drvs[0] == root_drv

    report = validate_diagnostics.format_failure_report(
        step_id="vince-v-home",
        command='nix build .#homeConfigurations."vince@v".activationPackage',
        step_log_path=step_log,
        fetch_drv_logs=False,
    )
    assert "Reason: builder failed with exit code 101." in report
    assert f"nix log {root_drv}" in report
    assert f"- {root_drv}" in report


def test_validate_diagnostics_order_targets_for_revalidation() -> None:
    assert validate_diagnostics.order_targets_for_revalidation("vince-v-home") == [
        "prek",
        "vince-v-home",
        "falcon-system",
        "v-system",
        "vince-falcon-home",
        "module-tests",
    ]
    assert validate_diagnostics.order_targets_for_revalidation("module-tests") == [
        "prek",
        "module-tests",
        "falcon-system",
        "v-system",
        "vince-falcon-home",
        "vince-v-home",
    ]
    assert validate_diagnostics.order_targets_for_revalidation("prek") == list(
        validate_diagnostics.DEFAULT_TARGETS
    )
    assert validate_diagnostics.order_targets_for_revalidation(None) == list(
        validate_diagnostics.DEFAULT_TARGETS
    )
    assert validate_diagnostics.order_targets_for_revalidation("unknown") == list(
        validate_diagnostics.DEFAULT_TARGETS
    )


def test_dag_validate_and_revalidate_diagnostics_and_fail_fast_ordering() -> None:
    main_dag, fix_dag = _load_dag_docs()
    main_steps = _step_map(main_dag)
    fix_steps = _step_map(fix_dag)

    prepare_run = main_steps["prepare_repo"]["run"]
    assert "/var/lib/dagu/failed-step.txt" in prepare_run
    assert "/var/lib/dagu/validate-step-*.log" in prepare_run

    validate_run = main_steps["validate"]["run"]
    revalidate_run = fix_steps["revalidate"]["run"]
    assert "validate.sh validate" in validate_run
    assert "validate.sh revalidate" in revalidate_run
    assert validate_diagnostics.order_targets_for_revalidation(
        "v-system\nvince-v-home".replace("PLACEHOLDER", "")
    )[:3] == ["prek", "v-system", "vince-v-home"]

    pi_fix_prompt = fix_steps["pi_fix"]["with"]["prompt"]
    assert "/var/lib/dagu/validate.log" in pi_fix_prompt
    assert "nix log" in pi_fix_prompt
    assert "ATTEMPT > 1" in pi_fix_prompt


@pytest.mark.parametrize("retry_fails", [False, True])
def test_validation_runner(tmp_path: Path, retry_fails: bool) -> None:
    scripts = REPO_ROOT / "scripts"
    (tmp_path / "scripts").symlink_to(scripts)
    state = tmp_path / "state"
    state.mkdir()
    stub = tmp_path / "nix"
    stub.write_text(
        f"#!{shutil.which('bash')}\n"
        + """
if [[ $1 == develop ]]; then
  echo prek >> calls
  if [[ ! -e formatted ]]; then
    touch formatted; echo formatted >> sample
    printf '%s\\n' '- hook id: shfmt' '- files were modified by this hook'
    exit 1
  fi
  [[ $RETRY_FAILS == False ]]; exit
fi
target=${!#}; target=${target##*/}; echo "$target" >> calls
[[ $target != v-system && $target != vince-v-home ]]
"""
    )
    stub.chmod(0o755)
    env = {
        **os.environ,
        "PATH": f"{tmp_path}:{os.environ['PATH']}",
        "DAGU_VALIDATION_STATE": str(state),
        "DAGU_VALIDATION_ROOTS": str(tmp_path / "roots"),
        "RETRY_FAILS": str(retry_fails),
    }

    def run(*cmd: str, check: bool = True) -> subprocess.CompletedProcess:
        return subprocess.run(cmd, cwd=tmp_path, env=env, check=check)

    run("git", "init", "-q")
    # Production keeps state and build roots outside the checkout.
    (tmp_path / ".git/info/exclude").write_text("state/\ncalls\nformatted\n")
    (tmp_path / "sample").write_text("original\n")
    (tmp_path / "lock").touch()
    run("git", "add", "sample", "lock")
    run("git", "config", "user.name", "Test")
    run("git", "config", "user.email", "t@example.org")
    run("git", "commit", "-qm", "fixture")
    (tmp_path / "lock").write_text("unrelated update")
    script = str(scripts / "flake-release-updater/validate.sh")
    assert run("bash", script, "validate", check=False).returncode == 1
    assert (tmp_path / "calls").read_text().splitlines() == [
        "prek",
        *validate_diagnostics.DEFAULT_TARGETS,
    ]
    expected = (["prek"] if retry_fails else []) + ["v-system", "vince-v-home"]
    assert (state / "failed-step.txt").read_text().splitlines() == expected
    report = (state / "validate-issues.txt").read_text()
    assert all(f"FAILED STEP: {target}\n" in report for target in expected)
    notes = state / "formatter-notes.txt"
    if retry_fails:
        assert not notes.exists()
    else:
        assert notes.read_text().splitlines() == ["Hooks: shfmt", "sample"]
        body = workflow_report.render_pr_body(
            summary="Clean",
            commit_msg="",
            release_updates={"ran": False},
            lock_and_package_files=[],
            formatter_notes=notes.read_text().splitlines(),
        )
        assert "### Automatic formatting\n- `Hooks: shfmt`\n- `sample`" in body
    (tmp_path / "calls").unlink()
    env["RETRY_FAILS"] = "False"
    assert run("bash", script, "revalidate", check=False).returncode == 1
    assert (tmp_path / "calls").read_text().splitlines() == ["prek", "v-system"]
    assert (state / "failed-step.txt").read_text().splitlines() == [
        "v-system",
        "vince-v-home",
    ]


def test_validation_sees_files_created_by_fixes(tmp_path: Path) -> None:
    """A git flake omits untracked files, so a fix in a new file would not be built."""
    (tmp_path / "scripts").symlink_to(REPO_ROOT / "scripts")
    state = tmp_path / "state"
    state.mkdir()
    stub = tmp_path / "nix"
    stub.write_text(
        f"#!{shutil.which('bash')}\n"
        "[[ $1 == develop ]] || git ls-files --error-unmatch overlay.nix\n"
    )
    stub.chmod(0o755)
    env = {
        **os.environ,
        "PATH": f"{tmp_path}:{os.environ['PATH']}",
        "DAGU_VALIDATION_STATE": str(state),
        "DAGU_VALIDATION_ROOTS": str(tmp_path / "roots"),
    }
    subprocess.run(["git", "init", "-q"], cwd=tmp_path, env=env, check=True)
    subprocess.run(
        ["git", "-c", "user.name=Test", "-c", "user.email=t@example.org"]
        + ["commit", "-qm", "fixture", "--allow-empty"],
        cwd=tmp_path,
        env=env,
        check=True,
    )
    (state / "failed-step.txt").write_text("vince-falcon-home\n")
    (tmp_path / "overlay.nix").touch()

    script = str(REPO_ROOT / "scripts/flake-release-updater/validate.sh")
    result = subprocess.run(["bash", script, "revalidate"], cwd=tmp_path, env=env)

    assert result.returncode == 0
    assert (state / "failed-step.txt").read_text() == ""


def test_validation_runner_records_module_tests_failing_dependency_and_nix_log(
    tmp_path: Path,
) -> None:
    """A failing module-tests dependency must fail validate.sh and surface its nix log."""
    scripts = REPO_ROOT / "scripts"
    (tmp_path / "scripts").symlink_to(scripts)
    state = tmp_path / "state"
    state.mkdir()

    dep_drv = "/nix/store/11111111111111111111111111111111-codex-hook-trust.drv"
    wrapper_drv = "/nix/store/22222222222222222222222222222222-module-tests.drv"

    stub = tmp_path / "nix"
    stub.write_text(
        f"#!{shutil.which('bash')}\n"
        + f"""
case "$1" in
  develop)
    echo prek >> calls
    exit 0
    ;;
  log)
    if [[ "$2" == "{dep_drv}" ]]; then
      printf '%s\\n' 'running codex-hook-trust...' 'FAIL: codex PreToolUse hook matcher mismatch'
      exit 0
    fi
    exit 1
    ;;
  build)
    target=${{!#}}; target=${{target##*/}}
    echo "$target" >> calls
    if [[ "$2" == ".#checks.x86_64-linux.module-tests" ]]; then
      cat >&2 <<'EOF'
error: Cannot build '{dep_drv}'.
       Reason: builder failed with exit code 1.
       For full logs, run:
         nix log {dep_drv}
error: Cannot build '{wrapper_drv}'.
       Reason: 1 dependency failed.
EOF
      exit 1
    fi
    exit 0
    ;;
esac
exit 2
"""
    )
    stub.chmod(0o755)
    env = {
        **os.environ,
        "PATH": f"{tmp_path}:{os.environ['PATH']}",
        "DAGU_VALIDATION_STATE": str(state),
        "DAGU_VALIDATION_ROOTS": str(tmp_path / "roots"),
    }

    subprocess.run(["git", "init", "-q"], cwd=tmp_path, env=env, check=True)
    (tmp_path / ".git/info/exclude").write_text("state/\ncalls\n")
    subprocess.run(
        ["git", "-c", "user.name=Test", "-c", "user.email=t@example.org"]
        + ["commit", "-qm", "fixture", "--allow-empty"],
        cwd=tmp_path,
        env=env,
        check=True,
    )

    script = str(scripts / "flake-release-updater/validate.sh")
    res = subprocess.run(["bash", script, "validate"], cwd=tmp_path, env=env)
    assert res.returncode == 1
    assert (state / "failed-step.txt").read_text().splitlines() == ["module-tests"]

    report = (state / "validate-issues.txt").read_text()
    assert "FAILED STEP: module-tests\n" in report
    assert "FAILED COMMAND: nix build .#checks.x86_64-linux.module-tests" in report
    assert "=== FAILING DERIVATIONS ===" in report
    assert f"- {dep_drv}" in report
    assert f"--- nix log {dep_drv}" in report
    assert "FAIL: codex PreToolUse hook matcher mismatch" in report

    # Revalidate runs prek first, then previously failed module-tests, and fails fast.
    (tmp_path / "calls").unlink()
    reval = subprocess.run(["bash", script, "revalidate"], cwd=tmp_path, env=env)
    assert reval.returncode == 1
    assert (tmp_path / "calls").read_text().splitlines() == ["prek", "module-tests"]


@pytest.mark.parametrize(
    ("issues", "expected"),
    [
        ("FAILED STEP: vince-v-home\nraw log\n", "Validation failed: vince-v-home"),
        ("UPDATE_PACKAGES ERRORS:\n", None),
        (None, None),
    ],
)
def test_failure_notification_names_failed_targets(
    tmp_path: Path, issues: str | None, expected: str | None
) -> None:
    if issues is not None:
        (tmp_path / "validate-issues.txt").write_text(issues)
    stub = tmp_path / "curl"
    stub.write_text(
        f"#!{shutil.which('bash')}\n"
        'while [[ $1 != -d ]]; do shift; done; printf %s "$2" > payload\n'
    )
    stub.chmod(0o755)
    handler = _load_dag_docs()[0]["handler_on"]["failure"]["run"]

    subprocess.run(
        ["bash", "-c", handler.replace("/var/lib/dagu", str(tmp_path))],
        cwd=tmp_path,
        env={
            **os.environ,
            "PATH": f"{tmp_path}:{os.environ['PATH']}",
            "DISCORD_WEBHOOK": "unused",
        },
        check=True,
    )

    content = json.loads((tmp_path / "payload").read_text())["content"]
    assert "raw log" not in content
    if expected:
        assert f"**Detail:** {expected}" in content
    else:
        assert "Detail" not in content


def test_dag_explicitly_uses_bash_shell() -> None:
    """Both DAGs must explicitly use bash so globs like validate-step-*.log do not fail under zsh."""
    main_dag, fix_dag = _load_dag_docs()
    assert main_dag.get("shell") == "bash"
    assert fix_dag.get("shell") == "bash"


def test_dag_follow_up_bead_instructions_and_dagu_beads_path() -> None:
    """Dagu nix-update prompts must require follow-up beads for workarounds and expose bd in PATH."""
    main_dag, fix_dag = _load_dag_docs()
    main_steps = _step_map(main_dag)
    fix_steps = _step_map(fix_dag)

    dagu_nix = DAGU_NIX_PATH.read_text(encoding="utf-8")
    dagu_service = dagu_nix.split("systemd.services.dagu")[1]
    assert "beads" in dagu_service.split("path =")[1]
    assert 'BEADS_DOLT_SERVER_HOST = "falcon.cerberus-pollux.ts.net";' in dagu_service
    assert 'BEADS_DOLT_SERVER_PORT = "3307";' in dagu_service

    pi_fix_prompt = fix_steps["pi_fix"]["with"]["prompt"]
    for required in (
        "bd list --status=open --json",
        "bd update",
        "bd create",
        "Follow-up beads",
        "re-enable",
        "duplicate",
    ):
        assert required in pi_fix_prompt

    commit_prompt = main_steps["generate_commit_msg"]["with"]["prompt"]
    assert "/var/lib/dagu/ai-fix-notes.md" in commit_prompt
    assert "bead" in commit_prompt.lower()


@pytest.mark.parametrize("outcome", ["success", "failure"])
def test_dag_upgrade_research_cannot_fail_the_update(outcome: str) -> None:
    main_dag, _ = _load_dag_docs()
    step = _step_map(main_dag)["research_upgrades"]
    assert step["depends"] == ["commit_and_pr"]
    assert "flake_release_updater.upgrade_research" in step["run"]
    assert step["timeout_sec"] > 0

    statuses, failed = _simulate_dag(
        main_dag,
        params={"UPDATE_FLAKE": "true", "UPDATE_PACKAGES": "true"},
        step_outcomes={"research_upgrades": outcome},
    )
    assert not failed
    assert statuses["commit_and_pr"] == "success"
    assert statuses["notify_discord"] == "success"


def test_dag_unreachable_beads_stops_before_any_change() -> None:
    main_dag, _ = _load_dag_docs()
    statuses, failed = _simulate_dag(
        main_dag,
        params={"UPDATE_FLAKE": "true", "UPDATE_PACKAGES": "true"},
        step_outcomes={"check_beads": "failure"},
    )
    assert failed
    assert statuses["update_flake_releases"] == "not_run"
    assert "beads_check" in _step_map(main_dag)["check_beads"]["run"]
