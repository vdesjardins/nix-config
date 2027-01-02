local config = require("smart-splits-backend-rex.config")
local rex = require("smart-splits-backend-rex.rex")

local M = {}

---@param direction SmartSplitsDirection
---@param opts? SmartSplitsBackendMoveOpts
---@return boolean
function M.move(direction, opts)
    opts = opts or {}
    if
        not config.options.enable
        or not rex.is_in_session()
        or not rex.is_valid_direction(direction)
    then
        return false
    end

    local state = rex.view_state()
    if not state then
        return false
    end

    -- A zoomed Rex block fills its window and session.focus_direction unzooms it;
    -- match smart-splits-backend-tmux by refusing navigation while zoomed.
    if config.options.disable_nav_when_zoomed and state.zoomed then
        return false
    end

    local at_edge = opts.at_edge or "stop"
    local block_count = state.block_count or 0

    if at_edge == "wrap" then
        -- With a single block there is nothing to wrap to; let Neovim wrap its windows.
        if block_count < 2 then
            return false
        end
        return rex.focus(direction, true)
    end

    if at_edge == "split" then
        if block_count >= 2 and rex.focus(direction, false) then
            local after = rex.view_state()
            if after and after.focused_block_id ~= rex.block_id() then
                return true
            end
        end
        return rex.split(direction)
    end

    return rex.focus(direction, false)
end

return M
