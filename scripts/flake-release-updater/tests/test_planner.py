"""Tests for the pure update plan builder and JSON/human formatters (nix-dsm.5)."""

from __future__ import annotations

import json
from collections.abc import Mapping
from dataclasses import replace
from pathlib import Path
from typing import Any

import jsonschema
import pytest
from flake_release_updater.github_resolver import (
    GitHubReleaseResolver,
    HttpResponse,
    ResolutionResult,
)
from flake_release_updater.models import (
    ContractViolationError,
    ErrorCode,
    ExitCode,
    PlanError,
    PlanMode,
    PlanStatus,
    ReleaseCandidate,
)
from flake_release_updater.planner import (
    build_plan,
    compute_errors_exit_code,
    compute_exit_code,
    discover_and_annotate,
    format_plan_human,
    format_plan_json,
    plan_flake_updates,
)
from referencing import Registry, Resource

SCHEMAS_DIR = Path(__file__).resolve().parents[1] / "schemas"


def _load_plan_validator() -> jsonschema.Draft202012Validator:
    plan_schema = json.loads(
        (SCHEMAS_DIR / "plan.schema.json").read_text(encoding="utf-8")
    )
    cand_schema = json.loads(
        (SCHEMAS_DIR / "candidate.schema.json").read_text(encoding="utf-8")
    )
    registry = Registry().with_resources(
        [
            ("candidate.schema.json", Resource.from_contents(cand_schema)),
            (cand_schema["$id"], Resource.from_contents(cand_schema)),
        ]
    )
    return jsonschema.Draft202012Validator(plan_schema, registry=registry)


class FakeTransport:
    """Offline mocked HTTP transport for GitHubReleaseResolver."""

    def __init__(self, responses: dict[str, tuple[int, Any]]) -> None:
        self.responses = responses
        self.calls: list[str] = []

    def get(
        self,
        url: str,
        headers: Mapping[str, str],
        *,
        timeout: float,
        max_bytes: int,
    ) -> HttpResponse:
        self.calls.append(url)
        if url not in self.responses:
            return HttpResponse(
                status=404, headers={}, body=b'{"message":"Not Found"}', url=url
            )
        status, payload = self.responses[url]
        body = (
            json.dumps(payload).encode("utf-8")
            if not isinstance(payload, bytes)
            else payload
        )
        return HttpResponse(status=status, headers={}, body=body, url=url)


def _tag_ref(tag: str) -> list[dict[str, str]]:
    return [{"ref": f"refs/tags/{tag}"}]


