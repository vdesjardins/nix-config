"""Drive real tmux key bindings against Neovim with smart-splits v3 + backend-tmux.

Keys must come from an attached client: `tmux send-keys` bypasses key tables.
Usage: smart-splits-tmux.py TMUX NVIM SMART_SPLITS_NVIM BACKEND_TMUX
"""

import os
import pty
import subprocess
import sys
import tempfile
import time

tmux_bin, nvim_bin, core_plugin, backend_plugin = sys.argv[1:5]
tmp = tempfile.mkdtemp()
sock = os.path.join(tmp, "sock")
env = {
    **os.environ,
    "HOME": tmp,
    "TERM": "screen",
    "XDG_STATE_HOME": tmp,
    "PATH": os.path.dirname(tmux_bin) + os.pathsep + os.environ.get("PATH", ""),
}
env.pop("TMUX", None)
env.pop("TMUX_PANE", None)

with open(os.path.join(tmp, "init.lua"), "w") as f:
    f.write(f"""
vim.opt.rtp:append("{core_plugin}")
vim.opt.rtp:append("{backend_plugin}")
require("smart-splits").setup({{ mux = {{ backend = "smart-splits-backend-tmux" }} }})
vim.keymap.set("n", "<C-h>", require("smart-splits").move_cursor_left)
vim.keymap.set("n", "<C-l>", require("smart-splits").move_cursor_right)
""")


def tmux(*args):
    r = subprocess.run(
        [tmux_bin, "-S", sock, *args], env=env, capture_output=True, text=True
    )
    return r.stdout.strip()


def wait(cond, what, timeout=10):
    end = time.time() + timeout
    while time.time() < end:
        if cond():
            return
        time.sleep(0.1)
    sys.exit(
        f"FAIL: timed out waiting for {what}\n{tmux('capture-pane', '-p', '-t', '0')}\n{tmux('list-panes', '-F', '#{pane_id} active=#{pane_active} zoom=#{window_zoomed_flag} vim=#{@pane-is-vim}')}"
    )


def state():
    return tmux("display-message", "-p", "#{pane_index} #{window_zoomed_flag}")


results = []


def check(name, ok):
    results.append((name, ok))
    print(("PASS" if ok else "FAIL"), name)


tmux(
    "-f",
    "/dev/null",
    "new-session",
    "-d",
    "-x",
    "120",
    "-y",
    "40",
    f"{nvim_bin} -u {tmp}/init.lua",
)
tmux("split-window", "-h", "-t", "0", "sh")
tmux("select-pane", "-t", "0")
tmux("run-shell", f"{backend_plugin}/smart-splits.tmux")

pid, fd = pty.fork()
if pid == 0:
    os.environ.update(env)
    os.execv(tmux_bin, [tmux_bin, "-S", sock, "attach"])


def key(k):
    os.write(fd, k)
    time.sleep(0.5)


wait(
    lambda: tmux("show-options", "-pqv", "-t", "0", "@pane-is-vim") != "",
    "@pane-is-vim on nvim pane",
)
tmux("send-keys", "-t", "1", "PS1='$ '", "Enter")

C_H, C_L = b"\x08", b"\x0c"

key(C_L)
wait(lambda: state().startswith("1 0"), "pane 1")
check("unzoomed: C-l leaves nvim pane", state() == "1 0")
key(C_H)
wait(lambda: state().startswith("0 0"), "return to pane 0")
check("unzoomed: C-h from shell pane returns to nvim pane", state() == "0 0")

tmux("resize-pane", "-Z", "-t", "0")
key(C_L)
check("zoomed nvim pane: C-l refused, still zoomed on pane 0", state() == "0 1")
tmux("resize-pane", "-Z", "-t", "0")

tmux("select-pane", "-t", "1")
tmux("resize-pane", "-Z", "-t", "1")
key(C_H)
check("zoomed shell pane: C-h unzooms and moves to nvim pane", state() == "0 0")

tmux("kill-server")
sys.exit(0 if all(ok for _, ok in results) else 1)
