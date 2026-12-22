# Pushing local builds to the binary cache

Seed `cache.kube-stack.org` with what this machine already built, so CI and
other hosts download it instead of rebuilding it.

```sh
nix run .#push-cache -- .#leaf-reader
nix run .#push-cache -- .#checks.x86_64-linux.module-tests
```

The command builds the installables, then copies every locally built path in
their build closure to `admin@falcon.cerberus-pollux.ts.net` over Tailscale.
Falcon substitutes public dependencies itself, and Harmonia signs paths when
serving them.

Each push roots its paths in `/home/admin/gcroots` on falcon as
`push-cache-<YYYYMMDD>-<store name>`. A push that has something to copy also
removes such roots older than 30 days. Other files there are not touched.

The `ssh` Home Manager module pins falcon's Tailscale host key, so apply the
user configuration (`make hm/apply`) before the first push from a machine.

`PUSH_CACHE_HOST` and `PUSH_CACHE_GCROOTS` override the destination.

## Unattended pushes: dedicated push key

The default key needs a YubiKey touch, which is not there when the pre-push hook
copies after a long build. A dedicated key avoids it and is managed as code:

- The private key lives in Passage at `hosts/falcon/push-cache/ssh-key`. The
  `push-cache-key` Home Manager module (enabled by the `security` role) installs
  it to `~/.ssh/push-cache_ed25519` on `make hm/apply`, so a reinstalled machine
  restores it with one YubiKey touch. A missing entry only warns.
- falcon accepts the public key in `hosts/modules/linux/shared/push-cache.pub`,
  restricted to `restrict,command="nix-daemon --stdio"`, through
  `users.users.admin.openssh.authorizedKeys`. Deploy it with `make falcon/apply`.

One-time setup, from any machine that holds your Passage identity:

```sh
push-cache-key-init --generate
```

It creates the key, stores it in Passage, installs it, and prints the public
key. Put that line in `push-cache.pub`, commit, and deploy falcon. Rotating means
deleting the Passage entry and the installed key, then running it again.

When `~/.ssh/push-cache_ed25519` exists (override with `PUSH_CACHE_KEY`),
push-cache uses it with `IdentitiesOnly`, no agent, and no shared connection, so
an existing ControlMaster opened with another key is never reused. Delete the
file to go back to the default key. Activation reinstalls it from Passage.

The key can run only the nix daemon, so push-cache cannot run the gcroots
script with it: no `push-cache-*` roots are written or pruned, and falcon's own
GC policy decides how long pushed paths stay. The key file is unencrypted: protect
it, and revoke it by emptying `push-cache.pub` and deploying falcon.

## Pre-push hook

On x86_64-linux, `git push` runs:

```sh
push-cache --best-effort .#checks.x86_64-linux.module-tests
```

This warms the cache with what CI builds. It builds the current checkout, not
the commits being pushed, so uncommitted changes are included.

The hook never blocks a push. If falcon does not answer within a few seconds,
it says so without building anything. A failed build or copy is a warning. A
reachable falcon still means waiting for the build and the copy, and the output
appears when the hook ends. To skip it once:

```sh
SKIP=push-cache git push
```

`nix develop` registers the hook for the current worktree, so enter the
development shell once in each worktree that should warm the cache. `jj git push`
does not run git hooks.
