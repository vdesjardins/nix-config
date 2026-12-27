# Operational Discord notifications

Operational alerts are grouped, repeat according to policy, and resolve.

## Sub-features

- `ops-group`: related alerts share a Discord notification.
- `ops-resolve`: a recovered alert sends a resolved message.
- `ops-mute`: a silence and the info mute route prevent delivery.

## How to get to it (user POV)

Open Grafana Alerting to view rules and silences. Watch the operations
Discord channel for firing and recovery messages.

## Driving it with the Grafana notification probe

Preconditions: Run the skill's Doctor. The probe creates fresh rules and a
silence through the Grafana HTTP API.

- Run `module-hosts-modules-linux-shared-grafana-check-notification-probe`
  with Launch and drive. Require `PASS two-groups-notified-once-each`,
  `PASS resolved-not-resent`, `PASS warning-repeats-bounded`, and
  `PASS silence-and-info-send-nothing`.
- Retain the probe log with the mock Discord message and mention/redaction
  assertions. The captured URLs and credential fixtures are synthetic.

## Gotchas

- The probe scales notification timers. Do not infer production latency.
- This verifies HTTP provisioning and notifier behavior, not browser
  interaction with Grafana Alerting.
