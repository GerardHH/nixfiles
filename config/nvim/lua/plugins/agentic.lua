--- A key's action: call one of agentic's functions, leaving the cursor where it is.
---
--- When agentic moves the cursor to the prompt it also starts insert mode, with
--- no option for the one without the other. `restore_session` and
--- `stop_generation` take no such option and ignore it.
--- @param function_name string
--- @return fun()
local function agentic(function_name)
    return function() require("agentic")[function_name]({ focus_prompt = false }) end
end

--- Notify when an agent session is finished.
--- @param session_key integer agentic's registry key, stable for the session's life
--- @param message string what happened, after the session's name
--- @param level integer a `vim.log.levels` value
local function notify_unless_shown(session_key, message, level)
    local session = require("agentic.session_registry").get(session_key)
    if not session then return end
    if session.widget:get_visible_tab_id() == vim.api.nvim_get_current_tabpage() then return end

    local title = session.chat_history.title
    local session_name = string.format("%s (%d)", title ~= "" and title or "Untitled", session_key)
    vim.notify(session_name .. ": " .. message, level, { title = "Agent" })
end

--- Give the prompt back its height after a split closes.
local function keep_prompt_heights()
    local agentic_config = require("agentic.config")
    if agentic_config.windows.position == "bottom" then return end

    --- @type table<integer, integer>
    local prompt_height_by_window = {}
    --- @type table<integer, string>
    local layout_by_tabpage = {}

    --- @param window_id integer
    --- @return boolean
    local function is_split(window_id) return vim.api.nvim_win_get_config(window_id).relative == "" end

    --- @param window_id integer
    --- @return boolean
    local function is_prompt_window(window_id)
        return vim.api.nvim_win_is_valid(window_id)
            and is_split(window_id)
            and vim.bo[vim.api.nvim_win_get_buf(window_id)].filetype == "AgenticInput"
    end

    --- @param tabpage integer
    --- @return string
    local function layout_of(tabpage)
        -- Floats (pickers, notifications, agentic's hidden chat windows) come and
        -- go without resizing anything, so only splits count.
        local split_count = #vim.tbl_filter(is_split, vim.api.nvim_tabpage_list_wins(tabpage))
        return split_count .. "x" .. vim.o.lines
    end

    local augroup = vim.api.nvim_create_augroup("agentic_prompt_height", { clear = true })

    vim.api.nvim_create_autocmd("WinResized", {
        group = augroup,
        desc = "Remember the agentic prompt's height after resizing it",
        callback = function()
            local tabpage = vim.api.nvim_get_current_tabpage()
            local current_layout = layout_of(tabpage)
            local layout_unchanged = layout_by_tabpage[tabpage] == current_layout
            layout_by_tabpage[tabpage] = current_layout
            if not layout_unchanged then return end

            for _, window_id in ipairs(vim.v.event.windows) do
                if is_prompt_window(window_id) then
                    prompt_height_by_window[window_id] = vim.api.nvim_win_get_height(window_id)
                end
            end
        end,
    })

    vim.api.nvim_create_autocmd("WinClosed", {
        group = augroup,
        desc = "Give the agentic prompt back its height after a split closes",
        callback = function(event)
            local closed_window_id = tonumber(event.match)
            if not closed_window_id or not vim.api.nvim_win_is_valid(closed_window_id) then return end
            prompt_height_by_window[closed_window_id] = nil
            local tabpage = vim.api.nvim_win_get_tabpage(closed_window_id)

            -- `WinClosed` fires before the close; the rows move after it.
            vim.schedule(function()
                if not vim.api.nvim_tabpage_is_valid(tabpage) then return end
                for _, window_id in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
                    if is_prompt_window(window_id) then
                        local wanted_height = prompt_height_by_window[window_id] or agentic_config.windows.input.height
                        if vim.api.nvim_win_get_height(window_id) ~= wanted_height then
                            vim.api.nvim_win_set_height(window_id, wanted_height)
                        end
                    end
                end
            end)
        end,
    })
end

--- Give the chat back its width after the last window beside it closes.
local function keep_chat_width()
    local widget_registry = require("agentic.ui.widget_registry")

    vim.api.nvim_create_autocmd("WinClosed", {
        group = vim.api.nvim_create_augroup("agentic_chat_width", { clear = true }),
        desc = "Give the agentic chat back its width after the last window beside it closes",
        callback = function(event)
            local closed_window_id = tonumber(event.match)
            if not closed_window_id or not vim.api.nvim_win_is_valid(closed_window_id) then return end
            if vim.api.nvim_win_get_config(closed_window_id).relative ~= "" then return end
            if widget_registry.get(vim.api.nvim_win_get_buf(closed_window_id)) then return end
            local tabpage = vim.api.nvim_win_get_tabpage(closed_window_id)
            --- @type table<table, integer>
            local chat_width_by_widget = {}
            for _, window_id in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
                local widget = widget_registry.get(vim.api.nvim_win_get_buf(window_id))
                if widget and widget.win_nrs.chat == window_id and widget.current_position ~= "bottom" then
                    chat_width_by_widget[widget] = vim.api.nvim_win_get_width(window_id)
                end
            end
            if next(chat_width_by_widget) == nil then return end

            vim.schedule(function()
                for widget, wanted_width in pairs(chat_width_by_widget) do
                    local chat_window_id = widget.win_nrs.chat
                    if
                        chat_window_id
                        and vim.api.nvim_win_is_valid(chat_window_id)
                        and vim.api.nvim_win_get_width(chat_window_id) ~= wanted_width
                    then
                        if vim.api.nvim_win_get_width(chat_window_id) == vim.o.columns then
                            local empty_buffer = vim.api.nvim_create_buf(true, false)
                            if not widget:open_editor_window(empty_buffer) then
                                vim.api.nvim_buf_delete(empty_buffer, { force = true })
                            end
                        end
                        vim.api.nvim_win_set_width(chat_window_id, wanted_width)
                    end
                end
            end)
        end,
    })
end

return {
    "carlos-algms/agentic.nvim",
    cond = vim.fn.executable("claude-agent-acp") == 1,
    lazy = true,
    opts = {
        provider = "claude-agent-acp",
        provider_switcher = {
            hide_unhealthy_providers = true,
        },
        keymaps = {
            widget = {
                switch_provider = "<leader>aP",
                switch_model = "<leader>am",
                change_thought_level = "<leader>ae",
                open_options = "<leader>ao",
                select_session = "<leader>al",
                next_session = "<leader>a]",
                prev_session = "<leader>a[",
                destroy_session = "<leader>aK",
            },
            prompt = {
                paste_image = {
                    { "<leader>ap", mode = { "n" } },
                    { "<C-v>", mode = { "i" } },
                },
            },
        },
        acp_providers = {
            ["claude-agent-acp"] = {
                default_thought_level = "high",
            },
        },
        hooks = {
            on_response_complete = function(response_data)
                if response_data.success then
                    notify_unless_shown(response_data.session_key, "finished", vim.log.levels.INFO)
                    return
                end
                local response_error = response_data.error
                local error_message = type(response_error) == "table"
                        and type(response_error.message) == "string"
                        and response_error.message
                    or vim.inspect(response_error)
                notify_unless_shown(response_data.session_key, "failed: " .. error_message, vim.log.levels.ERROR)
            end,
            on_request_permission = function(permission_data)
                local tool_call = permission_data.request.toolCall or {}
                local tool_name = tool_call.title or tool_call.kind or "a tool"
                notify_unless_shown(
                    permission_data.session_key,
                    "asks permission for " .. tool_name,
                    vim.log.levels.WARN
                )
            end,
        },
    },
    config = function(_, opts)
        require("agentic").setup(opts)

        -- A new or restored session don't asks whether to keep the current one in
        -- the background or destroy it. Always keep it.
        local session_registry = require("agentic.session_registry")
        session_registry.choose_session_lifecycle = function(_, _, on_selected)
            -- `false` is agentic's "Keep current session in the background".
            on_selected(false)
        end

        keep_prompt_heights()
        keep_chat_width()
    end,
    keys = {
        {
            "<leader>aa",
            agentic("toggle"),
            mode = { "n", "v" },
            desc = "Agent chat (toggle)",
        },
        {
            "<leader>ac",
            agentic("add_selection_or_file_to_context"),
            mode = { "n", "v" },
            desc = "Agent context: add selection or file",
        },
        {
            "<leader>ad",
            agentic("add_current_line_diagnostics"),
            desc = "Agent context: add line diagnostics",
        },
        {
            "<leader>aD",
            agentic("add_buffer_diagnostics"),
            desc = "Agent context: add buffer diagnostics",
        },
        {
            "<leader>an",
            agentic("new_session"),
            desc = "Agent new session",
        },
        {
            "<leader>aR",
            agentic("restore_session"),
            desc = "Agent restore session",
        },
        {
            "<leader>ax",
            agentic("stop_generation"),
            desc = "Agent stop",
        },
    },
}
