local target = rex.args.block_id
local view, err = rex.session.view()
if not view then
    error(err or "session.view failed", 0)
end

for _, w in ipairs(view.windows or {}) do
    local found = false
    local count = 0
    for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
            count = count + 1
            if b.block_id == target then
                found = true
            end
        end
    end
    if found then
        return {
            zoomed = (w.zoomed_block_id ~= nil) or (w.tiled_zoomed_block_id ~= nil),
            block_count = count,
            focused_block_id = w.focused_block_id,
        }
    end
end

return { zoomed = false, block_count = 0 }
