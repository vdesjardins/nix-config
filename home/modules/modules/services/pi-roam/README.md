# Pi Roam on `v`

The `vince@v` Home Manager unit runs the pinned Roam package as the named Pi
`desktop`. Its HTTP listener is `http://127.0.0.1:8800`; the prototype uses
8799. There is no Serve, Funnel, firewall opening or callback proxy. Use
systemd to start, stop or restart it; `pi-roam start`, `restart` and `login`
can start a separate background process when the service is down.

NixOS installs `/etc/pi/pi.json` as a regular root-owned file, not a store
symlink (which upstream rejects). The unit refuses to start without the
expected contents. The policy applies to **all Roam instances on `v`** on
next start, not just `desktop`: it disables `pi.radius`, `pi.ports`, owner
plugin folders and all owner-provided sources. There are no admin sources.
This policy is not an OS sandbox and does not prevent an agent from launching
arbitrary tools or making network connections. Terminal Pi uses
`~/.pi/agent`, not Roam's device policy or data. The prototype VM has its own
`/etc` and is unaffected. Before switching the system, check for manually
managed instances (`pi-roam list --json` for each relevant account if the
CLI is available, including custom `--dir` deployments) and get approval
for any interruption or loss of plugins on next start.

Roam uses `pi/server/desktop` under XDG config and `pi/pis/desktop` under
XDG data, state and cache. Sign-ins, provider credentials, vault keys and
user data stay writable under the account, outside Nix. Do not copy terminal
Pi credentials, enroll the instance in a backup, or restore VM state as
part of this rollout. Treat any future data backup as credential-bearing.

## Approval and first sign-in

Roam tools have Vince's desktop UID and can read or modify anything it can.
A read-only metadata review on `v` confirmed owner access to terminal Pi
`auth.json`, SSH/GnuPG/Passage material, AWS and Kubernetes configuration,
GitHub CLI configuration, Firefox profile and keyring directories, rclone
configuration, project and Documents trees, and Google Drive paths. It also
found an accessible SSH agent socket, user D-Bus and rootless Docker socket.
Group access includes `wheel`, `input` and `dialout`. This review did not read
secret values or establish whether agents, keyrings, credentials or escalated
sessions were unlocked. Before activation, review active sockets, user-manager
environment (names only), cached logins, mounted/synced files, and the scope
of credentials and reachable services. Confirm this access is acceptable or
keep the service off and revisit the account boundary. Don't issue invites
or treat a restricted Roam role as an OS permission boundary.

After explicit approval, apply the system policy before the Home Manager
switch. Check `systemctl --user is-active pi-roam.service`,
`pi-roam status --pi desktop` and `ss -ltn 'sport = :8800'`. Confirm no
non-loopback listener. Only while the service is running, run
`pi-roam login --pi desktop --link` in a private local terminal. Paste the
single-use owner URL directly into a local browser, not a shell command,
recorded terminal, chat or log. Both service output streams are discarded
because foreground startup prints an owner link; systemd status and Roam's
read-only `status` and `config` commands are the first diagnostic steps.
Verify that the browser signs in, no owner link was shipped to the journal
or Loki, and the existing `pi` still launches with its own settings and auth.

Provider OAuth is separate from Roam sign-in. Start it in Roam with a browser
running on `v`: for example, OpenAI Codex redirects to
`http://localhost:1455/auth/callback` and Roam starts the temporary listener
on the same host. Check port 1455 before the flow and verify the callback bind
is loopback-only and disappears after the flow. If the VM proxy or terminal
Pi/Codex already owns the port, defer sign-in; do not stop the VM or change
its proxy in this rollout. Use a provider's manual fallback only if Roam
actually offers it. Verify one provider request in Roam and check that
terminal Pi's auth was unaffected. No real OAuth flow is part of build tests.

## Rollback

Stop the user unit first, disable `modules.services.pi-roam.enable` for
`vince@v` and switch Home Manager back with approval. Leave runtime data
intact. If rolling back the host policy too, do so only after stopping Roam
and reviewing other instances: removing the policy can re-admit relay, port
publication and plugins on their next start. Revoke affected sign-ins and
provider tokens separately if rolling back because of suspected exposure.
