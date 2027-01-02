"""Drive real tmux key bindings against Neovim with smart-splits v3 + backend-tmux.

Keys must come from an attached client: `tmux send-keys` bypasses key tables.
Usage: smart-splits-tmux.py TMUX NVIM SMART_SPLITS_NVIM BACKEND_TMUX BACKEND_REX TMUX_CONF SETTINGS_JSON
"""

import os
import pty
import subprocess
import sys
import tempfile
import time

(
    tmux_bin,
    nvim_bin,
    core_plugin,
    backend_plugin,
    rex_backend_plugin,
    tmux_conf,
    settings_json,
) = sys.argv[1:8]
tmp = tempfile.mkdtemp()
sock = os.path.join(tmp, "sock")
notify_log = os.path.join(tmp, "notifies.log")
env = {
    **os.environ,
    "HOME": tmp,
    "TERM": "screen",
    "XDG_STATE_HOME": tmp,
    "PATH": os.path.dirname(tmux_bin) + os.pathsep + os.environ.get("PATH", ""),
}
env.pop("TMUX", None)
env.pop("TMUX_PANE", None)
env.pop("REX_BLOCK", None)

with open(os.path.join(tmp, "init.lua"), "w") as f:
    f.write(f"""
local orig_notify = vim.notify
vim.notify = function(msg, level, opts)
  local fh = io.open("{notify_log}", "a")
  if fh then
    fh:write(string.format("[%s] %s\\n", tostring(level), tostring(msg)))
    fh:close()
  end
  return orig_notify(msg, level, opts)
end
vim.opt.rtp:append("{core_plugin}")
vim.opt.rtp:append("{backend_plugin}")
vim.opt.rtp:append("{rex_backend_plugin}")
local settings = vim.json.decode(table.concat(vim.fn.readfile("{settings_json}"), "\\n"))
require("smart-splits").setup(settings)
local ss = require("smart-splits")
vim.keymap.set("n", "<A-l>", ss.resize_right)
vim.keymap.set("n", "<A-L>", function() ss.resize_right(5) end)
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


def read_notifies():
    if not os.path.exists(notify_log):
        return ""
    with open(notify_log) as f:
        return f.read().strip()


# Verify outside-tmux startup emits no smart-splits warning and checkhealth is clean.
outside_health = os.path.join(tmp, "outside-health.txt")
subprocess.run(
    [
        nvim_bin,
        "--headless",
        "-u",
        f"{tmp}/init.lua",
        "-c",
        (
            "lua vim.wait(300); vim.cmd('checkhealth smart-splits'); "
            "vim.wait(2000, function() return #vim.api.nvim_buf_get_lines(0, 0, -1, false) > 3 end); "
            f"vim.fn.writefile(vim.api.nvim_buf_get_lines(0, 0, -1, false), '{outside_health}')"
        ),
        "-c",
        "qa!",
    ],
    env=env,
    check=True,
    capture_output=True,
    text=True,
)
outside_notifies = read_notifies()
check("outside tmux: no smart-splits startup warning", outside_notifies == "")
if outside_notifies:
    print("  unexpected notifications:\n" + outside_notifies)
with open(outside_health) as f:
    outside_health_text = f.read()
check(
    "outside tmux: :checkhealth smart-splits has no WARNING or ERROR",
    "WARNING" not in outside_health_text
    and "ERROR" not in outside_health_text
    and "config is valid" in outside_health_text,
)
if os.path.exists(notify_log):
    os.remove(notify_log)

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
tmux("source-file", tmux_conf)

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

tmux("select-pane", "-t", "0")


def width():
    return int(tmux("display-message", "-p", "-t", "0", "#{pane_width}"))


for label, pane, seq in [
    ("fine resize from nvim pane", "0", b"\x1bl"),
    ("coarse resize from nvim pane", "0", b"\x1bL"),
    ("fine resize from shell pane", "1", b"\x1bl"),
    ("coarse resize from shell pane", "1", b"\x1bL"),
]:
    tmux("select-pane", "-t", pane)
    before = width()
    key(seq)
    step = 5 if label.startswith("coarse") else 1
    check(f"{label}: {step} column(s)", abs(width() - before) == step)

inside_notifies = read_notifies()
check("inside tmux: no smart-splits startup warning", inside_notifies == "")
if inside_notifies:
    print("  unexpected notifications:\n" + inside_notifies)

inside_health = os.path.join(tmp, "inside-health.txt")
tmux(
    "send-keys",
    "-t",
    "0",
    f":lua vim.cmd('checkhealth smart-splits'); vim.wait(2000, function() return #vim.api.nvim_buf_get_lines(0, 0, -1, false) > 3 end); vim.fn.writefile(vim.api.nvim_buf_get_lines(0, 0, -1, false), '{inside_health}')",
    "Enter",
)
wait(lambda: os.path.exists(inside_health), "inside tmux checkhealth output")
with open(inside_health) as f:
    inside_health_text = f.read()
check(
    "inside tmux: :checkhealth smart-splits clean and tmux backend in use",
    "WARNING" not in inside_health_text
    and "ERROR" not in inside_health_text
    and "smart-splits-backend-tmux: in use" in inside_health_text,
)

tmux("kill-server")
sys.exit(0 if all(ok for _, ok in results) else 1)
