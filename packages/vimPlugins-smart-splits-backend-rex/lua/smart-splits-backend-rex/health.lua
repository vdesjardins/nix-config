local config = require("smart-splits-backend-rex.config")
local rex = require("smart-splits-backend-rex.rex")

local M = {}

---@param msg string
---@param ... any
local function ok(msg, ...)
    vim.health.ok(msg:format(...))
end

---@param msg string
---@param ... any
local function info(msg, ...)
    vim.health.info(msg:format(...))
end

---@param msg string
---@param ... any
local function warn(msg, ...)
    vim.health.warn(msg:format(...))
end

---@param msg string
---@param ... any
local function err(msg, ...)
    vim.health.error(msg:format(...))
end

---@param in_session boolean
---@return boolean binary_ok
local function check_binary(in_session)
    if not rex.is_executable() then
        if in_session then
            err("`rex` is not on $PATH")
        else
            info("`rex` is not on $PATH")
        end
        return false
    end

    local version = rex.version()
    if version then
        ok("%s", version)
    else
        warn("`rex version` did not answer")
    end
    return true
end

local function check_bindings()
    local keymap = rex.keymap()
    if not keymap or type(keymap.bindings) ~= "table" then
        warn("could not read Rex keymap (`rex keymap --json` failed)")
        return
    end

    -- Bindings are listed top-of-stack first; keep the winning binding per chord.
    local top = {}
    for _, binding in ipairs(keymap.bindings) do
        local keys = binding.keys
        if type(keys) == "table" and #keys == 1 and type(keys[1]) == "string" then
            local chord = keys[1]
            if top[chord] == nil then
                top[chord] = binding.action or ""
            end
        end
    end

    local custom = {}
    local builtin_pane = {}
    local unbound = {}

    for _, chord in ipairs(config.options.keys or {}) do
        local action = top[chord]
        if action == nil or action == "" then
            table.insert(unbound, chord)
        elseif action:match("^pane%.") then
            table.insert(builtin_pane, chord)
        else
            table.insert(custom, chord)
        end
    end

    if #custom > 0 then
        ok(
            "Rex keys bound to custom actions (can forward to Neovim): %s",
            table.concat(custom, ", ")
        )
    end
    if #builtin_pane > 0 then
        info(
            "Rex keys bound directly to built-in pane actions (not forwarding to Neovim): %s",
            table.concat(builtin_pane, ", ")
        )
    end
    if #unbound > 0 then
        info("Rex keys unbound (passed straight to terminal): %s", table.concat(unbound, ", "))
    end
end

local function check_session()
    local block = rex.block_id()
    if not block then
        info("$REX_BLOCK is not set, this Neovim is not running inside Rex")
        return
    end
    ok("$REX_BLOCK: %s", block)

    local whoami = rex.whoami()
    if not whoami then
        err("Rex server is not reachable (`rex --autostart=false whoami --json` failed)")
        return
    end

    local detail = whoami.endpoint or whoami.session_id or "connected"
    ok("Rex server reachable (%s)", detail)

    check_bindings()
end

---Called by core under a header it emits itself, for every validated backend.
function M.report()
    local in_session = rex.is_in_session()
    local binary_ok = check_binary(in_session)
    if binary_ok or not in_session then
        check_session()
    end
    info("enable: %s", vim.inspect(config.options.enable))
    info("disable_nav_when_zoomed: %s", vim.inspect(config.options.disable_nav_when_zoomed))
    info("resize_amount: %s", vim.inspect(config.options.resize_amount))
    info("timeout: %sms", vim.inspect(config.options.timeout))
end

---Entry point for `:checkhealth smart-splits-backend-rex`.
function M.check()
    vim.health.start("smart-splits-backend-rex")
    M.report()
end

return M
