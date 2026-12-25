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

1. On the builder, run `push-cache-key-init --generate` and choose a non-empty
   passphrase. The initializer stores the encrypted SSH key in Passage and
   prints the public key. Home Manager can restore the encrypted key from
   Passage on another builder. On Linux, after applying Home Manager, run
   `push-cache-key-init --unlock` once to unlock the key for eight hours.
   The dedicated agent is shared by all your worktrees; ordinary SSH keeps
   using your usual agent. Without the Home Manager service, you can load
   the key into any OpenSSH agent with `ssh-add -t 8h ~/.ssh/cache-upload_ed25519`.

2. On the builder, generate a separate Nix signing key. The upload tool needs
   a caller-owned runtime key file with mode `0600`; keep it on encrypted
   storage and back it up only in an approved secret store. Do not reuse the
   Harmonia serving key. Use a distinct key name per builder.

   ```sh
   (
     umask 077
     mkdir -p ~/.config/push-cache
     set -C
     nix key generate-secret --key-name cache-upload-builder \
       > ~/.config/push-cache/signing-key
   )
   nix key convert-secret-to-public < ~/.config/push-cache/signing-key
   ```

3. On Falcon, install **only the public keys**: the SSH public key in
   `/etc/ssh/cache-upload.keys` (prefix the entry with `restrict`), and the
   Nix public key in `/etc/nix/cache-upload.conf` as
   `extra-trusted-public-keys = <public signing key>`. Both files should be
   root-owned and mode `0644`. Deploy the host configuration and restart
   `nix-daemon.service` after subsequent trust-file changes. Remove keys from
   these files to revoke them; replace the corresponding builder credentials
   and Passage entry when rotating. Do not reuse a retired upload key.

4. Apply the builder's SSH configuration so it knows Falcon's pinned host
   key. Smoke-test an installable whose paths are not already on Falcon,
   then verify another client can substitute the result. The builder's local
   Nix store must permit the caller to add signatures.

Override the destination hostname with `PUSH_CACHE_HOST` (the user stays
`cache-upload`), the SSH key path with `PUSH_CACHE_KEY`, or the signing key
path with `PUSH_CACHE_SIGNING_KEY`. There is no login-key fallback.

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

Enter `nix develop` once in each worktree to register the hook. `jj git push`
does not run Git hooks.
