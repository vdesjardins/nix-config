"""Unit tests for application launcher: terminal cwd, Herdr/Rex handoff, and .desktop lookup."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
from unittest import mock

from desktop_session_restore.launcher import (
    find_desktop_entry,
    inspect_window_launch,
    parse_desktop_exec,
)
from desktop_session_restore.models import WindowState


def _win(app_id: str, pid: int | None = None, cwd: str | None = None) -> WindowState:
    return WindowState(
        window_id=1,
        app_id=app_id,
        title="test",
        output="Virtual-1",
        workspace_name="W1",
        workspace_idx=1,
        pid=pid,
        cwd=cwd,
    )


class TestLauncher(unittest.TestCase):
    def test_parse_desktop_exec_strips_field_codes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            desktop = Path(tmp) / "org.example.App.desktop"
            desktop.write_text(
                "[Desktop Entry]\n"
                "Type=Application\n"
                "Name=Example\n"
                "Exec=/usr/bin/example --flag %U --file %f\n"
                "StartupWMClass=example-wm\n",
                encoding="utf-8",
            )
            self.assertEqual(
                parse_desktop_exec(desktop),
                ["/usr/bin/example", "--flag", "--file"],
            )
            found = find_desktop_entry("org.example.App", search_dirs=[Path(tmp)])
            self.assertEqual(
                found, ("org.example.App", ["/usr/bin/example", "--flag", "--file"])
            )
            found_wm = find_desktop_entry("example-wm", search_dirs=[Path(tmp)])
            self.assertEqual(
                found_wm, ("org.example.App", ["/usr/bin/example", "--flag", "--file"])
            )

    def test_terminal_cwd_and_rex_session_handoff(self) -> None:
        win = _win("foot", pid=12345)
        with (
            mock.patch(
                "desktop_session_restore.launcher.resolve_terminal_cwd",
                return_value="/tmp/work",
            ),
            mock.patch(
                "desktop_session_restore.launcher.detect_herdr_or_rex_session",
                return_value=("rex", "dev-session"),
            ),
            mock.patch(
                "desktop_session_restore.launcher.read_proc_cmdline",
                return_value=["foot"],
            ),
        ):
            spec = inspect_window_launch(win, desktop_dirs=[])
        self.assertEqual(spec.kind, "rex")
        self.assertEqual(spec.cwd, "/tmp/work")
        self.assertEqual(spec.session_name, "dev-session")
        self.assertEqual(
            spec.argv,
            ["foot", "-D", "/tmp/work", "-e", "rex", "attach", "dev-session"],
        )

    def test_ghostty_cwd_without_session(self) -> None:
        win = _win("com.mitchellh.ghostty", pid=2222)
        with (
            mock.patch(
                "desktop_session_restore.launcher.resolve_terminal_cwd",
                return_value="/home/vince/src",
            ),
            mock.patch(
                "desktop_session_restore.launcher.detect_herdr_or_rex_session",
                return_value=(None, None),
            ),
            mock.patch(
                "desktop_session_restore.launcher.read_proc_cmdline",
                return_value=["ghostty"],
            ),
        ):
            spec = inspect_window_launch(win, desktop_dirs=[])
        self.assertEqual(spec.kind, "terminal")
        self.assertEqual(spec.argv, ["ghostty", "--working-directory=/home/vince/src"])
        self.assertFalse(spec.single_instance)

    def test_firefox_preserves_explicit_profile_without_stale_urls(self) -> None:
        win = _win("firefox", pid=877)
        with mock.patch(
            "desktop_session_restore.launcher.read_proc_cmdline",
            return_value=[
                "firefox",
                "-profile",
                "/home/tester/profile",
                "file:///etc/placement/A2.html",
            ],
        ):
            spec = inspect_window_launch(win, desktop_dirs=[])
        self.assertEqual(spec.kind, "browser")
        self.assertTrue(spec.single_instance)
        self.assertEqual(spec.profile_dir, "/home/tester/profile")
        self.assertEqual(spec.argv, ["firefox", "-profile", "/home/tester/profile"])


if __name__ == "__main__":
    unittest.main()
