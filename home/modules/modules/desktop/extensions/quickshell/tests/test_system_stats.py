"""Unit tests for Quickshell system-stats helper script."""

from __future__ import annotations

import importlib.util
import os
import tempfile
import unittest
from pathlib import Path

SCRIPTS_DIR = Path(
    os.environ.get(
        "QUICKSHELL_SCRIPTS_DIR",
        str(Path(__file__).resolve().parent.parent / "scripts"),
    )
)
SCRIPT_PATH = SCRIPTS_DIR / "system-stats.py"
SPEC = importlib.util.spec_from_file_location("quickshell_system_stats", SCRIPT_PATH)
assert SPEC is not None and SPEC.loader is not None
MOD = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MOD)


class SystemStatsTests(unittest.TestCase):
    def test_cpu_percent_delta(self) -> None:
        self.assertEqual(MOD.compute_cpu_percent(None, (100, 50)), 0)
        self.assertEqual(MOD.compute_cpu_percent((100, 50), (200, 75)), 75)
        self.assertEqual(MOD.compute_cpu_percent((200, 100), (200, 100)), 0)

    def test_read_cpu_and_memory_from_synthetic_proc(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc = Path(tmp)
            (proc / "stat").write_text(
                # Last two columns are guest=40 and guest_nice=10, already included in user/nice.
                "cpu  100 0 50 300 50 0 0 0 40 10\ncpu0 50 0 25 150 25 0 0 0 20 5\n",
                encoding="utf-8",
            )
            (proc / "meminfo").write_text(
                "MemTotal:       16777216 kB\nMemAvailable:    4194304 kB\n",
                encoding="utf-8",
            )
            self.assertEqual(MOD.read_cpu_times(proc), (500, 350))
            mem = MOD.read_memory(proc)
            self.assertEqual(mem["percent"], 75)
            self.assertEqual(mem["totalGiB"], 16.0)
            self.assertEqual(mem["usedGiB"], 12.0)

    def test_read_temperature_prefers_k10temp_hwmon(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            sys_root = Path(tmp)
            other = sys_root / "class" / "hwmon" / "hwmon0"
            other.mkdir(parents=True)
            (other / "name").write_text("nvme\n", encoding="utf-8")
            (other / "temp1_input").write_text("41000\n", encoding="utf-8")

            cpu = sys_root / "class" / "hwmon" / "hwmon1"
            cpu.mkdir(parents=True)
            (cpu / "name").write_text("k10temp\n", encoding="utf-8")
            (cpu / "temp1_input").write_text("62500\n", encoding="utf-8")
            (cpu / "temp1_label").write_text("Tctl\n", encoding="utf-8")

            temp = MOD.read_temperature(sys_root)
            self.assertTrue(temp["available"])
            self.assertEqual(temp["celsius"], 62)
            self.assertEqual(temp["sensor"], "k10temp: Tctl")

    def test_read_temperature_falls_back_to_thermal_zone(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            sys_root = Path(tmp)
            tz = sys_root / "class" / "thermal" / "thermal_zone0"
            tz.mkdir(parents=True)
            (tz / "type").write_text("x86_pkg_temp\n", encoding="utf-8")
            (tz / "temp").write_text("54000\n", encoding="utf-8")

            temp = MOD.read_temperature(sys_root)
            self.assertTrue(temp["available"])
            self.assertEqual(temp["celsius"], 54)
            self.assertEqual(temp["sensor"], "x86_pkg_temp")

    def test_read_network_ethernet_and_wifi_fallback(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            proc = root / "proc"
            sys_root = root / "sys"

            eth = sys_root / "class" / "net" / "enp5s0"
            eth.mkdir(parents=True)
            (eth / "operstate").write_text("down\n", encoding="utf-8")

            wlan = sys_root / "class" / "net" / "wlan0"
            (wlan / "wireless").mkdir(parents=True)
            (wlan / "operstate").write_text("up\n", encoding="utf-8")

            (proc / "net").mkdir(parents=True)
            (proc / "net" / "wireless").write_text(
                "Inter-| sta-|   Quality        |   Discarded packets\n"
                " face | tus | link level noise |  nwid  crypt   frag\n"
                " wlan0: 0000   56.  -54.  -256        0      0      0\n",
                encoding="utf-8",
            )

            net = MOD.read_network(proc, sys_root, ip_bin="/nonexistent/ip")
            self.assertTrue(net["connected"])
            self.assertEqual(net["type"], "wifi")
            self.assertEqual(net["iface"], "wlan0")
            self.assertEqual(net["signal"], 80)

            # Bringing Ethernet up takes precedence.
            (eth / "operstate").write_text("up\n", encoding="utf-8")
            net_eth = MOD.read_network(proc, sys_root, ip_bin="/nonexistent/ip")
            self.assertTrue(net_eth["connected"])
            self.assertEqual(net_eth["type"], "ethernet")
            self.assertEqual(net_eth["iface"], "enp5s0")


if __name__ == "__main__":
    unittest.main()