def test_plan_flake_updates_deterministic_json_human_and_dry_run_no_writes(
    tmp_path: Path,
) -> None:
    flake_text = """\
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # nix-update: skip
    frozen.url = "github:example/frozen/v1.0.0";
    pi.url = "github:earendil-works/pi/v1.7.0";
    commit-pin.url = "github:example/pin/0123456789abcdef0123456789abcdef01234567";
    no-ref.url = "github:example/noref";
    local-dep.url = "path:./local";
  };
  outputs = _: {};
}
"""
    flake_path = tmp_path / "flake.nix"
    lock_path = tmp_path / "flake.lock"
    flake_path.write_text(flake_text, encoding="utf-8")
    lock_path.write_text(
        '{"root":"root","nodes":{"root":{"inputs":{}}}}\n', encoding="utf-8"
    )

    orig_flake_bytes = flake_path.read_bytes()
    orig_lock_bytes = lock_path.read_bytes()

    transport = FakeTransport(
        {
            "https://api.github.com/repos/earendil-works/pi/git/matching-refs/tags/v1.7.0": (
                200,
                _tag_ref("v1.7.0"),
            ),
            "https://api.github.com/repos/earendil-works/pi/git/matching-refs/heads/v1.7.0": (
                200,
                [],
            ),
            "https://api.github.com/repos/earendil-works/pi/releases?per_page=100": (
                200,
                [
                    {"tag_name": "v1.7.0", "draft": False, "prerelease": False},
                    {
                        "tag_name": "v1.8.2",
                        "draft": False,
                        "prerelease": False,
                        "id": 42,
                        "html_url": "https://github.com/earendil-works/pi/releases/tag/v1.8.2",
                        "published_at": "2026-12-01T00:00:00Z",
                    },
                ],
            ),
            "https://api.github.com/repos/earendil-works/pi/git/matching-refs/tags/v1.8.2": (
                200,
                _tag_ref("v1.8.2"),
            ),
            "https://api.github.com/repos/earendil-works/pi/git/matching-refs/heads/v1.8.2": (
                200,
                [],
            ),
        }
    )
    resolver = GitHubReleaseResolver(transport=transport, token=None)

    plan1, _ = plan_flake_updates(flake_path, resolver=resolver)
    plan2, _ = plan_flake_updates(flake_path, resolver=resolver)

    assert flake_path.read_bytes() == orig_flake_bytes
    assert lock_path.read_bytes() == orig_lock_bytes

    json1 = format_plan_json(plan1)
    json2 = format_plan_json(plan2)
    assert json1 == json2

    validator = _load_plan_validator()
    validator.validate(json.loads(json1))

    assert plan1.mode == PlanMode.PLAN
    assert plan1.summary.total == 6
    assert plan1.summary.updates == 1
    assert plan1.summary.up_to_date == 0
    assert plan1.summary.skipped == 5
    assert plan1.summary.errors == 0
    assert compute_exit_code(plan1) == ExitCode.SUCCESS

    by_name = {e.input_name: e for e in plan1.entries}
    assert list(by_name.keys()) == sorted(by_name.keys())
    assert by_name["pi"].status == PlanStatus.UPDATE_PLANNED
    assert by_name["pi"].current_ref == "v1.7.0"
    assert by_name["pi"].target_ref == "v1.8.2"
    assert by_name["pi"].edit_span is not None
    assert by_name["frozen"].status == PlanStatus.SKIPPED_BY_ANNOTATION
    assert by_name["nixpkgs"].status == PlanStatus.BRANCH_OR_NON_SEMVER
    assert by_name["commit-pin"].status == PlanStatus.COMMIT_PIN
    assert by_name["no-ref"].status == PlanStatus.NO_REF
    assert by_name["local-dep"].status == PlanStatus.UNSUPPORTED_URL_FORM

    human1 = format_plan_human(plan1)
    human2 = format_plan_human(plan2)
    assert human1 == human2
    assert "Dry-run: no source or lock files were modified." in human1
    assert "pi: [update_planned] v1.7.0 -> v1.8.2" in human1
    assert "frozen: [skipped_by_annotation]" in human1


def test_annotation_error_suppresses_remote_calls_for_sibling_semver_candidates(
    tmp_path: Path,
) -> None:
    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(
        """\
{
  inputs = {
    # nix-update: bogus
    broken.url = "github:example/broken/v1.0.0";
    pi.url = "github:earendil-works/pi/v1.7.0";
    no-ref.url = "github:example/noref";
  };
}
""",
        encoding="utf-8",
    )
    transport = FakeTransport({})
    resolver = GitHubReleaseResolver(transport=transport, token=None)

    plan, _ = plan_flake_updates(flake_path, resolver=resolver)
    # Zero remote calls even though `pi` is a valid SemVer candidate.
    assert transport.calls == []
    # Every discovered input has a deterministic entry.
    assert [e.input_name for e in plan.entries] == ["broken", "no-ref", "pi"]
    assert plan.summary.total == 3
    assert plan.summary.errors == 2
    assert compute_exit_code(plan) == ExitCode.CONFIG_OR_SOURCE_ERROR

    validator = _load_plan_validator()
    validator.validate(json.loads(format_plan_json(plan)))
    assert "[annotation_error]" in format_plan_human(plan)


def test_plan_missing_flake_and_source_lock_aliasing_return_io_error(
    tmp_path: Path,
) -> None:
    missing_path = tmp_path / "nonexistent-flake.nix"
    transport = FakeTransport({})
    resolver = GitHubReleaseResolver(transport=transport, token=None)

    plan, _ = plan_flake_updates(missing_path, resolver=resolver)
    assert transport.calls == []
    assert plan.flake_sha256 is None
    assert plan.summary.errors == 1
    assert plan.errors[0].code == ErrorCode.IO_ERROR
    assert compute_exit_code(plan) == ExitCode.OPERATIONAL_ERROR

    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(
        '{\n  inputs.pi.url = "github:earendil-works/pi/v1.7.0";\n}\n'
    )
    aliased_plan, _ = plan_flake_updates(
        flake_path, resolver=resolver, lock_path=flake_path
    )
    assert aliased_plan.errors[0].code == ErrorCode.IO_ERROR
    assert "alias" in aliased_plan.errors[0].message

    validator = _load_plan_validator()
    validator.validate(json.loads(format_plan_json(plan)))
    validator.validate(json.loads(format_plan_json(aliased_plan)))


