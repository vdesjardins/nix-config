# Switchblade Picker

Shared loopback helper (`packages/switchblade-picker-helper`) and generic Blood
WebAssembly plugin (`packages/switchblade-picker-plugin`, `schema = 2`) for
dynamic pickers on Switchblade (`v0.1.39`), where plugins cannot execute local
programs directly.

## Non-obvious constraints

- **Regular-file install & ownership marker**: Switchblade ignores symlinked
  files and directories under `~/.config/switchblade/extensions/<slug>/`, so
  activation copies `switchblade.toml` and `plugin.wasm` as regular files and
  marks the directory with `.switchblade-picker-managed`. Non-empty unmanaged
  directories and unrelated secret stores are refused rather than overwritten.
- **Secret-store provisioning & proxy bypass**: Switchblade `v0.1.39` reads
  plugin secrets from `~/.local/share/switchblade/plugin-<slug>.secrets` (mode
  `0600`, lowercase hex-encoded CBOR). Activation generates a per-user 256-bit
  token in `~/.local/share/switchblade-picker/token` (`0600`) and writes the
  matching managed Switchblade secret store so the host injects
  `Authorization: Bearer <token>`. The Switchblade user service sets
  `NO_PROXY=127.0.0.1,localhost,::1` so curl never sends loopback plugin
  requests through `http_proxy`/`ALL_PROXY`.
- **Lazy activation & persisted handles**: `switchblade-picker.socket` listens
  on `127.0.0.1:<port>` and activates `switchblade-picker.service` on the first
  HTTP query. Each returned item is given a safe ASCII handle (`i0`, `i1`, …)
  mapped back to the original provider ID in a private `0600` snapshot
  (`~/.local/share/switchblade-picker/state.json`) so selections still work if
  the helper exits after `idleTimeout` while the picker stays open.
- **Cleanup on disable**: When `pickers` becomes empty while enabled, activation
  runs `uninstall-plugin` to remove the managed extension and secret store. If
  the entire module is disabled, remove `~/.config/switchblade/extensions/<slug>`
  and `~/.local/share/switchblade/plugin-<slug>.secrets` manually (an inactive
  module emits no activation hooks to preserve module independence).
