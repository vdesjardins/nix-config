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
