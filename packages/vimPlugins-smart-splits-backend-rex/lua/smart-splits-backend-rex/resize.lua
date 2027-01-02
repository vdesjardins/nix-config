local config = require("smart-splits-backend-rex.config")
local rex = require("smart-splits-backend-rex.rex")

local M = {}

---@param direction SmartSplitsDirection
---@param opts? SmartSplitsBackendResizeOpts
---@return boolean
function M.resize(direction, opts)
    opts = opts or {}
    if
        not config.options.enable
        or not rex.is_in_session()
        or not rex.is_valid_direction(direction)
    then
        return false
    end

    local amount = opts.amount or config.options.resize_amount
    if type(amount) ~= "number" or amount <= 0 then
        return false
    end

    return rex.resize_pane(direction, amount)
end

return M
