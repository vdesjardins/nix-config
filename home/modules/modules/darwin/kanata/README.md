# Miryoku on dev-mac

Use Kanata for the layout: it handles timed home-row mods and momentary layers
in one config. Use only Karabiner's VirtualHIDDevice driver and its companion
daemon, not the Karabiner-Elements keyboard grabber. Do not run both remappers.

## Physical layout

Use an ANSI US input source (`us-altgr-intl` works with `X`/`.` holding
`AltGr`) on a Mac keyboard (or an external keyboard in Mac mode). The base is
Miryoku's QWERTY (`MIRYOKU_ALPHAS=QWERTY`, `MIRYOKU_NAV=VI`,
`MIRYOKU_CLIPBOARD=MAC`), with physical `;` typing `'` and physical Caps Lock
disabled (`XX`; the `nav` layer uses `caps-word`). Physical `A S D F` hold
Command, Option (`lalt`), Control, Shift; `J K L ;` mirror them (`L` also holds
`lalt`, reserving `ralt` for `X`/`.`). The six layer taps are:

| Physical key | Tap | Hold |
| --- | --- | --- |
| Left Option | Escape | Media |
| Left Command | Tab | Mouse |
| Space | Space | Navigation |
| Right Command | Return | Symbols |
| Right Option | Backspace | Numbers |
| Return | Forward Delete | Function |

Return is the sixth layer key on this staggered keyboard. An external keyboard
needs both right modifiers. The function layer uses F13–F15 in place of PC
system keys, and the media layer has play/pause rather than a separate stop.
The physical Escape, Tab, Backspace, Control and Shift keys remain available.

## Manual smoke test first

1. Keep a second machine with working `ssh dev-mac` nearby. Quit any active
   Karabiner-Elements remapper and unload any legacy `org.pqrs.karabiner.*`
   daemons. Enable `services.miryoku-kanata.driver.enable = true` in
   `hosts/modules/darwin/configurations/dev-mac.nix` and apply `nix-darwin`:
   this installs `pkgs.kanata.darwinDriver` (matching
   `pkgs.kanata.darwinDriverVersion`, currently **6.2.0**), copies the
   DriverKit manager into `/Applications/.Karabiner-VirtualHIDDevice-Manager.app`,
   activates the extension, and runs the companion VirtualHIDDevice daemon
   without starting Kanata itself. Approve the Driver Extension in System
   Settings if prompted, and approve Input Monitoring and Accessibility for
   the exact Kanata binary, not just Terminal. Check the approvals again after
   a package upgrade changes the store path. See the
   [pinned Kanata macOS setup][setup] for macOS permission details.

2. `vince@dev-mac` installs the binary and sample config without starting a
   remapper. From that Home Manager environment on the Mac, run:

   ```sh
   kanata_bin=$(realpath "$(command -v kanata)")
   layout="${XDG_CONFIG_HOME:-$HOME/.config}/kanata/kanata.kbd"
   "$kanata_bin" --check --cfg "$layout"
   sudo "$kanata_bin" --list
   sudo "$kanata_bin" --release-grab-on-lock --cfg "$layout"
   ```

3. In a scratch document, on **each keyboard**, check taps, fast same-hand
   rolls, opposite-hand modifier shortcuts, then each of the six layers.
   Verify arrow repeat, Command clipboard shortcuts, mouse movement/click/drag
   and scroll, media keys, digits and shifted symbols, and that releasing a
   layer key returns to typing. Try unplug/replug, then lock/unlock. Test both
   recovery chords below before proceeding. Only one Kanata instance should
   run; exit the foreground process before starting launchd.

4. Tune `defvar` in `kanata.kbd` and repeat the drills. The initial home-row
   hold is 200 ms (matching `TAPPING_TERM 200`) and double-tap repeat window is
   175 ms. Make the hold longer if ordinary typing produces mods; shorter if
   intentional holds feel late.
   Thumb layers wait 180 ms to avoid accidental activation from rolls off
   Space. Wait for the hold before pressing the layer key's target. Have the
   owner confirm typing feel on both keyboards.

## Persistent use and recovery

Only after the foreground test, set `services.miryoku-kanata.enable = true`
in `hosts/modules/darwin/configurations/dev-mac.nix` and apply that system
(this also enables `services.miryoku-kanata.driver.enable` by default).
The daemon runs as root with an immutable layout and the same Kanata package.
Check `sudo launchctl print system/org.nixos.miryoku-kanata`,
`sudo launchctl print system/org.nixos.miryoku-kanata-vhid-daemon`,
`/var/log/miryoku-kanata.log`, and `/var/log/miryoku-kanata-vhid-daemon.log`;
repeat the keyboard checks, including after reboot.

- Tap **physical F12** (Fn+F12 on some Macs) for the plain typing layer; F12
  again restores Miryoku. Release other held keys before typing.
- Hold **physical Left Control + Space + Escape** to exit Kanata completely.
  The LaunchDaemon does not automatically restart it. Use the physical keys,
  not the Miryoku aliases. In a foreground test, Ctrl+C also stops it.
- If keys do not reach Kanata, use your other machine: `ssh -t dev-mac`, then
  `sudo launchctl bootout system/org.nixos.miryoku-kanata` (or
  `sudo pkill -x kanata` for a foreground test). If a modifier or Caps Lock
  stays latched on the virtual keyboard after Kanata exits, reset it with
  `sudo killall Karabiner-VirtualHIDDevice-Daemon`. Set the Nix option back to
  false and apply to keep it off across reboots. To recover an intentionally
  stopped but still loaded job, use
  `sudo launchctl kickstart system/org.nixos.miryoku-kanata`.

[setup]: https://github.com/jtroo/kanata/blob/v1.12.0/docs/setup-macos.md
