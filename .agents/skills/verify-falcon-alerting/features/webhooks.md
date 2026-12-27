# Webhook provisioning and rotation

The two contact points read independent runtime files. A failed Passage
lookup preserves an existing webhook or creates a non-delivering placeholder.

## Sub-features

- `secret-provision`: activation copies separate secrets with mode 0400.
- `secret-rotate`: changed values replace the file; unchanged values do not.
- `secret-fallback`: a missing entry does not erase an existing value.

## How to get to it (user POV)

Owners provision the webhook in Passage, then deploy with approval.
Grafana Alerting lists the contact points without showing their URLs.

## Driving it with the Grafana activation probe

Preconditions: Run the skill's Doctor. The probe substitutes Passage and
ownership commands and uses temporary runtime paths.

- Run `module-hosts-modules-linux-shared-grafana-check-activation-probe`
  with Launch and drive. Require `PASS unchanged-secret-is-not-rewritten`,
  `PASS rotation-rewrites`, `PASS missing-entry-keeps-existing-webhook`,
  `PASS audit-provisions-separate-webhook`, and `PASS audit-mode-is-0400`.
- For Grafana startup with the placeholder and API redaction, also run
  the [operational notification journey](operations.md). Require
  `PASS grafana-starts-with-placeholder` and
  `PASS contact-point-api-redacts-url`.

## Gotchas

- The activation probe does not verify actual file ownership, systemd
  restart-on-rotation, or access to the owner’s Passage store.
