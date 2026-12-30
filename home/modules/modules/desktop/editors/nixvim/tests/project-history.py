"""Verify patched project.nvim handles empty, corrupt, and concurrent history updates.

Usage: project-history.py NVIM PROJECT_NVIM_PLUGIN
"""

import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time

nvim_bin, plugin_dir = sys.argv[1:3]


def check(label, cond, detail=""):
    status = "PASS" if cond else "FAIL"
    print(f"{status} {label}" + (f" ({detail})" if detail and not cond else ""))
    return cond


def make_env(tmp_dir):
    return {
        "HOME": tmp_dir,
        "XDG_DATA_HOME": os.path.join(tmp_dir, "data"),
        "XDG_STATE_HOME": os.path.join(tmp_dir, "state"),
        "XDG_CONFIG_HOME": os.path.join(tmp_dir, "config"),
        "PATH": os.path.dirname(nvim_bin) + os.pathsep + os.environ.get("PATH", ""),
        "TERM": "xterm-256color",
    }


def run_nvim(env, lua_code, cwd=None, timeout=15):
    return subprocess.run(
        [
            nvim_bin,
            "--headless",
            "-u",
            "NONE",
            "--cmd",
            f"set rtp+={plugin_dir}",
            "-c",
            f"lua {lua_code}",
            "-c",
            "qa!",
        ],
        env=env,
        cwd=cwd,
        capture_output=True,
        text=True,
        timeout=timeout,
    )


def has_lua_error(output):
    return any(
        marker in output
        for marker in (
            "E5108:",
            "Lua callback:",
            "Unable to decode JSON",
            "stack traceback:",
        )
    )


ok = True

# 1. Empty and corrupt/truncated history files must not raise a Lua error.
for label, content in [
    ("empty", ""),
    ("whitespace", "   \n"),
    ("truncated-json", '[{"path": "/tmp"'),
    ("non-array-json", '"not-a-table"'),
]:
    with tempfile.TemporaryDirectory() as tmp:
        env = make_env(tmp)
        hist_dir = pathlib.Path(env["XDG_DATA_HOME"]) / "nvim" / "project_nvim"
        hist_dir.mkdir(parents=True)
        hist_file = hist_dir / "project_history.json"
        hist_file.write_text(content)

        proj_dir = pathlib.Path(tmp) / "repo"
        (proj_dir / ".git").mkdir(parents=True)

        proc = run_nvim(
            env,
            "require('project').setup();"
            " require('project.util.history').read_history();"
            " require('project.util.history').write_history();"
            " print(vim.fn.execute('messages'))",
            cwd=str(proj_dir),
        )
        combined = proc.stdout + proc.stderr
        ok &= check(
            f"{label}: exits 0 without Lua error",
            proc.returncode == 0 and not has_lua_error(combined),
            repr(combined),
        )

# 2. Concurrent multi-instance writers + live watcher must not race or error,
#    and the watcher must pick up atomic renames.
with tempfile.TemporaryDirectory() as tmp:
    env = make_env(tmp)
    hist_dir = pathlib.Path(env["XDG_DATA_HOME"]) / "nvim" / "project_nvim"
    hist_dir.mkdir(parents=True)
    hist_file = hist_dir / "project_history.json"

    proj_a = pathlib.Path(tmp) / "repo-a"
    proj_b = pathlib.Path(tmp) / "repo-b"
    (proj_a / ".git").mkdir(parents=True)
    (proj_b / ".git").mkdir(parents=True)
    hist_file.write_text(json.dumps([{"path": str(proj_a), "name": "repo-a"}]))

    watcher_result = pathlib.Path(tmp) / "watcher.json"
    watcher_lua = (
        "require('project').setup();"
        " vim.wait(2500, function()"
        "   for _, p in ipairs(require('project.util.history').get_recent_projects(true)) do"
        f"     if p == {json.dumps(str(proj_b))} then return true end"
        "   end"
        "   return false"
        " end, 50);"
        " local f = assert(io.open(" + json.dumps(str(watcher_result)) + ", 'w'));"
        " f:write(vim.json.encode({"
        "   recents = require('project.util.history').get_recent_projects(true),"
        "   messages = vim.fn.execute('messages'),"
        " }));"
        " f:close()"
    )
    watcher = subprocess.Popen(
        [
            nvim_bin,
            "--headless",
            "-u",
            "NONE",
            "--cmd",
            f"set rtp+={plugin_dir}",
            "-c",
            f"lua {watcher_lua}",
            "-c",
            "qa!",
        ],
        env=env,
        cwd=tmp,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    time.sleep(0.3)

    writers = [
        subprocess.Popen(
            [
                nvim_bin,
                "--headless",
                "-u",
                "NONE",
                "--cmd",
                f"set rtp+={plugin_dir}",
                "-c",
                f"cd {proj_b if idx % 2 == 0 else proj_a}",
                "-c",
                "lua require('project').setup();"
                " local h = require('project.util.history');"
                " local p = vim.fn.getcwd();"
                " h.set_session_projects({ { path = p, name = vim.fn.fnamemodify(p, ':t') } });"
                " for _ = 1, 20 do h.write_history() end",
                "-c",
                "qa!",
            ],
            env=env,
            cwd=str(proj_b if idx % 2 == 0 else proj_a),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        for idx in range(4)
    ]

    writer_errors = []
    for idx, w in enumerate(writers):
        out, err = w.communicate(timeout=15)
        combined = out + err
        if w.returncode != 0 or has_lua_error(combined):
            writer_errors.append((idx, w.returncode, combined))

    w_out, w_err = watcher.communicate(timeout=15)
    watcher_combined = w_out + w_err

    ok &= check(
        "concurrent: all writer instances exit cleanly without Lua errors",
        not writer_errors,
        repr(writer_errors),
    )
    ok &= check(
        "concurrent: watcher exits cleanly without Lua errors",
        watcher.returncode == 0 and not has_lua_error(watcher_combined),
        repr(watcher_combined),
    )

    if watcher_result.exists():
        w_data = json.loads(watcher_result.read_text())
        ok &= check(
            "concurrent: watcher observed atomic history update",
            str(proj_b) in w_data.get("recents", []),
            repr(w_data),
        )
        ok &= check(
            "concurrent: watcher messages contain no Lua errors",
            not has_lua_error(w_data.get("messages", "")),
            repr(w_data.get("messages")),
        )
    else:
        ok &= check("concurrent: watcher produced result file", False)

    parsed_final = json.loads(hist_file.read_text())
    ok &= check(
        "concurrent: final history file is valid non-empty JSON list",
        isinstance(parsed_final, list) and len(parsed_final) > 0,
        repr(parsed_final),
    )
    leftover_tmps = list(hist_dir.glob("*.tmp"))
    ok &= check(
        "concurrent: no leftover temp files",
        not leftover_tmps,
        repr(leftover_tmps),
    )

sys.exit(0 if ok else 1)
