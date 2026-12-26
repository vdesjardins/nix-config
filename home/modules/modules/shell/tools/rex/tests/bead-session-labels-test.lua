-- Unit and mock-runtime tests for bead-session-labels.lua (Lua 5.1).

local script_path = assert(arg[1], "usage: lua bead-session-labels-test.lua <path-to-script>")
_G.REX_BEAD_LABELS_NO_AUTOSTART = true
local M = assert(dofile(script_path), "expected module table from bead-session-labels.lua")

local function assert_eq(actual, expected, msg)
    if actual ~= expected then
        error(
            string.format(
                "%s: expected %q, got %q",
                msg or "assertion failed",
                tostring(expected),
                tostring(actual)
            ),
            2
        )
    end
end

local function is_valid_utf8(str)
    local i = 1
    local n = #str
    while i <= n do
        local b1 = str:byte(i)
        if b1 < 0x80 then
            i = i + 1
        elseif b1 >= 0xC2 and b1 <= 0xDF then
            local b2 = str:byte(i + 1)
            if not b2 or b2 < 0x80 or b2 > 0xBF then
                return false
            end
            i = i + 2
        elseif b1 >= 0xE0 and b1 <= 0xEF then
            local b2, b3 = str:byte(i + 1, i + 2)
            if not b2 or not b3 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then
                return false
            end
            i = i + 3
        elseif b1 >= 0xF0 and b1 <= 0xF4 then
            local b2, b3, b4 = str:byte(i + 1, i + 3)
            if
                not b2
                or not b3
                or not b4
                or b2 < 0x80
                or b2 > 0xBF
                or b3 < 0x80
                or b3 > 0xBF
                or b4 < 0x80
                or b4 > 0xBF
            then
                return false
            end
            i = i + 4
        else
            return false
        end
    end
    return true
end

-- 1. is_bead_id
assert_eq(M.is_bead_id("nix-5e0"), true, "simple bead ID")
assert_eq(M.is_bead_id("nix-4xn.2"), true, "child bead ID")
assert_eq(M.is_bead_id("nix-nf2.4.1"), true, "grandchild bead ID")
assert_eq(M.is_bead_id("bd-a1b2"), true, "bd prefix")
assert_eq(M.is_bead_id("my_proj-9z.1"), true, "underscore prefix")
assert_eq(M.is_bead_id("chief-of-staff"), false, "multi-hyphen non-bead name")
assert_eq(M.is_bead_id("work"), false, "single word")
assert_eq(
    M.is_bead_id("nix-4xn.2 \194\183 nix-config \194\183 Verify backups"),
    false,
    "already formatted"
)
assert_eq(M.is_bead_id("nix-5e0 custom"), false, "contains space")
assert_eq(M.is_bead_id("nix-5e0."), false, "trailing dot")
assert_eq(M.is_bead_id(""), false, "empty")

-- 1b. parse_bead_label (supports bare bead ID and `<bead id> (<agent>)`)
do
    local id, agent = M.parse_bead_label("nix-5e0")
    assert_eq(id, "nix-5e0", "bare bead ID")
    assert_eq(agent, nil, "bare bead ID has no agent")

    id, agent = M.parse_bead_label("nix-4xn.2 (claude)")
    assert_eq(id, "nix-4xn.2", "suffixed child bead ID")
    assert_eq(agent, "claude", "suffixed agent extracted")

    id, agent = M.parse_bead_label("nix-5e0 custom")
    assert_eq(id, nil, "arbitrary suffix rejected")
    assert_eq(agent, nil, "arbitrary suffix has no agent")

    id, agent = M.parse_bead_label("nix-4xn.2 (agy) \194\183 nix-config \194\183 Verify backups")
    assert_eq(id, nil, "already formatted suffixed label rejected")
end

-- 2. sanitize_text
assert_eq(
    M.sanitize_text("  Verify\n\tbackups\r\n "),
    "Verify backups",
    "sanitize control/whitespace"
)
assert_eq(M.sanitize_text("a\0b\127c"), "a b c", "sanitize NUL/DEL")

