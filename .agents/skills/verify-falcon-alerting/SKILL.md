---
name: verify-falcon-alerting
description: Use when verifying Falcon's Grafana alert evaluation, audit attribution, Discord delivery, gap recovery, or webhook provisioning without deploying.
---

# Verify Falcon alerting

Use the [feature map](features/README.md) to select a journey. The user
surface is Grafana Alerting and the Discord channel. The harness runs the
pinned Grafana and, for audit queries, VictoriaLogs against the generated
provisioning. Discord and Passage are replaced only at their external
boundaries. See [Falcon](../falcon/SKILL.md) for deployment constraints.

## Doctor

From the repository root, require `nix config show sandbox` to print `true`.
Run on the local Linux builder, not a remote builder or a live Grafana
instance. Stop if sandboxing cannot be confirmed. Do not run the probe
scripts directly: they use fixed loopback ports and test credentials.

## Launch and drive

Pick the exact check key from the feature recipe. The command below drives
the audit-event journey; substitute the mapped key for another journey.
Use a Bash shell from the repository root.

```bash
check=module-hosts-modules-linux-shared-grafana-check-audit-alert-probe
evidence=$(mktemp -d "${TMPDIR:-/tmp}/falcon-alert-proof.XXXXXXXX")
printf '%s\n' "$evidence"
drv=$(nix eval --raw "path:$PWD#checks.x86_64-linux.${check}.drvPath") || exit 1
printf '%s\n' "$check" "$drv" >"$evidence/target.txt"
out=$(nix-store -q --outputs "$drv") || exit 1
mode=()
if [[ -e "$out" ]]; then mode+=(--rebuild); fi
status=0
(
  set -o pipefail
  nix develop -c nix build --builders "" "${mode[@]}" --no-link -L \
    "${drv}^out" 2>&1 | tee "$evidence/run.log"
) || status=$?
printf '%s\n' "$status" >"$evidence/exit-status"
test "$status" -eq 0
```

If a cold build substitutes the check output and logs no probe assertions,
repeat the recipe: the now-local output forces a rebuild.

The sandbox is the disposable instance. The audit probe waits for the real
receiver to become active before injecting detections; HTTP health alone is
not readiness. The operations probe makes authenticated calls after startup.
The activation probe is a short-lived process and needs no server.

## Evidence

Keep the check key, derivation, exit status, and expected `PASS` lines from
the feature recipe. Require all of them: a cached output or health response
alone is not proof of delivery. The probes exercise rule evaluation and
outbound POSTs to a loopback receiver, not merely generated JSON. On failure,
report the failed assertion and sanitized diagnostics, not raw audit data.
Do not fetch live credentials, send test messages to Discord, or activate a
configuration for this verification.

The sandbox seeds synthetic records, uses empty Grafana state, and shortens
probe timers. It does not prove live auditd/Alloy collection, existing Grafana
state, production timing, Passage access, or Discord delivery.

## Cleanup

The probe traps clean up the processes they started and the sandbox tears
down their state on exit or interruption. Do not kill processes by name.
The evidence directory is outside the sandbox; confirm `target.txt`,
`run.log`, and `exit-status` still exist after the build exits.
