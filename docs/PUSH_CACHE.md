# Pushing local builds to the binary cache

```sh
nix run .#push-cache -- .#leaf-reader
nix run .#push-cache -- .#checks.x86_64-linux.module-tests
```

`push-cache` builds the installables, signs the locally built paths in their build
closure, then copies them using the dedicated `cache-upload` SSH account. Falcon
can substitute dependencies from its configured caches. Harmonia still signs
served paths with its own key; consumers need no trust changes. Falcon's GC
policy governs retention; the uploader does not create GC roots.

## Set up an uploader

Each builder has two keys, both backed up in Passage and restored by Home
Manager. Falcon gets only their public halves, declared in `uploaders` in
`hosts/modules/linux/shared/harmonia.nix`.

1. Set `modules.shell.tools.push-cache-key.signingKey.name` to a name unique to
   the builder, such as `cache-upload-v`, and apply Home Manager. Activation
   restores the signing key from Passage, or generates and stores one. A key
   already on disk is kept and backed up. Do not reuse the Harmonia serving key.

2. Run `push-cache-key-init --generate` once if Passage has no SSH upload key,
   and choose a non-empty passphrase.

3. Add the public halves to `uploaders`, then deploy Falcon with
   `make falcon/apply`:

   ```sh
   cat ~/.ssh/cache-upload_ed25519.pub
   nix key convert-secret-to-public < ~/.config/push-cache/signing-key
   ```

   To revoke a builder, remove its entry and deploy. Replace its Passage entries
   before adding it again; do not reuse a retired key. Keys are not rotated
   automatically.

4. On Linux, the shared automation agent requests a desktop unlock the first
   time a pre-push hook needs the SSH key. That Git push skips cache warming and
   is not retried. To unlock before a batch of work, run
   `automation-ssh unlock cache-upload`. The key stays loaded until reboot,
   agent restart, or removal. Ordinary SSH keeps its usual agent.

5. Smoke-test an installable whose paths are not already on Falcon, then verify
   another client can substitute the result. The builder's local Nix store must
   permit the caller to add signatures.

Override the destination hostname with `PUSH_CACHE_HOST` (the user stays
`cache-upload`), the SSH key path with `PUSH_CACHE_KEY`, or the signing key
path with `PUSH_CACHE_SIGNING_KEY`. There is no login-key fallback.

## Other software automation keys

Register each encrypted private key with
`modules.shell.tools.automation-ssh.identities.<name>.keyFile`. Give each
destination an SSH alias in your SSH configuration. For example:

```sshconfig
Host backups
    HostName backup.example.org
    User backup
    IdentityAgent ${XDG_RUNTIME_DIR}/automation-ssh-agent/agent.sock
    IdentityFile ~/.ssh/backups_ed25519
    IdentitiesOnly yes
```

A non-interactive job can check `automation-ssh ready backups` before doing
work and call `automation-ssh request backups` to queue a desktop unlock
without waiting. The hook never stores passphrases. Any process running as
your user can use the loaded keys; the agent is shared, not an isolation
boundary. With user lingering enabled, keys survive logout and lock, but
not reboot or agent restart.

## Pre-push hook

On x86_64-linux, `git push` runs:

```sh
push-cache --best-effort .#checks.x86_64-linux.module-tests
```

It builds the current checkout, so uncommitted changes are included. If the
keys are missing or Falcon does not respond, the hook warns and skips building.
A failed build, signing operation, or copy is also a warning, not a failed Git
push. A reachable Falcon with usable credentials still means waiting for the
build and copy. To skip it once, run `SKIP=push-cache git push`.

Run `automation-ssh status cache-upload` to see whether the key is loaded
and the last recorded upload success or failure.

A failure notification names the stage (`setup`, `build`, `closure`, `sign` or
`upload`) and the last error. The full output is in
`~/.local/state/push-cache/last-failure.log`; it stays after later successes.
Signing errors appear only in that log, as they can quote key material.

`setup: ... signing key not found` means the builder has no
`signingKey.name`, or its activation could not read or write Passage; run
`push-cache-signing-key-init` to see why.

Enter `nix develop` once in each worktree to register the hook. `jj git push`
does not run Git hooks.
