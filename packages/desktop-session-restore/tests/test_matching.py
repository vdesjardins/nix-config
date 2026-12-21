"""Unit tests for fail-closed window matching."""

from __future__ import annotations

import unittest

from desktop_session_restore.backend import CompositorBackend, IdentityProvider
from desktop_session_restore.matching import match_app_windows
from desktop_session_restore.models import WindowState


def _win(
    wid: int,
    app_id: str = "foot",
    title: str = "term",
    pid: int | None = None,
    cwd: str | None = None,
    token: str | None = None,
) -> WindowState:
    return WindowState(
        window_id=wid,
        app_id=app_id,
        title=title,
        output="Virtual-1",
        workspace_name="W1",
        workspace_idx=1,
        pid=pid,
        cwd=cwd,
        identity_token=token,
    )


class _DummyProvider(IdentityProvider):
    def __init__(self, fail_all: bool = False) -> None:
        self.fail_all = fail_all

    def handles_app(self, app_id: str) -> bool:
        return app_id.lower() == "firefox"

    def capture_identities(self, backend, windows):
        return {w.window_id: f"tok-{w.window_id}" for w in windows}

    def match_windows(self, backend, saved, live):
        if self.fail_all:
            return ({}, [(w, "duplicate_identity_token") for w in saved])
        by_tok = {w.identity_token: w for w in live if w.identity_token}
        matched = {}
        failures = []
        for s in saved:
            if s.identity_token in by_tok:
                matched[by_tok[s.identity_token].window_id] = s
            else:
                failures.append((s, "missing_identity_token"))
        return (matched, failures)


class _DummyBackend(CompositorBackend):
    name = "dummy"

    def instance_id(self):
        return "dummy:1"

    def get_outputs(self):
        return []

    def get_workspaces(self):
        return []

    def get_windows(self):
        return []

    def capture_snapshot(self):
        raise NotImplementedError

    def iter_events(self):
        return iter(())

    def ensure_workspaces(self, workspaces, output_map):
        pass

    def apply_window_placement(
        self, live_window_id, target, target_output, target_workspace
    ):
        pass

    def apply_workspace_layout(self, target_output, target_workspace, placements):
        pass

    def restore_focus(
        self, active_workspaces_by_output, focused_output, focused_workspace
    ):
        pass


class TestMatching(unittest.TestCase):
    def test_single_window_matches_unambiguously(self) -> None:
        saved = [_win(1, "foot", "old-title")]
        live = [_win(99, "foot", "new-title")]
        res = match_app_windows("foot", saved, live)
        self.assertEqual(res.matched, {99: saved[0]})
        self.assertEqual(res.failures, [])

    def test_ambiguous_colliding_titles_fail_closed(self) -> None:
        saved = [_win(1, "foot", "same"), _win(2, "foot", "same")]
        live = [_win(10, "foot", "same"), _win(11, "foot", "same")]
        res = match_app_windows("foot", saved, live)
        self.assertEqual(res.matched, {})
        self.assertEqual(len(res.failures), 2)
        self.assertTrue(all(reason == "ambiguous_match" for _, reason in res.failures))

    def test_pid_correlation_disambiguates_identical_titles(self) -> None:
        saved = [_win(1, "foot", "same"), _win(2, "foot", "same")]
        live = [_win(10, "foot", "same", pid=5002), _win(11, "foot", "same", pid=5001)]
        res = match_app_windows(
            "foot",
            saved,
            live,
            pid_to_saved_index={5001: 0, 5002: 1},
            ancestors_fn=lambda pid: {pid},
        )
        self.assertEqual(res.matched, {11: saved[0], 10: saved[1]})
        self.assertEqual(res.failures, [])

    def test_unique_cwd_disambiguates_terminals(self) -> None:
        saved = [
            _win(1, "foot", "shell", cwd="/home/u/projA"),
            _win(2, "foot", "shell", cwd="/home/u/projB"),
        ]
        live = [
            _win(20, "foot", "shell", cwd="/home/u/projB"),
            _win(21, "foot", "shell", cwd="/home/u/projA"),
        ]
        res = match_app_windows("foot", saved, live)
        self.assertEqual(res.matched, {21: saved[0], 20: saved[1]})
        self.assertEqual(res.failures, [])

    def test_unique_titles_disambiguate_windows(self) -> None:
        saved = [_win(1, "foot", "Alpha"), _win(2, "foot", "Beta")]
        live = [_win(30, "foot", "Beta"), _win(31, "foot", "Alpha")]
        res = match_app_windows("foot", saved, live)
        self.assertEqual(res.matched, {31: saved[0], 30: saved[1]})
        self.assertEqual(res.failures, [])

    def test_missing_live_window_fails_closed_as_not_found(self) -> None:
        saved = [_win(1, "foot", "Alpha"), _win(2, "foot", "Beta")]
        live = [_win(30, "foot", "Alpha")]
        res = match_app_windows("foot", saved, live)
        self.assertEqual(res.matched, {30: saved[0]})
        self.assertEqual(res.failures, [(saved[1], "window_not_found")])

    def test_identity_provider_delegation_and_fail_closed_refusal(self) -> None:
        backend = _DummyBackend()
        saved = [
            _win(1, "firefox", "Doc", token="uuid-a"),
            _win(2, "firefox", "Doc", token="uuid-b"),
        ]
        live = [
            _win(10, "firefox", "Doc", token="uuid-b"),
            _win(11, "firefox", "Doc", token="uuid-a"),
        ]
        ok_res = match_app_windows(
            "firefox",
            saved,
            live,
            backend=backend,
            identity_providers=[_DummyProvider(fail_all=False)],
        )
        self.assertEqual(ok_res.matched, {11: saved[0], 10: saved[1]})
        self.assertEqual(ok_res.failures, [])

        fail_res = match_app_windows(
            "firefox",
            saved,
            live,
            backend=backend,
            identity_providers=[_DummyProvider(fail_all=True)],
        )
        self.assertEqual(fail_res.matched, {})
        self.assertEqual(len(fail_res.failures), 2)
        self.assertTrue(
            all(r == "duplicate_identity_token" for _, r in fail_res.failures)
        )


if __name__ == "__main__":
    unittest.main()
