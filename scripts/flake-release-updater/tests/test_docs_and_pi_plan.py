"""Tests validating docs/FLAKE_RELEASE_UPDATES.md examples and Pi-shaped update fixture (nix-dsm.9)."""

from __future__ import annotations

import io
import json
import os
import re
from pathlib import Path

from flake_release_updater.cli import main as cli_main
from flake_release_updater.github_resolver import GitHubReleaseResolver, HttpResponse
from flake_release_updater.models import InputClassification, PlanStatus
from flake_release_updater.planner import discover_and_annotate

REPO_ROOT = Path(__file__).resolve().parents[3]
DOC_PATH = REPO_ROOT / "docs" / "FLAKE_RELEASE_UPDATES.md"


def _grammar_path() -> str:
    raw = os.environ.get("TREE_SITTER_NIX_GRAMMAR")
    assert raw and Path(raw).is_file(), (
        "TREE_SITTER_NIX_GRAMMAR must be set (run via 'nix develop -c pytest')"
    )
    return raw


def _extract_nix_blocks(markdown: str) -> list[str]:
    return re.findall(r"```nix\n(.*?)```", markdown, flags=re.DOTALL)


def test_doc_examples_parse_cleanly_with_actual_parser_and_cli(tmp_path: Path) -> None:
    """Every copyable Nix example in docs/FLAKE_RELEASE_UPDATES.md must parse with 0 errors."""
    assert DOC_PATH.is_file(), f"Missing operator doc: {DOC_PATH}"
    blocks = _extract_nix_blocks(DOC_PATH.read_text(encoding="utf-8"))
    assert len(blocks) == 6, (
        f"Expected 6 copyable nix blocks in doc, found {len(blocks)}"
    )

    expected_by_input = {
        "tool-dotted": InputClassification.CANDIDATE_SEMVER,
        "tool-nested": InputClassification.CANDIDATE_SEMVER,
        "custom-dotted": InputClassification.CANDIDATE_CUSTOM_REGEX,
        "custom-nested": InputClassification.CANDIDATE_CUSTOM_REGEX,
        "pinned-dotted": InputClassification.SKIPPED_BY_ANNOTATION,
        "pinned-nested": InputClassification.SKIPPED_BY_ANNOTATION,
    }
    seen: dict[str, InputClassification] = {}

    for idx, block in enumerate(blocks):
        case_dir = tmp_path / f"doc_example_{idx}"
        case_dir.mkdir()
        flake = case_dir / "flake.nix"
        flake.write_text(block, encoding="utf-8")

        report = discover_and_annotate(flake, grammar_path=_grammar_path())
        assert report.errors == [], f"Example {idx} had errors: {report.errors}"
        assert len(report.inputs) == 1, (
            f"Example {idx} expected 1 input, got {report.inputs}"
        )

        rec = report.inputs[0]
        seen[rec.name] = rec.classification

        # Verify advertised declaration style matches the input name
        if rec.name.endswith("-dotted"):
            assert f"{rec.name}.url" in block
        elif rec.name.endswith("-nested"):
            assert f"{rec.name} = {{" in block

        # Also exercise the actual CLI 'discover' entry point
        stdout = io.StringIO()
        stderr = io.StringIO()
        rc = cli_main(
            ["discover", "--flake-root", str(case_dir), "--format", "json"],
            stdout=stdout,
            stderr=stderr,
        )
        assert rc == 0, f"CLI discover failed on example {idx}: {stderr.getvalue()}"
        payload = json.loads(stdout.getvalue())
        assert payload["errors"] == []
        assert payload["inputs"][0]["name"] == rec.name
        assert payload["inputs"][0]["classification"] == rec.classification.value

    assert seen == expected_by_input


