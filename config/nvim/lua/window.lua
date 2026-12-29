-- Window helpers behind the `<leader>w` keys in keymaps.lua: a resize mode, a
-- maximize toggle and a split-direction flip, all with nvim's own commands so
-- no plugin is needed.
local M = {}

-- One step per key in the resize mode; `h`/`l` narrow/widen and `j`/`k`
-- lower/heighten the current window, whichever side its neighbours are on.
local resize_steps = {
    h = { command = "vertical resize -2", desc = "narrower" },
    j = { command = "resize -2", desc = "lower" },
    k = { command = "resize +2", desc = "taller" },
    l = { command = "vertical resize +2", desc = "wider" },
}

--- Resize the current window with h/j/k/l until any other key is pressed.
-- A loop of its own instead of which-key's `loop` mode: that needs the entry
-- key and the looping group to be different nodes, so `<leader>wr` could not
-- be both, and it only ends on `<Esc>`. A small float lists the keys, as the
-- which-key popup would.
function M.resize_mode()
    local hint_lines = {}
    for _, resize_key in ipairs({ "h", "j", "k", "l" }) do
        table.insert(hint_lines, (" %s  %s"):format(resize_key, resize_steps[resize_key].desc))
    end
    table.insert(hint_lines, " other key: done ")
    local hint_width = 0
    for _, hint_line in ipairs(hint_lines) do
        hint_width = math.max(hint_width, vim.fn.strdisplaywidth(hint_line))
    end

    local hint_buffer = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(hint_buffer, 0, -1, false, hint_lines)
    -- Bottom right, above the command line, where which-key's popup sits too.
    local hint_window = vim.api.nvim_open_win(hint_buffer, false, {
        relative = "editor",
        anchor = "SE",
        row = vim.o.lines - vim.o.cmdheight - 1,
        col = vim.o.columns,
        width = hint_width,
        height = #hint_lines,
        style = "minimal",
        border = "rounded",
        title = " Resize ",
        title_pos = "center",
        focusable = false,
        noautocmd = true,
    })

    local loop_ok, loop_error = pcall(function()
        while true do
            -- Show the new size (and the float) before waiting for a key.
            vim.cmd.redraw()
            local resize_step = resize_steps[vim.fn.getcharstr()]
            if not resize_step then break end
            vim.cmd(resize_step.command)
        end
    end)

    vim.api.nvim_win_close(hint_window, true)
    vim.api.nvim_buf_delete(hint_buffer, { force = true })
    -- `<C-c>` while waiting raises "Keyboard interrupt": that just ends the
    -- mode too. Anything else is a real error and goes on.
    if not loop_ok and not tostring(loop_error):match("Keyboard interrupt") then error(loop_error) end
end

--- Maximize the current window, or restore the sizes from before.
-- `<C-w>_` and `<C-w>|` maximize but forget the old sizes, so the layout from
-- `winrestcmd()` is kept per tab and replayed on the second press. That
-- command addresses windows by number, so if windows were opened or closed
-- in between it would set the wrong ones; then equal sizes are the fallback.
function M.toggle_maximize()
    local saved_layout = vim.t.window_saved_layout
    if saved_layout then
        vim.t.window_saved_layout = nil
        if saved_layout.window_count == vim.fn.winnr("$") then
            vim.cmd(saved_layout.restore_command)
        else
            vim.cmd("wincmd =")
        end
        return
    end
    if vim.fn.winnr("$") == 1 then return end
    vim.t.window_saved_layout = { restore_command = vim.fn.winrestcmd(), window_count = vim.fn.winnr("$") }
    vim.cmd("wincmd _")
    vim.cmd("wincmd |")
end

--- Flip the windows between side by side and stacked.
-- `<C-w>K` and `<C-w>H` move the current window to the top or far left at
-- full width or height, which for two windows turns a vertical split into a
-- horizontal one and back. With more windows it moves only the current one.
function M.flip_split()
    local layout_kind = vim.fn.winlayout()[1]
    -- The old sizes no longer fit the new layout.
    vim.t.window_saved_layout = nil
    if layout_kind == "row" then
        vim.cmd("wincmd K")
    elseif layout_kind == "col" then
        vim.cmd("wincmd H")
    end
end

return M
