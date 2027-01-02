---@module 'smart-splits.backend'

local config = require("smart-splits-backend-rex.config")
local health = require("smart-splits-backend-rex.health")
local move = require("smart-splits-backend-rex.move")
local resize = require("smart-splits-backend-rex.resize")
local rex = require("smart-splits-backend-rex.rex")

---@type SmartSplitsBackend
local M = {
    name = "rex",
    protocol_version = "3.0.0",
    ---@param opts? RexBackend.PartialConfig
    setup = function(opts)
        config.setup(opts)
    end,
    ---Cheap and side-effect free: Rex sets `$REX_BLOCK` for every terminal block.
    detect = function()
        return config.options.enable and rex.is_in_session() and rex.is_executable()
    end,
    move = move.move,
    resize = resize.resize,
    health = health.report,
}

return M
