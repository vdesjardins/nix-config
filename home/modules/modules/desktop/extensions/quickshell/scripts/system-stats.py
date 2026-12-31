"""Stream or emit Linux system monitor and network metrics as JSON."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import time
from pathlib import Path
from typing import Any

PREFERRED_HWMON_NAMES = (
    "k10temp",
    "zenpower",
    "coretemp",
    "amdgpu",
    "nouveau",
    "acpitz",
)


def read_cpu_times(proc_root: Path) -> tuple[int, int] | None:
    """Return (total_jiffies, idle_jiffies) from /proc/stat."""
    stat_path = proc_root / "stat"
    try:
        first_line = stat_path.read_text(encoding="utf-8").splitlines()[0]
    except (OSError, IndexError):
        return None

    parts = first_line.split()
    if len(parts) < 5 or parts[0] != "cpu":
        return None

    try:
        values = [int(v) for v in parts[1:]]
    except ValueError:
        return None

    # Linux includes guest (index 8) and guest_nice (index 9) in user/nice;
    # sum only the first 8 counters so virtualization workloads are not double-counted.
    base = values[:8]
    idle = base[3] + (base[4] if len(base) > 4 else 0)
    total = sum(base)
    return total, idle


def compute_cpu_percent(
    prev: tuple[int, int] | None,
    curr: tuple[int, int] | None,
) -> int:
    """Compute rounded CPU usage percentage between two /proc/stat samples."""
    if prev is None or curr is None:
        return 0
    total_delta = curr[0] - prev[0]
    idle_delta = curr[1] - prev[1]
    if total_delta <= 0:
        return 0
    busy = max(0, total_delta - max(0, idle_delta))
    return max(0, min(100, round((busy / total_delta) * 100)))


def read_memory(proc_root: Path) -> dict[str, Any]:
    """Return memory usage stats from /proc/meminfo."""
    meminfo_path = proc_root / "meminfo"
    values: dict[str, int] = {}
    try:
        for line in meminfo_path.read_text(encoding="utf-8").splitlines():
            if ":" not in line:
                continue
            key, rest = line.split(":", 1)
            fields = rest.strip().split()
            if not fields:
                continue
            try:
                values[key] = int(fields[0])
            except ValueError:
                continue
    except OSError:
        return {"percent": 0, "usedGiB": 0.0, "totalGiB": 0.0}

    total_kb = values.get("MemTotal", 0)
    if total_kb <= 0:
        return {"percent": 0, "usedGiB": 0.0, "totalGiB": 0.0}

    available_kb = values.get("MemAvailable")
    if available_kb is None:
        available_kb = (
            values.get("MemFree", 0)
            + values.get("Buffers", 0)
            + values.get("Cached", 0)
        )
    used_kb = max(0, total_kb - available_kb)
    gib = 1024 * 1024
    return {
        "percent": max(0, min(100, round((used_kb / total_kb) * 100))),
        "usedGiB": round(used_kb / gib, 1),
        "totalGiB": round(total_kb / gib, 1),
    }


def read_disk(disk_path: str) -> dict[str, Any]:
    """Return filesystem usage stats for disk_path."""
    try:
        st = os.statvfs(disk_path)
    except OSError:
        return {"percent": 0, "usedGiB": 0.0, "totalGiB": 0.0, "path": disk_path}

    total = st.f_blocks * st.f_frsize
    if total <= 0:
        return {"percent": 0, "usedGiB": 0.0, "totalGiB": 0.0, "path": disk_path}

    used = max(0, (st.f_blocks - st.f_bfree) * st.f_frsize)
    # Match df's used/(used+avail) calculation for non-root users.
    avail = st.f_bavail * st.f_frsize
    denom = used + avail if (used + avail) > 0 else total
    gib = 1024**3
    return {
        "percent": max(0, min(100, round((used / denom) * 100))),
        "usedGiB": round(used / gib, 1),
        "totalGiB": round(total / gib, 1),
        "path": disk_path,
    }


def read_temperature(sys_root: Path) -> dict[str, Any]:
    """Read primary CPU/system temperature in Celsius from hwmon or thermal_zone."""
    hwmon_dir = sys_root / "class" / "hwmon"
    candidates: list[tuple[int, int, str]] = []

    if hwmon_dir.is_dir():
        for entry in sorted(hwmon_dir.iterdir()):
            name_file = entry / "name"
            try:
                sensor_name = name_file.read_text(encoding="utf-8").strip()
            except OSError:
                continue

            priority = (
                PREFERRED_HWMON_NAMES.index(sensor_name)
                if sensor_name in PREFERRED_HWMON_NAMES
                else len(PREFERRED_HWMON_NAMES)
            )
            for temp_input in sorted(entry.glob("temp*_input")):
                try:
                    raw = int(temp_input.read_text(encoding="utf-8").strip())
                except (OSError, ValueError):
                    continue
                if raw <= 0:
                    continue
                celsius = round(raw / 1000)
                label_file = temp_input.with_name(
                    temp_input.name.replace("_input", "_label")
                )
                label = sensor_name
                try:
                    lbl = label_file.read_text(encoding="utf-8").strip()
                    if lbl:
                        label = f"{sensor_name}: {lbl}"
                except OSError:
                    pass
                candidates.append((priority, celsius, label))
                break

    if candidates:
        candidates.sort(key=lambda item: item[0])
        _, celsius, label = candidates[0]
        return {"celsius": celsius, "sensor": label, "available": True}

    thermal_dir = sys_root / "class" / "thermal"
    if thermal_dir.is_dir():
        for zone in sorted(thermal_dir.glob("thermal_zone*")):
            temp_file = zone / "temp"
            try:
                raw = int(temp_file.read_text(encoding="utf-8").strip())
            except (OSError, ValueError):
                continue
            if raw <= 0:
                continue
            zone_type = zone.name
            try:
                zone_type = (zone / "type").read_text(encoding="utf-8").strip()
            except OSError:
                pass
            return {
                "celsius": round(raw / 1000),
                "sensor": zone_type,
                "available": True,
            }

    return {"celsius": 0, "sensor": "", "available": False}


def _read_ipv4_addrs(ip_bin: str | None) -> dict[str, tuple[str, int]]:
    """Return mapping of interface name -> (ipv4, prefixlen) via `ip -j -4 addr`."""
    if not ip_bin:
        return {}
    try:
        proc = subprocess.run(
            [ip_bin, "-j", "-4", "addr", "show", "scope", "global"],
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
        if proc.returncode != 0 or not proc.stdout.strip():
            return {}
        data = json.loads(proc.stdout)
    except (OSError, subprocess.SubprocessError, ValueError):
        return {}

    result: dict[str, tuple[str, int]] = {}
    for iface in data:
        name = iface.get("ifname")
        if not name:
            continue
        for addr in iface.get("addr_info", []):
            if addr.get("family") == "inet" and addr.get("local"):
                result[name] = (str(addr["local"]), int(addr.get("prefixlen", 24)))
                break
    return result


def _read_wireless_signals(proc_root: Path) -> dict[str, int]:
    """Return mapping of wifi interface -> signal percentage from /proc/net/wireless."""
    wireless_path = proc_root / "net" / "wireless"
    signals: dict[str, int] = {}
    try:
        lines = wireless_path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return signals

    for line in lines[2:]:
        if ":" not in line:
            continue
        iface, rest = line.split(":", 1)
        fields = rest.split()
        if len(fields) < 2:
            continue
        try:
            quality = float(fields[1].rstrip("."))
        except ValueError:
            continue
        # Linux /proc/net/wireless link quality is typically 0..70.
        pct = round((quality / 70.0) * 100) if quality <= 70 else round(quality)
        signals[iface.strip()] = max(0, min(100, pct))
    return signals


def _read_wifi_essid(iface: str) -> str:
    """Best-effort ESSID lookup via iwgetid or iw."""
    iwgetid = shutil.which("iwgetid")
    if iwgetid:
        try:
            proc = subprocess.run(
                [iwgetid, iface, "-r"],
                capture_output=True,
                text=True,
                timeout=1,
                check=False,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                return proc.stdout.strip()
        except (OSError, subprocess.SubprocessError):
            pass
    return ""


def read_network(
    proc_root: Path,
    sys_root: Path,
    ip_bin: str | None = None,
) -> dict[str, Any]:
    """Read active network state and per-interface IPv4 details."""
    net_dir = sys_root / "class" / "net"
    empty = {
        "connected": False,
        "type": "disconnected",
        "iface": "",
        "ip": "",
        "cidr": 0,
        "essid": "",
        "signal": 0,
        "interfaces": {},
    }
    if not net_dir.is_dir():
        return empty

    ip_map = _read_ipv4_addrs(ip_bin or shutil.which("ip"))
    wifi_signals = _read_wireless_signals(proc_root)

    interfaces: dict[str, dict[str, Any]] = {}
    ethernet_candidates: list[dict[str, Any]] = []
    wifi_candidates: list[dict[str, Any]] = []

    for entry in sorted(net_dir.iterdir()):
        iface = entry.name
        if iface == "lo" or iface.startswith(
            ("docker", "br-", "veth", "virbr", "tailscale", "wg")
        ):
            continue
        try:
            operstate = (entry / "operstate").read_text(encoding="utf-8").strip()
        except OSError:
            continue

        is_wifi = (entry / "wireless").is_dir() or iface in wifi_signals
        ip_addr, cidr = ip_map.get(iface, ("", 0))
        info = {
            "connected": operstate == "up",
            "type": "wifi" if is_wifi else "ethernet",
            "iface": iface,
            "ip": ip_addr,
            "cidr": cidr,
            "essid": _read_wifi_essid(iface) if (is_wifi and operstate == "up") else "",
            "signal": wifi_signals.get(iface, 0)
            if is_wifi
            else (100 if operstate == "up" else 0),
        }
        interfaces[iface] = info

        if operstate != "up":
            continue
        if is_wifi:
            wifi_candidates.append(info)
        else:
            ethernet_candidates.append(info)

    # Prefer an interface with an assigned IPv4 address (Ethernet before Wi-Fi),
    # falling back to any operstate=up interface if none has an IPv4 yet.
    chosen = (
        next((c for c in ethernet_candidates if c["ip"]), None)
        or next((c for c in wifi_candidates if c["ip"]), None)
        or (ethernet_candidates[0] if ethernet_candidates else None)
        or (wifi_candidates[0] if wifi_candidates else None)
    )
    if chosen is None:
        return {**empty, "interfaces": interfaces}
    return {**chosen, "interfaces": interfaces}


def collect_snapshot(
    proc_root: Path,
    sys_root: Path,
    disk_path: str,
    prev_cpu: tuple[int, int] | None,
    ip_bin: str | None = None,
) -> tuple[dict[str, Any], tuple[int, int] | None]:
    """Collect a full metrics snapshot and return (payload, current_cpu_times)."""
    curr_cpu = read_cpu_times(proc_root)
    payload = {
        "cpu": {"percent": compute_cpu_percent(prev_cpu, curr_cpu)},
        "memory": read_memory(proc_root),
        "disk": read_disk(disk_path),
        "temperature": read_temperature(sys_root),
        "network": read_network(proc_root, sys_root, ip_bin=ip_bin),
    }
    return payload, curr_cpu


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--interval", type=float, default=2.0)
    parser.add_argument("--disk-path", default="/")
    parser.add_argument("--proc-root", type=Path, default=Path("/proc"))
    parser.add_argument("--sys-root", type=Path, default=Path("/sys"))
    parser.add_argument("--once", action="store_true")
    args = parser.parse_args(argv)

    prev_cpu = read_cpu_times(args.proc_root)
    if args.once:
        payload, _ = collect_snapshot(
            args.proc_root,
            args.sys_root,
            args.disk_path,
            prev_cpu,
        )
        print(json.dumps(payload), flush=True)
        return 0

    # Emit an initial snapshot right away, then stream at the requested interval.
    payload, prev_cpu = collect_snapshot(
        args.proc_root,
        args.sys_root,
        args.disk_path,
        prev_cpu,
    )
    print(json.dumps(payload), flush=True)

    interval = max(0.5, args.interval)
    while True:
        time.sleep(interval)
        payload, prev_cpu = collect_snapshot(
            args.proc_root,
            args.sys_root,
            args.disk_path,
            prev_cpu,
        )
        print(json.dumps(payload), flush=True)


if __name__ == "__main__":
    raise SystemExit(main())
