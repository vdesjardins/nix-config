---
area: desktop
status: accepted
date: 2026-12-23
---

# Firefox session-restore daemon process isolation and resigned extensions

The desktop session-restore user daemon runs with `KillMode=process`, and
Firefox window-identity restoration pairs our Mozilla-signed
`desktop-session-restore-firefox-extension` XPI with the resigned
`add-url-to-window-title` 2.2.2resigned1 release rather than the legacy 2.2.1
build.

## Considered Options

- **Default systemd `KillMode=control-group`** — restarting the session-restore
  daemon kills every restored GUI application (including Firefox) in its cgroup.
- **Keeping `add-url-to-window-title` 2.2.1 or disabling signature checks** —
  release Firefox rejects 2.2.1 with `ERROR_CORRUPT_FILE` due to its old
  SHA-1-only signature, and disabling signature verification weakens release
  Firefox security.

## Consequences

- Restored applications survive daemon restarts cleanly.
- Custom extension updates must be signed via unlisted AMO (`web-ext sign`) and
  bundled as `signed/<version>.xpi` with monotonically unique AMO version
  numbers.
