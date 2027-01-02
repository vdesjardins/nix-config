vim.opt.rtp:append(vim.env.SMART_SPLITS_CORE)
vim.opt.rtp:append(vim.env.SMART_SPLITS_TMUX)
vim.opt.rtp:append(vim.env.SMART_SPLITS_REX)

local backend = require("smart-splits-backend-rex")
local rex = require("smart-splits-backend-rex.rex")
local ss_backend = require("smart-splits.backend")
local protocol_tests = require("smart-splits.protocol_tests")

local failures = {}

local function assert_eq(name, actual, expected)
    if actual ~= expected then
        table.insert(
            failures,
            string.format(
                "%s: expected %s, got %s",
                name,
                vim.inspect(expected),
                vim.inspect(actual)
            )
        )
    end
end

local function assert_true(name, cond, detail)
    if not cond then
        table.insert(failures, string.format("%s: %s", name, detail or "assertion failed"))
    end
end

-- 1. Protocol conformance tests (with mocked runner so no live rex is needed).
vim.env.REX_BLOCK = nil
rex.set_runner(function()
    return "", 1
end, function()
    return false
end)

for _, r in ipairs(protocol_tests.run(backend)) do
    assert_true("protocol: " .. r.name, r.ok == true, tostring(r.ok))
end

-- 2. detect() checks $REX_BLOCK and rex executable.
assert_eq("detect without REX_BLOCK or rex", backend.detect(), false)

vim.env.REX_BLOCK = "block:test-1"
assert_eq("detect with REX_BLOCK but no rex binary", backend.detect(), false)

rex.set_runner(function()
    return "", 0
end, function()
    return true
end)
assert_eq("detect with REX_BLOCK and rex binary", backend.detect(), true)

vim.env.REX_BLOCK = ""
assert_eq("detect with empty REX_BLOCK", backend.detect(), false)

-- 3. Priority ordering: tmux wins when both TMUX and REX_BLOCK are set; rex wins when only REX_BLOCK is set.
require("smart-splits").setup({
    mux = {
        backend = { "smart-splits-backend-tmux", "smart-splits-backend-rex" },
        warn_if_unusable = false,
    },
})

vim.env.TMUX = "/tmp/tmux-test,123,0"
vim.env.REX_BLOCK = "block:test-1"
ss_backend.reset()
local resolved = ss_backend.resolve()
assert_eq("nested tmux inside rex resolves tmux", resolved and resolved.name, "tmux")

vim.env.TMUX = nil
ss_backend.reset()
resolved = ss_backend.resolve()
assert_eq("rex only resolves rex", resolved and resolved.name, "rex")

-- 4. move() respects zoom, wrap, and edge behavior.
local calls = {}
local mock_state = { zoomed = false, block_count = 2, focused_block_id = "block:test-1" }

rex.set_runner(function(cmd)
    table.insert(calls, cmd)
    if cmd[3] == "do" then
        return vim.json.encode(mock_state), 0
    elseif cmd[3] == "focus" then
        return "", 0
    elseif cmd[3] == "split" then
        return "", 0
    end
    return "", 1
end, function()
    return true
end)

