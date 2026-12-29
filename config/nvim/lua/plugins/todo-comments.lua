return {
    "folke/todo-comments.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    lazy = false,
    keys = {
        { "<leader>vt", "<CMD>Trouble todo toggle<CR>", desc = "View todo-comments" },
    },
    opts = {
        highlight = {
            pattern = [[.*<(KEYWORDS)\s*]], -- vim regex
        },
        search = {
            pattern = [[\b(KEYWORDS)\b]],
        },
    },
}