def test_reproducible_pi_shaped_fixture_with_skip_and_custom_tag(
    tmp_path: Path,
) -> None:
    """Offline fixture exercising a Pi-shaped update alongside skip, custom-tag, branch, and no-ref inputs."""
    flake_text = """\
{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager.url = "github:nix-community/home-manager";

    pi = {
      url = "github:earendil-works/pi/v1.7.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nix-update: version-regex=^release-(?<version>[0-9]+\\.[0-9]+\\.[0-9]+)$
    custom-tool.url = "github:example-org/custom-tool/release-1.2.0";

    # nix-update: skip
    frozen-tool = {
      url = "github:example-org/frozen-tool/v1.0.0";
      flake = false;
    };

    local-tool.url = "path:./local";
  };
}
"""
    flake_path = tmp_path / "flake.nix"
    lock_path = tmp_path / "flake.lock"
    flake_path.write_text(flake_text, encoding="utf-8")
    lock_original = (
        json.dumps({"root": "root", "nodes": {"root": {"inputs": {}}}}) + "\n"
    )
    lock_path.write_text(lock_original, encoding="utf-8")

    routes: dict[str, tuple[int, object, dict[str, str]]] = {
        # Pi: highest stable is v1.10.0 (v2.0.0-rc.1 prerelease and draft v9.0.0 excluded)
        "https://api.github.com/repos/earendil-works/pi/git/matching-refs/tags/v1.7.0": (
            200,
            [{"ref": "refs/tags/v1.7.0"}],
            {},
        ),
        "https://api.github.com/repos/earendil-works/pi/git/matching-refs/heads/v1.7.0": (
            200,
            [],
            {},
        ),
        "https://api.github.com/repos/earendil-works/pi/releases?per_page=100": (
            200,
            [
                {
                    "id": 1,
                    "tag_name": "v1.7.0",
                    "draft": False,
                    "prerelease": False,
                    "published_at": "2026-09-01T00:00:00Z",
                },
                {
                    "id": 2,
                    "tag_name": "v1.10.0",
                    "draft": False,
                    "prerelease": False,
                    "published_at": "2026-10-01T00:00:00Z",
                },
                {
                    "id": 3,
                    "tag_name": "v1.8.1",
                    "draft": False,
                    "prerelease": False,
                    "published_at": "2026-11-01T00:00:00Z",
                },
                {
                    "id": 4,
                    "tag_name": "v2.0.0-rc.1",
                    "draft": False,
                    "prerelease": True,
                    "published_at": "2026-12-01T00:00:00Z",
                },
                {
                    "id": 5,
                    "tag_name": "v9.0.0",
                    "draft": True,
                    "prerelease": False,
                    "published_at": "2026-12-02T00:00:00Z",
                },
            ],
            {},
        ),
        "https://api.github.com/repos/earendil-works/pi/git/matching-refs/tags/v1.10.0": (
            200,
            [{"ref": "refs/tags/v1.10.0"}],
            {},
        ),
        "https://api.github.com/repos/earendil-works/pi/git/matching-refs/heads/v1.10.0": (
            200,
            [],
            {},
        ),
        # custom-tool: custom regex release-1.2.0 -> release-1.3.0
        "https://api.github.com/repos/example-org/custom-tool/git/matching-refs/tags/release-1.2.0": (
            200,
            [{"ref": "refs/tags/release-1.2.0"}],
            {},
        ),
        "https://api.github.com/repos/example-org/custom-tool/git/matching-refs/heads/release-1.2.0": (
            200,
            [],
            {},
        ),
        "https://api.github.com/repos/example-org/custom-tool/releases?per_page=100": (
            200,
            [
                {
                    "id": 10,
                    "tag_name": "release-1.2.0",
                    "draft": False,
                    "prerelease": False,
                },
                {
                    "id": 11,
                    "tag_name": "release-1.3.0",
                    "draft": False,
                    "prerelease": False,
                },
                {"id": 12, "tag_name": "v9.9.9", "draft": False, "prerelease": False},
            ],
            {},
        ),
        "https://api.github.com/repos/example-org/custom-tool/git/matching-refs/tags/release-1.3.0": (
            200,
            [{"ref": "refs/tags/release-1.3.0"}],
            {},
        ),
        "https://api.github.com/repos/example-org/custom-tool/git/matching-refs/heads/release-1.3.0": (
            200,
            [],
            {},
        ),
    }

    called_urls: list[str] = []

    class FakeTransport:
        def get(
            self,
            url: str,
            _headers: dict[str, str],
            *,
            timeout: float,
            max_bytes: int,
        ) -> HttpResponse:
            del timeout, max_bytes
            called_urls.append(url)
            assert "frozen-tool" not in url, (
                "Skipped input must never trigger GitHub API calls"
            )
            status, body, headers = routes[url]
            return HttpResponse(
                status=status,
                headers=headers,
                body=json.dumps(body).encode("utf-8"),
                url=url,
            )

    resolver = GitHubReleaseResolver(transport=FakeTransport(), token=None)

    # 1. Dry-run plan: must not modify flake.nix or flake.lock
    plan_out = io.StringIO()
    plan_err = io.StringIO()
    rc = cli_main(
        ["plan", "--flake-root", str(tmp_path), "--format", "json"],
        stdout=plan_out,
        stderr=plan_err,
        resolver=resolver,
    )
    assert rc == 0, plan_err.getvalue()
    plan_data = json.loads(plan_out.getvalue())
    assert plan_data["summary"]["updates"] == 2
    assert plan_data["errors"] == []
    entries = {e["input_name"]: e for e in plan_data["entries"]}
    assert entries["pi"]["status"] == PlanStatus.UPDATE_PLANNED.value
    assert entries["pi"]["target_ref"] == "v1.10.0"
    assert entries["custom-tool"]["status"] == PlanStatus.UPDATE_PLANNED.value
    assert entries["custom-tool"]["target_ref"] == "release-1.3.0"
    assert entries["frozen-tool"]["status"] == PlanStatus.SKIPPED_BY_ANNOTATION.value
    assert entries["nixpkgs"]["status"] == PlanStatus.BRANCH_OR_NON_SEMVER.value
    assert entries["home-manager"]["status"] == PlanStatus.NO_REF.value
    assert entries["local-tool"]["status"] == PlanStatus.UNSUPPORTED_URL_FORM.value
    assert flake_path.read_bytes() == flake_text.encode("utf-8")
    assert lock_path.read_bytes() == lock_original.encode("utf-8")

    # 2. Apply: edits only pi and custom-tool ref spans, leaves flake.lock untouched
    apply_out = io.StringIO()
    apply_err = io.StringIO()
    rc = cli_main(
        ["apply", "--flake-root", str(tmp_path), "--format", "json"],
        stdout=apply_out,
        stderr=apply_err,
        resolver=resolver,
    )
    assert rc == 0, apply_err.getvalue()
    apply_data = json.loads(apply_out.getvalue())
    assert apply_data["summary"]["updates"] == 2
    apply_entries = {e["input_name"]: e for e in apply_data["entries"]}
    assert apply_entries["pi"]["status"] == PlanStatus.UPDATED.value
    assert apply_entries["custom-tool"]["status"] == PlanStatus.UPDATED.value
    expected_text = flake_text.replace(
        "github:earendil-works/pi/v1.7.0", "github:earendil-works/pi/v1.10.0", 1
    ).replace(
        "github:example-org/custom-tool/release-1.2.0",
        "github:example-org/custom-tool/release-1.3.0",
        1,
    )
    assert flake_path.read_bytes() == expected_text.encode("utf-8")
    assert lock_path.read_bytes() == lock_original.encode("utf-8")


