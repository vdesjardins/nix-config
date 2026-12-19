"""Adversarial cross-module regression & orchestration test suite (nix-dsm.8).

Independent from implementation unit tests, this suite exercises the real
discovery, annotation, GitHub resolver, planner, transactional editor, CLI, and
workflow_report modules together against synthetic GitHub HTTP fixtures and
isolated temporary flake trees. No live network calls or credentials are used.
"""

from __future__ import annotations

import dataclasses
import io
import json
import os
import shutil
import subprocess
from collections.abc import Callable, Mapping
from pathlib import Path
from typing import Any

import pytest
from flake_release_updater import (
    ContractViolationError,
    ExitCode,
    PlanStatus,
    PlanSummary,
    cli,
    validate_plan,
    workflow_report,
)
from flake_release_updater.github_resolver import (
    GitHubReleaseResolver,
    HttpResponse,
    TransportError,
)
from flake_release_updater.planner import (
    discover_and_annotate,
    plan_flake_updates,
)
from hypothesis import given, settings
from hypothesis import strategies as st

FAKE_SECRET_TOKEN = "ghp_ADVERSARIAL_SUPER_SECRET_TOKEN_9876543210"


class SyntheticGitHubTransport:
    """Deterministic in-memory GitHub API transport for offline regression tests."""

    def __init__(
        self,
        routes: Mapping[
            str,
            HttpResponse | Exception | Callable[[str, Mapping[str, str]], HttpResponse],
        ],
    ) -> None:
        self._routes = dict(routes)
        self.calls: list[tuple[str, dict[str, str]]] = []

    def get(
        self,
        url: str,
        headers: Mapping[str, str],
        *,
        timeout: float,
        max_bytes: int,
    ) -> HttpResponse:
        self.calls.append((url, dict(headers)))
        if url not in self._routes:
            return HttpResponse(
                status=404,
                headers={"Content-Type": "application/json"},
                body=json.dumps({"message": "Not Found"}).encode("utf-8"),
                url=url,
            )
        handler = self._routes[url]
        if isinstance(handler, Exception):
            raise handler
        if callable(handler):
            return handler(url, headers)
        return handler


def _json_response(
    url: str,
    payload: Any,
    *,
    status: int = 200,
    headers: Mapping[str, str] | None = None,
) -> HttpResponse:
    merged = {"Content-Type": "application/json"}
    if headers:
        merged.update(headers)
    return HttpResponse(
        status=status,
        headers=merged,
        body=json.dumps(payload).encode("utf-8"),
        url=url,
    )


def _snapshot_tree(root: Path) -> dict[str, bytes]:
    """Capture relative paths and exact byte contents for every file under root."""
    snap: dict[str, bytes] = {}
    for path in sorted(root.rglob("*")):
        if path.is_file():
            snap[str(path.relative_to(root))] = path.read_bytes()
    return snap


def _assert_no_secret_leak(secret: str, *texts: str) -> None:
    for text in texts:
        assert secret not in text, "Secret token leaked into output!"


def _run_cli(
    argv: list[str],
    *,
    resolver: GitHubReleaseResolver | None = None,
) -> tuple[int, str, str]:
    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(argv, stdout=out, stderr=err, resolver=resolver)
    return rc, out.getvalue(), err.getvalue()