calls = {}
assert_eq("move right unzoomed", backend.move("right", { at_edge = "stop" }), true)
assert_eq("move right calls view_state then focus", #calls, 2)
assert_true(
    "view_state invokes standalone script",
    calls[1][6]:match("scripts/smart%-splits%-backend%-rex/view_state%.lua$") ~= nil
)
assert_eq("focus command direction", calls[2][4], "right")
assert_true("focus without --wrap when at_edge=stop", not vim.tbl_contains(calls[2], "--wrap"))

calls = {}
assert_eq("move left with wrap and 2 blocks", backend.move("left", { at_edge = "wrap" }), true)
assert_true("focus passes --wrap when at_edge=wrap", vim.tbl_contains(calls[2], "--wrap"))

calls = {}
mock_state = { zoomed = false, block_count = 1, focused_block_id = "block:test-1" }
assert_eq(
    "move left with wrap and 1 block returns false",
    backend.move("left", { at_edge = "wrap" }),
    false
)
assert_eq("1-block wrap does not call rex focus", #calls, 1)

calls = {}
mock_state = { zoomed = true, block_count = 2, focused_block_id = "block:test-1" }
assert_eq("move refused when zoomed", backend.move("right", { at_edge = "stop" }), false)
assert_eq("zoomed move does not call rex focus", #calls, 1)

-- 5. resize() passes direction and amount (fine=1, coarse=5).
calls = {}
rex.set_runner(function(cmd)
    table.insert(calls, cmd)
    return vim.json.encode({ resized = true, ratio = 0.55 }), 0
end, function()
    return true
end)

assert_eq("resize fine=1", backend.resize("right", { amount = 1 }), true)
assert_true(
    "resize invokes standalone script",
    calls[1][8]:match("scripts/smart%-splits%-backend%-rex/resize_pane%.lua$") ~= nil
)
assert_true("resize fine passes dir=right", vim.tbl_contains(calls[1], "dir=right"))
assert_true("resize fine passes amount=1", vim.tbl_contains(calls[1], "amount=1"))

calls = {}
assert_eq("resize coarse=5", backend.resize("left", { amount = 5 }), true)
assert_true("resize coarse passes dir=left", vim.tbl_contains(calls[1], "dir=left"))
assert_true("resize coarse passes amount=5", vim.tbl_contains(calls[1], "amount=5"))

-- 6. health() reports version, $REX_BLOCK, reachability, and bindings with no warnings/errors.
local health_events = {}
local orig_health = {
    ok = vim.health.ok,
    info = vim.health.info,
    warn = vim.health.warn,
    error = vim.health.error,
}
for _, level in ipairs({ "ok", "info", "warn", "error" }) do
    vim.health[level] = function(msg)
        table.insert(health_events, { level = level, msg = msg })
    end
end

rex.set_runner(function(cmd)
    if cmd[2] == "version" then
        return "rex 1.1.0-preview.4\ncommit: abc\n", 0
    elseif cmd[3] == "whoami" then
        return vim.json.encode({
            endpoint = "unix:///run/user/1000/rex/server.sock",
            session_id = "session:1",
        }),
            0
    elseif cmd[3] == "keymap" then
        return vim.json.encode({
            bindings = {
                { keys = { "ctrl+h" }, action = "smart_splits_focus_left" },
                { keys = { "ctrl+l" }, action = "pane.focus.right" },
            },
        }),
            0
    end
    return "", 1
end, function()
    return true
end)

health_events = {}
backend.health()
local has_warn_or_err = false
local saw_version, saw_block, saw_server, saw_custom = false, false, false, false
for _, ev in ipairs(health_events) do
    if ev.level == "warn" or ev.level == "error" then
        has_warn_or_err = true
    end
    if ev.msg:find("rex 1.1.0", 1, true) then
        saw_version = true
    end
    if ev.msg:find("$REX_BLOCK: block:test-1", 1, true) then
        saw_block = true
    end
    if ev.msg:find("Rex server reachable", 1, true) then
        saw_server = true
    end
    if ev.msg:find("ctrl+h", 1, true) and ev.level == "ok" then
        saw_custom = true
    end
end
assert_eq("health inside rex has no warnings/errors", has_warn_or_err, false)
assert_true("health reports version", saw_version)
assert_true("health reports $REX_BLOCK", saw_block)
assert_true("health reports server reachability", saw_server)
assert_true("health reports custom forwarding keybinding", saw_custom)

-- Custom keys override in setup() controls which chords health() checks.
backend.setup({ keys = { "ctrl+h" } })
health_events = {}
backend.health()
local saw_ctrl_h, saw_ctrl_l = false, false
for _, ev in ipairs(health_events) do
    if ev.msg:find("ctrl+h", 1, true) then
        saw_ctrl_h = true
    end
    if ev.msg:find("ctrl+l", 1, true) then
        saw_ctrl_l = true
    end
end
assert_true("health custom keys includes overridden ctrl+h", saw_ctrl_h)
assert_eq("health custom keys excludes unconfigured ctrl+l", saw_ctrl_l, false)
backend.setup()

-- Unreachable server inside Rex reports an error.
rex.set_runner(function(cmd)
    if cmd[2] == "version" then
        return "rex 1.1.0-preview.4\n", 0
    end
    return "", 1
end, function()
    return true
end)
health_events = {}
backend.health()
local saw_unreachable_error = false
for _, ev in ipairs(health_events) do
    if ev.level == "error" and ev.msg:find("not reachable", 1, true) then
        saw_unreachable_error = true
    end
end
assert_true("health reports error when server unreachable", saw_unreachable_error)

for k, fn in pairs(orig_health) do
    vim.health[k] = fn
end
rex.reset_runner()

if #failures > 0 then
    for _, f in ipairs(failures) do
        io.stderr:write("FAIL: " .. f .. "\n")
    end
    os.exit(1)
end

print("PASS: smart-splits-backend-rex protocol and unit tests")
