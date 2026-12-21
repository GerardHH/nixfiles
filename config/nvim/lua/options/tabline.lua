local M = {}

--- Whether a window shows a file that may name its tab.
--- @param window_id integer
--- @return boolean
local function is_file_window(window_id)
    if vim.api.nvim_win_get_config(window_id).relative ~= "" then return false end
    local buffer_id = vim.api.nvim_win_get_buf(window_id)
    -- agentic's buffers are `nofile` already; its filetypes (`AgenticChat`,
    -- `AgenticInput`, …) are checked too, in case one ever isn't.
    return vim.bo[buffer_id].buftype == "" and not vim.startswith(vim.bo[buffer_id].filetype, "Agentic")
end

--- The window whose buffer names the tab: the tab's current window, else the
--- one used before it (where `<C-w>p` goes, mostly the file left for the chat),
--- else its first file window, else the current window after all (a tab with
--- only help or terminal windows).
--- @param tabpage integer
--- @return integer window_id
local function naming_window(tabpage)
    local current_window_id = vim.api.nvim_tabpage_get_win(tabpage)
    if is_file_window(current_window_id) then return current_window_id end

    local tab_number = vim.api.nvim_tabpage_get_number(tabpage)
    local previous_window_number = vim.fn.tabpagewinnr(tab_number, "#")
    local previous_window_id = vim.fn.win_getid(previous_window_number, tab_number)
    if previous_window_id ~= 0 and is_file_window(previous_window_id) then return previous_window_id end

    for _, window_id in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
        if is_file_window(window_id) then return window_id end
    end
    return current_window_id
end

--- Whether any window in the tab shows a buffer with unsaved changes, as
--- nvim's default tabline marks such a tab with `+`.
--- @param tabpage integer
--- @return boolean
local function has_modified_buffer(tabpage)
    for _, window_id in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
        if vim.bo[vim.api.nvim_win_get_buf(window_id)].modified then return true end
    end
    return false
end

--- The label of one tab: `vim.t.name` if set (to give a tab a name of its
--- own), else the file name of its naming window, without its directory.
--- @param tabpage integer
--- @return string
local function tab_label(tabpage)
    local tab_name = vim.t[tabpage].name
    if type(tab_name) == "string" and tab_name ~= "" then return tab_name end

    local buffer_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(naming_window(tabpage)))
    if buffer_name == "" then return "[No Name]" end
    return vim.fn.fnamemodify(buffer_name, ":t")
end

--- The 'tabline' string: each tab as ` 1 name [+] `, highlighted as selected
--- or not, and clickable (`%NT`), as the default tabline is with `mouse` on.
--- @return string
function M.render()
    local current_tabpage = vim.api.nvim_get_current_tabpage()
    local tabline_parts = {}
    for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
        local tab_number = vim.api.nvim_tabpage_get_number(tabpage)
        local highlight_group = tabpage == current_tabpage and "%#TabLineSel#" or "%#TabLine#"
        -- `%` in a file name would start a statusline item; doubling it shows it.
        local label = tab_label(tabpage):gsub("%%", "%%%%")
        local modified_mark = has_modified_buffer(tabpage) and " [+]" or ""
        table.insert(
            tabline_parts,
            string.format("%s%%%dT %d %s%s ", highlight_group, tab_number, tab_number, label, modified_mark)
        )
    end
    -- Fill the rest of the line, and end the last tab's click area.
    table.insert(tabline_parts, "%#TabLineFill#%T")
    return table.concat(tabline_parts)
end

-- Shown with two or more tabs only (`showtabline = 1`, the default).
vim.o.tabline = "%!v:lua.require'options.tabline'.render()"

return M
