---@class RexBackend.Config
---@field enable boolean whether this backend may be selected at all
---@field disable_nav_when_zoomed boolean refuse to move out of a zoomed Rex block
---@field resize_amount integer cells to resize by when the caller names no amount
---@field timeout integer milliseconds to wait for a `rex` invocation
---@field keys string[] Rex key chords checked by `:checkhealth` for Neovim forwarding

---@class RexBackend.PartialConfig
---@field enable? boolean
---@field disable_nav_when_zoomed? boolean
---@field resize_amount? integer
---@field timeout? integer
---@field keys? string[]

local M = {}

---@type RexBackend.Config
M.defaults = {
    enable = true,
    disable_nav_when_zoomed = true,
    resize_amount = 1,
    -- Runs on keypresses at window edges; degrade cleanly instead of stalling Neovim.
    timeout = 500,
    keys = {
        "ctrl+h",
        "ctrl+j",
        "ctrl+k",
        "ctrl+l",
        "alt+h",
        "alt+j",
        "alt+k",
        "alt+l",
        "alt+shift+h",
        "alt+shift+j",
        "alt+shift+k",
        "alt+shift+l",
    },
}

---@type RexBackend.Config
M.options = vim.deepcopy(M.defaults)

---@param opts? RexBackend.PartialConfig
---@return RexBackend.Config
function M.setup(opts)
    M.options = vim.tbl_deep_extend("force", M.defaults, opts or {})
    return M.options
end

return M
