"""CLI and infra.nu integration tests for flake-release-updater (nix-dsm.6)."""

from __future__ import annotations

import io
import json
import os
import shutil
import stat
import subprocess
from pathlib import Path
from typing import Any

import jsonschema
import pytest
from flake_release_updater import cli
from flake_release_updater.github_resolver import GitHubReleaseResolver, HttpResponse
from referencing import Registry, Resource

REPO_ROOT = Path(__file__).resolve().parents[3]
INFRA_NU = REPO_ROOT / "infra.nu"
SCHEMAS_DIR = Path(__file__).resolve().parents[1] / "schemas"

SAMPLE_FLAKE = """\
{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    pi = {
      url = "github:earendil-works/pi/v1.7.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs = { ... }: {};
}
"""


class FakeTransport:
    """Offline single-hop HTTP transport returning canned GitHub API responses."""

    def __init__(self, responses: dict[str, HttpResponse]) -> None:
        self._responses = responses
        self.seen_headers: list[dict[str, str]] = []

    def get(
        self,
        url: str,
        headers: dict[str, str],
        *,
        timeout: float,
        max_bytes: int,
    ) -> HttpResponse:
        self.seen_headers.append(dict(headers))
        if url not in self._responses:
            return HttpResponse(
                status=404, headers={}, body=b'{"message":"Not Found"}', url=url
            )
        return self._responses[url]


def _make_pi_upgrade_resolver(
    target_tag: str = "v1.8.0",
) -> tuple[GitHubReleaseResolver, FakeTransport]:
    base = "https://api.github.com/repos/earendil-works/pi"
    releases_body = json.dumps(
        [
            {
                "id": 1001,
                "tag_name": target_tag,
                "draft": False,
                "prerelease": False,
                "html_url": f"https://github.com/earendil-works/pi/releases/tag/{target_tag}",
                "published_at": "2026-12-01T00:00:00Z",
            }
        ]
    ).encode("utf-8")
    responses = {
        f"{base}/releases?per_page=100": HttpResponse(
            status=200,
            headers={"Content-Type": "application/json"},
            body=releases_body,
            url=f"{base}/releases?per_page=100",
        ),
        f"{base}/git/matching-refs/tags/v1.7.0": HttpResponse(
            status=200,
            headers={},
            body=json.dumps([{"ref": "refs/tags/v1.7.0"}]).encode("utf-8"),
            url=f"{base}/git/matching-refs/tags/v1.7.0",
        ),
        f"{base}/git/matching-refs/heads/v1.7.0": HttpResponse(
            status=200,
            headers={},
            body=b"[]",
            url=f"{base}/git/matching-refs/heads/v1.7.0",
        ),
        f"{base}/git/matching-refs/tags/{target_tag}": HttpResponse(
            status=200,
            headers={},
            body=json.dumps([{"ref": f"refs/tags/{target_tag}"}]).encode("utf-8"),
            url=f"{base}/git/matching-refs/tags/{target_tag}",
        ),
        f"{base}/git/matching-refs/heads/{target_tag}": HttpResponse(
            status=200,
            headers={},
            body=b"[]",
            url=f"{base}/git/matching-refs/heads/{target_tag}",
        ),
    }
    transport = FakeTransport(responses)
    return GitHubReleaseResolver(transport=transport, token=None), transport


def _load_schema(name: str) -> dict[str, Any]:
    return json.loads((SCHEMAS_DIR / name).read_text(encoding="utf-8"))


def _validate_schema(data: dict[str, Any], schema_name: str) -> None:
    resources = []
    for path in SCHEMAS_DIR.glob("*.schema.json"):
        schema = json.loads(path.read_text(encoding="utf-8"))
        resources.append((schema["$id"], Resource.from_contents(schema)))
        resources.append((path.name, Resource.from_contents(schema)))
    registry = Registry().with_resources(resources)
    jsonschema.Draft202012Validator(
        _load_schema(schema_name), registry=registry
    ).validate(data)


