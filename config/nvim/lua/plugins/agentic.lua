local function agentic(function_name)
    return function() require("agentic")[function_name]() end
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
