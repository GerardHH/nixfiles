local opt = vim.opt

opt.clipboard:append("unnamedplus")

-- Neovim looks for wl-copy/xclip/xsel on PATH. In a devcontainer or over SSH
-- they are missing, or would talk to the wrong display. Fall back to OSC 52 so
-- the terminal emulator holding the real clipboard does the copying.
local has_helper = (vim.env.WAYLAND_DISPLAY and vim.fn.executable("wl-copy") == 1)
    or (vim.env.DISPLAY and (vim.fn.executable("xclip") == 1 or vim.fn.executable("xsel") == 1))

if vim.env.SSH_TTY or not has_helper then
    local osc52 = require("vim.ui.clipboard.osc52")
    -- OSC 52 *reads* are refused by nearly every terminal (Alacritty included)
    -- since they let any program exfiltrate the clipboard, and devjail's tmux
    -- ignores them (`get-clipboard off`). So pastes are served from what this
    -- nvim last copied to each register, instead of a query that would hang.
    -- Register 0 served them before, but only yanks fill it: after `dd`, or
    -- `setreg("+", …)` as copy_reference.lua does, a paste of `+` gave the
    -- last yank instead.
    local last_copied = {} ---@type table<string, { [1]: string[], [2]: string }>

    -- Sends the lines to the terminal and keeps them, with their register type
    -- (`v`, `V` or blockwise), for the paste below.
    local function copy_to(register_name)
        local send_osc52 = osc52.copy(register_name)
        return function(copied_lines, register_type)
            last_copied[register_name] = { copied_lines, register_type }
            send_osc52(copied_lines)
        end
    end

    -- Until this nvim has copied anything, register 0 stands in: it may hold
    -- the last session's yank, read back from shada.
    local function paste_from(register_name)
        return function()
            return last_copied[register_name] or { vim.split(vim.fn.getreg("0"), "\n"), vim.fn.getregtype("0") }
        end
    end

    vim.g.clipboard = {
        name = "OSC 52",
        copy = { ["+"] = copy_to("+"), ["*"] = copy_to("*") },
        paste = { ["+"] = paste_from("+"), ["*"] = paste_from("*") },
    }
end
