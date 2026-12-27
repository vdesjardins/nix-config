# Falcon alerting verification map

Use the [sandbox workflow](../SKILL.md) for each feature. Start each check
with fresh sandbox state; do not reuse live Grafana, audit data, Discord, or
Passage. Report any unexercised user path separately.

- [Security events and attribution](audit-events.md)
- [Audit log gap and recovery](audit-gaps.md)
- [Operational Discord notifications](operations.md)
- [Webhook provisioning and rotation](webhooks.md)

Match proof to the feature: identify the action the probe drove, the
observed result and the destination. Do not treat a configuration build as
runtime evidence.
