local function agentic(function_name)
    return function() require("agentic")[function_name]() end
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
