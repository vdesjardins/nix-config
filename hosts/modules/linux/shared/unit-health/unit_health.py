"""Write systemd unit and application health as Prometheus textfile metrics.

Usage: unit_health.py CONFIG.json OUTPUT.prom

Runs as the account whose user manager is inspected. Never prints or stores
the output of `passage`.
"""

import json
import os
import socket
import subprocess
import sys
import time
import urllib.request

UP_STATES = {"active", "reloading"}


def run(args, env=None):
    return subprocess.run(
        args,
        check=True,
        capture_output=True,
        text=True,
        timeout=20,
        stdin=subprocess.DEVNULL,
        env=env,
    ).stdout


def systemctl(scope, *args):
    prefix = ["systemctl", "--user"] if scope == "user" else ["systemctl"]
    return run([*prefix, "--no-pager", *args])


def show(scope, units, properties):
    """Return {unit id: {property: value}} for units or globs."""
    wanted = ",".join(["Id", *properties])
    out = systemctl(scope, "show", "--timestamp=unix", f"--property={wanted}", *units)
    result = {}
    for block in out.split("\n\n"):
        props = dict(line.split("=", 1) for line in block.splitlines() if "=" in line)
        if "Id" in props:
            result[props["Id"]] = props
    return result


def failed_units(scope):
    out = systemctl(
        scope, "list-units", "--state=failed", "--plain", "--no-legend", "--full"
    )
    return [line.split()[0] for line in out.splitlines() if line.strip()]


def service_name(unit):
    return unit.rsplit(".", 1)[0]


def unit_samples(scope, critical):
    samples = []
    if critical:
        states = show(scope, critical, ["ActiveState"])
        for unit in critical:
            up = states.get(unit, {}).get("ActiveState") in UP_STATES
            samples.append(("unit_health_active", unit_labels(scope, unit), int(up)))
    for unit in failed_units(scope):
        if unit not in critical:
            samples.append(("unit_health_failed", unit_labels(scope, unit), 1))
    for unit, props in show(scope, ["*.service"], ["NRestarts"]).items():
        restarts = int(props.get("NRestarts") or 0)
        samples.append(("unit_health_restarts", unit_labels(scope, unit), restarts))
    return samples


def unit_labels(scope, unit):
    return {"service": service_name(unit), "unit": unit, "scope": scope}


def unix_time(value):
    return float(value[1:]) if value.startswith("@") else None


def timer_samples(timers, now):
    if not timers:
        return []
    states = show(
        "user",
        sorted(timers),
        ["ActiveState", "LastTriggerUSec", "ActiveEnterTimestamp"],
    )
    samples = []
    for unit, max_age in sorted(timers.items()):
        props = states.get(unit, {})
        # A timer that never fired is measured from its own start.
        since = unix_time(props.get("LastTriggerUSec", "")) or unix_time(
            props.get("ActiveEnterTimestamp", "")
        )
        overdue = (
            props.get("ActiveState") != "active"
            or since is None
            or now - since > max_age
        )
        samples.append(
            ("unit_health_timer_overdue", unit_labels("user", unit), int(overdue))
        )
    return samples


def listening_ports(pid):
    ports = []
    for line in run(["ss", "-H", "-l", "-t", "-n", "-p"]).splitlines():
        fields = line.split()
        if f"pid={pid}," in line and len(fields) > 3:
            ports.append(int(fields[3].rsplit(":", 1)[1]))
    return ports


def connect_info_ok(port):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    for host in ("127.0.0.1", "[::1]"):
        try:
            url = f"http://{host}:{port}/?action=getInfo"
            with opener.open(url, timeout=5) as response:
                if json.load(response).get("status") == 101:
                    return True
        except (OSError, ValueError, AttributeError):
            continue
    return False


def spotify_connect_samples(units):
    samples = []
    if not units:
        return samples
    states = show("user", units, ["ActiveState", "MainPID"])
    for unit in units:
        props = states.get(unit, {})
        # A stopped unit is already reported by unit_health_active.
        if props.get("ActiveState") not in UP_STATES:
            continue
        ok = any(connect_info_ok(port) for port in listening_ports(props["MainPID"]))
        if not ok:
            print(f"{unit}: no Spotify Connect endpoint answers", file=sys.stderr)
        samples.append(check_sample("spotify-connect", service_name(unit), ok))
    return samples


def secret_samples(checks):
    samples = []
    for name, check in sorted(checks.items()):
        env = dict(os.environ, PASSAGE_IDENTITIES_FILE=check["identityFile"])
        ok = True
        for entry in check["entries"]:
            try:
                run(["passage", "show", "--", entry], env=env)
            except (OSError, subprocess.SubprocessError):
                print(f"{name}: cannot read Passage entry {entry}", file=sys.stderr)
                ok = False
        samples.append(check_sample("secrets", name, ok))
    return samples


def check_sample(check, service, ok):
    return ("unit_health_check_ok", {"check": check, "service": service}, int(ok))


def collect(config, now):
    samples = []
    try:
        samples += unit_samples("system", config["criticalUnits"]["system"])
    except (OSError, subprocess.SubprocessError) as error:
        print(f"system manager: {error}", file=sys.stderr)
        samples.append(check_sample("system-manager", "system-manager", False))
    try:
        samples += unit_samples("user", config["criticalUnits"]["user"])
        samples += timer_samples(config["userTimers"], now)
        samples += spotify_connect_samples(config["spotifyConnectUnits"])
        samples.append(check_sample("user-manager", "user-manager", True))
    except (OSError, subprocess.SubprocessError) as error:
        print(f"user manager: {error}", file=sys.stderr)
        samples.append(check_sample("user-manager", "user-manager", False))
    samples += secret_samples(config["secretChecks"])
    samples.append(("unit_health_last_run_timestamp_seconds", {}, int(now)))
    return samples


def escape(value):
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def render(samples, host):
    lines = []
    typed = set()
    for name, labels, value in sorted(samples, key=lambda s: s[0]):
        if name not in typed:
            lines.append(f"# TYPE {name} gauge")
            typed.add(name)
        pairs = ",".join(
            f'{key}="{escape(val)}"'
            for key, val in sorted({"host": host, **labels}.items())
        )
        lines.append(f"{name}{{{pairs}}} {value}")
    return "\n".join(lines) + "\n"


def main(argv):
    config_path, output = argv[1:]
    with open(config_path, encoding="utf-8") as handle:
        config = json.load(handle)
    os.environ.setdefault("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    host = config.get("host") or socket.gethostname()
    text = render(collect(config, time.time()), host)
    temporary = f"{output}.tmp"
    with open(temporary, "w", encoding="utf-8") as handle:
        handle.write(text)
    os.chmod(temporary, 0o644)
    os.replace(temporary, output)


if __name__ == "__main__":
    main(sys.argv)
