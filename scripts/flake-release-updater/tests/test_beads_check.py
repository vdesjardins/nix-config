"""Tests for the Beads reachability probe, with a stubbed bd."""

from __future__ import annotations

import shutil
from pathlib import Path

import pytest
from flake_release_updater import beads_check


def _stub_bd(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, failures: int) -> Path:
    """Install a bd that fails `failures` times before succeeding."""
    calls = tmp_path / "calls"
    bd = tmp_path / "bd"
    bd.write_text(
        f"#!{shutil.which('bash')}\n"
        f'echo "$*" >> "{calls}"\n'
        f'if [ "$(wc -l < "{calls}")" -le {failures} ]; then\n'
        '  echo "Warning: noise" >&2\n'
        '  echo "Error: Dolt server unreachable" >&2\n'
        "  exit 1\n"
        "fi\n"
        "echo '[]'\n"
    )
    bd.chmod(0o755)
    monkeypatch.setenv("PATH", str(tmp_path), prepend=":")
    return calls


def test_transient_failure_is_retried(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    calls = _stub_bd(tmp_path, monkeypatch, failures=2)
    assert beads_check.check(tmp_path, tmp_path, delays=(0, 0))
    assert calls.read_text().splitlines() == ["--readonly list --limit 1 --json"] * 3
    assert not (tmp_path / beads_check.FAILURE_FILE).exists()


def test_persistent_failure_is_reported(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    _stub_bd(tmp_path, monkeypatch, failures=99)
    assert not beads_check.check(tmp_path, tmp_path, delays=(0,))
    message = (tmp_path / beads_check.FAILURE_FILE).read_text()
    assert "after 2 attempts" in message
    assert "Error: Dolt server unreachable" in message
