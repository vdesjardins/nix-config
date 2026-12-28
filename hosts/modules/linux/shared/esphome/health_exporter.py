"""Loopback Prometheus exporter for ESPHome device freshness and HA entity refs.

Reads:
- podman-esphome.service journald entries (mDNS `online` transitions) to track
  when deep-sleep ESPHome devices last checked in.
- A JSON list of the entity ids the device configs reference, plus any given
  with `--entity-ref`, cross-checked against Home Assistant's core.entity_registry JSON so renamed
  or disabled entities alert immediately instead of silently stalling refreshes.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
from collections.abc import Iterable
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ONLINE_RE = re.compile(
    r"Device\s+(?P<device>[A-Za-z0-9_-]+)\s+\([^)]+\):.*(?:→|->)\s*online\b"
)


def prom_escape(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def parse_journal_lines(
    lines: Iterable[str],
    devices: list[str],
) -> dict[str, float]:
    """Return max Unix timestamp (seconds) of mDNS online events per device."""
    last_seen: dict[str, float] = {device: 0.0 for device in devices}
    for raw in lines:
        raw = raw.strip()
        if not raw:
            continue
        try:
            entry = json.loads(raw)
        except json.JSONDecodeError:
            continue
        if not isinstance(entry, dict):
            continue
        message = entry.get("MESSAGE")
        # journalctl JSON uses byte arrays for non-printable fields (e.g. ANSI colors).
        if isinstance(message, list):
            try:
                message = bytes(message).decode("utf-8")
            except (TypeError, ValueError):
                continue
        if not isinstance(message, str):
            continue
        match = ONLINE_RE.search(message)
        if not match:
            continue
        device = match.group("device")
        if devices and device not in last_seen:
            continue
        ts_raw = entry.get("__REALTIME_TIMESTAMP")
        try:
            ts = int(ts_raw) / 1_000_000.0
        except (TypeError, ValueError):
            continue
        if ts > last_seen.get(device, 0.0):
            last_seen[device] = ts
    return last_seen


def read_journal_lines(
    unit: str,
    lookback_seconds: int,
    journal_file: Path | None,
) -> list[str]:
    if journal_file is not None:
        try:
            return journal_file.read_text(encoding="utf-8").splitlines()
        except OSError:
            return []
    cmd = [
        "journalctl",
        "-u",
        unit,
        "--since",
        f"-{lookback_seconds}s",
        "-o",
        "json",
        "--no-pager",
    ]
    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    if proc.returncode != 0:
        return []
    return proc.stdout.splitlines()


def load_entity_refs(path: Path | None) -> list[str]:
    if path is None:
        return []
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return []
    if not isinstance(data, list):
        return []
    return [v for v in data if isinstance(v, str) and v]


def load_ha_enabled_entities(path: Path | None) -> set[str] | None:
    """Return set of enabled entity_ids from HA core.entity_registry, or None."""
    if path is None:
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    entities = data.get("data", {}).get("entities")
    if not isinstance(entities, list):
        return None
    enabled: set[str] = set()
    for item in entities:
        if not isinstance(item, dict):
            continue
        entity_id = item.get("entity_id")
        if isinstance(entity_id, str) and item.get("disabled_by") is None:
            enabled.add(entity_id)
    return enabled


def render_metrics(
    devices: list[str],
    journal_unit: str,
    lookback_seconds: int,
    journal_file: Path | None,
    entity_refs_path: Path | None,
    ha_registry_path: Path | None,
    extra_refs: Iterable[str] = (),
) -> str:
    lines = read_journal_lines(journal_unit, lookback_seconds, journal_file)
    last_seen = parse_journal_lines(lines, devices)

    out: list[str] = [
        "# HELP esphome_device_last_seen_timestamp_seconds Unix timestamp of the last mDNS online event for the ESPHome device (0 if unseen in lookback window).",
        "# TYPE esphome_device_last_seen_timestamp_seconds gauge",
    ]
    for device in sorted(last_seen):
        out.append(
            f'esphome_device_last_seen_timestamp_seconds{{device="{prom_escape(device)}"}} {last_seen[device]:.3f}'
        )

    out.extend(
        [
            "# HELP esphome_device_seen_recently Whether the ESPHome device was seen online within the lookback window.",
            "# TYPE esphome_device_seen_recently gauge",
        ]
    )
    for device in sorted(last_seen):
        seen = 1 if last_seen[device] > 0 else 0
        out.append(
            f'esphome_device_seen_recently{{device="{prom_escape(device)}"}} {seen}'
        )

    ha_entities = load_ha_enabled_entities(ha_registry_path)
    out.extend(
        [
            "# HELP esphome_ha_registry_readable Whether Home Assistant core.entity_registry was readable and valid JSON.",
            "# TYPE esphome_ha_registry_readable gauge",
            f"esphome_ha_registry_readable {1 if ha_entities is not None else 0}",
        ]
    )

    entity_refs = sorted({*load_entity_refs(entity_refs_path), *extra_refs})
    if ha_entities is not None and entity_refs:
        out.extend(
            [
                "# HELP esphome_ha_entity_present Whether the Home Assistant entity that ESPHome depends on exists and is enabled.",
                "# TYPE esphome_ha_entity_present gauge",
            ]
        )
        for entity_id in entity_refs:
            present = 1 if entity_id in ha_entities else 0
            out.append(
                f'esphome_ha_entity_present{{entity_id="{prom_escape(entity_id)}"}} {present}'
            )

    return "\n".join(out) + "\n"


def make_handler(args: argparse.Namespace) -> type[BaseHTTPRequestHandler]:
    devices = [d.strip() for d in args.devices.split(",") if d.strip()]
    journal_file = Path(args.journal_file) if args.journal_file else None
    entity_refs_path = Path(args.entity_refs) if args.entity_refs else None
    ha_registry_path = Path(args.ha_registry) if args.ha_registry else None

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802
            if self.path not in ("/metrics", "/"):
                self.send_response(404)
                self.end_headers()
                return
            body = render_metrics(
                devices=devices,
                journal_unit=args.journal_unit,
                lookback_seconds=args.lookback_seconds,
                journal_file=journal_file,
                entity_refs_path=entity_refs_path,
                ha_registry_path=ha_registry_path,
                extra_refs=args.entity_ref,
            ).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, format: str, *args: object) -> None:  # noqa: A002
            return

    return Handler


def main() -> None:
    parser = argparse.ArgumentParser(description="ESPHome health exporter")
    parser.add_argument("--listen", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=9119)
    parser.add_argument("--devices", default="")
    parser.add_argument("--journal-unit", default="podman-esphome.service")
    parser.add_argument("--lookback-seconds", type=int, default=86400)
    parser.add_argument("--journal-file", default=None)
    parser.add_argument("--entity-refs", default=None)
    parser.add_argument("--ha-registry", default=None)
    parser.add_argument("--entity-ref", action="append", default=[])
    args = parser.parse_args()

    server = ThreadingHTTPServer((args.listen, args.port), make_handler(args))
    server.serve_forever()


if __name__ == "__main__":
    main()
