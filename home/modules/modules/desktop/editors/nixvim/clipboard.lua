-- Neovim skips its built-in OSC 52 provider whenever 'clipboard' is non-empty
-- (e.g. unnamedplus) to avoid blocking on OSC 52 read prompts/timeouts.
-- In Rex (whose systemd service has no WAYLAND_DISPLAY/DISPLAY, and which also
-- serves remote clients), over SSH, or when no local clipboard tool is usable,
-- configure OSC 52 for copy and a local cache for paste so yanks reach the
-- terminal/client clipboard while in-editor paste stays instant.
if vim.g.clipboard == nil then
    local function non_empty(val)
        return val ~= nil and val ~= ""
    end

    local in_tmux = non_empty(vim.env.TMUX) and vim.fn.executable("tmux") == 1
    local in_rex = vim.env.TERM_PROGRAM == "rex" or non_empty(vim.env.REX_BLOCK)
    local in_ssh = non_empty(vim.env.SSH_TTY) or non_empty(vim.env.SSH_CONNECTION)

    local has_local_provider = vim.fn.has("mac") == 1
        or (non_empty(vim.env.WAYLAND_DISPLAY) and vim.fn.executable("wl-copy") == 1 and vim.fn.executable(
            "wl-paste"
        ) == 1)
        or (
            non_empty(vim.env.DISPLAY)
            and (vim.fn.executable("xsel") == 1 or vim.fn.executable("xclip") == 1)
        )

    if not in_tmux and (in_rex or in_ssh or not has_local_provider) then
        local osc52 = require("vim.ui.clipboard.osc52")
        local cache = {
            ["+"] = { {}, "v" },
            ["*"] = { {}, "v" },
        }

        local function copy(reg)
            local osc_copy = osc52.copy(reg)
            return function(lines, regtype)
                cache[reg] = { vim.deepcopy(lines), regtype }
                osc_copy(lines, regtype)
            end
        end

        local function paste(reg)
            return function()
                return cache[reg]
            end
        end

        vim.g.clipboard = {
            name = "OSC 52",
            copy = {
                ["+"] = copy("+"),
                ["*"] = copy("*"),
            },
            paste = {
                ["+"] = paste("+"),
                ["*"] = paste("*"),
            },
        }
    end
end
