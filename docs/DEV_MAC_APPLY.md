# Apply dev-mac

## From v over Tailscale

Use the existing `dev-mac` OpenSSH alias for the Mac's admin account. Keep its
Tailscale DNS name and SSH identity settings in your local SSH configuration.
Verify and enroll the Mac's SSH host key out of band before the first connection;
the targets require a known host key. Use the existing hardware-backed key via
the SSH agent. The Mac needs only its public key; never copy the private key or
forward the agent. Keep Remote Login and tailnet access restricted to the
approved source and account.

On v the managed SSH config already sets `ControlMaster auto` and
`ControlPersist 5m`. Ensure the configured `ControlPath` has a private parent
directory. `ssh -O check dev-mac` checks for a live master; if needed,
`ssh -MNf dev-mac` opens one (touch the key once). The source copy and remote
command can then reuse it. Close it with `ssh -O exit dev-mac` when finished.
The Mac needs `nix`, `nix-store`, `make`, and `nvd` on its noninteractive SSH PATH.

```sh
nix develop -c make dev-mac/generate       # build only
nix develop -c make dev-mac/generate-diff  # build and compare to active system
# Only after the owner approves the reviewed change, from an interactive terminal:
nix develop -c make dev-mac/apply
```

The targets copy the Git flake source selected by Nix (including tracked
working-tree edits, not untracked files), then build the locked Darwin system
on the Mac as the SSH user. Commit new source files before deploying them, and
never put credentials in the flake tree. Each remote run has a temporary build
link. `apply` builds and diffs before running `darwin-rebuild switch --sudo` on
the Mac. Sudo uses the normal remote admin policy and can prompt on the SSH TTY;
no passwordless sudo or root SSH is required. Do not run concurrent applies or
change the reviewed source between review and apply.

Native builds on the Mac avoid configuring a Darwin builder or trusting v as a
build client. A binary cache can substitute Darwin outputs when they exist, but
Harmonia (`nix-yxt`) is not a prerequisite and cannot build missing outputs.

### Home Manager only

To deploy `homeConfigurations."<user>@dev-mac"` without touching the
nix-darwin system, where `<user>` is the SSH user on the Mac:

```sh
nix develop -c make dev-mac/hm-generate       # build only
nix develop -c make dev-mac/hm-generate-diff  # build and compare to active generation
# Only after the owner approves the reviewed change:
nix develop -c make dev-mac/hm-apply          # diff, then activate
```

The source copy and host checks are the same as above. Activation needs neither
sudo nor a TTY. On dev-mac itself these run the local `hm/*` targets. To roll
back, run `home-manager generations` on the Mac and execute `activate` from the
previous generation's store path.

## From a fresh clone on the Mac

These steps assume Nix, nix-darwin, Homebrew, and `nvd` are already installed and
`uname --nodename` reports `dev-mac`. Run as the configured primary user.

```sh
git clone https://github.com/vdesjardins/nix-config.git
cd nix-config
# Check out the revision you intend to apply.
make host/generate-diff
make hm/generate
# Only after owner approval:
make host/apply
make hm/apply
```

On dev-mac itself, `make dev-mac/generate`, `make dev-mac/generate-diff`, and
`make dev-mac/apply` delegate to the corresponding local `host/*` targets. The
remote flow also uses these targets. Home Manager remains a separate operation
with its own `dev-mac/hm-*` targets.

## Passage (only if activation needs it)

Provision a separate clone of the **private Passage store** on the Mac, outside
this repo. Use the activation user's store and identities (root's for system
activation, the primary user's for Home Manager). Give that user only the
required recipients/entries and a locally usable identity; do not rely on a
forwarded agent or on v's home directory. Keep the identity and checkout private.
After editing an entry, push from the authoring store and run
`git -C "$PASSAGE_DIR" pull --ff-only` in the target store as its owner, using the
actual store path. Before applying, verify that the activation user can read the
required entry with `passage show <entry> >/dev/null` in that user's environment.
Do not put identities, entry contents, or private store URLs in commands shared
with others, in the Nix store, or in the flake source.

## Power management

`dev-mac` configures AC power (`pmset -c`) during system activation so the
machine stays awake and reachable over Tailscale and SSH while plugged in
(`sleep 0`, `displaysleep 10`, `womp 1`, `tcpkeepalive 1`, `powernap 1`).
Battery power (`-b`) is left untouched so it can sleep normally, and
`disablesleep` is intentionally not used.

Because `dev-mac` is a MacBook Pro, closing the lid on AC still puts it to
sleep unless an external display is connected (clamshell mode) or an active
`caffeinate` assertion is held. After applying, verify the live settings with
`pmset -g` and `pmset -g custom`. If `pmset -g` still reports
`SleepDisabled 1` from an earlier manual override, run
`sudo pmset -a disablesleep 0` to restore normal battery sleep.

## Roll back

Before applying, record the current generation on the Mac with
`darwin-rebuild --list-generations`. Keep the previous generation (do not prune
it). With owner approval, if the switch fails or causes a regression, use a Mac
terminal or `ssh -t dev-mac` and run:

```sh
darwin-rebuild switch --sudo --switch-generation <previous-generation>
```

Use the local console if SSH stops working. Verify the running generation and
check the affected services afterward. System rollback does not undo separate
Home Manager activation, Homebrew changes, secret rotations, or application data
changes; recover those independently if needed.
