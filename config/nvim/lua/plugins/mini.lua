return {
    {
        "echasnovski/mini.files",
        lazy = true,
        keys = {
            {
                "<leader>ve",
                function() require("mini.files").open(vim.api.nvim_buf_get_name(0), false) end,
                desc = "View explorer (mini.files)",
            },
        },
        opts = {
            mappings = {
                close = "<Esc>",
                show_help = "<F1>",
            },
            windows = {
                preview = true,
                width_preview = 50,
            },
        },
    },
    {
        "echasnovski/mini.operators",
        lazy = true,
        keys = {
            { "<leader>or", mode = { "v", "x" }, desc = "Replace with register (mini.operators)" },
            { "<leader>os", mode = { "v", "x" }, desc = "Sort (mini.operators)" },
        },
        opts = {
            evaluate = {
                prefix = "",
            },
            exchange = {
                prefix = "",
            },
            multiply = {
                prefix = "",
            },
            replace = {
                prefix = "<leader>or",
            },
            sort = {
                prefix = "<leader>os",
            },
        },
    },
    {
        "echasnovski/mini.pairs",
        lazy = true,
        keys = {
            { "(", mode = "i", desc = "Auto close pair (mini.pairs)" },
            { "[", mode = "i", desc = "Auto close pair (mini.pairs)" },
            { "{", mode = "i", desc = "Auto close pair (mini.pairs)" },
            { ")", mode = "i", desc = "Skip over if paired (mini.pairs)" },
            { "]", mode = "i", desc = "Skip over if paired (mini.pairs)" },
            { "}", mode = "i", desc = "Skip over if paired (mini.pairs)" },
            { '"', mode = "i", desc = "Auto close pair & skip over if paired (mini.pairs)" },
            { "'", mode = "i", desc = "Auto close pair & skip over if paired (mini.pairs)" },
            { "`", mode = "i", desc = "Auto close pair & skip over if paired (mini.pairs)" },
        },
        opts = {
            mappings = {
                -- Skip the '`' pair if there are already '``'
                ["`"] = { action = "closeopen", pair = "``", neigh_pattern = "^[^\\`]", register = { cr = false } },
            },
        },
    },
    {
        "echasnovski/mini.splitjoin",
        lazy = true,
        keys = {
            { "<leader>~", desc = "Split/Join arguments (mini.splitjoin)" },
        },
        opts = {
            mappings = {
                toggle = "<leader>~",
            },
        },
    },
    {
        "echasnovski/mini.trailspace",
        main = "mini.trailspace",
        lazy = true,
        event = { "BufReadPre", "BufNewFile" },
        opts = {},
        config = function(pkg, opts)
            require(pkg.main).setup(opts)

            local group = vim.api.nvim_create_augroup(pkg.main, {})
            vim.api.nvim_create_autocmd({ "BufWritePre" }, {
                group = group,
                pattern = "*",
                callback = function() require(pkg.main).trim() end,
            })
        end,
    },
}
