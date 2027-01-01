# Isocast on Niri

Observed with v0.0.19 on host `v` (AMD GPU). Recheck after an update.

- Encoding is on the CPU (OpenH264): hardware encoding is NVENC only, with no
  VA-API.
- Linux records 8-bit H.264 only. `isocast encoders` also lists HEVC and
  ProRes, which fail at record time.
- Screens and windows are picked in the portal dialog
  (`isocast screen pick SOURCE`), served here by `xdg-desktop-portal-gnome`.
- The virtual camera needs the `v4l2loopback` kernel module, which this module
  does not install.
- Per-app hiding and zoom-to-mouse are macOS only.
- OpenH264 comes from nixpkgs. Do not run upstream's installer to fetch Cisco's
  binary.
- The browser and media helpers are wrapped under their own file names: the
  engine finds helpers by name and the browser helper checks its process name.
- `mcp.enable` lets every registry agent drive the engine, including starting a
  recording or stream. Upstream relies on the agent asking before `call` and
  `run`; an agent that bypasses permissions does not.
