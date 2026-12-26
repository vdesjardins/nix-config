-- Label Rex sessions whose initial label is a Beads issue ID as:
--   <bead id> · <repo> · <bead title>
--
-- Designed to run continuously via `rex do bead-session-labels.lua --all`, and
-- also loadable with `dofile` in Lua 5.1 tests when `rex` is not defined (or
-- when `_G.REX_BEAD_LABELS_NO_AUTOSTART` is true).

local M = {}

local SEPARATOR = " \194\183 " -- " · " (U+00B7)
local ELLIPSIS = "\226\128\166" -- "…" (U+2026)
local MAX_LABEL_BYTES = 128

-- Trim leading/trailing whitespace and collapse control characters / whitespace
-- runs into single spaces so `session.set_label` never rejects control bytes.
function M.sanitize_text(str)
    if type(str) ~= "string" then
        return ""
    end
    local cleaned = str:gsub("[%z\1-\31\127]+", " ")
    cleaned = cleaned:gsub("%s+", " ")
    cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
    return cleaned
end

-- Truncate a UTF-8 string to at most `max_bytes` bytes without splitting a
-- multi-byte code point.
function M.utf8_truncate_bytes(str, max_bytes)
    if max_bytes <= 0 then
        return ""
    end
    if #str <= max_bytes then
        return str
    end

    local i = max_bytes
    -- If the byte immediately after the cut is a UTF-8 continuation byte
    -- (0x80..0xBF), walk back to the leading byte and exclude that incomplete
    -- character.
    local next_byte = str:byte(i + 1)
    if next_byte and next_byte >= 0x80 and next_byte <= 0xBF then
        while i > 0 do
            local b = str:byte(i)
            i = i - 1
            if b < 0x80 or b >= 0xC0 then
                break
            end
        end
    end

    return str:sub(1, i)
end

