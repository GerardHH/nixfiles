-- The trouble view opened last, for `toggle_last_list`. trouble itself drops a
-- view once its window closes.
local last_view

--- Keeps the view that owns a new trouble buffer as the last one. Runs on
--- `FileType trouble`, which every way of opening a list goes through (keys,
--- `:Trouble`, gitsigns). trouble's help float has the same filetype, but
--- belongs to no view.
local function remember_view(autocmd_event)
    for _, open_view in ipairs(require("trouble.view").get({ open = true })) do
        if open_view.view.win.buf == autocmd_event.buf then last_view = open_view.view end
    end
end

--- Hides the open lists, or brings back the last one with the entries it had.
--- `:Trouble last toggle` would build a new list instead: for references that
--- means those of whatever symbol the cursor is on by then.
local function toggle_last_list()
    local open_views = require("trouble.view").get({ open = true })
    if #open_views > 0 then
        for _, open_view in ipairs(open_views) do
            open_view.view:close()
        end
        return
    end
    if not last_view then
        require("trouble").open("diagnostics")
        return
    end
    -- trouble splits from the window the list was first opened from, which may
    -- be in another tab by now.
    last_view.win.opts.win = vim.api.nvim_get_current_win()
    last_view.win:open()
    last_view:update()
    last_view.win:focus()
    -- Lists that keep themselves current catch up on what changed meanwhile.
    if last_view.opts.auto_refresh then last_view:refresh() end
end

--- Goes to the definition the language server gives, in any file; several open
--- as a list. Without a server that knows definitions (plain text, a config
--- file) it stays vim's own `gd`, a text search within the file.
local function go_to_definition()
    if #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/definition" }) == 0 then
        vim.cmd.normal({ "gd", bang = true })
        return
    end
    -- trouble only jumps on a single result when it opens a list; one still
    -- open from an earlier `gd` would just show the new result.
    require("trouble").close("lsp_definitions")
    require("trouble").open("lsp_definitions")
end

return {
    "folke/trouble.nvim",
    lazy = true,
    cmd = "Trouble",
    keys = {
        -- Trouble
        { "<leader>qq", toggle_last_list, desc = "Trouble toggle last list" },
        { "<leader>qf", "<CMD>Trouble qflist toggle<CR>", desc = "Trouble quickfix list" },
        { "<leader>ql", "<CMD>Trouble loclist toggle<CR>", desc = "Trouble location list" },
        -- LSP
        { "<leader>lD", "<CMD>Trouble diagnostics toggle<CR>", desc = "LSP workspace diagnostics (trouble)" },
        { "<leader>ld", "<CMD>Trouble buffer_diagnostics toggle<CR>", desc = "LSP document diagnostics (trouble)" },
        { "<leader>lf", "<CMD>Trouble lsp open<CR>", desc = "LSP find all locations (trouble)" },
        { "gd", go_to_definition, desc = "LSP go to definition (trouble)" },
        -- nvim's own keys for these, which open the quickfix window.
        { "grr", "<CMD>Trouble lsp_references open<CR>", desc = "LSP references (trouble)" },
        { "gri", "<CMD>Trouble lsp_implementations open<CR>", desc = "LSP implementations (trouble)" },
        { "grt", "<CMD>Trouble lsp_type_definitions open<CR>", desc = "LSP type definitions (trouble)" },
    },
    opts = {
        focus = true,
        preview = {
            type = "main",
            -- Preview in the file's real buffer, not trouble's scratch copy
            scratch = false,
        },
        keys = {
            -- The default, `cancel`, goes to the file and leaves the list open;
            -- `<C-h/j/k/l>` do that too.
            ["<esc>"] = "close",
        },
        modes = {
            -- A mode of its own, as trouble finds open lists by mode: with
            -- `diagnostics filter.buf=0`, the workspace list would count as
            -- this one.
            buffer_diagnostics = {
                mode = "diagnostics",
                desc = "diagnostics of the current buffer",
                filter = { buf = 0 },
            },
            -- LSP locations stay those of the symbol they were asked for. By
            -- default trouble looks them up again for each symbol the cursor
            -- rests on, which replaces the list while working through it.
            -- `lsp` combines the others, which build on `lsp_base`.
            lsp = { auto_refresh = false },
            lsp_base = { auto_refresh = false },
        },
    },
    config = function(_, opts)
        require("trouble").setup(opts)
        vim.api.nvim_create_autocmd("FileType", {
            group = vim.api.nvim_create_augroup("trouble_last_view", { clear = true }),
            pattern = "trouble",
            callback = remember_view,
            desc = "Remember the trouble list opened last",
        })
    end,
}
