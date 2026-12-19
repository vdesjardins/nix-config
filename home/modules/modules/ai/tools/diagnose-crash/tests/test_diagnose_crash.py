import importlib.util
import json
import os
import tempfile
import unittest
from pathlib import Path

MODULE_PATH = Path(
    os.environ.get(
        "DIAGNOSE_CRASH_PY",
        str(Path(__file__).resolve().parent.parent / "diagnose-crash.py"),
    )
)
SPEC = importlib.util.spec_from_file_location("diagnose_crash", MODULE_PATH)
assert SPEC is not None and SPEC.loader is not None
diagnose_crash = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(diagnose_crash)


class DiagnoseCrashUnitTests(unittest.TestCase):
    def test_sanitize_coredump_info_strips_storage_lines(self) -> None:
        raw = (
            "           PID: 1234 (demo)\n"
            "       Storage: /var/lib/systemd/coredump/core.demo.1000.zst (present)\n"
            "  Size on Disk: 1.2M\n"
            "      Storage: /tmp/another.core\n"
            "       Message: Process 1234 dumped core.\n"
        )
        sanitized = diagnose_crash.sanitize_coredump_info(raw)
        self.assertIn("PID: 1234 (demo)", sanitized)
        self.assertIn("Size on Disk: 1.2M", sanitized)
        self.assertIn("Message: Process 1234 dumped core.", sanitized)
        self.assertNotIn("Storage:", sanitized)
        self.assertNotIn("/var/lib/systemd/coredump", sanitized)

    def test_build_prompt_includes_pid_and_privacy_note(self) -> None:
        prompt = diagnose_crash.build_prompt("42424", "PID: 42424 (foo)")
        self.assertIn("PID 42424", prompt)
        self.assertIn("Raw core dump files are intentionally excluded", prompt)
        self.assertIn("PID: 42424 (foo)", prompt)

    def test_load_agent_registry_reads_json_config(self) -> None:
        with tempfile.TemporaryDirectory() as tmpdir:
            cfg_path = Path(tmpdir) / "agents.json"
            cfg_path.write_text(
                json.dumps(
                    {
                        "defaultAgent": "pi",
                        "agents": {
                            "pi": {"command": "pi", "promptArgs": []},
                            "opencode": {
                                "command": "opencode2",
                                "promptArgs": ["--prompt"],
                            },
                        },
                    }
                ),
                encoding="utf-8",
            )
            old_val = os.environ.get("DIAGNOSE_AGENTS_CONFIG")
            os.environ["DIAGNOSE_AGENTS_CONFIG"] = str(cfg_path)
            try:
                default_agent, agents = diagnose_crash.load_agent_registry()
            finally:
                if old_val is None:
                    os.environ.pop("DIAGNOSE_AGENTS_CONFIG", None)
                else:
                    os.environ["DIAGNOSE_AGENTS_CONFIG"] = old_val

            self.assertEqual(default_agent, "pi")
            self.assertEqual(agents["opencode"]["command"], "opencode2")
            self.assertEqual(agents["opencode"]["promptArgs"], ["--prompt"])


if __name__ == "__main__":
    unittest.main()
