require("autocommands")
require("keymaps")
require("options")
require("filetypes")

-- Parsers and the generated language manifest, built by home/modules/nvim.nix.
-- Absent when this config is used outside Home Manager.
local nix_runtime = vim.env.NVIM_NIX_RUNTIME

-- Every plugin, lazy.nvim included, comes from home/modules/nvim.nix: a directory
-- of links into the store, one per plugin under lazy.nvim's name for it, next to
-- the runtime above. lazy.nvim only loads them; it clones nothing, as without Nix
-- the other plugins would be missing anyway.
if not nix_runtime then
    vim.notify("$NVIM_NIX_RUNTIME is not set: no plugins (not started from a Home Manager shell?)", vim.log.levels.WARN)
    return
end
local nix_plugins = vim.fs.dirname(nix_runtime) .. "/plugins"
vim.opt.rtp:prepend(nix_plugins .. "/lazy.nvim")

require("lazy").setup("plugins", {
    -- Every plugin with a URL counts as a dev plugin (the empty pattern matches
    -- them all), so lazy.nvim takes it from nix_plugins.
    dev = {
        path = nix_plugins,
        patterns = { "" },
        fallback = false,
    },
    lockfile = vim.fn.stdpath("data") .. "/lazy-lock.json",
    checker = {
        enabled = false,
    },
    rocks = {
        enabled = false,
    },
    change_detection = {
        enabled = true,
        notify = false,
    },
    performance = {
        rtp = {
            paths = { nix_runtime },
        },
    },
})