def test_e2e_cli_and_simulated_dagu_ordering_full_matrix(tmp_path: Path) -> None:
    """End-to-end CLI + simulated Dagu ordering across all input classes."""
    flake_nix = tmp_path / "flake.nix"
    flake_lock = tmp_path / "flake.lock"
    sibling_file = tmp_path / "README.txt"

    initial_flake = """\
{
  description = "Adversarial regression fixture";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    pi.url = "github:earendil-works/pi/v1.7.0";

    # nix-update: version-regex=^release-(?<version>[0-9]+\\.[0-9]+\\.[0-9]+)$
    custom_tool = {
      url = "github:example/custom/release-1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nix-update: skip
    pinned_tool.url = "github:example/pinned/v1.0.0";

    pinned_sha.url = "github:example/sha-repo/0123456789abcdef0123456789abcdef01234567";

    subpkg.url = "github:example/monorepo/v1.0.0?dir=packages/app&shallow=1";

    "my.quoted-input".url = "github:example/quoted/v1.0.0";

    no_rel.url = "github:example/noreleases/v1.0.0";

    no_downgrade.url = "github:example/nodowngrade/v2.0.0";

    equal_ver.url = "github:example/equalver/v1.5.0";

    gitlab_dep.url = "gitlab:example/other/v1.0.0";

    dynamic_dep.url = "github:example/dyn/${"v1.0.0"}";
  };

  outputs = { self, ... }: {};
}
"""
    # Intentionally stale flake.lock (pi locked at v1.6.0, different from flake.nix v1.7.0).
    initial_lock_obj = {
        "version": 7,
        "root": "root",
        "nodes": {
            "root": {"inputs": {"pi": "pi", "nixpkgs": "nixpkgs"}},
            "pi": {
                "original": {
                    "type": "github",
                    "owner": "earendil-works",
                    "repo": "pi",
                    "ref": "v1.6.0",
                },
                "locked": {
                    "type": "github",
                    "owner": "earendil-works",
                    "repo": "pi",
                    "rev": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                },
            },
            "nixpkgs": {
                "original": {
                    "type": "github",
                    "owner": "NixOS",
                    "repo": "nixpkgs",
                    "ref": "nixos-unstable",
                }
            },
        },
    }
    initial_lock = json.dumps(initial_lock_obj, indent=2) + "\n"

    flake_nix.write_text(initial_flake, encoding="utf-8")
    flake_lock.write_text(initial_lock, encoding="utf-8")
    sibling_file.write_text("do not touch\n", encoding="utf-8")
    before_snap = _snapshot_tree(tmp_path)

    routes: dict[str, HttpResponse] = {
        # pi: numeric >9 SemVer (v1.10.2 > v1.9.0 > v1.7.0), skips prerelease & draft
        "https://api.github.com/repos/earendil-works/pi/git/matching-refs/tags/v1.7.0": _json_response(
            "https://api.github.com/repos/earendil-works/pi/git/matching-refs/tags/v1.7.0",
            [{"ref": "refs/tags/v1.7.0"}],
        ),
        "https://api.github.com/repos/earendil-works/pi/git/matching-refs/heads/v1.7.0": _json_response(
            "https://api.github.com/repos/earendil-works/pi/git/matching-refs/heads/v1.7.0",
            [],
        ),
        "https://api.github.com/repos/earendil-works/pi/releases?per_page=100": _json_response(
            "https://api.github.com/repos/earendil-works/pi/releases?per_page=100",
            [
                {"tag_name": "v2.0.0-rc.1", "draft": False, "prerelease": True},
                {"tag_name": "v3.0.0", "draft": True, "prerelease": False},
                {"tag_name": "v1.9.0", "draft": False, "prerelease": False},
                {"tag_name": "v1.10.2", "draft": False, "prerelease": False},
            ],
        ),
        "https://api.github.com/repos/earendil-works/pi/git/matching-refs/tags/v1.10.2": _json_response(
            "https://api.github.com/repos/earendil-works/pi/git/matching-refs/tags/v1.10.2",
            [{"ref": "refs/tags/v1.10.2"}],
        ),
        "https://api.github.com/repos/earendil-works/pi/git/matching-refs/heads/v1.10.2": _json_response(
            "https://api.github.com/repos/earendil-works/pi/git/matching-refs/heads/v1.10.2",
            [],
        ),
        # custom_tool: custom version-regex
        "https://api.github.com/repos/example/custom/git/matching-refs/tags/release-1.2.0": _json_response(
            "https://api.github.com/repos/example/custom/git/matching-refs/tags/release-1.2.0",
            [{"ref": "refs/tags/release-1.2.0"}],
        ),
        "https://api.github.com/repos/example/custom/git/matching-refs/heads/release-1.2.0": _json_response(
            "https://api.github.com/repos/example/custom/git/matching-refs/heads/release-1.2.0",
            [],
        ),
        "https://api.github.com/repos/example/custom/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/custom/releases?per_page=100",
            [
                {"tag_name": "v9.9.9", "draft": False, "prerelease": False},
                {"tag_name": "release-1.10.0", "draft": False, "prerelease": False},
            ],
        ),
        "https://api.github.com/repos/example/custom/git/matching-refs/tags/release-1.10.0": _json_response(
            "https://api.github.com/repos/example/custom/git/matching-refs/tags/release-1.10.0",
            [{"ref": "refs/tags/release-1.10.0"}],
        ),
        "https://api.github.com/repos/example/custom/git/matching-refs/heads/release-1.10.0": _json_response(
            "https://api.github.com/repos/example/custom/git/matching-refs/heads/release-1.10.0",
            [],
        ),
        # subpkg: query/subdir preservation
        "https://api.github.com/repos/example/monorepo/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/monorepo/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/monorepo/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/monorepo/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/monorepo/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/monorepo/releases?per_page=100",
            [{"tag_name": "v2.0.0", "draft": False, "prerelease": False}],
        ),
        "https://api.github.com/repos/example/monorepo/git/matching-refs/tags/v2.0.0": _json_response(
            "https://api.github.com/repos/example/monorepo/git/matching-refs/tags/v2.0.0",
            [{"ref": "refs/tags/v2.0.0"}],
        ),
        "https://api.github.com/repos/example/monorepo/git/matching-refs/heads/v2.0.0": _json_response(
            "https://api.github.com/repos/example/monorepo/git/matching-refs/heads/v2.0.0",
            [],
        ),
        # quoted attribute
        "https://api.github.com/repos/example/quoted/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/quoted/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/quoted/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/quoted/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/quoted/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/quoted/releases?per_page=100",
            [{"tag_name": "v1.1.0", "draft": False, "prerelease": False}],
        ),
        "https://api.github.com/repos/example/quoted/git/matching-refs/tags/v1.1.0": _json_response(
            "https://api.github.com/repos/example/quoted/git/matching-refs/tags/v1.1.0",
            [{"ref": "refs/tags/v1.1.0"}],
        ),
        "https://api.github.com/repos/example/quoted/git/matching-refs/heads/v1.1.0": _json_response(
            "https://api.github.com/repos/example/quoted/git/matching-refs/heads/v1.1.0",
            [],
        ),
        # no-release repo
        "https://api.github.com/repos/example/noreleases/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/noreleases/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/noreleases/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/noreleases/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/noreleases/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/noreleases/releases?per_page=100",
            [],
        ),
        # no downgrade
        "https://api.github.com/repos/example/nodowngrade/git/matching-refs/tags/v2.0.0": _json_response(
            "https://api.github.com/repos/example/nodowngrade/git/matching-refs/tags/v2.0.0",
            [{"ref": "refs/tags/v2.0.0"}],
        ),
        "https://api.github.com/repos/example/nodowngrade/git/matching-refs/heads/v2.0.0": _json_response(
            "https://api.github.com/repos/example/nodowngrade/git/matching-refs/heads/v2.0.0",
            [],
        ),
        "https://api.github.com/repos/example/nodowngrade/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/nodowngrade/releases?per_page=100",
            [{"tag_name": "v1.9.9", "draft": False, "prerelease": False}],
        ),
        # equal version
        "https://api.github.com/repos/example/equalver/git/matching-refs/tags/v1.5.0": _json_response(
            "https://api.github.com/repos/example/equalver/git/matching-refs/tags/v1.5.0",
            [{"ref": "refs/tags/v1.5.0"}],
        ),
        "https://api.github.com/repos/example/equalver/git/matching-refs/heads/v1.5.0": _json_response(
            "https://api.github.com/repos/example/equalver/git/matching-refs/heads/v1.5.0",
            [],
        ),
        "https://api.github.com/repos/example/equalver/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/equalver/releases?per_page=100",
            [{"tag_name": "v1.5.0", "draft": False, "prerelease": False}],
        ),
    }

    # 1. discover: read-only, offline; assert flake.nix wins over stale flake.lock
    rc, disc_out, disc_err = _run_cli(
        ["discover", "--flake-root", str(tmp_path), "--format", "json"]
    )
    assert rc == 0, disc_err
    assert _snapshot_tree(tmp_path) == before_snap
    _assert_no_secret_leak(FAKE_SECRET_TOKEN, disc_out, disc_err)
    disc_payload = json.loads(disc_out)
    disc_by_name = {i["name"]: i for i in disc_payload["inputs"]}
    assert disc_by_name["pi"]["github"]["ref"] == "v1.7.0"
    assert disc_by_name["dynamic_dep"]["classification"] == "dynamic_url"
    assert disc_by_name["gitlab_dep"]["classification"] == "unsupported_url_form"

    # 2. plan (dry-run): read-only, zero file mutations; assert exact per-input plan
    plan_transport = SyntheticGitHubTransport(routes)
    plan_resolver = GitHubReleaseResolver(
        transport=plan_transport,
        token=FAKE_SECRET_TOKEN,
        sleep_fn=lambda _: None,
    )
    rc, plan_out, plan_err = _run_cli(
        ["plan", "--flake-root", str(tmp_path), "--format", "json"],
        resolver=plan_resolver,
    )
    assert rc == 0, plan_err
    assert _snapshot_tree(tmp_path) == before_snap
    _assert_no_secret_leak(FAKE_SECRET_TOKEN, plan_out, plan_err)
    plan_payload = json.loads(plan_out)
    assert plan_payload["summary"] == {
        "total": 12,
        "updates": 4,
        "up_to_date": 1,
        "skipped": 7,
        "errors": 0,
    }
    plan_by_name = {e["input_name"]: e for e in plan_payload["entries"]}
    assert plan_by_name["pi"]["current_ref"] == "v1.7.0"
    assert plan_by_name["pi"]["target_ref"] == "v1.10.2"
    assert plan_by_name["pi"]["status"] == "update_planned"
    assert plan_by_name["custom_tool"]["target_ref"] == "release-1.10.0"
    assert plan_by_name["subpkg"]["target_ref"] == "v2.0.0"
    assert plan_by_name["my.quoted-input"]["target_ref"] == "v1.1.0"
    assert plan_by_name["pinned_tool"]["status"] == "skipped_by_annotation"
    assert plan_by_name["nixpkgs"]["status"] == "branch_or_non_semver"
    assert plan_by_name["pinned_sha"]["status"] == "commit_pin"
    assert plan_by_name["no_rel"]["status"] == "no_stable_releases"
    assert plan_by_name["no_downgrade"]["status"] == "current_newer_than_latest"
    assert plan_by_name["equal_ver"]["status"] == "up_to_date"
    assert plan_by_name["gitlab_dep"]["status"] == "unsupported_url_form"
    assert plan_by_name["dynamic_dep"]["status"] == "dynamic_url"

    # Non-candidates must never be queried
    called_urls = [u for u, _ in plan_transport.calls]
    for forbidden in (
        "example/pinned",
        "NixOS/nixpkgs",
        "example/sha-repo",
        "example/dyn",
    ):
        assert not any(forbidden in u for u in called_urls)

    # 3. apply (simulating Dagu update_flake_releases step)
    apply_transport = SyntheticGitHubTransport(routes)
    apply_resolver = GitHubReleaseResolver(
        transport=apply_transport,
        token=FAKE_SECRET_TOKEN,
        sleep_fn=lambda _: None,
    )
    rc, apply_out, apply_err = _run_cli(
        ["apply", "--flake-root", str(tmp_path), "--format", "json"],
        resolver=apply_resolver,
    )
    assert rc == 0, apply_err
    _assert_no_secret_leak(FAKE_SECRET_TOKEN, apply_out, apply_err)

    # Verify ONLY flake.nix changed and ONLY the 4 exact expected ref spans were replaced
    after_snap = _snapshot_tree(tmp_path)
    assert set(after_snap.keys()) == set(before_snap.keys())
    assert after_snap["flake.lock"] == before_snap["flake.lock"]
    assert after_snap["README.txt"] == before_snap["README.txt"]

    expected_flake = (
        initial_flake.replace(
            '"github:earendil-works/pi/v1.7.0"',
            '"github:earendil-works/pi/v1.10.2"',
            1,
        )
        .replace(
            '"github:example/custom/release-1.2.0"',
            '"github:example/custom/release-1.10.0"',
            1,
        )
        .replace(
            '"github:example/monorepo/v1.0.0?dir=packages/app&shallow=1"',
            '"github:example/monorepo/v2.0.0?dir=packages/app&shallow=1"',
            1,
        )
        .replace(
            '"github:example/quoted/v1.0.0"',
            '"github:example/quoted/v1.1.0"',
            1,
        )
    )
    assert flake_nix.read_text(encoding="utf-8") == expected_flake

    # 4. Offline Nix evaluation check (unconditional when nix-instantiate is present,
    # which tests/default.nix supplies via pkgs.nix): prove Nix itself parses and
    # evaluates the rewritten flake.nix inputs attrset to the exact expected new URLs.
    nix_inst = shutil.which("nix-instantiate")
    assert nix_inst is not None, (
        "nix-instantiate must be available for offline Nix evaluation"
    )
    eval_proc = subprocess.run(
        [
            nix_inst,
            "--eval",
            "--strict",
            "--json",
            "--expr",
            f"(import {flake_nix}).inputs",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    assert eval_proc.returncode == 0, eval_proc.stderr
    evaluated_inputs = json.loads(eval_proc.stdout)
    assert evaluated_inputs["pi"]["url"] == "github:earendil-works/pi/v1.10.2"
    assert (
        evaluated_inputs["custom_tool"]["url"] == "github:example/custom/release-1.10.0"
    )
    assert (
        evaluated_inputs["subpkg"]["url"]
        == "github:example/monorepo/v2.0.0?dir=packages/app&shallow=1"
    )
    assert evaluated_inputs["my.quoted-input"]["url"] == "github:example/quoted/v1.1.0"
    assert evaluated_inputs["pinned_tool"]["url"] == "github:example/pinned/v1.0.0"

    # 5. Simulated Dagu downstream lock consumption + workflow_report validation:
    # Re-parse the updated flake.nix, write the updated ref into flake.lock (simulating
    # `nix flake update`), and verify workflow_report validates the report cleanly.
    post_inventory = discover_and_annotate(flake_nix, lock_path=flake_lock)
    post_pi = next(i for i in post_inventory.inputs if i.name == "pi")
    assert post_pi.github is not None and post_pi.github.ref == "v1.10.2"
    initial_lock_obj["nodes"]["pi"]["original"]["ref"] = post_pi.github.ref
    initial_lock_obj["nodes"]["pi"]["locked"]["rev"] = (
        "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    )
    flake_lock.write_text(
        json.dumps(initial_lock_obj, indent=2) + "\n", encoding="utf-8"
    )

    report_path = tmp_path / "flake-release-update.json"
    summary_path = tmp_path / "flake-release-update-summary.txt"
    report_path.write_text(apply_out, encoding="utf-8")

    wf_rc = workflow_report.main(
        [
            "--validate-only",
            "--update-flake-enabled",
            "true",
            "--release-report",
            str(report_path),
            "--agent-summary-out",
            str(summary_path),
        ]
    )
    assert wf_rc == 0
    summary_text = summary_path.read_text(encoding="utf-8")
    assert "pi" in summary_text and "v1.10.2" in summary_text
    _assert_no_secret_leak(FAKE_SECRET_TOKEN, summary_text)


def test_ambiguous_ref_and_branch_only_preserved_end_to_end(tmp_path: Path) -> None:
    """Both tag+branch collisions and branch-only version-like refs are never rewritten."""
    flake_nix = tmp_path / "flake.nix"
    flake_nix.write_text(
        """\
{
  inputs = {
    ambig.url = "github:example/ambig/v1.0.0";
    branch_only.url = "github:example/branchonly/v1.0.0";
    clean.url = "github:example/clean/v1.0.0";
  };
  outputs = { self, ... }: {};
}
""",
        encoding="utf-8",
    )

    routes = {
        # ambig: v1.0.0 exists as BOTH tag and branch -> ambiguous_ref_collision
        "https://api.github.com/repos/example/ambig/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/ambig/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/ambig/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/ambig/git/matching-refs/heads/v1.0.0",
            [{"ref": "refs/heads/v1.0.0"}],
        ),
        # branch_only: v1.0.0 exists ONLY as a branch -> branch_or_non_semver
        "https://api.github.com/repos/example/branchonly/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/branchonly/git/matching-refs/tags/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/branchonly/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/branchonly/git/matching-refs/heads/v1.0.0",
            [{"ref": "refs/heads/v1.0.0"}],
        ),
        # clean: normal upgrade
        "https://api.github.com/repos/example/clean/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/clean/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/clean/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/clean/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/clean/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/clean/releases?per_page=100",
            [{"tag_name": "v1.2.0", "draft": False, "prerelease": False}],
        ),
        "https://api.github.com/repos/example/clean/git/matching-refs/tags/v1.2.0": _json_response(
            "https://api.github.com/repos/example/clean/git/matching-refs/tags/v1.2.0",
            [{"ref": "refs/tags/v1.2.0"}],
        ),
        "https://api.github.com/repos/example/clean/git/matching-refs/heads/v1.2.0": _json_response(
            "https://api.github.com/repos/example/clean/git/matching-refs/heads/v1.2.0",
            [],
        ),
    }

    transport = SyntheticGitHubTransport(routes)
    resolver = GitHubReleaseResolver(
        transport=transport, token=FAKE_SECRET_TOKEN, sleep_fn=lambda _: None
    )
    rc, out, err = _run_cli(
        ["apply", "--flake-root", str(tmp_path), "--format", "json"], resolver=resolver
    )
    assert rc == 0, err
    payload = json.loads(out)
    statuses = {e["input_name"]: e["status"] for e in payload["entries"]}
    assert statuses["ambig"] == "ambiguous_ref_collision"
    assert statuses["branch_only"] == "branch_ref_detected"
    assert statuses["clean"] == "updated"

    content = flake_nix.read_text(encoding="utf-8")
    assert '"github:example/ambig/v1.0.0"' in content
    assert '"github:example/branchonly/v1.0.0"' in content
    assert '"github:example/clean/v1.2.0"' in content


