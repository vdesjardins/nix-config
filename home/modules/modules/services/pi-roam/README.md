# Pi Roam on `v`

The `vince@v` Home Manager unit runs the restored VM instance at
`http://127.0.0.1:8800`. Use `systemctl --user` to manage it. Do not run
`pi-roam login --pi desktop` or `pi-roam start` on the host: those commands
can start a different instance outside the sandbox.

Sandboxing is independent of restoration. Set `sandbox.enable` to use it;
`sandbox.stateDirectoryName` selects a directory under `~/.local/state`
(default `pi-roam-sandbox`). For a fresh instance, create that directory
(0700) with empty `home` and `config` subdirectories before starting the unit.
On `vince@v`, the selected directory is the existing `pi-roam-restored`.
The guest's
`/var/lib/pi-roam` maps to the restored `home` only. This preserves guest
absolute paths for the restored projects and “This device” files without
mapping the desktop home. Vault keys, provider authorization and sign-ins
stay in the writable restored state, outside Git and the Nix store. Treat
any backup of this state as credential-bearing.

NixOS installs `/etc/pi/pi.json` as a regular root-owned file. The unit checks
its contents before starting. The policy denies Radius, port publication and
unreviewed plugin sources. The sandbox also keeps the host home, terminal Pi
state, and desktop Unix sockets out of Roam's mount namespace. Roam tools can
still access the restored tree and the read-only Nix store, and make outbound
network connections through slirp. Host loopback access from inside the
network namespace is disabled. This is not a network destination allowlist.

## Switching from the local trial

Check that `~/.config/systemd/user/pi-roam.service.d/90-restored-isolation.conf`
is the trial override. During the approved maintenance window, stop Roam,
move only that drop-in aside, reload the user manager, and switch Home Manager.
Don't move or copy the restored state. Verify that no trial override or
transient service is still active and that the managed service listens only on
`127.0.0.1` for ports 8800 and 1455. Verify the restored session, a “This device”
file, and one provider request. Terminal Pi should be unchanged.

An existing browser sign-in should survive the switch. If needed, the service
writes a single-use owner link at `$XDG_RUNTIME_DIR/pi-roam/login.txt` (0600)
on startup. Open it in a private local browser; never paste it into chat or a
logged command. Restarting the service creates a fresh link. The unit discards
both output streams so owner links do not enter the journal.

Provider sign-in is separate. OpenAI's callback uses port 1455, proxied from
host loopback into the sandbox. If another service holds 1455, resolve that
conflict before switching. Don't take down the rollback VM or change terminal
Pi to free the port. No real OAuth flow is part of build tests.

## Rollback

Stop the managed service and restore the prior Home Manager configuration. To
return to the trial isolated launcher, also restore the saved trial drop-in
before starting the service. To return to the **previous desktop state**
instead, leave that drop-in out and use the previous Home Manager configuration.
The original VM and old desktop data are separate and remain unchanged. Do not
remove the host policy while any Roam instance still depends on it.
