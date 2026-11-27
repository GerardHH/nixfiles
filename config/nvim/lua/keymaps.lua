local keymap = vim.keymap.set

--Remap space as leader key
keymap("", "<Space>", "<Nop>", {})
vim.g.mapleader = " "
vim.g.maplocalleader = " "

-- Normal --
-- buffer
keymap("n", "H", "<CMD>bprevious<CR>", { desc = "Previous buffer" })
keymap("n", "L", "<CMD>bnext<CR>", { desc = "Next buffer" })

keymap("n", "<C-h>", "<cmd>wincmd h<CR>", { desc = "Navigate to left nvim window" })
keymap("n", "<C-j>", "<cmd>wincmd j<CR>", { desc = "Navigate to down nvim window" })
keymap("n", "<C-k>", "<cmd>wincmd k<CR>", { desc = "Navigate to up nvim window" })
keymap("n", "<C-l>", "<cmd>wincmd l<CR>", { desc = "Navigate to right nvim window" })

-- Move lines: Ctrl-Shift-j/k move the current line or the selection down/up
keymap("n", "<C-S-j>", "<CMD>execute 'silent! move .+' . v:count1<CR>==", { desc = "Move line down" })
keymap("n", "<C-S-k>", "<CMD>execute 'silent! move .-' . (v:count1 + 1)<CR>==", { desc = "Move line up" })
keymap(
    "x",
    "<C-S-j>",
    ":<C-u>execute \"silent! '<,'>move '>+\" . v:count1<CR>gv=gv",
    { desc = "Move selection down", silent = true }
)
keymap(
    "x",
    "<C-S-k>",
    ":<C-u>execute \"silent! '<,'>move '<-\" . (v:count1 + 1)<CR>gv=gv",
    { desc = "Move selection up", silent = true }
)

keymap("n", "<leader>bq", "<CMD>bd<CR>", { desc = "Buffer close current" })
keymap("n", "<leader>bo", "<CMD>%bd | e# | bd#<CR>", { desc = "Buffer close others" })
keymap("n", "<leader>ba", "<CMD>%bd<CR>", { desc = "Buffer close all" })

-- Resize with arrows
keymap("n", "<C-Up>", ":resize +2<CR>", { desc = "Expand current view horizontally" })
keymap("n", "<C-Down>", ":resize -2<CR>", { desc = "Shrink current view horizontally" })
keymap("n", "<C-Left>", ":vertical resize +2<CR>", { desc = "Expand current view vertically" })
keymap("n", "<C-Right>", ":vertical resize -2<CR>", { desc = "Shrink current view vertically" })

-- Easy redo
keymap("n", "U", "<C-r>", { desc = "Redo" })

-- leader maps
-- Window: `<leader>w` stands in for `<C-w>`. Moving between windows stays on
-- `<C-h/j/k/l>` (Ctrl layer, above).
keymap("n", "<leader>w-", "<C-w>s", { desc = "Window split below" })
keymap("n", "<leader>w/", "<C-w>v", { desc = "Window split beside" })
keymap("n", "<leader>ww", "<C-w>p", { desc = "Window previous" })
keymap("n", "<leader>wc", "<CMD>close<CR>", { desc = "Window close" })
keymap("n", "<leader>wo", "<C-w>o", { desc = "Window only (close others)" })
keymap("n", "<leader>w=", "<C-w>=", { desc = "Window equal size" })
keymap("n", "<leader>wx", "<C-w>x", { desc = "Window swap with next" })
keymap("n", "<leader>wt", "<C-w>T", { desc = "Window to new tab" })
keymap("n", "<leader>wH", "<C-w>H", { desc = "Window move far left" })
keymap("n", "<leader>wJ", "<C-w>J", { desc = "Window move bottom" })
keymap("n", "<leader>wK", "<C-w>K", { desc = "Window move top" })
keymap("n", "<leader>wL", "<C-w>L", { desc = "Window move far right" })
keymap("n", "<leader>wr", function() require("window").resize_mode() end, { desc = "Window resize mode (h/j/k/l)" })
keymap("n", "<leader>wm", function() require("window").toggle_maximize() end, { desc = "Window maximize toggle" })
keymap(
    "n",
    "<leader>wf",
    function() require("window").flip_split() end,
    { desc = "Window flip split (side by side ⇄ stacked)" }
)

-- Tabs
keymap("n", "<C-S-h>", "<CMD>tabprevious<CR>", { desc = "Previous tab" })
keymap("n", "<C-S-l>", "<CMD>tabnext<CR>", { desc = "Next tab" })

keymap("n", "<leader>Tn", "<CMD>tabnew<CR>", { desc = "Tab new (empty)" })
keymap("n", "<leader>Ts", "<CMD>tab split<CR>", { desc = "Tab split (this buffer in a new tab)" })
keymap("n", "<leader>Tc", "<CMD>tabclose<CR>", { desc = "Tab close" })
keymap("n", "<leader>To", "<CMD>tabonly<CR>", { desc = "Tab only (close others)" })
keymap("n", "<leader>Tt", "g<Tab>", { desc = "Tab previous (last used)" })
keymap("n", "<leader>Th", "<CMD>-tabmove<CR>", { desc = "Tab move left" })
keymap("n", "<leader>Tl", "<CMD>+tabmove<CR>", { desc = "Tab move right" })

-- View
keymap("n", "<leader>vh", "<CMD>checkhealth<CR>", { desc = "View health" })
keymap("n", "<leader>vl", "<CMD>Lazy<CR>", { desc = "View lazy" })
keymap("n", "<leader>vm", "<CMD>messages<CR>", { desc = "View messages" })

-- Yank: copy a `path:line` reference for pointing an agent at code (copy_reference.lua)
keymap(
    "n",
    "<leader>yr",
    function() require("copy_reference").copy_cursor() end,
    { desc = "Yank reference (path:line)" }
)
keymap(
    "n",
    "<leader>yR",
    function() require("copy_reference").copy_cursor({ full_path = true }) end,
    { desc = "Yank reference, full path (path:line)" }
)
keymap(
    "x",
    "<leader>yr",
    function() require("copy_reference").copy_selection() end,
    { desc = "Yank reference (path:first-last)" }
)
keymap(
    "x",
    "<leader>yR",
    function() require("copy_reference").copy_selection({ full_path = true }) end,
    { desc = "Yank reference, full path (path:first-last)" }
)
keymap("n", "<leader>yf", function() require("copy_reference").copy_file() end, { desc = "Yank file path" })
keymap(
    "n",
    "<leader>yF",
    function() require("copy_reference").copy_file({ full_path = true }) end,
    { desc = "Yank full file path" }
)
keymap("n", "<leader>yd", function() require("copy_reference").copy_directory() end, { desc = "Yank directory path" })
keymap(
    "n",
    "<leader>yD",
    function() require("copy_reference").copy_directory({ full_path = true }) end,
    { desc = "Yank full directory path" }
)
