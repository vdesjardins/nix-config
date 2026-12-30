import json
import subprocess
import unittest
from unittest import mock

import unit_health

CONFIG = {
    "host": "test-host",
    "criticalUnits": {"system": [], "user": ["spotifyd.service", "gone.service"]},
    "userTimers": {"backup.timer": 100, "never.timer": 100},
    "spotifyConnectUnits": [],
    "secretChecks": {},
}


def fake_run(states, failed=()):
    def run(args, env=None):
        if "list-units" in args:
            if "--user" not in args:
                return ""
            return "".join(f"{unit} loaded failed failed x\n" for unit in failed)
        units = [arg for arg in args[args.index("show") + 1 :] if arg[0] != "-"]
        if units == ["*.service"]:
            units = [u for u in states if u.endswith(".service")]
        return "\n\n".join(
            "\n".join(
                [f"Id={unit}"] + [f"{k}={v}" for k, v in states.get(unit, {}).items()]
            )
            for unit in units
        )

    return run


def values(samples, name):
    return {s[1].get("unit"): s[2] for s in samples if s[0] == name}


class CollectTest(unittest.TestCase):
    def collect(self, states, failed=(), now=1000):
        with mock.patch.object(unit_health, "run", fake_run(states, failed)):
            return unit_health.collect(CONFIG, now)

    def test_critical_units_that_are_stopped_or_missing_are_down(self):
        samples = self.collect({"spotifyd.service": {"ActiveState": "inactive"}})
        self.assertEqual(
            values(samples, "unit_health_active"),
            {"spotifyd.service": 0, "gone.service": 0},
        )

    def test_failed_critical_units_are_not_reported_twice(self):
        samples = self.collect({}, failed=["spotifyd.service", "other.service"])
        self.assertEqual(values(samples, "unit_health_failed"), {"other.service": 1})

    def test_timer_age(self):
        samples = self.collect(
            {
                "backup.timer": {
                    "ActiveState": "active",
                    "LastTriggerUSec": "@950",
                    "ActiveEnterTimestamp": "@1",
                },
                "never.timer": {
                    "ActiveState": "active",
                    "LastTriggerUSec": "",
                    "ActiveEnterTimestamp": "@800",
                },
            }
        )
        self.assertEqual(
            values(samples, "unit_health_timer_overdue"),
            {"backup.timer": 0, "never.timer": 1},
        )

    def test_unreachable_user_manager_is_reported(self):
        def run(args, env=None):
            if "--user" in args:
                raise subprocess.CalledProcessError(1, args)
            return ""

        with mock.patch.object(unit_health, "run", run):
            samples = unit_health.collect(CONFIG, 1000)
        self.assertIn(
            (
                "unit_health_check_ok",
                {"check": "user-manager", "service": "user-manager"},
                0,
            ),
            samples,
        )


class SecretTest(unittest.TestCase):
    CHECKS = {"backups": {"identityFile": "/id", "entries": ["a", "b"]}}

    def test_one_unreadable_entry_fails_the_check_without_leaking_output(self):
        def run(args, env=None):
            self.assertEqual(env["PASSAGE_IDENTITIES_FILE"], "/id")
            if args[-1] == "b":
                raise subprocess.CalledProcessError(1, args, output="s3cret")
            return "s3cret"

        with (
            mock.patch.object(unit_health, "run", run),
            mock.patch("sys.stderr") as stderr,
        ):
            samples = unit_health.secret_samples(self.CHECKS)
        self.assertEqual(samples[0][2], 0)
        self.assertNotIn("s3cret", json.dumps(samples) + str(stderr.mock_calls))


class RenderTest(unittest.TestCase):
    def test_unit_names_are_escaped(self):
        text = unit_health.render(
            [("unit_health_restarts", {"unit": "app-a\\x2db.service"}, 2)], "h"
        )
        self.assertIn('unit="app-a\\\\x2db.service"', text)
        self.assertEqual(text.count("# TYPE"), 1)


if __name__ == "__main__":
    unittest.main()
