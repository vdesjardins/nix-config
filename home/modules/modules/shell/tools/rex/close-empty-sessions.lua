-- Run with `rex do close-empty-sessions.lua --all grace=SECONDS`.
local grace = rex.args.grace or 2

-- Blocks of each session that Rex has not reported closed. A window closed with
-- undo keeps its blocks running while session.view and session.list_blocks both
-- omit them, so an empty listing alone does not prove a session is empty.
local live = {}
local pending = {}

local function blocks_of(session_id)
    local result = rex.call("session.list_blocks", { session_id = session_id })
    if not result then
        return nil
    end
    local ids = {}
    for _, block in ipairs(result.blocks or {}) do
        ids[block.block_id] = true
    end
    return ids
end

local function sessions()
    local result = rex.call("session.list")
    return result and result.sessions
end

local function moved_elsewhere(session_id, block_id)
    for _, other in ipairs(sessions() or {}) do
        if other.session_id ~= session_id and (blocks_of(other.session_id) or {})[block_id] then
            return true
        end
    end
    return false
end

local function close_if_empty(session_id)
    pending[session_id] = nil
    local view = rex.call("session.view", { session_id = session_id })
    -- Revision 0 is a session that nothing has been added to yet.
    if not view or view.revision == 0 or #(view.windows or {}) > 0 then
        return
    end
    local listed = blocks_of(session_id)
    if not listed or next(listed) then
        return
    end
    for block_id in pairs(live[session_id] or {}) do
        if not moved_elsewhere(session_id, block_id) then
            return
        end
        live[session_id][block_id] = nil
    end
    local _, err = rex.call("session.destroy", { session_id = session_id })
    if err then
        print("failed to close " .. session_id .. ": " .. err)
    else
        print("closed empty session " .. (view.label or session_id))
    end
end

local function schedule(session_id)
    if pending[session_id] then
        pending[session_id]:cancel()
    end
    pending[session_id] = rex.after(grace, function()
        close_if_empty(session_id)
    end)
end

local function remember(session_id)
    local listed = blocks_of(session_id)
    if not listed then
        return
    end
    live[session_id] = live[session_id] or {}
    for block_id in pairs(listed) do
        live[session_id][block_id] = true
    end
end

rex.on("block_created", function(ctx, ev)
    live[ctx.session_id] = live[ctx.session_id] or {}
    live[ctx.session_id][ev.block_id] = true
end)

rex.on("block_closed", function(ctx, ev)
    if live[ctx.session_id] then
        live[ctx.session_id][ev.block_id] = nil
    end
    -- "session" means the session or the whole server is already going away.
    if ev.reason ~= "session" then
        schedule(ctx.session_id)
    end
end)

-- Also covers windows that leave without closing a block, such as a transfer.
rex.on("session_view_changed", function(ctx)
    remember(ctx.session_id)
    schedule(ctx.session_id)
end)

-- A new session's first blocks come without block_created events.
rex.on("session_created", function(_, ev)
    remember(ev.session.session_id)
end)

rex.on("session_destroyed", function(_, ev)
    live[ev.session_id] = nil
    if pending[ev.session_id] then
        pending[ev.session_id]:cancel()
        pending[ev.session_id] = nil
    end
end)

-- Sessions that predate the watcher. The script attaches to them only after its
-- top level returns, and session.list_blocks fails until then.
rex.after(0, function()
    for _, session in ipairs(assert(sessions(), "cannot list sessions")) do
        remember(session.session_id)
        schedule(session.session_id)
    end
end)