local function truncate_with_ellipsis(str, max_bytes)
    if #str <= max_bytes then
        return str
    end
    if max_bytes <= #ELLIPSIS then
        return M.utf8_truncate_bytes(str, max_bytes)
    end
    local head = M.utf8_truncate_bytes(str, max_bytes - #ELLIPSIS)
    head = head:gsub("%s+$", "")
    return head .. ELLIPSIS
end

-- Match bare Beads issue IDs such as `nix-5e0`, `nix-4xn.2`, `nix-nf2.4.1`,
-- or `bd-a1b2`. Already-formatted labels and free-form names do not match.
function M.is_bead_id(label)
    if type(label) ~= "string" or label == "" then
        return false
    end
    if label:find("%s") or label:find("\194\183", 1, true) then
        return false
    end
    local base, rest = label:match("^([A-Za-z][A-Za-z0-9_]*%-[A-Za-z0-9]+)(.*)$")
    if not base then
        return false
    end
    if rest == "" then
        return true
    end
    return rest:gsub("%.[0-9]+", "") == ""
end

-- Parse an initial session label as either `<bead id>` or `<bead id> (<agent>)`.
-- Returns `bead_id, agent` (with `agent` nil for bare IDs) or `nil, nil`.
function M.parse_bead_label(label)
    if type(label) ~= "string" or label == "" then
        return nil, nil
    end
    if M.is_bead_id(label) then
        return label, nil
    end
    if label:find("\194\183", 1, true) then
        return nil, nil
    end
    local head, agent = label:match("^(%S+) %(([^()%s]+)%)$")
    if head and M.is_bead_id(head) then
        return head, agent
    end
    return nil, nil
end

-- Format `<bead id> · <repo> · <bead title>` within `max_bytes` (default 128).
-- Always truncates the title first (and repo only if needed), never the ID.
function M.format_label(bead_id, repo, title, max_bytes)
    local limit = max_bytes or MAX_LABEL_BYTES
    local id = M.sanitize_text(bead_id)
    local clean_repo = M.sanitize_text(repo)
    local clean_title = M.sanitize_text(title)

    if id == "" then
        return ""
    end

    if #id >= limit then
        return M.utf8_truncate_bytes(id, limit)
    end

    if clean_title == "" then
        if clean_repo == "" then
            return id
        end
        local full = id .. SEPARATOR .. clean_repo
        if #full <= limit then
            return full
        end
        local budget = limit - #id - #SEPARATOR
        if budget <= #ELLIPSIS then
            return id
        end
        return id .. SEPARATOR .. truncate_with_ellipsis(clean_repo, budget)
    end

    if clean_repo == "" then
        local prefix = id .. SEPARATOR
        local full = prefix .. clean_title
        if #full <= limit then
            return full
        end
        local budget = limit - #prefix
        if budget <= #ELLIPSIS then
            return id
        end
        return prefix .. truncate_with_ellipsis(clean_title, budget)
    end

    local prefix = id .. SEPARATOR .. clean_repo .. SEPARATOR
    local full = prefix .. clean_title
    if #full <= limit then
        return full
    end

    local title_budget = limit - #prefix
    if title_budget > #ELLIPSIS then
        return prefix .. truncate_with_ellipsis(clean_title, title_budget)
    end

    -- Fallback if repo itself is unusually long: keep full ID and fit title.
    local min_title = #ELLIPSIS + 1
    local repo_budget = limit - #id - #SEPARATOR - #SEPARATOR - min_title
    if repo_budget > #ELLIPSIS then
        local short_repo = truncate_with_ellipsis(clean_repo, repo_budget)
        local short_prefix = id .. SEPARATOR .. short_repo .. SEPARATOR
        return short_prefix .. truncate_with_ellipsis(clean_title, limit - #short_prefix)
    end

    local no_repo_prefix = id .. SEPARATOR
    local no_repo_budget = limit - #no_repo_prefix
    if no_repo_budget > #ELLIPSIS then
        return no_repo_prefix .. truncate_with_ellipsis(clean_title, no_repo_budget)
    end

    return id
end

-- Extract the repository name from a Git remote URL (HTTPS, SSH, scp-like, or
-- local path).
function M.repo_name_from_remote(url)
    local cleaned = M.sanitize_text(url)
    if cleaned == "" then
        return nil
    end
    cleaned = cleaned:gsub("/+$", "")
    cleaned = cleaned:gsub("%.git$", "")
    local name = cleaned:match("([^/:]+)$")
    if name and name ~= "" then
        return name
    end
    return nil
end

-- Extract the repository name from `git rev-parse --path-format=absolute
-- --git-common-dir`.
function M.repo_name_from_common_dir(path)
    local cleaned = M.sanitize_text(path)
    if cleaned == "" then
        return nil
    end
    cleaned = cleaned:gsub("/+$", "")
    if cleaned:match("/%.git$") then
        cleaned = cleaned:gsub("/%.git$", "")
    else
        cleaned = cleaned:gsub("%.git$", "")
    end
    local name = cleaned:match("([^/]+)$")
    if name and name ~= "" then
        return name
    end
    return nil
end

-- Extract a bead's title from decoded `bd show <id> --json` output.
-- Supports v1 array (`[{ id, title }]`), v2 envelope (`{ data = ... }`), and
-- direct issue objects (`{ id, title }`).
function M.extract_bead_title(decoded, bead_id)
    if type(decoded) ~= "table" then
        return nil
    end

    local payload = decoded
    if type(decoded.data) == "table" then
        payload = decoded.data
    end

    local issue = payload
    if type(payload[1]) == "table" then
        issue = payload[1]
    end

    if type(issue) ~= "table" or type(issue.title) ~= "string" then
        return nil
    end
    if bead_id and type(issue.id) == "string" and issue.id ~= "" and issue.id ~= bead_id then
        return nil
    end

    local title = M.sanitize_text(issue.title)
    if title == "" then
        return nil
    end
    return title
end

function M.new_controller(opts)
    opts = opts or {}
    local api = opts.rex or _G.rex
    local git_bin = opts.git_bin or "git"
    local bd_bin = opts.bd_bin or "bd"
    local max_attempts = opts.max_attempts or 5
    local retry_delay = opts.retry_delay or 0.3
    local max_label_bytes = opts.max_label_bytes or MAX_LABEL_BYTES

    local managed = {}
    local manual = {}
    local pending = {}

    local function log_msg(msg)
        if api and type(api.log) == "function" then
            api.log(msg)
        end
    end

    local function exec_cmd(argv, cwd)
        local exec_opts = cwd and { cwd = cwd } or nil
        local ok, res = pcall(function()
            if exec_opts then
                return api.exec(argv, exec_opts)
            end
            return api.exec(argv)
        end)
        if not ok or type(res) ~= "table" then
            return nil
        end
        if not res.ok or res.code ~= 0 then
            return nil
        end
        return res.stdout or ""
    end

    local function resolve_session_cwd(session_id)
        local blks = api.call("session.list_blocks", { session_id = session_id })
        if type(blks) ~= "table" or type(blks.blocks) ~= "table" then
            return nil
        end
        for _, blk in ipairs(blks.blocks) do
            if type(blk) == "table" and blk.block_id then
                local proc = api.call("block.method", {
                    session_id = session_id,
                    block_id = blk.block_id,
                    method = "process",
                })
                if type(proc) == "table" then
                    local cwd = (type(proc.child) == "table" and proc.child.cwd)
                        or (type(proc.foreground) == "table" and proc.foreground.cwd)
                    if type(cwd) == "string" and cwd ~= "" then
                        return cwd
                    end
                end
            end
        end
        return nil
    end

    local function resolve_repo_name(cwd)
        local remote = exec_cmd({ git_bin, "-C", cwd, "remote", "get-url", "origin" })
        if remote then
            local name = M.repo_name_from_remote(remote)
            if name then
                return name
            end
        end

        local common_dir = exec_cmd({
            git_bin,
            "-C",
            cwd,
            "rev-parse",
            "--path-format=absolute",
            "--git-common-dir",
        })
        if common_dir then
            local name = M.repo_name_from_common_dir(common_dir)
            if name then
                return name
            end
        end

        return nil
    end

    local function resolve_bead_title(cwd, bead_id)
        local stdout = exec_cmd({ bd_bin, "show", bead_id, "--json" }, cwd)
        if not stdout or stdout == "" then
            return nil
        end
        local ok, decoded = pcall(api.json.decode, stdout)
        if not ok then
            return nil
        end
        return M.extract_bead_title(decoded, bead_id)
    end

    local controller = {
        managed = managed,
        manual = manual,
        pending = pending,
    }

    local function try_label(session_id, expected_label, attempt)
        if not session_id or manual[session_id] then
            pending[session_id] = nil
            return false
        end

        local bead_id = M.parse_bead_label(expected_label)
        if not bead_id then
            pending[session_id] = nil
            return false
        end

        local cwd = resolve_session_cwd(session_id)
        if not cwd then
            if attempt < max_attempts and type(api.after) == "function" then
                pending[session_id] = expected_label
                api.after(retry_delay, function()
                    if pending[session_id] == expected_label and not manual[session_id] then
                        try_label(session_id, expected_label, attempt + 1)
                    end
                end)
            else
                pending[session_id] = nil
            end
            return false
        end

        pending[session_id] = nil

        local title = resolve_bead_title(cwd, bead_id)
        if not title then
            return false
        end

        local repo = resolve_repo_name(cwd)
        local target = M.format_label(expected_label, repo, title, max_label_bytes)
        if target == "" or target == expected_label then
            return false
        end

        -- Re-verify the session still has its original bead-ID label right before
        -- writing so a manual rename made while `bd`/`git` was running is never
        -- overwritten.
        if manual[session_id] then
            return false
        end
        local view = api.call("session.view", { session_id = session_id })
        if type(view) ~= "table" or view.label ~= expected_label then
            return false
        end

        managed[session_id] = target
        local res, err = api.call("session.set_label", {
            session_id = session_id,
            label = target,
        })
        if not res then
            managed[session_id] = nil
            log_msg("bead-session-labels: failed to label " .. session_id .. ": " .. tostring(err))
            return false
        end

        return true
    end

    function controller.handle_session_created(_, ev)
        local sess = type(ev) == "table"
            and (ev.session or (type(ev.payload) == "table" and ev.payload.session))
        if type(sess) ~= "table" then
            return
        end
        local sid = sess.session_id
        local label = sess.label
        if sid and M.parse_bead_label(label) then
            manual[sid] = nil
            try_label(sid, label, 1)
        end
    end

    function controller.handle_session_label_changed(ctx, ev)
        local sid = (type(ev) == "table" and ev.session_id)
            or (type(ctx) == "table" and ctx.session_id)
        local new_label = type(ev) == "table"
            and (ev.label or (type(ev.payload) == "table" and ev.payload.label))
        if not sid then
            return
        end
        if managed[sid] ~= nil and new_label == managed[sid] then
            return
        end
        manual[sid] = true
        managed[sid] = nil
        pending[sid] = nil
    end

    function controller.handle_session_destroyed(ctx, ev)
        local sid = (
            type(ev) == "table"
            and (ev.session_id or (type(ev.payload) == "table" and ev.payload.session_id))
        ) or (type(ctx) == "table" and ctx.session_id)
        if not sid then
            return
        end
        managed[sid] = nil
        manual[sid] = nil
        pending[sid] = nil
    end

    function controller.scan_existing()
        local listing = api.call("session.list")
        if type(listing) ~= "table" or type(listing.sessions) ~= "table" then
            return
        end
        for _, sess in ipairs(listing.sessions) do
            if type(sess) == "table" and sess.session_id and M.parse_bead_label(sess.label) then
                try_label(sess.session_id, sess.label, 1)
            end
        end
    end

    function controller.start()
        api.on("session_created", controller.handle_session_created)
        api.on("session_label_changed", controller.handle_session_label_changed)
        api.on("session_destroyed", controller.handle_session_destroyed)
        -- `rex do --all` attaches to existing sessions only after the top-level
        -- script returns and enters the event loop, so defer the initial scan.
        if type(api.after) == "function" then
            api.after(0.05, controller.scan_existing)
        else
            controller.scan_existing()
        end
    end

    return controller
end

if _G.rex ~= nil and not _G.REX_BEAD_LABELS_NO_AUTOSTART then
    local args = type(_G.rex.args) == "table" and _G.rex.args or {}
    local ctrl = M.new_controller({
        rex = _G.rex,
        git_bin = args.git or "git",
        bd_bin = args.bd or "bd",
    })
    ctrl.start()
    -- Returning a module table with functions makes `rex do` fail when encoding
    -- the script result as JSON.
    return nil
end

return M
