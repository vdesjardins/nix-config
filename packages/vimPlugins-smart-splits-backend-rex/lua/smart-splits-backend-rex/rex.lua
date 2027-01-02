local config = require("smart-splits-backend-rex.config")

local M = {}

---@alias RexBackend.Direction 'left'|'right'|'up'|'down'

local VALID_DIRECTIONS = {
    left = true,
    right = true,
    up = true,
    down = true,
}

local SPLIT_DIRECTIONS = {
    left = "left",
    right = "right",
    up = "above",
    down = "below",
}

local SCRIPT_DIR = "scripts/smart-splits-backend-rex/"

---Resolve a script executed by Rex's own Lua runtime (`rex do`).
---@param name string
---@return string|nil
local function script_path(name)
    local found = vim.api.nvim_get_runtime_file(SCRIPT_DIR .. name, false)[1]
    if found and #found > 0 then
        return found
    end
    local source = debug.getinfo(1, "S").source
    if type(source) == "string" and source:sub(1, 1) == "@" then
        local plugin_root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(source:sub(2))))
        local candidate = plugin_root .. "/" .. SCRIPT_DIR .. name
        if vim.uv.fs_stat(candidate) then
            return candidate
        end
    end
    return nil
end

---@param cmd string[]
---@param timeout integer
---@return string|nil stdout, integer code
local function default_runner(cmd, timeout)
    local ok, result = pcall(function()
        return vim.system(cmd, { text = true, timeout = timeout }):wait()
    end)
    if not ok or type(result) ~= "table" then
        return nil, -1
    end
    return result.stdout or "", result.code
end

---@return boolean
local function default_executable()
    return vim.fn.executable("rex") == 1
end

local runner = default_runner
local executable = default_executable

---Replace process runner and executable probe. For tests only.
---@param run? fun(cmd: string[], timeout: integer):string|nil, integer
---@param is_exec? fun():boolean
function M.set_runner(run, is_exec)
    runner = run or default_runner
    executable = is_exec or default_executable
end

function M.reset_runner()
    runner = default_runner
    executable = default_executable
end

---@param direction string
---@return boolean
function M.is_valid_direction(direction)
    return VALID_DIRECTIONS[direction] == true
end

---@return string|nil
function M.block_id()
    local block = vim.env.REX_BLOCK
    if type(block) ~= "string" or #block == 0 then
        return nil
    end
    return block
end

---@return boolean
function M.is_in_session()
    return M.block_id() ~= nil
end

---@return boolean
function M.is_executable()
    return executable()
end

---@param args (string|number)[]
---@return string[]
function M.argv(args)
    local cmd = { "rex", "--autostart=false" }
    for _, arg in ipairs(args) do
        table.insert(cmd, tostring(arg))
    end
    return cmd
end

---@param args (string|number)[]
---@return string|nil stdout, integer code
function M.exec(args)
    return runner(M.argv(args), config.options.timeout)
end

---@param args (string|number)[]
---@return boolean
function M.exec_ok(args)
    local _, code = M.exec(args)
    return code == 0
end

---@param args (string|number)[]
---@return table|nil
function M.exec_json(args)
    local out, code = M.exec(args)
    if code ~= 0 or not out or #vim.trim(out) == 0 then
        return nil
    end
    local ok, decoded = pcall(vim.json.decode, out)
    if not ok or type(decoded) ~= "table" then
        return nil
    end
    return decoded
end

---@return string|nil
function M.version()
    local out, code = runner({ "rex", "version" }, config.options.timeout)
    if code ~= 0 or not out then
        return nil
    end
    local lines = vim.split(vim.trim(out), "\n", { trimempty = true })
    return lines[1]
end

---@return table|nil
function M.whoami()
    return M.exec_json({ "whoami", "--json" })
end

---@return table|nil
function M.keymap()
    return M.exec_json({ "keymap", "--json" })
end

---@return { zoomed: boolean, block_count: integer, focused_block_id?: string }|nil
function M.view_state()
    local block = M.block_id()
    local script = script_path("view_state.lua")
    if not block or not script then
        return nil
    end
    return M.exec_json({
        "do",
        "-s",
        block,
        script,
        "block_id=" .. block,
        "--json",
    })
end

---@param direction RexBackend.Direction
---@param wrap? boolean
---@return boolean
function M.focus(direction, wrap)
    local block = M.block_id()
    if not block or not M.is_valid_direction(direction) then
        return false
    end
    local args = { "focus", direction, "-s", block }
    if wrap then
        table.insert(args, "--wrap")
    end
    return M.exec_ok(args)
end

---@param direction RexBackend.Direction
---@return boolean
function M.split(direction)
    local block = M.block_id()
    local split_dir = SPLIT_DIRECTIONS[direction]
    if not block or not split_dir then
        return false
    end
    return M.exec_ok({ "split", "-s", block, "-b", block, "--split=" .. split_dir })
end

---@param direction RexBackend.Direction
---@param amount number
---@return boolean
function M.resize_pane(direction, amount)
    local block = M.block_id()
    local script = script_path("resize_pane.lua")
    if not block or not script or not M.is_valid_direction(direction) then
        return false
    end
    local result = M.exec_json({
        "do",
        "-s",
        block,
        "-b",
        block,
        script,
        "dir=" .. direction,
        "amount=" .. tostring(amount),
        "--json",
    })
    return type(result) == "table" and result.resized == true
end

return M