def test_documented_major_line_regex_allows_minor_and_rejects_major(
    tmp_path: Path,
) -> None:
    """The major-line regex documented in Section 1 must allow v1.x and reject v2.0.0."""
    doc_text = DOC_PATH.read_text(encoding="utf-8")
    pattern = r"^v(?<version>1\.[0-9]+\.[0-9]+)$"
    assert f"version-regex={pattern}" in doc_text

    flake_path = tmp_path / "flake.nix"
    flake_path.write_text(
        f'{{\n  inputs = {{\n    # nix-update: version-regex={pattern}\n    major-pinned.url = "github:example-org/major-pinned/v1.7.0";\n  }};\n}}\n',
        encoding="utf-8",
    )

    routes: dict[str, tuple[int, object, dict[str, str]]] = {
        "https://api.github.com/repos/example-org/major-pinned/git/matching-refs/tags/v1.7.0": (
            200,
            [{"ref": "refs/tags/v1.7.0"}],
            {},
        ),
        "https://api.github.com/repos/example-org/major-pinned/git/matching-refs/heads/v1.7.0": (
            200,
            [],
            {},
        ),
        "https://api.github.com/repos/example-org/major-pinned/releases?per_page=100": (
            200,
            [
                {"id": 1, "tag_name": "v1.7.0", "draft": False, "prerelease": False},
                {"id": 2, "tag_name": "v1.9.2", "draft": False, "prerelease": False},
                {"id": 3, "tag_name": "v2.0.0", "draft": False, "prerelease": False},
            ],
            {},
        ),
        "https://api.github.com/repos/example-org/major-pinned/git/matching-refs/tags/v1.9.2": (
            200,
            [{"ref": "refs/tags/v1.9.2"}],
            {},
        ),
        "https://api.github.com/repos/example-org/major-pinned/git/matching-refs/heads/v1.9.2": (
            200,
            [],
            {},
        ),
    }

    class FakeTransport:
        def get(
            self,
            url: str,
            _headers: dict[str, str],
            *,
            timeout: float,
            max_bytes: int,
        ) -> HttpResponse:
            del timeout, max_bytes
            status, body, headers = routes[url]
            return HttpResponse(
                status=status,
                headers=headers,
                body=json.dumps(body).encode("utf-8"),
                url=url,
            )

    stdout = io.StringIO()
    stderr = io.StringIO()
    rc = cli_main(
        ["plan", "--flake-root", str(tmp_path), "--format", "json"],
        stdout=stdout,
        stderr=stderr,
        resolver=GitHubReleaseResolver(transport=FakeTransport(), token=None),
    )
    assert rc == 0, stderr.getvalue()
    payload = json.loads(stdout.getvalue())
    entry = payload["entries"][0]
    assert entry["status"] == PlanStatus.UPDATE_PLANNED.value
    assert entry["target_ref"] == "v1.9.2"
