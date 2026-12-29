return {
    "ibhagwan/fzf-lua",
    dependencies = {
        "nvim-tree/nvim-web-devicons",
    },
    lazy = true,
    event = "LspAttach",
    keys = {
        -- Buffer
        -- `<leader>bf` (Buffer find): `<leader>bb` goes back to the previous
        -- buffer instead (keymaps.lua).
        { "<leader>bf", "<CMD>FzfLua buffers<CR>", desc = "Buffer find (FZF)" },
        -- FZF
        { "<leader>fB", "<CMD>FzfLua builtin<CR>", desc = "FZF builtin commands" },
        { "<leader>fC", "<CMD>FzfLua commands<CR>", desc = "FZF plugin/user commands" },
        { "<leader>fH", "<CMD>FzfLua command_history<CR>", desc = "FZF command history" },
        { "<leader>fR", "<CMD>FzfLua registers<CR>", desc = "FZF registers" },
        { "<leader>fS", "<CMD>FzfLua spell_suggest<CR>", desc = "FZF spelling suggestion" },
        { "<leader>fc", "<CMD>FzfLua grep_cword<CR>", desc = "FZF current word" },
        { "<leader>ff", "<CMD>FzfLua files<CR>", desc = "FZF find files" },
        { "<leader>fh", "<CMD>FzfLua search_history<CR>", desc = "FZF search history" },
        { "<leader>fj", "<CMD>FzfLua jumps<CR>", desc = "FZF jumplist" },
        { "<leader>fk", "<CMD>FzfLua keymaps<CR>", desc = "FZF keymaps" },
        { "<leader>fo", "<CMD>FzfLua oldfiles<CR>", desc = "FZF oldfiles" },
        { "<leader>fr", "<CMD>FzfLua resume<CR>", desc = "FZF resume" },
        { "<leader>fs", "<CMD>FzfLua live_grep<CR>", desc = "FZF string" },
        { "<leader>ft", "<CMD>FzfLua help_tags<CR>", desc = "FZF help tags" },
        -- LSP: what picks one thing. Lists to work through (diagnostics,
        -- references) are trouble's (trouble.lua).
        { "<leader>lS", "<CMD>FzfLua lsp_document_symbols<CR>", desc = "LSP document symbols (fzf)" },
        { "<leader>la", "<CMD>FzfLua lsp_code_actions<CR>", desc = "LSP code action (fzf)" },
        { "<leader>lw", "<CMD>FzfLua lsp_workspace_symbols<CR>", desc = "LSP workspace symbols (fzf)" },
    },
    opts = {
        "telescope",
        defaults = {
            -- Where a multiple selection goes (`<CR>` with several entries
            -- marked, `<M-q>`), instead of the quickfix window.
            copen = "Trouble qflist open",
            lopen = "Trouble loclist open",
        },
        lsp = {
            async_or_timeout = 3000, -- Make lsp request synchronous so they play nice with null-ls
        },
        winopts = {
            fullscreen = true,
            preview = {
                layout = "vertical",
                vertical = "up:70%",
            },
        },
    },
    config = function(pkg, opts)
        require(pkg.name).setup(opts)
        vim.cmd("FzfLua register_ui_select")
    end,
}
