local sleep = "@sleep@"

local EPSILON = 1e-6

local moves = {
    left = { key = "h", direction = "horizontal", side = "before" },
    down = { key = "j", direction = "vertical", side = "after" },
    up = { key = "k", direction = "vertical", side = "before" },
    right = { key = "l", direction = "horizontal", side = "after" },
}

local function check(value, err)
    if err ~= nil then
        error(err, 0)
    end
    return value
end

local function contains(node, block_id)
    if node.block_id then
        return node.block_id == block_id and node or nil
    end
    return contains(node.split.before, block_id) or contains(node.split.after, block_id)
end

-- The tiled layout that holds the block, unless a zoom hides it.
local function locate(view, block_id)
    for _, window in ipairs(view.windows or {}) do
        if window.zoomed_block_id == nil and window.tiled_zoomed_block_id == nil then
            for _, layer in ipairs(window.layers or {}) do
                if layer.kind == "tiled" then
                    local leaf = contains(layer.layout, block_id)
                    if leaf then
                        return layer.layout, leaf.rect
                    end
                end
            end
        end
    end
end

local function on_edge(rect, side)
    local x, y, w, h = rect[1], rect[2], rect[3], rect[4]
    if side == "left" then
        return x < EPSILON
    elseif side == "right" then
        return x + w > 1 - EPSILON
    elseif side == "up" then
        return y < EPSILON
    end
    return y + h > 1 - EPSILON
end

-- Put the block along a whole window edge, beside everything else.
local function move_to_edge(session_id, root, block_id, move)
    local first, second = root.split.before.block_id, root.split.after.block_id
    if first and second then
        check(rex.call("session.move_block", {
            session_id = session_id,
            block_id = block_id,
            anchor_block_id = first == block_id and second or first,
            direction = move.direction,
            side = move.side,
        }))
        return
    end

    -- session.move_block only takes a block as its anchor, so a placeholder
    -- claims the window edge and then trades places with the pane.
    local created = check(rex.call("session.new_split", {
        session_id = session_id,
        anchor_id = root.split.split_id,
        direction = move.direction,
        side = move.side,
        layout = rex.layout.block({
            flavor = "com.superlogical.terminal.shell",
            options = { shell = "none", command = { sleep, "10" } },
        }),
    }))
    local placeholder = created.block_ids[1]
    local _, swap_err = rex.call("session.swap_blocks", {
        session_id = session_id,
        block_id = block_id,
        other_block_id = placeholder,
    })
    check(rex.call("block.close", { session_id = session_id, block_id = placeholder }))
    check(nil, swap_err)
end

for side, move in pairs(moves) do
    local name = "pane_move_" .. side
    rex.action({
        name = name,
        title = "Move Pane " .. side:sub(1, 1):upper() .. side:sub(2),
        description = "Swap with the pane on that side, or take the whole window edge",
        keywords = "rotate orientation layout split",
        run = function(ctx)
            local view = check(rex.session.view())
            local root, rect = locate(view, ctx.block_id)
            -- Zoomed and floating panes keep the client's own behaviour.
            if not root or not on_edge(rect, side) then
                rex.client.queue("pane.move." .. side)
                return
            end
            local across
            if move.direction == "horizontal" then
                across = rect[4]
            else
                across = rect[3]
            end
            -- A pane spanning the whole edge is already there.
            if across < 1 - EPSILON then
                move_to_edge(view.session_id, root, ctx.block_id, move)
            end
        end,
    })
    rex.bind("ctrl+alt+" .. move.key, name)
end
