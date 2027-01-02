local dir = rex.args.dir
local amount = tonumber(rex.args.amount) or 1
local block_id = rex.block_id
local split_dir = (dir == "left" or dir == "right") and "horizontal" or "vertical"

local function contains(node, id)
    if node.block_id then
        return node.block_id == id and node or nil
    end
    return contains(node.split.before, id) or contains(node.split.after, id)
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

local view, err = rex.session.view()
if not view then
    error(err or "session.view failed", 0)
end

local root, leaf
for _, w in ipairs(view.windows or {}) do
    if w.zoomed_block_id == nil and w.tiled_zoomed_block_id == nil then
        for _, layer in ipairs(w.layers or {}) do
            if layer.kind == "tiled" and layer.layout then
                local found = contains(layer.layout, block_id)
                if found then
                    root = layer.layout
                    leaf = found
                    break
                end
            end
        end
    end
    if root then
        break
    end
end

if not root or not leaf then
    return { resized = false }
end

local innermost_before, innermost_after
local node = root
while node and node.split do
    local in_before = contains(node.split.before, block_id) ~= nil
    if node.split.direction == split_dir then
        if in_before then
            innermost_before = node
        else
            innermost_after = node
        end
    end
    node = in_before and node.split.before or node.split.after
end

local target = innermost_before or innermost_after
if not target then
    return { resized = false }
end

local span_idx = (split_dir == "horizontal") and 3 or 4
local block_span = leaf.rect and leaf.rect[span_idx] or 0
local split_span = bounds(target)[span_idx]
local size = rex.call("com.superlogical.terminal.size", {
    session_id = view.session_id,
    block_id = block_id,
})
local cells = size and ((split_dir == "horizontal") and size.columns or size.rows) or 0

local delta
if cells > 0 and block_span > 1e-6 and split_span > 1e-6 then
    delta = (amount / cells) * (block_span / split_span)
else
    delta = amount * 0.01
end

local sign = (dir == "right" or dir == "down") and 1 or -1
local old_ratio = target.split.ratio or 0.5
local new_ratio = math.max(0.05, math.min(0.95, old_ratio + sign * delta))
if math.abs(new_ratio - old_ratio) < 1e-6 then
    return { resized = false }
end

local _, resize_err = rex.call("session.resize_pane", {
    session_id = view.session_id,
    before_block_id = any_block(target.split.before),
    after_block_id = any_block(target.split.after),
    direction = split_dir,
    ratio = new_ratio,
})
return { resized = resize_err == nil, ratio = new_ratio, err = resize_err }