def test_cli_discover_offline_with_spaces_and_valid_json(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.delenv("GITHUB_TOKEN", raising=False)
    monkeypatch.delenv("GH_TOKEN", raising=False)

    fixture_dir = tmp_path / "fixture dir with spaces"
    fixture_dir.mkdir()
    flake_file = fixture_dir / "flake.nix"
    flake_file.write_text(SAMPLE_FLAKE, encoding="utf-8")

    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(
        ["discover", "--flake-root", str(fixture_dir)], stdout=out, stderr=err
    )

    assert rc == 0
    assert err.getvalue() == ""
    data = json.loads(out.getvalue())
    _validate_schema(data, "inventory.schema.json")
    names = [item["name"] for item in data["inputs"]]
    assert names == ["nixpkgs", "pi"]


def test_cli_plan_and_dry_run_preserve_files(tmp_path: Path) -> None:
    fixture_dir = tmp_path / "plan fixture with spaces"
    fixture_dir.mkdir()
    flake_file = fixture_dir / "flake.nix"
    lock_file = fixture_dir / "flake.lock"
    flake_file.write_text(SAMPLE_FLAKE, encoding="utf-8")
    lock_file.write_text(
        '{"root":"root","nodes":{"root":{"inputs":{}}}}\n', encoding="utf-8"
    )
    orig_flake = flake_file.read_bytes()
    orig_lock = lock_file.read_bytes()

    for subcmd in ("plan", "dry-run"):
        resolver, _ = _make_pi_upgrade_resolver("v1.8.0")
        out = io.StringIO()
        err = io.StringIO()
        rc = cli.main(
            [subcmd, "--flake-root", str(fixture_dir), "--human-summary-stderr"],
            stdout=out,
            stderr=err,
            resolver=resolver,
        )
        assert rc == 0
        data = json.loads(out.getvalue())
        _validate_schema(data, "plan.schema.json")
        assert data["mode"] == "plan"
        assert data["summary"]["updates"] == 1
        assert "Dry-run: no source or lock files were modified." in err.getvalue()
        assert flake_file.read_bytes() == orig_flake
        assert lock_file.read_bytes() == orig_lock


def test_cli_apply_updates_only_flake_nix_and_preserves_lock(tmp_path: Path) -> None:
    fixture_dir = tmp_path / "apply fixture with spaces"
    fixture_dir.mkdir()
    flake_file = fixture_dir / "flake.nix"
    lock_file = fixture_dir / "flake.lock"
    flake_file.write_text(SAMPLE_FLAKE, encoding="utf-8")
    lock_file.write_text(
        '{"root":"root","nodes":{"root":{"inputs":{}}}}\n', encoding="utf-8"
    )
    orig_lock = lock_file.read_bytes()

    resolver, _ = _make_pi_upgrade_resolver("v1.8.0")
    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(
        ["apply", "--flake-root", str(fixture_dir)],
        stdout=out,
        stderr=err,
        resolver=resolver,
    )

    assert rc == 0
    assert err.getvalue() == ""
    data = json.loads(out.getvalue())
    _validate_schema(data, "plan.schema.json")
    assert data["mode"] == "apply"
    assert data["summary"]["updates"] == 1
    assert 'url = "github:earendil-works/pi/v1.8.0";' in flake_file.read_text(
        encoding="utf-8"
    )
    assert lock_file.read_bytes() == orig_lock


def test_cli_apply_read_only_destination_fails_cleanly(tmp_path: Path) -> None:
    if os.geteuid() == 0:
        pytest.skip("root bypasses directory write permissions")

    fixture_dir = tmp_path / "readonly dir with spaces"
    fixture_dir.mkdir()
    flake_file = fixture_dir / "flake.nix"
    flake_file.write_text(SAMPLE_FLAKE, encoding="utf-8")
    orig_flake = flake_file.read_bytes()

    fixture_dir.chmod(stat.S_IRUSR | stat.S_IXUSR)
    try:
        resolver, _ = _make_pi_upgrade_resolver("v1.8.0")
        out = io.StringIO()
        err = io.StringIO()
        rc = cli.main(
            ["apply", "--flake-root", str(fixture_dir)],
            stdout=out,
            stderr=err,
            resolver=resolver,
        )
        assert rc == 1
        data = json.loads(out.getvalue())
        _validate_schema(data, "plan.schema.json")
        assert any(e["code"] == "io_error" for e in data["errors"])
        assert flake_file.read_bytes() == orig_flake
    finally:
        fixture_dir.chmod(stat.S_IRWXU)


def test_cli_missing_grammar_reports_clear_stderr_error(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.delenv("TREE_SITTER_NIX_GRAMMAR", raising=False)
    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(["discover", "--flake-root", str(tmp_path)], stdout=out, stderr=err)

    assert rc == 1
    assert out.getvalue() == ""
    assert "TREE_SITTER_NIX_GRAMMAR" in err.getvalue()


def test_cli_unset_token_env_exits_2_without_leaking_secrets(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    sentinel = "ghp_secret_sentinel_do_not_echo_12345"
    monkeypatch.delenv(sentinel, raising=False)
    flake_file = tmp_path / "flake.nix"
    flake_file.write_text(SAMPLE_FLAKE, encoding="utf-8")

    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(
        ["plan", "--flake-root", str(tmp_path), "--token-env", sentinel],
        stdout=out,
        stderr=err,
    )
    assert rc == 2
    assert out.getvalue() == ""
    assert "--token-env" in err.getvalue()
    assert sentinel not in err.getvalue()
    assert sentinel not in out.getvalue()


def test_cli_preflight_precedence_token_env_over_missing_grammar(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.delenv("TREE_SITTER_NIX_GRAMMAR", raising=False)
    monkeypatch.delenv("UNSET_TOKEN_FOR_PRECEDENCE", raising=False)

    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(
        [
            "plan",
            "--flake-root",
            str(tmp_path),
            "--token-env",
            "UNSET_TOKEN_FOR_PRECEDENCE",
        ],
        stdout=out,
        stderr=err,
    )
    assert rc == 2
    assert out.getvalue() == ""
    assert "--token-env" in err.getvalue()


def test_cli_rejects_abbreviated_flake_root_option(tmp_path: Path) -> None:
    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(["discover", "--flake-r", str(tmp_path)], stdout=out, stderr=err)

    assert rc == 2
    assert out.getvalue() == ""
    assert "unrecognized arguments" in err.getvalue()


def test_cli_invalid_grammar_file_exits_1_cleanly(tmp_path: Path) -> None:
    bad_grammar = tmp_path / "not_a_shared_lib.so"
    bad_grammar.write_bytes(b"not an elf binary")

    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(
        ["discover", "--flake-root", str(tmp_path), "--grammar-path", str(bad_grammar)],
        stdout=out,
        stderr=err,
    )
    assert rc == 1
    assert out.getvalue() == ""
    assert "failed to load tree-sitter-nix grammar" in err.getvalue()


def test_cli_contract_violation_reports_schema_error(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from flake_release_updater.models import ContractViolationError

    def _boom(*args: Any, **kwargs: Any) -> Any:
        raise ContractViolationError("synthetic contract failure")

    monkeypatch.setattr(cli, "discover_and_annotate", _boom)
    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(["discover", "--flake-root", str(tmp_path)], stdout=out, stderr=err)

    assert rc == 2
    assert out.getvalue() == ""
    assert "schema error: synthetic contract failure" in err.getvalue()


def test_cli_annotation_error_exits_3_with_clean_json(tmp_path: Path) -> None:
    flake_file = tmp_path / "flake.nix"
    flake_file.write_text(
        '{\n  inputs = {\n    # nix-update: bogus=1\n    pi.url = "github:earendil-works/pi/v1.7.0";\n  };\n  outputs = { ... }: {};\n}\n',
        encoding="utf-8",
    )
    out = io.StringIO()
    err = io.StringIO()
    rc = cli.main(["discover", "--flake-root", str(tmp_path)], stdout=out, stderr=err)

    assert rc == 3
    assert err.getvalue() == ""
    data = json.loads(out.getvalue())
    _validate_schema(data, "inventory.schema.json")
    assert data["errors"][0]["code"] == "annotation_error"


def test_infra_nu_discover_from_arbitrary_cwd_with_spaces_fixture(
    tmp_path: Path,
) -> None:
    nu_bin = shutil.which("nu")
    if nu_bin is None:
        pytest.skip("nu not found in PATH")

    arbitrary_cwd = tmp_path / "arbitrary cwd with spaces"
    arbitrary_cwd.mkdir()
    fixture_dir = tmp_path / "target flake with spaces"
    fixture_dir.mkdir()
    (fixture_dir / "flake.nix").write_text(SAMPLE_FLAKE, encoding="utf-8")

    env = os.environ.copy()
    env.pop("GITHUB_TOKEN", None)
    env.pop("GH_TOKEN", None)

    proc = subprocess.run(
        [
            nu_bin,
            str(INFRA_NU),
            "flake-release-update",
            "discover",
            "--flake-root",
            str(fixture_dir),
        ],
        cwd=arbitrary_cwd,
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode == 0, proc.stderr
    assert proc.stderr == ""
    data = json.loads(proc.stdout)
    _validate_schema(data, "inventory.schema.json")
    assert [item["name"] for item in data["inputs"]] == ["nixpkgs", "pi"]


def test_infra_nu_missing_python_reports_clear_error(tmp_path: Path) -> None:
    nu_bin = shutil.which("nu")
    if nu_bin is None:
        pytest.skip("nu not found in PATH")

    # Minimal PATH containing only nu's parent directory if python3 isn't there,
    # or a dedicated bin dir with a symlink to nu only.
    isolated_bin = tmp_path / "bin"
    isolated_bin.mkdir()
    (isolated_bin / "nu").symlink_to(nu_bin)

    env = {"PATH": str(isolated_bin), "HOME": str(tmp_path)}
    proc = subprocess.run(
        [str(isolated_bin / "nu"), str(INFRA_NU), "flake-release-update", "discover"],
        cwd=tmp_path,
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode == 1
    assert proc.stdout == ""
    assert "python3" in proc.stderr


def test_infra_nu_ignores_shadowing_module_in_caller_cwd(tmp_path: Path) -> None:
    nu_bin = shutil.which("nu")
    if nu_bin is None:
        pytest.skip("nu not found in PATH")

    caller_cwd = tmp_path / "untrusted cwd"
    caller_cwd.mkdir()
    (caller_cwd / "flake_release_updater.py").write_text(
        'raise RuntimeError("SHADOW_MODULE_IMPORTED")\n',
        encoding="utf-8",
    )
    fixture_dir = tmp_path / "fixture"
    fixture_dir.mkdir()
    (fixture_dir / "flake.nix").write_text(SAMPLE_FLAKE, encoding="utf-8")

    env = os.environ.copy()
    env["PYTHONPATH"] = str(caller_cwd)
    proc = subprocess.run(
        [
            nu_bin,
            str(INFRA_NU),
            "flake-release-update",
            "discover",
            "--flake-root",
            str(fixture_dir),
        ],
        cwd=caller_cwd,
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode == 0, proc.stderr
    assert "SHADOW_MODULE_IMPORTED" not in proc.stderr
    data = json.loads(proc.stdout)
    _validate_schema(data, "inventory.schema.json")


def test_infra_nu_help_forwarding_and_default_root_from_unrelated_cwd(
    tmp_path: Path,
) -> None:
    nu_bin = shutil.which("nu")
    if nu_bin is None:
        pytest.skip("nu not found in PATH")

    help_proc = subprocess.run(
        [nu_bin, str(INFRA_NU), "flake-release-update", "plan", "--help"],
        cwd=tmp_path,
        capture_output=True,
        text=True,
        check=False,
    )
    assert help_proc.returncode == 0, help_proc.stderr
    assert "--token-env" in help_proc.stdout

    default_root_proc = subprocess.run(
        [nu_bin, str(INFRA_NU), "flake-release-update", "discover"],
        cwd=tmp_path,
        capture_output=True,
        text=True,
        check=False,
    )
    assert default_root_proc.returncode == 0, default_root_proc.stderr
    data = json.loads(default_root_proc.stdout)
    _validate_schema(data, "inventory.schema.json")
    assert Path(data["flake_path"]).resolve() == (REPO_ROOT / "flake.nix").resolve()


def test_infra_nu_nix_update_subcommand_remains_compatible() -> None:
    nu_bin = shutil.which("nu")
    if nu_bin is None:
        pytest.skip("nu not found in PATH")

    proc = subprocess.run(
        [nu_bin, str(INFRA_NU), "nix-update", "--help"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode == 0, proc.stderr
    assert "update fixed derivations versions" in proc.stdout
    assert "flake-release-update" not in proc.stdout
