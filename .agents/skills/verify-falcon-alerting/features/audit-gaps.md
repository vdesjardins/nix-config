# Audit log gap and recovery

Missing audit logs are operational alerts; the alert resolves once audit
records resume.

## Sub-features

- `gap-fire`: a silent host alerts on the operations route.
- `gap-recover`: resumed audit records cause an operations recovery.

## How to get to it (user POV)

Look for the silent-host rule in Grafana Alerting and its firing/recovery
messages in the operations Discord channel.

## Driving it with the Grafana sandbox probe

Preconditions: Run the skill's Doctor. The probe seeds a healthy host and
leaves a second host silent.

- Run `module-hosts-modules-linux-shared-grafana-check-audit-alert-probe`
  with Launch and drive. Require `PASS silent-host-alpha is normal` and
  `PASS silent-host-silent fires`.
- The probe resumes ingestion for the silent host. Require the final
  `PASS seven distinct events use the security webhook` line; its
  assertion also checks two operations deliveries and a resolved gap.

## Gotchas

- This journey verifies missing logs, not stopping the live audit daemon or
  evaluating its systemd metrics. Never stop auditd as part of this probe.
