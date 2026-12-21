local wezterm = require("wezterm")

local split_nav = {}

-- if you are *NOT* lazy-loading smart-splits.nvim (recommended)
local function is_vim(pane)
    -- this is set by the plugin, and unset on ExitPre in Neovim
    return pane:get_user_vars().IS_NVIM == "true"
end

local direction_keys = {
    Left = "h",
    Down = "j",
    Up = "k",
    Right = "l",
    -- reverse lookup
    h = "Left",
    j = "Down",
    k = "Up",
    l = "Right",
}

local function mapping(key, mods, act)
    return {
        key = key,
        mods = mods,
        action = wezterm.action_callback(function(win, pane)
            if is_vim(pane) then
                -- pass the keys through to vim/nvim
                win:perform_action({ SendKey = { key = key, mods = mods } }, pane)
            else
                win:perform_action(act, pane)
            end
        end),
    }
end

function split_nav.configure(config)
    for _, key in ipairs({ "h", "j", "k", "l" }) do
        local direction = direction_keys[key]
        -- move between split panes
        table.insert(config.keys, mapping(key, "CTRL", { ActivatePaneDirection = direction }))
        -- resize panes: fine, then coarse with Shift
        table.insert(config.keys, mapping(key, "META", { AdjustPaneSize = { direction, 1 } }))
        table.insert(
            config.keys,
            mapping(key:upper(), "META|SHIFT", { AdjustPaneSize = { direction, 5 } })
        )
    end
end

return split_nav
