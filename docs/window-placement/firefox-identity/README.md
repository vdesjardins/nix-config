# Firefox window identity trial (nix-21b.2)

Run from the repository root on x86-64 Linux with KVM and a DRM render node.
The guest is disposable, has no network card and shares no host directory. It
needs about 8 GiB of free space for its disks while it runs.

```sh
d=$(mktemp -d)
f=./docs/window-placement/firefox-identity/guest.nix
nix develop -c nix build --impure -o "$d/vm" --expr \
  "import $f {flake = builtins.getFlake (toString ./.);}"
nix develop -c python3 -I "${f%guest.nix}run.py" "$d/vm" "$d/run"
```

## What was tested

Niri with two virtual outputs, the real daemon as a user service, the extension
and `add-url-to-window-title` installed by policy, no Marionette. Two windows on
one workspace, B left of A, unequal widths, identical active titles. Each window
is checked independently of the extension: a probe tab is opened in each
compositor window and the session file shows which marker tabs share it.

Passed: in-session restart from another workspace; orderly reboot; refusal
without movement for a stale saved value, a duplicated saved value, a missing
live value and a duplicated live value.

## Differences from the real desktop

- The extension is the Mozilla-signed `signed/0.1.0.xpi` on release Firefox
  with signature checking left on.
- `add-url-to-window-title` is 2.2.2resigned1. Firefox rejects the 2.2.1 file
  pinned by the Firefox module (`ERROR_CORRUPT_FILE`), probably for its old
  SHA-1-only signature.
- The daemon unit is written in the guest, with `KillMode=process` so that
  restored applications survive a daemon restart.
