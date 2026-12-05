# Spotifyd startup and regression tests

The multimedia role enables this module. On Linux it also enables
`waitForNetwork`, which requires systemd-networkd (used by this repository's Linux
hosts). Before Spotifyd starts, the user unit waits up to 60 seconds for a managed
interface with routable IPv4. If that fails, the unit's existing restart policy
retries after 12 seconds. A user-level `network-online.target` cannot order this
service against the system manager's network target.

This avoids the observed boot failure where Spotifyd keeps running after its
mDNS initialization fails with `No such device`. It does not restart Spotifyd
on later network changes. Settings and cached authentication are left alone.
Disable the pre-start check with
`modules.shell.tools.spotifyd.waitForNetwork = false` on hosts using another
network manager.

## Automated checks

```sh
nix develop -c nix build .#checks.x86_64-linux.module-tests --no-link
```

The suite in `tests/default.nix` is automatically discovered by the flake and
included in the `module-tests` aggregate and `nix flake check` on Linux, including
`aarch64-linux`. It evaluates the actual `vince@v` Home Manager configuration and
variants with the module or wait disabled. It checks role wiring, unchanged
settings, the bounded readiness command, startup timeout, retry policy, and
removal of owned contributions when disabled. A failed assertion fails the
flake check and names the failed tests. See [the test guide](../../../../../../checks/README.md)
for the shared discovery convention.

`.github/workflows/test.yaml` runs the x86-64 Linux check after lint on every
push or pull request targeting `main`. The tests do not start services, access
credentials, or require network connectivity on the test runner.

Live readiness/mDNS probes and reboot testing remain manual. The configuration
assertions cannot prove that boot ordering or Spotify discovery works at runtime.