@pytest.mark.parametrize(
    "bad_flake",
    [
        # Orphaned annotation (blank line before input)
        '{\n  inputs = {\n    # nix-update: skip\n\n    a.url = "github:example/a/v1.0.0";\n  };\n}\n',
        # Duplicate annotations on same input
        '{\n  inputs = {\n    # nix-update: skip\n    # nix-update: skip\n    a.url = "github:example/a/v1.0.0";\n  };\n}\n',
        # Annotation attached to follows line
        '{\n  inputs = {\n    a.url = "github:example/a/v1.0.0";\n    a.inputs.nixpkgs.follows = "nixpkgs"; # nix-update: skip\n  };\n}\n',
        # Ambiguous same-line multiple bindings
        '{\n  inputs = {\n    a.url = "github:example/a/v1.0.0"; b.url = "github:example/b/v1.0.0"; # nix-update: skip\n  };\n}\n',
        # Duplicate input declaration
        '{\n  inputs = {\n    a.url = "github:example/a/v1.0.0";\n    a.url = "github:example/a/v1.1.0";\n  };\n}\n',
    ],
)
def test_adversarial_comment_association_and_duplicate_inputs_fail_closed(
    tmp_path: Path, bad_flake: str
) -> None:
    """Malformed annotations and duplicate inputs fail closed with exit 3 and zero API calls."""
    flake_nix = tmp_path / "flake.nix"
    flake_nix.write_text(bad_flake, encoding="utf-8")
    before_snap = _snapshot_tree(tmp_path)

    transport = SyntheticGitHubTransport({})
    resolver = GitHubReleaseResolver(
        transport=transport, token=FAKE_SECRET_TOKEN, sleep_fn=lambda _: None
    )
    rc, out, err = _run_cli(
        ["apply", "--flake-root", str(tmp_path), "--format", "json"], resolver=resolver
    )
    assert rc == int(ExitCode.CONFIG_OR_SOURCE_ERROR), f"stdout={out}\nstderr={err}"
    assert transport.calls == []
    assert _snapshot_tree(tmp_path) == before_snap


