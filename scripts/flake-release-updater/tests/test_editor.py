"""Tests for transactional byte-span source editing (nix-dsm.5)."""

from __future__ import annotations

import hashlib
import json
import os
import stat
from collections.abc import Mapping
from dataclasses import replace
from pathlib import Path
from typing import Any

import jsonschema
import pytest
from flake_release_updater.editor import (
    EditConflictError,
    _apply_plan_to_file,
    apply_edits_in_memory,
    apply_flake_updates,
)
from flake_release_updater.github_resolver import GitHubReleaseResolver, HttpResponse
from flake_release_updater.models import (
    ByteSpan,
    ErrorCode,
    ExitCode,
    PlanEntry,
    PlanMode,
    PlanStatus,
    ReleaseCandidate,
)
from flake_release_updater.planner import (
    compute_exit_code,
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


def _repo_responses(
    owner: str,
    repo: str,
    current_tag: str,
    target_tag: str,
) -> dict[str, tuple[int, Any]]:
    base = f"https://api.github.com/repos/{owner}/{repo}"
    return {
        f"{base}/git/matching-refs/tags/{current_tag}": (
            200,
            [{"ref": f"refs/tags/{current_tag}"}],
        ),
        f"{base}/git/matching-refs/heads/{current_tag}": (200, []),
        f"{base}/releases?per_page=100": (
            200,
            [
                {"tag_name": current_tag, "draft": False, "prerelease": False},
                {"tag_name": target_tag, "draft": False, "prerelease": False},
            ],
        ),
        f"{base}/git/matching-refs/tags/{target_tag}": (
            200,
            [{"ref": f"refs/tags/{target_tag}"}],
        ),
        f"{base}/git/matching-refs/heads/{target_tag}": (200, []),
    }


def test_byte_level_preservation_crlf_multibyte_multiple_atomic_updates_and_idempotence(
    tmp_path: Path,
) -> None:
    # Explicit CRLF (\r\n), multibyte UTF-8 on same line as input, URL query suffixes,
    # opt-out skip, branch, commit pin, nested attrset, and custom version-regex.
    original_bytes = (
        "# Header comment with UTF-8: café 🚀\r\n"
        "{\r\n"
        '  description = "preserve every byte";\r\n'
        "  inputs = {\r\n"
        '    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";\r\n'
        "    # nix-update: skip\r\n"
        '    frozen.url = "github:example/frozen/v1.0.0";\r\n'
        '    commit-pin.url = "github:example/pin/0123456789abcdef0123456789abcdef01234567";\r\n'
        "    pi = {\r\n"
        '      /* café */ url = "github:earendil-works/pi/v1.7.0?dir=pkg&shallow=1"; # inline note\r\n'
        "      flake = false;\r\n"
        "    };\r\n"
        "    # nix-update: version-regex=^release-(?<version>[0-9]+\\.[0-9]+\\.[0-9]+)$\r\n"
        '    tool.url = "github:example/tool/release-2.0.0?submodules=1";\r\n'
        "  };\r\n"
        "  outputs = _: {};\r\n"
        "}\r\n"
    ).encode()
    expected_bytes = original_bytes.replace(
        b"v1.7.0?dir=pkg&shallow=1", b"v1.10.0?dir=pkg&shallow=1"
    ).replace(b"release-2.0.0?submodules=1", b"release-2.3.4?submodules=1")

    flake_path = tmp_path / "flake.nix"
    lock_path = tmp_path / "flake.lock"
    flake_path.write_bytes(original_bytes)
    os.chmod(flake_path, 0o640)
    lock_bytes = b'{"root":"root","nodes":{"root":{"inputs":{}}}}\n'
    lock_path.write_bytes(lock_bytes)

    responses: dict[str, tuple[int, Any]] = {}
    responses.update(_repo_responses("earendil-works", "pi", "v1.7.0", "v1.10.0"))
    responses.update(
        _repo_responses("example", "tool", "release-2.0.0", "release-2.3.4")
    )
    resolver = GitHubReleaseResolver(transport=FakeTransport(responses), token=None)

    report1 = apply_flake_updates(flake_path, resolver=resolver)
    assert report1.mode == PlanMode.APPLY
    assert report1.summary.updates == 2
    assert report1.summary.errors == 0
    assert flake_path.read_bytes() == expected_bytes
    assert b"\r\n" in flake_path.read_bytes()
    assert report1.flake_sha256 == hashlib.sha256(expected_bytes).hexdigest()
    assert stat.S_IMODE(os.stat(flake_path).st_mode) == 0o640
    assert lock_path.read_bytes() == lock_bytes
    assert sorted(p.name for p in tmp_path.iterdir()) == ["flake.lock", "flake.nix"]

    validator = _load_plan_validator()
    validator.validate(json.loads(format_plan_json(report1)))

    # Second run on updated source is a clean idempotent no-op (same inode).
    st_before = os.stat(flake_path)
    report2 = apply_flake_updates(flake_path, resolver=resolver)
    st_after = os.stat(flake_path)
    assert report2.summary.updates == 0
    assert report2.summary.up_to_date == 2
    assert report2.summary.errors == 0
    assert flake_path.read_bytes() == expected_bytes
    assert st_before.st_ino == st_after.st_ino


def test_apply_aborts_without_writing_when_any_input_has_error(tmp_path: Path) -> None:
    original_text = """\
{
  inputs = {
    pi.url = "github:earendil-works/pi/v1.7.0";
    broken.url = "github:example/broken/v1.0.0";
  };
}
"""
    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(original_text, encoding="utf-8")
    orig_bytes = flake_path.read_bytes()

    responses = _repo_responses("earendil-works", "pi", "v1.7.0", "v1.8.0")
    responses[
        "https://api.github.com/repos/example/broken/git/matching-refs/tags/v1.0.0"
    ] = (
        500,
        {"message": "Internal Server Error"},
    )
    resolver = GitHubReleaseResolver(
        transport=FakeTransport(responses),
        token=None,
        max_retries=0,
    )

    report = apply_flake_updates(flake_path, resolver=resolver)
    assert report.summary.errors == 1
    assert report.errors[0].code == ErrorCode.API_ERROR
    assert flake_path.read_bytes() == orig_bytes


def test_symlinks_fifos_and_wrong_destination_rejected(tmp_path: Path) -> None:
    real_flake = tmp_path / "real-flake.nix"
    real_flake.write_text(
        '{\n  inputs.pi.url = "github:earendil-works/pi/v1.7.0";\n}\n'
    )
    link_flake = tmp_path / "flake.nix"
    link_flake.symlink_to(real_flake)

    resolver = GitHubReleaseResolver(
        transport=FakeTransport(
            _repo_responses("earendil-works", "pi", "v1.7.0", "v1.8.0")
        ),
        token=None,
    )

    # Symlink is rejected without modifying symlink or target.
    sym_report = apply_flake_updates(link_flake, resolver=resolver)
    assert sym_report.errors[0].code == ErrorCode.IO_ERROR
    assert link_flake.is_symlink()
    assert "v1.7.0" in real_flake.read_text(encoding="utf-8")

    # FIFO is rejected immediately without blocking.
    fifo_path = tmp_path / "fifo-flake.nix"
    os.mkfifo(fifo_path)
    fifo_report = apply_flake_updates(fifo_path, resolver=resolver)
    assert fifo_report.errors[0].code == ErrorCode.IO_ERROR

    # Wrong destination path is rejected even with identical content.
    sibling = tmp_path / "sibling.nix"
    sibling.write_bytes(real_flake.read_bytes())
    plan, inv = plan_flake_updates(real_flake, resolver=resolver)
    wrong_dest = _apply_plan_to_file(sibling, plan, inventory=inv)
    assert wrong_dest.errors[0].code == ErrorCode.EDIT_CONFLICT
    assert sibling.read_bytes() == real_flake.read_bytes()


def test_concurrent_edit_stale_noop_and_apply_report_replay_rejected(
    tmp_path: Path,
) -> None:
    original_text = '{\n  inputs.pi.url = "github:earendil-works/pi/v1.7.0";\n}\n'
    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(original_text, encoding="utf-8")

    responses = _repo_responses("earendil-works", "pi", "v1.7.0", "v1.8.0")
    resolver = GitHubReleaseResolver(transport=FakeTransport(responses), token=None)
    plan, inventory = plan_flake_updates(flake_path, resolver=resolver)

    # 1. Concurrent modification on disk before apply.
    concurrent_text = (
        '{\n  # edited\n  inputs.pi.url = "github:earendil-works/pi/v1.7.0";\n}\n'
    )
    flake_path.write_text(concurrent_text, encoding="utf-8")
    report = _apply_plan_to_file(flake_path, plan, inventory=inventory)
    assert report.errors[0].code == ErrorCode.EDIT_CONFLICT
    assert flake_path.read_text(encoding="utf-8") == concurrent_text

    # 2. Stale no-op plan fails when file drifts or disappears.
    flake_path.write_text(
        '{\n  inputs.pi.url = "github:earendil-works/pi/v1.8.0";\n}\n'
    )
    noop_plan, noop_inv = plan_flake_updates(flake_path, resolver=resolver)
    assert noop_plan.summary.updates == 0
    flake_path.write_text(
        '{\n  # drifted\n  inputs.pi.url = "github:earendil-works/pi/v1.8.0";\n}\n'
    )
    drifted_noop = _apply_plan_to_file(flake_path, noop_plan, inventory=noop_inv)
    assert drifted_noop.errors[0].code == ErrorCode.EDIT_CONFLICT

    flake_path.unlink()
    deleted_noop = _apply_plan_to_file(flake_path, noop_plan, inventory=noop_inv)
    assert deleted_noop.errors[0].code == ErrorCode.IO_ERROR

    # 3. Replaying an already-applied report is rejected.
    flake_path.write_text(original_text, encoding="utf-8")
    applied = apply_flake_updates(flake_path, resolver=resolver)
    assert applied.mode == PlanMode.APPLY
    replay = _apply_plan_to_file(flake_path, applied)
    assert replay.errors[0].code == ErrorCode.SCHEMA_ERROR


def test_span_conflicts_classified_as_edit_conflict_and_no_secret_leakage(
    tmp_path: Path,
) -> None:
    secret_sentinel = "SUPER_SECRET_TOKEN_12345"
    original_text = (
        f'{{\n  description = "{secret_sentinel}";\n'
        '  inputs.pi.url = "github:earendil-works/pi/v1.7.0";\n}\n'
    )
    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(original_text, encoding="utf-8")
    source = flake_path.read_bytes()

    responses = _repo_responses("earendil-works", "pi", "v1.7.0", "v1.8.0")
    resolver = GitHubReleaseResolver(transport=FakeTransport(responses), token=None)
    plan, _ = plan_flake_updates(flake_path, resolver=resolver)
    entry = plan.entries[0]
    assert entry.edit_span is not None

    # 1. Reversed span -> edit_conflict (exit 1)
    rev_plan = replace(
        plan,
        entries=[
            replace(
                entry,
                edit_span=ByteSpan(
                    start_byte=entry.edit_span.end_byte,
                    end_byte=entry.edit_span.start_byte,
                    start_line=entry.edit_span.start_line,
                    start_col=entry.edit_span.start_col,
                ),
            )
        ],
    )
    rev_res = _apply_plan_to_file(flake_path, rev_plan)
    assert rev_res.errors[0].code == ErrorCode.EDIT_CONFLICT
    assert compute_exit_code(rev_res) == ExitCode.OPERATIONAL_ERROR

    # 2. Out-of-bounds span -> edit_conflict (exit 1)
    oob_plan = replace(
        plan,
        entries=[
            replace(
                entry,
                edit_span=ByteSpan(
                    start_byte=entry.edit_span.start_byte,
                    end_byte=len(source) + 10,
                    start_line=entry.edit_span.start_line,
                    start_col=entry.edit_span.start_col,
                ),
            )
        ],
    )
    with pytest.raises(EditConflictError, match="out of bounds"):
        apply_edits_in_memory(source, oob_plan)

    # 3. Overlapping spans -> edit_conflict (exit 1)
    dup_entry = PlanEntry(
        input_name="pi2",
        status=PlanStatus.UPDATE_PLANNED,
        reason="overlap",
        current_ref="v1.7.0",
        target_ref="v1.8.0",
        selected_candidate=ReleaseCandidate(
            tag_name="v1.8.0", version="1.8.0", major=1, minor=8, patch=0
        ),
        edit_span=entry.edit_span,
    )
    overlap_plan = replace(
        plan,
        entries=[entry, dup_entry],
        summary=replace(plan.summary, total=2, updates=2),
    )
    overlap_res = _apply_plan_to_file(flake_path, overlap_plan)
    assert overlap_res.errors[0].code == ErrorCode.EDIT_CONFLICT
    assert compute_exit_code(overlap_res) == ExitCode.OPERATIONAL_ERROR

    # 4. Misattributed span pointing at secret_sentinel -> edit_conflict, NO secret leaked!
    sec_start = source.index(secret_sentinel.encode("utf-8"))
    sec_end = sec_start + len(secret_sentinel)
    secret_plan = replace(
        plan,
        entries=[
            replace(
                entry,
                edit_span=ByteSpan(
                    start_byte=sec_start,
                    end_byte=sec_end,
                    start_line=2,
                    start_col=18,
                ),
            )
        ],
    )
    sec_res = _apply_plan_to_file(flake_path, secret_plan)
    assert sec_res.errors[0].code == ErrorCode.EDIT_CONFLICT
    assert secret_sentinel not in format_plan_json(sec_res)
    assert secret_sentinel not in format_plan_human(sec_res)

    # 5. Correct byte offsets but false line/col attribution -> rejected
    bad_coord_plan = replace(
        plan,
        entries=[
            replace(
                entry,
                edit_span=ByteSpan(
                    start_byte=entry.edit_span.start_byte,
                    end_byte=entry.edit_span.end_byte,
                    start_line=entry.edit_span.start_line + 1,
                    start_col=entry.edit_span.start_col,
                ),
            )
        ],
    )
    with pytest.raises(EditConflictError, match="does not match original CST ref_span"):
        apply_edits_in_memory(source, bad_coord_plan)

    assert flake_path.read_bytes() == source


def test_interruption_during_replace_cleans_up_temp_file(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    original_text = '{\n  inputs.pi.url = "github:earendil-works/pi/v1.7.0";\n}\n'
    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(original_text, encoding="utf-8")

    responses = _repo_responses("earendil-works", "pi", "v1.7.0", "v1.8.0")
    resolver = GitHubReleaseResolver(transport=FakeTransport(responses), token=None)
    plan, inventory = plan_flake_updates(flake_path, resolver=resolver)

    def _interrupt_replace(
        src: str | os.PathLike[str], dst: str | os.PathLike[str]
    ) -> None:
        raise KeyboardInterrupt("simulated cancellation")

    monkeypatch.setattr(os, "replace", _interrupt_replace)

    with pytest.raises(KeyboardInterrupt):
        _apply_plan_to_file(flake_path, plan, inventory=inventory)

    assert flake_path.read_text(encoding="utf-8") == original_text
    assert [p.name for p in tmp_path.iterdir()] == ["flake.nix"]
