---
area: desktop
status: accepted
date: 2027-01-02
---

# Shared loopback picker helper and generic Blood plugin for Switchblade

Switchblade `schema = 2` WebAssembly plugins cannot execute local programs or
use Unix sockets, and Switchblade ignores symlinked extension manifests and
WASM binaries. Rather than building a separate helper/plugin pair per picker
or relaxing the plugin sandbox, one Home Manager module
(`modules.desktop.extensions.switchblade-picker`) owns a shared socket-activated
Rust loopback helper (`packages/switchblade-picker-helper`) and one generic
Blood plugin (`packages/switchblade-picker-plugin`) that serves all provider
pickers registered through `pickers.<name>`.

## Considered Options

- **One helper and plugin per picker** — duplicates HTTP auth, process
  supervision, socket activation, Blood build wiring, and secret provisioning
  across every rofi-migration story (`nix-pndf.9`–`.16`).
- **Schema-1 manifests or generated script commands** — schema-1 manifests are
  also ignored when symlinked and cannot render dynamic lists; generated
  per-item scripts require manual reloads and pollute Root search.
- **Accept arbitrary command arguments from the plugin** — turns a leaked
  loopback bearer token into arbitrary command execution. The helper instead
  maps each listed item to a safe ASCII handle (`i0`, `i1`, …) in a `0600`
  snapshot and only executes `runCommand` (argv, no shell) for handles returned
  by that picker's most recent `listCommand`.

## Consequences

- **Strict allowlist boundary**: downstream picker providers (`nix-pndf.9`–`.16`)
  must model choices as `listCommand` JSON items + argv `runCommand` without
  free-form shell execution. Workflows needing arbitrary free-text execution
  (such as `nix-pndf.15`) must decide separately rather than weakening the
  helper's listed-ID-only invariant.
- **Activation-time regular-file and secret provisioning**: activation copies
  `switchblade.toml` and `plugin.wasm` as regular files into a marker-guarded
  extension directory and writes a matching `0600` CBOR secret store so
  Switchblade injects `Authorization: Bearer <token>` before socket activation.
  The Switchblade user service sets `NO_PROXY=127.0.0.1,localhost,::1` so curl
  never forwards loopback tokens to an HTTP proxy.
- **Version coupling**: `packages/switchblade-picker-plugin` pins Switchblade's
  SDK source and Blood toolchain; a module test asserts its `switchbladeVersion`
  matches `packages/switchblade` so updates fail fast on drift.
