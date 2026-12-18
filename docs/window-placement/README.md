# Two-output placement fixture (nix-i9j.1)

These are **before** captures, not restore results. Both guests booted from
`guest.nix` using the repository lock at `11e052d9e55cf532b258a0d9120d8917b83bd98a`:
Nixpkgs `a349d4b3ce421fa2a68b233bf13609665ebf0884`, Linux 6.18.67, QEMU
11.1.2, Niri 26.04 or Hyprland 0.57.2, Firefox 162.0. This is a minimal NixOS
seat, not the user's Home Manager desktop. No placement rules, restore helper,
or browser autostart were added. Niri uses virgl with EGL headless (requires
an accessible DRM render node); without GL its IPC worked but reported **zero
outputs**. Hyprland used plain virtio-vga. Neither requires a host display.

## Boot and reset

From the repository root on x86-64 Linux with KVM, run one guest at a time:

```sh
c=niri # or hyprland
d=$(mktemp -d)
nix develop -c nix build --impure -f docs/window-placement/guest.nix \
  --arg nixpkgs '(builtins.getFlake (toString ./.)).inputs.nixpkgs' \
  --argstr desktop "$c" -o "$d/vm"
mkdir "$d/tmp"
(cd "$d" && env -i PATH="$PATH" HOME="$d" TMPDIR="$d/tmp" USE_TMPDIR=1 \
  NIX_DISK_IMAGE="$d/root.qcow2" "$d/vm/bin/run-placement-$c-vm")
```

The terminal is the VM serial console. Wait for `placement-niri login:` or
`placement-hyprland login:`; log in as `tester` with password `fixture`. Greetd
starts the compositor on tty1. There is no NIC, forwarded socket, host profile,
or shared directory; the Nix store is a separate generated disk image. **Reset
point:** the built VM with a nonexistent root disk. Keep the VM build, use a
fresh private directory and root disk, then replay the setup below for each
arm. Reusing the same root disk is a guest reboot, *not* a reset. A disk-only
copy of the running desktop does not preserve its live compositor layout.

## Populate (serial console inside the guest only)

```sh
export WAYLAND_DISPLAY=wayland-1 MOZ_ENABLE_WAYLAND=1
mkdir -p ~/profile ~/baseline
printf '%s\n' 'user_pref("browser.startup.page",3);' > ~/profile/user.js
pages=file:///etc/placement
ff(){ firefox -profile ~/profile "$@"; }
tab(){ ff -new-tab "$pages/$1.html"; sleep 1; }
win(){ ff -new-window "$pages/${1}2.html"; sleep 1; tab "$1"; }
first(){ ff "$pages/A2.html" >~/firefox.log 2>&1 & }
```

On **Niri**:

```sh
export NIRI_SOCKET=$(echo "$XDG_RUNTIME_DIR"/niri*.sock)
a(){ niri msg action "$@"; }
niri msg outputs
a focus-monitor Virtual-1; a set-workspace-name W1
first # wait for A2 to map before continuing
tab A; a set-column-width 55%; win B; a set-column-width 38%
a focus-workspace-down; a set-workspace-name W2; win C
foot --title=Control &
a focus-monitor Virtual-2; a set-workspace-name W3; win D
a focus-monitor Virtual-1; a focus-workspace W1
for n in windows workspaces outputs; do niri msg -j "$n" > "baseline/$n.json"; done
grim -o Virtual-1 baseline/W1.png
a focus-workspace W2; sleep 1; grim -o Virtual-1 baseline/W2.png
grim -o Virtual-2 baseline/W3.png; a focus-workspace W1
```

On **Hyprland** (Lua dispatch; W1/W2/W3 are workspace numbers **1/3/2**):

```sh
h(){ hyprctl -i 0 "$@"; }
focus(){ h dispatch "hl.dsp.focus({$1})"; }
h monitors
focus 'monitor="Virtual-1"'; focus 'workspace=1'
first # wait for A2 to map before continuing
tab A; win B; focus 'workspace=3'; win C
foot --title=Control &
focus 'monitor="Virtual-2"'; focus 'workspace=2'; win D
focus 'workspace=1'; h dispatch 'hl.dsp.window.resize({x=100,y=0,relative=true})'
for n in clients workspaces monitors; do h -j "$n" > "baseline/$n.json"; done
grim -o Virtual-1 baseline/W1.png
focus 'workspace=3'; sleep 1; grim -o Virtual-1 baseline/W2.png
grim -o Virtual-2 baseline/W3.png; focus 'workspace=1'
```

## Observed baseline

Raw IPC and per-workspace screenshots: [Niri](niri/baseline/) and
[Hyprland](hyprland/baseline/). Compare by marker and connector, not PID or
window ID. `Virtual-1` was 1280×800 at scale 1; `Virtual-2` was 5120×2160
at scale 2.75 (Niri) or 2 (Hyprland). Both had W1 and W3 visible; W1 was
focused. Check actual output modes: the second head did not select 1280×800.

| Window | Output / workspace | Niri tile width | Hyprland tile width |
| --- | --- | ---: | ---: |
| A (left) | Virtual-1 / W1 | 679 | 711 |
| B (right) | Virtual-1 / W1 | 500 | 511 |
| C (left) | Virtual-1 / W2 | 616 | 611 |
| foot (right) | Virtual-1 / W2 | 612 | 611 |
| D | Virtual-2 / W3 | 907 (rounded) | 2516 |

Both guest Firefox recovery files confirmed four distinct windows containing
A2+A, B2+B, C2+C and D2+D. A also had the first-run privacy tab (offline).
The control is identified by app ID/class `foot`; its shell updated its title.
Before any restart trial, compare the new JSON and screenshots to this table.
If a client mapped late or on the wrong workspace, correct it and recapture.
