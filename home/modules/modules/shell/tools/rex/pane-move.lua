local sleep = "@sleep@"

local EPSILON = 1e-6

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

local function leaves(node, list)
    list = list or {}
    if node.block_id then
        list[#list + 1] = node.block_id
    else
        leaves(node.split.before, list)
        leaves(node.split.after, list)
    end
    return list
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

-- The columns around the block and the index of the column containing it.
local function columns_of(root, block_id)
    local group = outermost(root, block_id, "horizontal")
    if not group then
        return { root }, 1
    end
    local columns = parts(group, "horizontal")
    for index, column in ipairs(columns) do
        if contains(column, block_id) then
            return columns, index
        end
    end
    return { root }, 1
end

local function placeholder_block()
    return rex.layout.block({
        flavor = "com.superlogical.terminal.shell",
        options = { shell = "none", command = { sleep, "10" } },
    })
end

-- Clone a split subtree's shape and ratios with placeholder blocks.
local function clone_placeholders(node)
    if node.block_id then
        return placeholder_block()
    end
    local make = node.split.direction == "horizontal" and rex.layout.horizontal
        or rex.layout.vertical
    return make(
        node.split.ratio or 0.5,
        clone_placeholders(node.split.before),
        clone_placeholders(node.split.after)
    )
end

-- Put a single block beside a block or a whole split.
local function place(session_id, block_id, anchor, direction, side, ratio)
    if anchor.block_id then
        local args = {
            session_id = session_id,
            block_id = block_id,
            anchor_block_id = anchor.block_id,
            direction = direction,
            side = side,
        }
        if ratio ~= nil then
            args.ratio = ratio
        end
        check(rex.call("session.move_block", args))
        return
    end

    -- session.move_block only takes a block as its anchor, so a placeholder
    -- claims the space and then trades places with the pane.
    local args = {
        session_id = session_id,
        anchor_id = anchor.split.split_id,
        direction = direction,
        side = side,
        layout = placeholder_block(),
    }
    if ratio ~= nil then
        args.ratio = ratio
    end
    local created = check(rex.call("session.new_split", args))
    local placeholder = created.block_ids[1]
    local _, swap_err = rex.call("session.swap_blocks", {
        session_id = session_id,
        block_id = block_id,
        other_block_id = placeholder,
    })
    check(rex.call("block.close", { session_id = session_id, block_id = placeholder }))
    check(nil, swap_err)
end

-- Move an arbitrary subtree beside another block or split, preserving its
-- internal split tree and ratios.
local function move_subtree(session_id, src, dst, direction, side)
    if src.block_id then
        place(session_id, src.block_id, dst, direction, side)
        return
    end

    local orig_ids = leaves(src)
    local created = check(rex.call("session.new_split", {
        session_id = session_id,
        anchor_id = dst.block_id or dst.split.split_id,
        direction = direction,
        side = side,
        layout = clone_placeholders(src),
    }))
    local placeholders = created.block_ids
    local swap_err
    for i, orig_id in ipairs(orig_ids) do
        local _, err = rex.call("session.swap_blocks", {
            session_id = session_id,
            block_id = orig_id,
            other_block_id = placeholders[i],
        })
        if err ~= nil and swap_err == nil then
            swap_err = err
        end
    end
    for _, placeholder in ipairs(placeholders) do
        check(rex.call("block.close", { session_id = session_id, block_id = placeholder }))
    end
    check(nil, swap_err)
end

-- Swap two adjacent sibling subtrees in a horizontal or vertical chain,
-- moving whichever side has fewer leaves to minimize placeholder blocks.
local function swap_adjacent(session_id, first, second, direction)
    if first.block_id and second.block_id then
        check(rex.call("session.swap_blocks", {
            session_id = session_id,
            block_id = first.block_id,
            other_block_id = second.block_id,
        }))
        return
    end
    if #leaves(first) <= #leaves(second) then
        move_subtree(session_id, first, second, direction, "after")
    else
        move_subtree(session_id, second, first, direction, "before")
    end
end

-- Restore split ratios along a column chain (horizontal) or stack (vertical).
local function restore_sizes(session_id, block_id, direction, sizes)
    local view = check(rex.session.view())
    local root = locate(view, block_id)
    if not root then
        return
    end
    local group
    if direction == "horizontal" then
        group = outermost(root, block_id, "horizontal")
    else
        local columns, index = columns_of(root, block_id)
        local column = columns[index]
        if column and column.split and column.split.direction == "vertical" then
            group = column
        end
    end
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
        if total > EPSILON and before > EPSILON and before < total - EPSILON then
            check(rex.call("session.resize_pane", {
                session_id = session_id,
                before_block_id = any_block(node.split.before),
                after_block_id = any_block(node.split.after),
                direction = direction,
                ratio = before / total,
            }))
        end
        return total
    end

    resize(group)
end

-- Move the whole column containing block_id one slot left ("before") or right ("after").
local function move_column(session_id, root, block_id, side)
    local columns, index = columns_of(root, block_id)
    local target = index + (side == "after" and 1 or -1)
    if not columns[target] then
        return
    end

    local sizes = {}
    for _, column in ipairs(columns) do
        sizes[any_block(column)] = bounds(column)[3]
    end

    if side == "before" then
        swap_adjacent(session_id, columns[target], columns[index], "horizontal")
    else
        swap_adjacent(session_id, columns[index], columns[target], "horizontal")
    end
    restore_sizes(session_id, block_id, "horizontal", sizes)
end

-- Move block_id up ("before") or down ("after") within its column.
local function move_in_column(session_id, root, block_id, side)
    local columns, index = columns_of(root, block_id)
    local column = columns[index]
    if column.block_id then
        return
    end

    local stack = parts(column, "vertical")
    local pos
    for i, item in ipairs(stack) do
        if contains(item, block_id) then
            pos = i
            break
        end
    end
    local target = pos and (pos + (side == "after" and 1 or -1))
    if not (target and stack[target]) then
        return
    end

    local sizes = {}
    for _, item in ipairs(stack) do
        sizes[any_block(item)] = bounds(item)[4]
    end

    if side == "before" then
        swap_adjacent(session_id, stack[target], stack[pos], "vertical")
    else
        swap_adjacent(session_id, stack[pos], stack[target], "vertical")
    end
    restore_sizes(session_id, block_id, "vertical", sizes)
end

-- Niri consume-or-expel-window-left / right:
-- - Alone in its column: consume into the neighbouring column on `side`,
--   appending to its vertical stack and giving the freed width to that column.
-- - Stacked in a multi-pane column: expel out into its own new column on `side`.
local function consume_or_expel(session_id, root, block_id, side)
    local columns, index = columns_of(root, block_id)
    local column = columns[index]

    if column.block_id == block_id then
        local target = index + (side == "after" and 1 or -1)
        if not columns[target] then
            return
        end

        local sizes = {}
        local freed = bounds(column)[3]
        for i, col in ipairs(columns) do
            if i ~= index then
                local share = bounds(col)[3]
                if i == target then
                    share = share + freed
                end
                sizes[any_block(col)] = share
            end
        end

        local count = #parts(columns[target], "vertical")
        local ratio = count / (count + 1)
        place(session_id, block_id, columns[target], "vertical", "after", ratio)
        restore_sizes(session_id, block_id, "horizontal", sizes)
        return
    end

    place(session_id, block_id, column, "horizontal", side)
end

local column_moves = {
    left = { key = "h", side = "before", title = "Move Column Left" },
    right = { key = "l", side = "after", title = "Move Column Right" },
}

for dir, move in pairs(column_moves) do
    local name = "pane_move_" .. dir
    rex.action({
        name = name,
        title = move.title,
        description = "Move the whole column containing the focused pane " .. dir,
        keywords = "column move layout niri",
        run = function(ctx)
            local view = check(rex.session.view())
            local root = locate(view, ctx.block_id)
            -- Zoomed and floating panes keep the client's own behaviour.
            if not root then
                rex.client.queue("pane.move." .. dir)
                return
            end
            move_column(view.session_id, root, ctx.block_id, move.side)
        end,
    })
    rex.bind("ctrl+alt+" .. move.key, name)
end

local vertical_moves = {
    down = { key = "j", side = "after", title = "Move Pane Down" },
    up = { key = "k", side = "before", title = "Move Pane Up" },
}

for dir, move in pairs(vertical_moves) do
    local name = "pane_move_" .. dir
    rex.action({
        name = name,
        title = move.title,
        description = "Move the focused pane " .. dir .. " within its column",
        keywords = "pane move stack column niri",
        run = function(ctx)
            local view = check(rex.session.view())
            local root = locate(view, ctx.block_id)
            if not root then
                rex.client.queue("pane.move." .. dir)
                return
            end
            move_in_column(view.session_id, root, ctx.block_id, move.side)
        end,
    })
    rex.bind("ctrl+alt+" .. move.key, name)
end

local stack_moves = {
    left = { key = "[", side = "before", title = "Consume or Expel Pane Left" },
    right = { key = "]", side = "after", title = "Consume or Expel Pane Right" },
}

for dir, move in pairs(stack_moves) do
    local name = "pane_consume_or_expel_" .. dir
    rex.action({
        name = name,
        title = move.title,
        description = "Consume a lone pane into the "
            .. dir
            .. " column, or expel a stacked pane to the "
            .. dir,
        keywords = "consume expel stack unstack column bracket niri",
        run = function(ctx)
            local view = check(rex.session.view())
            local root = locate(view, ctx.block_id)
            if not root then
                return
            end
            consume_or_expel(view.session_id, root, ctx.block_id, move.side)
        end,
    })
    rex.bind("ctrl+alt+" .. move.key, name)
end
