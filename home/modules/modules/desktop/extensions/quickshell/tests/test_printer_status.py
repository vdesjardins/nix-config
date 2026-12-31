"""Unit tests for Quickshell printer-status helper script."""

from __future__ import annotations

import importlib.util
import os
import sys
import types
import unittest
from pathlib import Path

SCRIPTS_DIR = Path(
    os.environ.get(
        "QUICKSHELL_SCRIPTS_DIR",
        str(Path(__file__).resolve().parent.parent / "scripts"),
    )
)
SCRIPT_PATH = SCRIPTS_DIR / "printer-status.py"


class FakeIPPError(Exception):
    pass


def load_module():
    fake_cups = types.ModuleType("cups")
    fake_cups.IPPError = FakeIPPError
    sys.modules["cups"] = fake_cups

    spec = importlib.util.spec_from_file_location(
        "quickshell_printer_status", SCRIPT_PATH
    )
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class FakeConnection:
    def __init__(self, default_printer, attributes, jobs):
        self._default = default_printer
        self._attributes = attributes
        self._jobs = jobs

    def getDefault(self):
        return self._default

    def getPrinterAttributes(self, printer):
        return self._attributes[printer]

    def getJobs(self, **_kwargs):
        return self._jobs


class PrinterStatusTests(unittest.TestCase):
    def setUp(self) -> None:
        self.mod = load_module()

    def test_idle_printer_with_pending_job(self) -> None:
        conn = FakeConnection(
            default_printer="Brother-HL-3170CDW",
            attributes={
                "Brother-HL-3170CDW": {
                    "printer-state": 3,
                    "printer-is-accepting-jobs": True,
                    "printer-state-reasons": ["none"],
                    "printer-state-message": "",
                }
            },
            jobs={
                42: {
                    "job-name": "Invoice.pdf",
                    "job-state": 3,
                    "job-printer-uri": "ipp://localhost:631/printers/Brother-HL-3170CDW",
                },
                99: {
                    "job-name": "Other.pdf",
                    "job-state": 3,
                    "job-printer-uri": "ipp://localhost:631/printers/Other-Printer",
                },
            },
        )
        res = self.mod.query_status("", connection=conn)
        self.assertTrue(res["available"])
        self.assertEqual(res["printer"], "Brother-HL-3170CDW")
        self.assertEqual(res["statusClass"], "pending")
        self.assertEqual(res["jobCount"], 1)
        self.assertEqual(res["text"], "1")
        self.assertEqual(
            res["jobs"], [{"id": 42, "title": "Invoice.pdf", "state": "Pending"}]
        )

    def test_stopped_printer_shows_exclamation(self) -> None:
        conn = FakeConnection(
            default_printer="Office",
            attributes={
                "Office": {
                    "printer-state": 5,
                    "printer-is-accepting-jobs": False,
                    "printer-state-reasons": ["media-empty-error"],
                    "printer-state-message": "Out of paper",
                }
            },
            jobs={},
        )
        res = self.mod.query_status("Office", connection=conn)
        self.assertEqual(res["statusClass"], "stopped")
        self.assertEqual(res["text"], "!")
        self.assertEqual(res["reasons"], ["media-empty-error"])
        self.assertEqual(res["message"], "Out of paper")


if __name__ == "__main__":
    unittest.main()
