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

local function any_block(node)
    return node.block_id or any_block(node.split.before)
end

local function bounds(node)
    if node.rect then
        return node.rect
    end
    local a, b = bounds(node.split.before), bounds(node.split.after)
    local x, y = math.min(a[1], b[1]), math.min(a[2], b[2])
    return {
        x,
        y,
        math.max(a[1] + a[3], b[1] + b[3]) - x,
        math.max(a[2] + a[4], b[2] + b[4]) - y,
    }
end

-- The parts of a chain of same-direction splits, in layout order.
local function parts(node, direction, list)
    list = list or {}
    if node.split and node.split.direction == direction then
        parts(node.split.before, direction, list)
        parts(node.split.after, direction, list)
    else
        list[#list + 1] = node
    end
    return list
end

-- The outermost split of that direction that holds the block.
local function outermost(node, block_id, direction)
    while node.split do
        if node.split.direction == direction then
            return node
        end
        node = contains(node.split.before, block_id) and node.split.before or node.split.after
    end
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

-- Put the block beside a block or a whole split.
local function place(session_id, block_id, anchor, direction, side)
    if anchor.block_id then
        check(rex.call("session.move_block", {
            session_id = session_id,
            block_id = block_id,
            anchor_block_id = anchor.block_id,
            direction = direction,
            side = side,
        }))
        return
    end

    -- session.move_block only takes a block as its anchor, so a placeholder
    -- claims the space and then trades places with the pane.
    local created = check(rex.call("session.new_split", {
        session_id = session_id,
        anchor_id = anchor.split.split_id,
        direction = direction,
        side = side,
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

-- Put the block along a whole window edge, beside everything else.
local function move_to_edge(session_id, root, block_id, move)
    local first, second = root.split.before.block_id, root.split.after.block_id
    local anchor = root
    if first and second then
        anchor = { block_id = first == block_id and second or first }
    end
    place(session_id, block_id, anchor, move.direction, move.side)
end

-- The columns (or rows) around the block, when a move to that side would take
-- it out of its own. Rows only count when the root splits into them: any other
-- vertical split is the stack inside a column.
local function crossing(root, block_id, rect, move)
    local group
    if move.direction == "horizontal" then
        group = outermost(root, block_id, "horizontal")
    elseif root.split and root.split.direction == "vertical" then
        group = root
    end
    if not group then
        return
    end
    local columns = parts(group, move.direction)
    for index, column in ipairs(columns) do
        if contains(column, block_id) then
            local target = index + (move.side == "after" and 1 or -1)
            local start, size = 1, 3
            if move.direction == "vertical" then
                start, size = 2, 4
            end
            local outer = bounds(column)
            local near, far = rect[start], outer[start]
            if move.side == "after" then
                near, far = near + rect[size], far + outer[size]
            end
            -- A pane with a neighbour inside its column only swaps with it.
            if columns[target] and math.abs(near - far) < EPSILON then
                return columns, index, target
            end
            return
        end
    end
end

-- Give a removed column's share to the one that received its pane, so the
-- other columns keep their size.
local function restore_sizes(session_id, block_id, direction, sizes)
    local view = check(rex.session.view())
    local root = locate(view, block_id)
    local group = root and outermost(root, block_id, direction)
    if not group then
        return
    end

    local function resize(node)
        if not (node.split and node.split.direction == direction) then
            for id, size in pairs(sizes) do
                if contains(node, id) then
                    return size
                end
            end
            return 0
        end
        local before = resize(node.split.before)
        local total = before + resize(node.split.after)
        check(rex.call("session.resize_pane", {
            session_id = session_id,
            before_block_id = any_block(node.split.before),
            after_block_id = any_block(node.split.after),
            direction = direction,
            ratio = before / total,
        }))
        return total
    end

    resize(group)
end

-- Take the block out of its column and into the neighbouring one, beside the
-- pane (or group) it overlaps most, on the side its own centre lies.
local function move_across(session_id, block_id, rect, move, columns, index, target)
    local direction, start, size = "vertical", 2, 4
    local length = 3
    if move.direction == "vertical" then
        direction, start, size = "horizontal", 1, 3
        length = 4
    end

    local anchor, best, side
    for _, part in ipairs(parts(columns[target], direction)) do
        local other = bounds(part)
        local overlap = math.min(rect[start] + rect[size], other[start] + other[size])
            - math.max(rect[start], other[start])
        if not best or overlap > best + EPSILON then
            anchor, best = part, overlap
            local centre = rect[start] + rect[size] / 2
            side = centre > other[start] + other[size] / 2 + EPSILON and "after" or "before"
        end
    end

    local sizes
    if columns[index].block_id then
        sizes = {}
        for i, column in ipairs(columns) do
            if i ~= index then
                local share = bounds(column)[length]
                if i == target then
                    share = share + rect[length]
                end
                sizes[any_block(column)] = share
            end
        end
    end

    place(session_id, block_id, anchor, direction, side)
    if sizes then
        restore_sizes(session_id, block_id, move.direction, sizes)
    end
end

for side, move in pairs(moves) do
    local name = "pane_move_" .. side
    rex.action({
        name = name,
        title = "Move Pane " .. side:sub(1, 1):upper() .. side:sub(2),
        description = "Swap with the pane on that side, join the next column, or take the window edge",
        keywords = "rotate orientation layout split column row",
        run = function(ctx)
            local view = check(rex.session.view())
            local root, rect = locate(view, ctx.block_id)
            -- Zoomed and floating panes keep the client's own behaviour.
            if not root then
                rex.client.queue("pane.move." .. side)
                return
            end
            local columns, index, target = crossing(root, ctx.block_id, rect, move)
            if columns then
                move_across(view.session_id, ctx.block_id, rect, move, columns, index, target)
                return
            end
            if not on_edge(rect, side) then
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