-- 3. format_label
assert_eq(
    M.format_label("nix-4xn.2", "nix-config", "Verify backups"),
    "nix-4xn.2 \194\183 nix-config \194\183 Verify backups",
    "standard format"
)
assert_eq(
    M.format_label("nix-4xn.2", nil, "Verify backups"),
    "nix-4xn.2 \194\183 Verify backups",
    "missing repo omits repo segment"
)

-- Truncation preserves ID and repo, truncates title, stays <= 128 bytes and valid UTF-8.
local long_title = string.rep("Verify backup integrity ", 10)
local truncated = M.format_label("nix-4xn.2", "nix-config", long_title)
assert(#truncated <= 128, "truncated label must be <= 128 bytes, got " .. #truncated)
assert(is_valid_utf8(truncated), "truncated ASCII label must be valid UTF-8")
assert(
    truncated:sub(1, #"nix-4xn.2 \194\183 nix-config \194\183 ")
        == "nix-4xn.2 \194\183 nix-config \194\183 ",
    "ID and repo preserved"
)
assert(truncated:sub(-3) == "\226\128\166", "truncated title ends with ellipsis")

-- Multi-byte UTF-8 boundary check: 4-byte emoji repeated across the 128-byte boundary.
local utf8_title = string.rep("\240\159\154\128", 40) -- 🚀 x 40 (160 bytes)
local utf8_truncated = M.format_label("nix-5e0", "nix-config", utf8_title)
assert(#utf8_truncated <= 128, "UTF-8 label must be <= 128 bytes")
assert(is_valid_utf8(utf8_truncated), "UTF-8 label must never split a code point")
assert(utf8_truncated:sub(1, #"nix-5e0") == "nix-5e0", "ID never truncated")

-- Unusually long repo still preserves full ID.
local long_repo = string.rep("r", 120)
local repo_truncated = M.format_label("nix-4xn.2", long_repo, "Verify backups")
assert(#repo_truncated <= 128, "long repo label must be <= 128 bytes")
assert(is_valid_utf8(repo_truncated), "long repo label must be valid UTF-8")
assert(repo_truncated:sub(1, #"nix-4xn.2") == "nix-4xn.2", "ID never truncated even with huge repo")

-- 4. repo_name_from_remote
assert_eq(
    M.repo_name_from_remote("https://github.com/vdesjardins/nix-config.git\n"),
    "nix-config",
    "https .git"
)
assert_eq(
    M.repo_name_from_remote("https://github.com/vdesjardins/nix-config/"),
    "nix-config",
    "https trailing slash"
)
assert_eq(
    M.repo_name_from_remote("git@github.com:vdesjardins/nix-config.git"),
    "nix-config",
    "scp-like ssh"
)
assert_eq(
    M.repo_name_from_remote("ssh://git@github.com/vdesjardins/nix-config.git"),
    "nix-config",
    "ssh url"
)
assert_eq(M.repo_name_from_remote("/srv/git/local-repo.git"), "local-repo", "local path")

-- 5. repo_name_from_common_dir
assert_eq(
    M.repo_name_from_common_dir("/home/vince/projects/nix-config/.git\n"),
    "nix-config",
    "normal .git"
)
assert_eq(M.repo_name_from_common_dir("/srv/bare/my-repo.git"), "my-repo", "bare .git")

-- 6. extract_bead_title
assert_eq(
    M.extract_bead_title({ { id = "nix-5e0", title = "Verify backups" } }, "nix-5e0"),
    "Verify backups",
    "v1 array"
)
assert_eq(
    M.extract_bead_title({ data = { { id = "nix-5e0", title = "Verify backups" } } }, "nix-5e0"),
    "Verify backups",
    "v2 envelope"
)
assert_eq(
    M.extract_bead_title({ id = "nix-5e0", title = "Verify backups" }, "nix-5e0"),
    "Verify backups",
    "direct object"
)
assert_eq(
    M.extract_bead_title({ { id = "nix-other", title = "Wrong" } }, "nix-5e0"),
    nil,
    "mismatched ID rejected"
)
assert_eq(
    M.extract_bead_title({ { id = "nix-5e0", title = "   " } }, "nix-5e0"),
    nil,
    "blank title rejected"
)

-- 7. Mock Rex controller tests
local function make_mock_rex()
    local handlers = {}
    local timers = {}
    local sessions = {}
    local blocks = {}
    local cwds = {}
    local set_label_calls = {}
    local exec_handler = nil

    local mock = {}

    function mock.add_session(sid, label, cwd)
        sessions[sid] = { session_id = sid, label = label }
        if cwd then
            blocks[sid] = { { block_id = "block:" .. sid } }
            cwds["block:" .. sid] = cwd
        else
            blocks[sid] = {}
        end
    end

    function mock.set_cwd(sid, cwd)
        blocks[sid] = { { block_id = "block:" .. sid } }
        cwds["block:" .. sid] = cwd
    end

    function mock.set_exec(fn)
        exec_handler = fn
    end

    function mock.emit(event_name, ctx, ev)
        local fn = handlers[event_name]
        if fn then
            fn(ctx, ev)
        end
    end

    function mock.run_timers()
        local current = timers
        timers = {}
        for _, fn in ipairs(current) do
            fn()
        end
    end

    function mock.get_label(sid)
        return sessions[sid] and sessions[sid].label
    end

    mock.set_label_calls = set_label_calls

    mock.rex = {
        on = function(event_name, fn)
            handlers[event_name] = fn
        end,
        after = function(_, fn)
            timers[#timers + 1] = fn
        end,
        log = function() end,
        json = {
            decode = function(s)
                -- Minimal decoder for our test stubs (returns Lua table serialized as `return ...`).
                local chunk = assert(loadstring(s))
                return chunk()
            end,
        },
        exec = function(argv, exec_opts)
            assert(exec_handler, "exec_handler not set")
            return exec_handler(argv, exec_opts)
        end,
        call = function(method, params)
            if method == "session.list" then
                local list = {}
                for _, s in pairs(sessions) do
                    list[#list + 1] = { session_id = s.session_id, label = s.label }
                end
                return { sessions = list }
            elseif method == "session.list_blocks" then
                return { blocks = blocks[params.session_id] or {} }
            elseif method == "block.method" and params.method == "process" then
                local cwd = cwds[params.block_id]
                if cwd then
                    return { child = { cwd = cwd } }
                end
                return {}
            elseif method == "session.view" then
                local s = sessions[params.session_id]
                return s and { session_id = s.session_id, label = s.label } or nil
            elseif method == "session.set_label" then
                local s = sessions[params.session_id]
                assert(s, "unknown session " .. tostring(params.session_id))
                s.label = params.label
                set_label_calls[#set_label_calls + 1] =
                    { session_id = params.session_id, label = params.label }
                -- Mirror Rex server emitting session_label_changed immediately after set_label.
                mock.emit(
                    "session_label_changed",
                    { origin = "event", session_id = params.session_id },
                    { session_id = params.session_id, label = params.label }
                )
                return { revision = 2 }
            end
            error("unexpected rex.call method: " .. tostring(method))
        end,
    }

    return mock
end

-- 7a. Startup scan + session_created + non-bead preservation + fallback repo name
do
    local env = make_mock_rex()
    env.add_session("s1", "nix-4xn.2", "/wt/nix-config/nix-4xn.2")
    env.add_session("s2", "chief-of-staff", "/home/vince")
    env.add_session("s3", "quiet-meadow", "/wt/nix-config/nix-4xn.2")
    env.add_session(
        "s4",
        "nix-111 \194\183 nix-config \194\183 Already labeled",
        "/wt/nix-config/nix-111"
    )

    env.set_exec(function(argv, exec_opts)
        if argv[1] == "bd" and argv[2] == "show" then
            if argv[3] == "nix-4xn.2" then
                return {
                    ok = true,
                    code = 0,
                    stdout = 'return { { id = "nix-4xn.2", title = "Verify backups" } }',
                }
            elseif argv[3] == "nix-5e0" then
                return {
                    ok = true,
                    code = 0,
                    stdout = 'return { data = { { id = "nix-5e0", title = "Label Rex sessions" } } }',
                }
            end
            return { ok = false, code = 1, stdout = "", stderr = "not found" }
        elseif argv[1] == "git" and argv[4] == "remote" then
            if exec_opts == nil and argv[3] == "/wt/nix-config/nix-4xn.2" then
                return {
                    ok = true,
                    code = 0,
                    stdout = "https://github.com/vdesjardins/nix-config.git\n",
                }
            end
            return { ok = false, code = 2, stdout = "" }
        elseif argv[1] == "git" and argv[4] == "rev-parse" then
            return { ok = true, code = 0, stdout = "/home/vince/projects/local-only/.git\n" }
        end
        return { ok = false, code = 1, stdout = "" }
    end)

    local ctrl = M.new_controller({ rex = env.rex })
    ctrl.start()
    -- Startup scan is deferred via rex.after so `rex do --all` has attached.
    env.run_timers()

    assert_eq(
        env.get_label("s1"),
        "nix-4xn.2 \194\183 nix-config \194\183 Verify backups",
        "startup labels bead session"
    )
    assert_eq(env.get_label("s2"), "chief-of-staff", "startup leaves non-bead session untouched")
    assert_eq(
        env.get_label("s3"),
        "quiet-meadow",
        "startup leaves unknown hyphenated session untouched"
    )
    assert_eq(
        env.get_label("s4"),
        "nix-111 \194\183 nix-config \194\183 Already labeled",
        "startup leaves already-formatted session untouched"
    )
    assert_eq(ctrl.manual["s1"], nil, "own set_label does not mark session as manually renamed")

    -- New session without immediate cwd: retries via rex.after and falls back to git-common-dir.
    env.add_session("s5", "nix-5e0", nil)
    env.emit(
        "session_created",
        { origin = "event" },
        { session = { session_id = "s5", label = "nix-5e0" } }
    )
    assert_eq(env.get_label("s5"), "nix-5e0", "still waiting for cwd")

    env.set_cwd("s5", "/wt/local-only/nix-5e0")
    env.run_timers()
    assert_eq(
        env.get_label("s5"),
        "nix-5e0 \194\183 local-only \194\183 Label Rex sessions",
        "delayed retry labels session using git-common-dir fallback"
    )

    -- User manually renames s1 -> marked manual.
    env.emit(
        "session_label_changed",
        { origin = "event", session_id = "s1" },
        { session_id = "s1", label = "my custom" }
    )
    assert_eq(ctrl.manual["s1"], true, "manual rename recorded")
    assert_eq(ctrl.managed["s1"], nil, "managed cleared on manual rename")

    -- User manually renames s6 while its cwd retry is still pending -> retry must NOT overwrite!
    env.add_session("s6", "nix-5e0", nil)
    env.emit(
        "session_created",
        { origin = "event" },
        { session = { session_id = "s6", label = "nix-5e0" } }
    )
    env.emit(
        "session_label_changed",
        { origin = "event", session_id = "s6" },
        { session_id = "s6", label = "hands off" }
    )
    env.set_cwd("s6", "/wt/local-only/nix-5e0")
    env.run_timers()
    assert_eq(env.get_label("s6"), "nix-5e0", "pending retry aborted after manual rename")
    assert_eq(ctrl.manual["s6"], true, "s6 remains marked manual")

    -- Suffixed `<bead id> (<agent>)` session preserves the agent suffix in the formatted label.
    env.add_session("s7", "nix-4xn.2 (agy)", "/wt/nix-config/nix-4xn.2")
    env.emit(
        "session_created",
        { origin = "event" },
        { session = { session_id = "s7", label = "nix-4xn.2 (agy)" } }
    )
    assert_eq(
        env.get_label("s7"),
        "nix-4xn.2 (agy) \194\183 nix-config \194\183 Verify backups",
        "suffixed bead session keeps agent in formatted label"
    )

    -- Destroying a session cleans up tracking tables.
    env.emit("session_destroyed", { origin = "event" }, { session_id = "s1" })
    assert_eq(ctrl.manual["s1"], nil, "manual cleared on destroy")
    assert_eq(ctrl.managed["s1"], nil, "managed cleared on destroy")
end

-- 8. Direct `rex do` autostart must return nil (not a table of functions).
do
    local env = make_mock_rex()
    _G.REX_BEAD_LABELS_NO_AUTOSTART = nil
    _G.rex = env.rex
    local ret = dofile(script_path)
    _G.rex = nil
    _G.REX_BEAD_LABELS_NO_AUTOSTART = true
    assert_eq(ret, nil, "autostart returns nil so rex do does not fail JSON encoding")
end

print("bead-session-labels-test: OK")