def test_build_plan_rejects_inconsistent_resolutions_and_skip_updates(
    tmp_path: Path,
) -> None:
    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(
        """\
{
  inputs = {
    # nix-update: skip
    frozen.url = "github:example/frozen/v1.0.0";
    pi.url = "github:earendil-works/pi/v1.7.0";
  };
}
""",
        encoding="utf-8",
    )
    inventory = discover_and_annotate(flake_path)

    with pytest.raises(ContractViolationError, match="missing resolution"):
        build_plan(inventory, [])

    up_to_date_pi = ResolutionResult(
        input_name="pi",
        status=PlanStatus.UP_TO_DATE,
        reason="already latest",
        current_ref="v1.7.0",
    )
    skipped_frozen = ResolutionResult(
        input_name="frozen",
        status=PlanStatus.SKIPPED_BY_ANNOTATION,
        reason="skipped",
        current_ref="v1.0.0",
    )

    with pytest.raises(ContractViolationError, match="duplicate resolution"):
        build_plan(inventory, [up_to_date_pi, up_to_date_pi])

    with pytest.raises(ContractViolationError, match="unknown input"):
        build_plan(
            inventory,
            [
                up_to_date_pi,
                skipped_frozen,
                ResolutionResult(
                    input_name="other", status=PlanStatus.UP_TO_DATE, reason="x"
                ),
            ],
        )

    # Non-error status carrying an error object is rejected.
    with pytest.raises(ContractViolationError, match="cannot carry error"):
        build_plan(
            inventory,
            [
                replace(
                    up_to_date_pi,
                    error=PlanError(
                        code=ErrorCode.API_ERROR, message="bad", input_name="pi"
                    ),
                ),
                skipped_frozen,
            ],
        )

    # Attempting to plan an update for a `skip` input is rejected.
    cand = ReleaseCandidate(
        tag_name="v2.0.0", version="2.0.0", major=2, minor=0, patch=0
    )
    with pytest.raises(ContractViolationError, match="non-candidate classification"):
        build_plan(
            inventory,
            [
                up_to_date_pi,
                ResolutionResult(
                    input_name="frozen",
                    status=PlanStatus.UPDATE_PLANNED,
                    reason="bad",
                    current_ref="v1.0.0",
                    target_ref="v2.0.0",
                    selected_candidate=cand,
                ),
            ],
        )


def test_format_plan_json_rejects_wire_schema_violations(tmp_path: Path) -> None:
    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(
        '{\n  inputs.pi.url = "github:earendil-works/pi/v1.7.0";\n}\n'
    )
    inventory = discover_and_annotate(flake_path)
    plan = build_plan(
        inventory,
        [
            ResolutionResult(
                input_name="pi",
                status=PlanStatus.UP_TO_DATE,
                reason="ok",
                current_ref="v1.7.0",
            )
        ],
    )

    with pytest.raises(ContractViolationError, match="schema_version"):
        format_plan_json(replace(plan, schema_version="2.0"))

    with pytest.raises(ContractViolationError, match="flake_sha256"):
        format_plan_json(replace(plan, flake_sha256="not-a-hex-digest"))


def test_exit_code_precedence_order() -> None:
    assert compute_errors_exit_code([]) == ExitCode.SUCCESS
    assert (
        compute_errors_exit_code([PlanError(code=ErrorCode.API_ERROR, message="api")])
        == ExitCode.OPERATIONAL_ERROR
    )
    assert (
        compute_errors_exit_code(
            [
                PlanError(code=ErrorCode.API_ERROR, message="api"),
                PlanError(code=ErrorCode.ANNOTATION_ERROR, message="ann"),
            ]
        )
        == ExitCode.CONFIG_OR_SOURCE_ERROR
    )
    assert (
        compute_errors_exit_code(
            [
                PlanError(code=ErrorCode.API_ERROR, message="api"),
                PlanError(code=ErrorCode.ANNOTATION_ERROR, message="ann"),
                PlanError(code=ErrorCode.SCHEMA_ERROR, message="schema"),
            ]
        )
        == ExitCode.USAGE_OR_SCHEMA_ERROR
    )
