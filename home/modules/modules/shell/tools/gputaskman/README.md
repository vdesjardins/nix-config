# gputaskman

Run `gtm` (TUI), `gtm --once` or `gtm --json`. It has no configuration file;
everything is a command-line flag (`gtm --help`).

- Enabled per host, not by the gaming role: `falcon` also enables that role.
- No driver setup or privilege is needed for your own processes on `amdgpu`.
  Other users' and kernel processes are listed only under `sudo`.
- On `amdgpu`, P-state, video clock and PCIe throughput show `N/A`. A process
  that shares buffers (compositor, most windowed apps) shows `n/a` VRAM.
- It sends read-only `GET` requests to `127.0.0.1` ports of detected model
  runtimes, reusing an `--api-key` found on that server's command line.
- Ollama logs from its user service go to the journal, which it does not read,
  so runtime-reported load sizes are not expected; the weights / KV-cache split
  is estimated from the model file.
