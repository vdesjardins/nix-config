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
