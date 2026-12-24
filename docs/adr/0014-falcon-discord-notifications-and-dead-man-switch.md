---
area: falcon
status: accepted
date: 2026-12-23
---

# Falcon Discord notifications via $__file{} and Healthchecks.io dead-man switch

Grafana sends alerts to Discord through a `passage`-provisioned `$__file{}`
webhook URL with mention neutralization (`reReplaceAll "@" "@\u200b"`), while
an outbound systemd timer (`modules.externalHeartbeat`) pings Healthchecks.io
every minute for `falcon-host` and `falcon-grafana` liveness. Keeping alert
delivery for host/Grafana outages in Healthchecks.io ensures notifications still
fire when Falcon loses power, internet, DNS, or Grafana itself, reusing the
service already backing backup DAG pings.

## Considered Options

- **Inlining the Discord webhook URL in Nix or failing activation when missing**
  — inlining leaks the secret into the Nix store, while leaving a `$__file{}`
  target missing causes Grafana provisioning to fail and stops the service.
- **Self-hosting an external uptime monitor** — adds another host to operate
  when Healthchecks.io's free tier and Discord integration already cover both
  dead-man checks.

## Consequences

- **Safe missing-secret fallback and rotation**: activation writes
  `https://webhook-not-provisioned.invalid/` when the `passage` entry is absent
  so Grafana still starts (logging delivery errors visibly in Contact points),
  and `grafana-discord-webhook.path` runs `try-restart grafana` on rotation
  because Grafana only reads `$__file{}` during provisioning.
- **Template constraints**: Grafana's Discord integration cannot set
  `allowed_mentions`, so every label/annotation/value must pass through the
  zero-width-space `@` neutralizer; `$` must stay out of `discord.tmpl` because
  Grafana expands it during provisioning.
- **Watchdog and blind spots**: `grafana: watchdog` (always-true, `severity=info`
  muted) advances `grafana_alerting_rule_evaluations_total` even with no other
  rules; outbound pings cannot detect tailnet-only loss or inbound LAN/ingress
  reachability.
