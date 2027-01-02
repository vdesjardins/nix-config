# Security events and attribution

A detection appears in the security Discord channel with host, event time,
and file and actor details when available.

## Sub-features

- `audit-event`: detections are grouped per rule and host, with bursts capped
  to fit Discord's message limit.
- `audit-actor`: a same-host companion record provides process and account.
- `audit-expiry`: expiry and late attribution produce no follow-up.

## How to get to it (user POV)

Receive the audit notification in the security channel. Use its **Logs**
link to reach the private audit data source in Grafana Explore.

## Driving it with the Grafana sandbox probe

Preconditions: Run the skill's Doctor. The probe seeds the private and public
tenants and uses a local mock webhook.

- Run `module-hosts-modules-linux-shared-grafana-check-audit-alert-probe`
  with the Launch and drive recipe. The probe submits synthetic records to
  VictoriaLogs ingestion and lets Grafana evaluate the provisioned rules.
- Require `PASS events cleared from Grafana` and the `PASS grouped audit
  events use the security webhook` line. That delivery assertion checks
  per-rule/host grouping, burst truncation under Discord's 2000-character
  limit, rendered actor fields, missing attribution, isolated records, and
  absence of a duplicate or recovery message on the security webhook.

## Gotchas

- The probe checks the notification payload, not a live Explore click or
  host-side audit collection. Report those paths as unverified.
- Do not supply real audit records as fixtures.
