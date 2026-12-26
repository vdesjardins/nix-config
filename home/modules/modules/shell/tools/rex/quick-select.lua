local command = { "@python@", "@script@", "--rex", "@rex@", "--patterns", "@patterns@" }

local function find_rect(node, block_id)
    if type(node) ~= "table" then
        return nil
    end
    if node.block_id == block_id then
        return node.rect
    end
    if type(node.split) ~= "table" then
        return nil
    end
    return find_rect(node.split.before, block_id) or find_rect(node.split.after, block_id)
end

-- Where the block is on screen, as fractions of its window.
local function locate(view, block_id)
    for _, window in ipairs(view.windows or {}) do
        for _, layer in ipairs(window.layers or {}) do
            local rect = find_rect(layer.layout, block_id)
            if rect then
                local zoomed = window.zoomed_block_id == block_id
                    or window.tiled_zoomed_block_id == block_id
                return window.window_id, zoomed and { 0, 0, 1, 1 } or rect
            end
        end
    end
end

rex.action({
    name = "quick_select",
    title = "Quick Select",
    description = "Label URLs, paths, hashes and more, then copy one by typing its hint",
    keywords = "hints fingers thumbs copy url path",
    run = function(ctx)
        local view, err = rex.session.view()
        if err ~= nil then
            error(err, 0)
        end
        local window_id, rect = locate(view, ctx.block_id)
        if not window_id then
            error("quick_select: no visible pane to read", 0)
        end

        local argv = {}
        for i, arg in ipairs(command) do
            argv[i] = arg
        end
        argv[#argv + 1] = "--session"
        argv[#argv + 1] = view.session_id
        argv[#argv + 1] = "--source"
        argv[#argv + 1] = ctx.block_id

        local _, layer_err = rex.session.new_layer({
            window_id = window_id,
            bounds = rect,
            focus = true,
            layout = rex.layout.block({
                flavor = "com.superlogical.terminal.shell",
                label = "quick-select",
                options = { shell = "none", command = argv },
            }),
        })
        if layer_err ~= nil then
            error(layer_err, 0)
        end
    end,
})

rex.bind("ctrl+space>f", "quick_select")
