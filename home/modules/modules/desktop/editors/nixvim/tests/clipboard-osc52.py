"""Verify nixvim clipboard.lua provider selection and OSC 52 copy/paste behavior.

Usage: clipboard-osc52.py NVIM CLIPBOARD_LUA
"""

import base64
import json
import os
import stat
import subprocess
import sys
import tempfile

nvim_bin, clipboard_lua = sys.argv[1:3]

LUA_DRIVER = """
vim.opt.clipboard = "unnamedplus"
local sent = {}
vim.api.nvim_ui_send = function(seq)
  table.insert(sent, seq)
end

dofile(vim.env.CLIPBOARD_LUA)

local result = {
  g_clipboard_name = vim.g.clipboard and vim.g.clipboard.name or vim.NIL,
  has_clipboard = vim.fn.has("clipboard"),
  provider_exe = vim.fn["provider#clipboard#Executable"](),
  provider_err = vim.fn["provider#clipboard#Error"](),
}

if vim.env.TEST_YANK == "1" then
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "hello-rex" })
  vim.cmd('normal! "+yy')
  vim.cmd('normal! "+p')
  result.buf = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  result.sent = sent
  result.messages = vim.fn.execute("messages")
end

local f = assert(io.open(vim.env.RESULT_FILE, "w"))
f:write(vim.json.encode(result))
f:close()
vim.cmd("qa!")
"""


def make_stub(bin_dir, name):
    path = os.path.join(bin_dir, name)
    with open(path, "w") as f:
        f.write("#!/bin/sh\nexit 0\n")
    os.chmod(path, stat.S_IRWXU)


def run_case(name, extra_env, stubs=(), test_yank=False):
    with tempfile.TemporaryDirectory() as tmp:
        bin_dir = os.path.join(tmp, "bin")
        os.makedirs(bin_dir)
        for stub in stubs:
            make_stub(bin_dir, stub)

        driver_path = os.path.join(tmp, "driver.lua")
        result_path = os.path.join(tmp, "result.json")
        with open(driver_path, "w") as f:
            f.write(LUA_DRIVER)

        env = {
            "HOME": tmp,
            "PATH": bin_dir + os.pathsep + os.path.dirname(nvim_bin),
            "TERM": "xterm-256color",
            "CLIPBOARD_LUA": clipboard_lua,
            "RESULT_FILE": result_path,
            "TEST_YANK": "1" if test_yank else "0",
            **extra_env,
        }

        proc = subprocess.run(
            [nvim_bin, "--headless", "-u", "NONE", "-S", driver_path],
            env=env,
            capture_output=True,
            text=True,
            timeout=10,
        )
        if proc.returncode != 0:
            raise AssertionError(
                f"{name}: nvim exited {proc.returncode}\nstdout={proc.stdout}\nstderr={proc.stderr}"
            )
        with open(result_path) as f:
            return json.load(f)


def check(label, cond, detail=""):
    status = "PASS" if cond else "FAIL"
    print(f"{status} {label}" + (f" ({detail})" if detail and not cond else ""))
    return cond


ok = True

# 1. Rex pane with no WAYLAND_DISPLAY/DISPLAY: uses OSC 52, emits OSC 52 on yank, pastes locally.
r = run_case("rex-no-display", {"TERM_PROGRAM": "rex"}, test_yank=True)
expected_seq = (
    "\x1b]52;c;" + base64.b64encode(b"hello-rex\n").decode("ascii") + "\x1b\\"
)
ok &= check("rex: has_clipboard == 1", r["has_clipboard"] == 1, repr(r))
ok &= check("rex: provider is OSC 52", r["provider_exe"] == "OSC 52", repr(r))
ok &= check("rex: no provider error", r["provider_err"] == "", repr(r))
ok &= check(
    "rex: yy emits OSC 52 sequence",
    r.get("sent") == [expected_seq],
    repr(r.get("sent")),
)
ok &= check(
    "rex: yy + p duplicates line locally",
    r.get("buf") == ["hello-rex", "hello-rex"],
    repr(r.get("buf")),
)
ok &= check(
    "rex: no clipboard warning in messages",
    "No provider" not in r.get("messages", ""),
    repr(r.get("messages")),
)

# 2. Rex pane even when WAYLAND_DISPLAY is present: prefers OSC 52 for remote Rex clients.
r = run_case(
    "rex-with-wayland",
    {"TERM_PROGRAM": "rex", "WAYLAND_DISPLAY": "wayland-1"},
    stubs=("wl-copy", "wl-paste"),
)
ok &= check(
    "rex+wayland: prefers OSC 52",
    r["g_clipboard_name"] == "OSC 52" and r["provider_exe"] == "OSC 52",
    repr(r),
)

# 3. Local Wayland terminal (e.g. herdr): leaves g:clipboard nil so native wl-copy is used.
r = run_case(
    "local-wayland",
    {"WAYLAND_DISPLAY": "wayland-1"},
    stubs=("wl-copy", "wl-paste"),
)
ok &= check(
    "wayland: leaves g:clipboard unset and selects wl-copy",
    r["g_clipboard_name"] is None and r["provider_exe"] == "wl-copy",
    repr(r),
)

# 4. SSH session with WAYLAND_DISPLAY: prefers OSC 52.
r = run_case(
    "ssh-session",
    {"SSH_TTY": "/dev/pts/0", "WAYLAND_DISPLAY": "wayland-1"},
    stubs=("wl-copy", "wl-paste"),
)
ok &= check(
    "ssh: selects OSC 52",
    r["g_clipboard_name"] == "OSC 52" and r["provider_exe"] == "OSC 52",
    repr(r),
)

# 5. Inside tmux: defers to Neovim's built-in tmux provider.
r = run_case(
    "tmux-in-rex",
    {"TERM_PROGRAM": "rex", "TMUX": "/tmp/tmux-1000/default,1,0"},
    stubs=("tmux",),
)
ok &= check(
    "tmux: leaves g:clipboard unset",
    r["g_clipboard_name"] is None,
    repr(r),
)

sys.exit(0 if ok else 1)