def test_pagination_rate_limit_and_api_failure_abort_atomically(tmp_path: Path) -> None:
    """Multi-page releases resolve page 2 (v1.5.0); sibling 429 rate-limit aborts apply atomically."""
    flake_nix = tmp_path / "flake.nix"
    flake_nix.write_text(
        """\
{
  inputs = {
    paged.url = "github:example/paged/v1.0.0";
    limited.url = "github:example/limited/v1.0.0";
  };
  outputs = { self, ... }: {};
}
""",
        encoding="utf-8",
    )
    before_snap = _snapshot_tree(tmp_path)

    page1 = "https://api.github.com/repos/example/paged/releases?per_page=100"
    page2 = "https://api.github.com/repos/example/paged/releases?per_page=100&page=2"
    routes = {
        "https://api.github.com/repos/example/paged/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/paged/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/paged/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/paged/git/matching-refs/heads/v1.0.0",
            [],
        ),
        page1: _json_response(
            page1,
            [{"tag_name": "v1.1.0", "draft": False, "prerelease": False}],
            headers={"Link": f'<{page2}>; rel="next"'},
        ),
        page2: _json_response(
            page2,
            [{"tag_name": "v1.5.0", "draft": False, "prerelease": False}],
        ),
        "https://api.github.com/repos/example/paged/git/matching-refs/tags/v1.5.0": _json_response(
            "https://api.github.com/repos/example/paged/git/matching-refs/tags/v1.5.0",
            [{"ref": "refs/tags/v1.5.0"}],
        ),
        "https://api.github.com/repos/example/paged/git/matching-refs/heads/v1.5.0": _json_response(
            "https://api.github.com/repos/example/paged/git/matching-refs/heads/v1.5.0",
            [],
        ),
        # limited: 429 rate limit with echoed token in body to verify redaction
        "https://api.github.com/repos/example/limited/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/limited/git/matching-refs/tags/v1.0.0",
            {"message": f"API rate limit exceeded for token {FAKE_SECRET_TOKEN}"},
            status=429,
            headers={"Retry-After": "60", "X-RateLimit-Remaining": "0"},
        ),
    }

    transport = SyntheticGitHubTransport(routes)
    resolver = GitHubReleaseResolver(
        transport=transport,
        token=FAKE_SECRET_TOKEN,
        max_retries=1,
        sleep_fn=lambda _: None,
    )
    rc, out, err = _run_cli(
        ["apply", "--flake-root", str(tmp_path), "--format", "json"], resolver=resolver
    )
    assert rc == int(ExitCode.OPERATIONAL_ERROR)
    assert _snapshot_tree(tmp_path) == before_snap
    _assert_no_secret_leak(FAKE_SECRET_TOKEN, out, err)
    payload = json.loads(out)
    entries = {e["input_name"]: e for e in payload["entries"]}
    # Prove page 2 was actually resolved for `paged`
    assert entries["paged"]["status"] == "update_planned"
    assert entries["paged"]["target_ref"] == "v1.5.0"
    # Prove `limited` is the ONLY error
    assert len(payload["errors"]) == 1
    assert payload["errors"][0]["code"] == "api_error"
    assert payload["errors"][0]["input_name"] == "limited"


