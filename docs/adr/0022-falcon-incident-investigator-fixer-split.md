---
area: falcon
status: accepted
date: 2026-12-29
---

# Falcon incidents: unprivileged Investigator, owner-started Fixer

A critical Grafana alert calls a Dagu webhook, which records an incident bead and
runs a headless Investigator as an unprivileged `triage` user. The owner repairs
by starting a Fixer in `admin`'s Rex server. The split exists because the
Investigator reads logs that outsiders can influence, while `admin` has
passwordless sudo.

## Considered Options

- **One interactive agent in an `admin` Rex space** — convenient to take over,
  but an unattended agent reading untrusted logs would be root on falcon.
- **`admin` with `no_new_privs`** — only a speed bump: the agent can ask
  `admin`'s Rex server for an unrestricted pane.
- **A second Rex server for `triage`** — the owner could steer the investigation
  but not repair anything from it.
- **Dagu polling, or a small webhook service of our own** — Grafana already
  evaluates the rules (ADR 0012), and Dagu already provides authenticated
  webhooks, timeouts, queueing and run history.
- **Dagu as the only notifier** — one failure would silence every alert, so
  Grafana to Discord (ADR 0014) stays and Dagu only reports on investigations.

## Consequences

- A separate user is a boundary only while it cannot reach anything on falcon
  that changes state. Loopback and tailnet services without authentication (the
  ESPHome dashboard, the Dolt server) must be blocked for `triage`.
- Incident beads live in their own Dolt database with no git remote, because
  this repository and its beads remote are public.
- The Fixer reads Findings and a transcript that may carry injected
  instructions, so it is started on demand and supervised.
- Log excerpts the agents read are sent to the model provider.
- If Grafana, Dagu or falcon is down, no investigation runs; Healthchecks.io
  still reports the outage (ADR 0014).
