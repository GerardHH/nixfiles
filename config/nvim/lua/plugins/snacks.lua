--- Whether a buffer may be closed. Terminals with a running job are left open:
--- snacks deletes with `:bdelete!`, which would kill the job without asking.
---@param buffer integer
---@return boolean
local function closable(buffer)
    if vim.bo[buffer].buftype ~= "terminal" then return true end
    -- jobwait with a 0 timeout returns -1 for a job that still runs.
    return vim.fn.jobwait({ vim.bo[buffer].channel }, 0)[1] ~= -1
end

--- Closes the buffers `filter` picks. Always through `filter`, never `buf`:
--- only that path skips unlisted buffers, so plugins' panels (agentic's chat,
--- a trouble list) stay, and `<leader>bq` in one of them does nothing.
--- Modified buffers get snacks' "Save changes?" prompt.
---@param filter fun(buffer: integer): boolean
local function close_buffers(filter)
    require("snacks").bufdelete.delete({
        filter = function(buffer) return filter(buffer) and closable(buffer) end,
    })
end

return {
    "folke/snacks.nvim",
    lazy = true,
    opts = {},
    keys = {
        {
            "<leader>bq",
            function()
                local current_buffer = vim.api.nvim_get_current_buf()
                close_buffers(function(buffer) return buffer == current_buffer end)
            end,
            desc = "Buffer close current",
        },
        {
            "<leader>bo",
            function()
                local current_buffer = vim.api.nvim_get_current_buf()
                close_buffers(function(buffer) return buffer ~= current_buffer end)
            end,
            desc = "Buffer close others",
        },
        {
            "<leader>ba",
            function()
                close_buffers(function() return true end)
            end,
            desc = "Buffer close all",
        },
    },
}