def test_timeout_and_cancellation_fail_cleanly_without_partial_writes(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Timeout returns operational error; KeyboardInterrupt during atomic replace cleans up temp file."""
    flake_nix = tmp_path / "flake.nix"
    flake_nix.write_text(
        '{\n  inputs.a.url = "github:example/a/v1.0.0";\n  outputs = { self, ... }: {};\n}\n',
        encoding="utf-8",
    )
    before_snap = _snapshot_tree(tmp_path)

    # 1. Timeout
    timeout_transport = SyntheticGitHubTransport(
        {
            "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0": TransportError(
                f"timed out while sending Bearer {FAKE_SECRET_TOKEN}", retryable=True
            )
        }
    )
    resolver = GitHubReleaseResolver(
        transport=timeout_transport,
        token=FAKE_SECRET_TOKEN,
        max_retries=1,
        sleep_fn=lambda _: None,
    )
    rc, out, err = _run_cli(
        ["apply", "--flake-root", str(tmp_path), "--format", "json"], resolver=resolver
    )
    assert rc == int(ExitCode.OPERATIONAL_ERROR)
    assert _snapshot_tree(tmp_path) == before_snap
    _assert_no_secret_leak(FAKE_SECRET_TOKEN, out, err)

    # 2. Cancellation (KeyboardInterrupt) right at os.replace after temp file creation
    ok_routes = {
        "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/a/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/a/releases?per_page=100",
            [{"tag_name": "v2.0.0", "draft": False, "prerelease": False}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/tags/v2.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/tags/v2.0.0",
            [{"ref": "refs/tags/v2.0.0"}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/heads/v2.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/heads/v2.0.0",
            [],
        ),
    }

    def _interrupt_replace(
        _src: str | os.PathLike[str], _dst: str | os.PathLike[str]
    ) -> None:
        raise KeyboardInterrupt("interrupted during replace")

    monkeypatch.setattr(os, "replace", _interrupt_replace)
    cancel_resolver = GitHubReleaseResolver(
        transport=SyntheticGitHubTransport(ok_routes),
        token=FAKE_SECRET_TOKEN,
        sleep_fn=lambda _: None,
    )
    with pytest.raises(KeyboardInterrupt):
        _run_cli(
            ["apply", "--flake-root", str(tmp_path), "--format", "json"],
            resolver=cancel_resolver,
        )
    # Original flake.nix intact and temp file cleaned up
    assert _snapshot_tree(tmp_path) == before_snap


@pytest.mark.parametrize(
    ("bad_body", "expected_rc", "expected_bad_status"),
    [
        (b"{not valid json", int(ExitCode.OPERATIONAL_ERROR), "error"),
        (b'{"not": "a list"}', int(ExitCode.OPERATIONAL_ERROR), "error"),
        (
            b'[{"tag_name": "v2.0.0", "draft": NaN}]',
            int(ExitCode.OPERATIONAL_ERROR),
            "error",
        ),
        (
            b'[{"draft": false, "prerelease": false}]',
            int(ExitCode.OPERATIONAL_ERROR),
            "error",
        ),
        (
            b'[{"tag_name": "v2.0.0/../evil", "draft": false, "prerelease": false}]',
            0,
            "no_stable_releases",
        ),
    ],
)
def test_malformed_remote_data_rejected_atomically(
    tmp_path: Path, bad_body: bytes, expected_rc: int, expected_bad_status: str
) -> None:
    """Fatal malformed payloads abort sibling upgrades; unsafe tags are ignored without corrupting flake.nix."""
    flake_nix = tmp_path / "flake.nix"
    flake_nix.write_text(
        """\
{
  inputs = {
    a.url = "github:example/a/v1.0.0";
    clean.url = "github:example/clean/v1.0.0";
  };
  outputs = { self, ... }: {};
}
""",
        encoding="utf-8",
    )
    before_snap = _snapshot_tree(tmp_path)

    routes = {
        "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/a/releases?per_page=100": HttpResponse(
            status=200,
            headers={"Content-Type": "application/json"},
            body=bad_body,
            url="https://api.github.com/repos/example/a/releases?per_page=100",
        ),
        # clean sibling
        "https://api.github.com/repos/example/clean/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/clean/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/clean/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/clean/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/clean/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/clean/releases?per_page=100",
            [{"tag_name": "v1.2.0", "draft": False, "prerelease": False}],
        ),
        "https://api.github.com/repos/example/clean/git/matching-refs/tags/v1.2.0": _json_response(
            "https://api.github.com/repos/example/clean/git/matching-refs/tags/v1.2.0",
            [{"ref": "refs/tags/v1.2.0"}],
        ),
        "https://api.github.com/repos/example/clean/git/matching-refs/heads/v1.2.0": _json_response(
            "https://api.github.com/repos/example/clean/git/matching-refs/heads/v1.2.0",
            [],
        ),
    }

    transport = SyntheticGitHubTransport(routes)
    resolver = GitHubReleaseResolver(
        transport=transport, token=FAKE_SECRET_TOKEN, sleep_fn=lambda _: None
    )
    rc, out, err = _run_cli(
        ["apply", "--flake-root", str(tmp_path), "--format", "json"], resolver=resolver
    )
    assert rc == expected_rc, f"rc={rc}, stderr={err}, stdout={out}"
    payload = json.loads(out)
    entries = {e["input_name"]: e for e in payload["entries"]}
    assert entries["a"]["status"] == expected_bad_status
    if expected_rc != 0:
        assert _snapshot_tree(tmp_path) == before_snap
    else:
        assert '"github:example/a/v1.0.0"' in flake_nix.read_text(encoding="utf-8")
        assert '"github:example/clean/v1.2.0"' in flake_nix.read_text(encoding="utf-8")
    _assert_no_secret_leak(FAKE_SECRET_TOKEN, out, err)


def test_concurrent_modification_between_discovery_and_apply_aborts(
    tmp_path: Path,
) -> None:
    """Concurrent edits to flake.nix during resolution trigger edit_conflict and preserve the new file."""
    flake_nix = tmp_path / "flake.nix"
    flake_nix.write_text(
        '{\n  inputs.a.url = "github:example/a/v1.0.0";\n  outputs = { self, ... }: {};\n}\n',
        encoding="utf-8",
    )
    concurrent_text = '{\n  # concurrent edit\n  inputs.a.url = "github:example/a/v1.0.0";\n  outputs = { self, ... }: {};\n}\n'

    def _mutate_during_fetch(url: str, _headers: Mapping[str, str]) -> HttpResponse:
        flake_nix.write_text(concurrent_text, encoding="utf-8")
        return _json_response(
            url, [{"tag_name": "v2.0.0", "draft": False, "prerelease": False}]
        )

    routes: dict[str, Any] = {
        "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/a/releases?per_page=100": _mutate_during_fetch,
        "https://api.github.com/repos/example/a/git/matching-refs/tags/v2.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/tags/v2.0.0",
            [{"ref": "refs/tags/v2.0.0"}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/heads/v2.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/heads/v2.0.0",
            [],
        ),
    }

    transport = SyntheticGitHubTransport(routes)
    resolver = GitHubReleaseResolver(
        transport=transport, token=FAKE_SECRET_TOKEN, sleep_fn=lambda _: None
    )
    rc, out, _err = _run_cli(
        ["apply", "--flake-root", str(tmp_path), "--format", "json"], resolver=resolver
    )
    assert rc == int(ExitCode.OPERATIONAL_ERROR)
    payload = json.loads(out)
    assert any(e["code"] == "edit_conflict" for e in payload["errors"])
    # Concurrent edit must be preserved intact, with no stray temp files
    assert flake_nix.read_text(encoding="utf-8") == concurrent_text
    assert list(tmp_path.iterdir()) == [flake_nix]


def test_seeded_violations_caught_by_invariants(tmp_path: Path) -> None:
    """Mutating a real passing PlanReport with seeded invariant violations fails validate_plan."""
    flake_nix = tmp_path / "flake.nix"
    flake_nix.write_text(
        '{\n  inputs.a.url = "github:example/a/v1.0.0";\n  outputs = { self, ... }: {};\n}\n',
        encoding="utf-8",
    )
    routes = {
        "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/tags/v1.0.0",
            [{"ref": "refs/tags/v1.0.0"}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/heads/v1.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/heads/v1.0.0",
            [],
        ),
        "https://api.github.com/repos/example/a/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/a/releases?per_page=100",
            [{"tag_name": "v2.0.0", "draft": False, "prerelease": False}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/tags/v2.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/tags/v2.0.0",
            [{"ref": "refs/tags/v2.0.0"}],
        ),
        "https://api.github.com/repos/example/a/git/matching-refs/heads/v2.0.0": _json_response(
            "https://api.github.com/repos/example/a/git/matching-refs/heads/v2.0.0",
            [],
        ),
    }
    resolver = GitHubReleaseResolver(
        transport=SyntheticGitHubTransport(routes),
        token=FAKE_SECRET_TOKEN,
        sleep_fn=lambda _: None,
    )
    valid_plan, _inv = plan_flake_updates(flake_nix, resolver=resolver)
    validate_plan(valid_plan)

    # 1. Seeded violation: ONLY summary count mutated on an otherwise valid plan
    bad_summary_plan = dataclasses.replace(
        valid_plan,
        summary=PlanSummary(total=1, updates=0, up_to_date=0, skipped=1, errors=0),
    )
    with pytest.raises(ContractViolationError):
        validate_plan(bad_summary_plan)

    # 2. Seeded violation: ONLY entry status mutated to SKIPPED_BY_ANNOTATION while keeping edit_span
    bad_skip_entry = dataclasses.replace(
        valid_plan.entries[0],
        status=PlanStatus.SKIPPED_BY_ANNOTATION,
    )
    bad_skip_plan = dataclasses.replace(
        valid_plan,
        entries=[bad_skip_entry],
        summary=PlanSummary(total=1, updates=0, up_to_date=0, skipped=1, errors=0),
    )
    with pytest.raises(ContractViolationError):
        validate_plan(bad_skip_plan)


@settings(max_examples=30, deadline=None)
@given(
    cur=st.tuples(st.integers(0, 5), st.integers(0, 12), st.integers(0, 12)),
    releases=st.lists(
        st.tuples(
            st.integers(0, 5),
            st.integers(0, 12),
            st.integers(0, 12),
            st.booleans(),  # draft
            st.booleans(),  # prerelease
            st.booleans(),  # v-prefix
        ),
        min_size=0,
        max_size=12,
    ),
)
def test_pbt_release_selection_order_invariant_and_no_downgrade(
    tmp_path_factory: pytest.TempPathFactory,
    cur: tuple[int, int, int],
    releases: list[tuple[int, int, int, bool, bool, bool]],
) -> None:
    """Release selection is permutation-invariant, never downgrades, and skips drafts/prereleases."""
    tmp_dir = tmp_path_factory.mktemp("pbt_sel")
    flake_nix = tmp_dir / "flake.nix"
    cur_tag = f"v{cur[0]}.{cur[1]}.{cur[2]}"
    flake_nix.write_text(
        f'{{\n  inputs.a.url = "github:example/a/{cur_tag}";\n  outputs = {{ self, ... }}: {{}};\n}}\n',
        encoding="utf-8",
    )

    rel_objs: list[dict[str, Any]] = []
    eligible_versions: set[tuple[int, int, int]] = set()
    for maj, min_, pat, is_draft, is_pre, has_v in releases:
        tag = f"{'v' if has_v else ''}{maj}.{min_}.{pat}"
        rel_objs.append({"tag_name": tag, "draft": is_draft, "prerelease": is_pre})
        if not is_draft and not is_pre:
            eligible_versions.add((maj, min_, pat))

    def _plan_for(payload: list[dict[str, Any]]) -> tuple[PlanStatus, str | None]:
        routes: dict[str, HttpResponse] = {
            f"https://api.github.com/repos/example/a/git/matching-refs/tags/{cur_tag}": _json_response(
                f"https://api.github.com/repos/example/a/git/matching-refs/tags/{cur_tag}",
                [{"ref": f"refs/tags/{cur_tag}"}],
            ),
            f"https://api.github.com/repos/example/a/git/matching-refs/heads/{cur_tag}": _json_response(
                f"https://api.github.com/repos/example/a/git/matching-refs/heads/{cur_tag}",
                [],
            ),
            "https://api.github.com/repos/example/a/releases?per_page=100": _json_response(
                "https://api.github.com/repos/example/a/releases?per_page=100",
                payload,
            ),
        }
        for obj in payload:
            t = obj["tag_name"]
            routes.setdefault(
                f"https://api.github.com/repos/example/a/git/matching-refs/tags/{t}",
                _json_response(
                    f"https://api.github.com/repos/example/a/git/matching-refs/tags/{t}",
                    [{"ref": f"refs/tags/{t}"}],
                ),
            )
            routes.setdefault(
                f"https://api.github.com/repos/example/a/git/matching-refs/heads/{t}",
                _json_response(
                    f"https://api.github.com/repos/example/a/git/matching-refs/heads/{t}",
                    [],
                ),
            )
        resolver = GitHubReleaseResolver(
            transport=SyntheticGitHubTransport(routes),
            token=FAKE_SECRET_TOKEN,
            sleep_fn=lambda _: None,
        )
        plan, _inv = plan_flake_updates(flake_nix, resolver=resolver)
        entry = plan.entries[0]
        return entry.status, entry.target_ref

    status_fwd, target_fwd = _plan_for(rel_objs)
    status_rev, target_rev = _plan_for(list(reversed(rel_objs)))
    assert (status_fwd, target_fwd) == (status_rev, target_rev)

    strictly_newer = [v for v in eligible_versions if v > cur]
    if strictly_newer:
        assert status_fwd == PlanStatus.UPDATE_PLANNED
        assert target_fwd is not None
        best = max(strictly_newer)
        assert target_fwd.lstrip("v") == f"{best[0]}.{best[1]}.{best[2]}"
    else:
        assert status_fwd != PlanStatus.UPDATE_PLANNED
        assert target_fwd is None


@settings(max_examples=30, deadline=None)
@given(
    newline=st.sampled_from(["\n", "\r\n"]),
    comment=st.sampled_from(["# plain comment", "# café 🚀 unicode", ""]),
    query=st.sampled_from(["", "?dir=pkg", "?dir=a/b&shallow=1"]),
    cur_minor=st.integers(0, 9),
    delta=st.integers(1, 5),
)
def test_pbt_apply_byte_preservation_and_idempotence(
    tmp_path_factory: pytest.TempPathFactory,
    newline: str,
    comment: str,
    query: str,
    cur_minor: int,
    delta: int,
) -> None:
    """Apply replaces only the exact ref span bytes and is strictly idempotent on a second run."""
    tmp_dir = tmp_path_factory.mktemp("pbt_apply")
    flake_nix = tmp_dir / "flake.nix"
    cur_tag = f"v1.{cur_minor}.0"
    new_tag = f"v1.{cur_minor + delta}.0"
    old_url = f"github:example/a/{cur_tag}{query}"
    new_url = f"github:example/a/{new_tag}{query}"

    lines = ["{"]
    if comment:
        lines.append(f"  {comment}")
    lines.extend(
        [
            "  inputs = {",
            f'    a.url = "{old_url}";',
            "  };",
            "  outputs = { self, ... }: {};",
            "}",
            "",
        ]
    )
    initial_bytes = newline.join(lines).encode("utf-8")
    flake_nix.write_bytes(initial_bytes)

    routes = {
        f"https://api.github.com/repos/example/a/git/matching-refs/tags/{cur_tag}": _json_response(
            f"https://api.github.com/repos/example/a/git/matching-refs/tags/{cur_tag}",
            [{"ref": f"refs/tags/{cur_tag}"}],
        ),
        f"https://api.github.com/repos/example/a/git/matching-refs/heads/{cur_tag}": _json_response(
            f"https://api.github.com/repos/example/a/git/matching-refs/heads/{cur_tag}",
            [],
        ),
        "https://api.github.com/repos/example/a/releases?per_page=100": _json_response(
            "https://api.github.com/repos/example/a/releases?per_page=100",
            [{"tag_name": new_tag, "draft": False, "prerelease": False}],
        ),
        f"https://api.github.com/repos/example/a/git/matching-refs/tags/{new_tag}": _json_response(
            f"https://api.github.com/repos/example/a/git/matching-refs/tags/{new_tag}",
            [{"ref": f"refs/tags/{new_tag}"}],
        ),
        f"https://api.github.com/repos/example/a/git/matching-refs/heads/{new_tag}": _json_response(
            f"https://api.github.com/repos/example/a/git/matching-refs/heads/{new_tag}",
            [],
        ),
    }

    # First apply: exact single ref-span replacement
    resolver1 = GitHubReleaseResolver(
        transport=SyntheticGitHubTransport(routes),
        token=FAKE_SECRET_TOKEN,
        sleep_fn=lambda _: None,
    )
    rc1, out1, err1 = _run_cli(
        ["apply", "--flake-root", str(tmp_dir), "--format", "json"], resolver=resolver1
    )
    assert rc1 == 0, err1
    expected_bytes = initial_bytes.replace(
        old_url.encode("utf-8"), new_url.encode("utf-8"), 1
    )
    assert flake_nix.read_bytes() == expected_bytes

    # Second apply: strict idempotent no-op
    resolver2 = GitHubReleaseResolver(
        transport=SyntheticGitHubTransport(routes),
        token=FAKE_SECRET_TOKEN,
        sleep_fn=lambda _: None,
    )
    rc2, out2, err2 = _run_cli(
        ["apply", "--flake-root", str(tmp_dir), "--format", "json"], resolver=resolver2
    )
    assert rc2 == 0, err2
    payload2 = json.loads(out2)
    assert payload2["summary"]["updates"] == 0
    assert flake_nix.read_bytes() == expected_bytes
