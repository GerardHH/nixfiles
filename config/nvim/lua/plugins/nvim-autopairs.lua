-- Whether the cursor is inside a Rust raw string that starts on this line. In there a
-- `"` is plain text, so it shouldn't get a second one or jump over the closing one. On
-- the later lines of a longer raw string quotes pair as usual.
local function is_in_raw_string(options)
    if vim.bo.filetype ~= "rust" then return false end
    local text_before = options.line:sub(1, options.col - 1)
    -- The leading `.*` finds the last raw string that opens before the cursor.
    local hashes, raw_text = text_before:match('^.*r(#+)"(.*)$')
    return raw_text ~= nil and not raw_text:find('"' .. hashes, 1, true)
end

-- What may stand before the backticks of a code block: indentation, a comment leader
-- (`///`, ` *`, `#`, `--`), a quote (`>`) or a list marker (`-`, `1.`).
local block_leader_pattern = "^([%s%d.)/!*#;>+-]*)"

-- Whether a third backtick at the cursor opens a code block: at the start of the line,
-- behind at most a leader. Not when it closes a block typed by hand (an odd number of
-- ``` lines above), or when the closing line is there already (after a Backspace and a
-- new backtick).
local function opens_code_block(options)
    if not options.line:sub(1, options.col - 1):find(block_leader_pattern .. "``$") then return false end
    if options.line:sub(options.col):find("%S") then return false end

    local line_number = vim.api.nvim_win_get_cursor(0)[1]
    if vim.fn.getline(line_number + 1):find(block_leader_pattern .. "```%s*$") then return false end

    local is_inside_block = false
    for _, line_above in ipairs(vim.api.nvim_buf_get_lines(0, 0, line_number - 1, true)) do
        if line_above:find(block_leader_pattern .. "```") then is_inside_block = not is_inside_block end
    end
    return not is_inside_block
end

-- The keys that add a code block's closing line below the cursor line. A command rather
-- than Enter and backticks, as that would move the cursor and split the undo step. The
-- line gets the opening one's leader, to stay in the comment or quote, but blanks for a
-- list marker, which would start a new item.
local function add_closing_line_keys(options)
    local leader = options.line:match(block_leader_pattern)
    if leader:find("^%s*[-+]%s+$") or leader:find("^%s*%d+[.)]%s+$") then leader = leader:gsub("%S", " ") end
    return ("<Cmd>call append('.', '%s```')<CR>"):format(leader)
end

return {
    -- Instead of mini.pairs, whose pairs are one character on each side: Rust's raw
    -- strings and Markdown's code blocks need longer ones.
    "windwp/nvim-autopairs",
    lazy = true,
    event = "InsertEnter",
    opts = {
        -- Keep an insert with pairs in it one step for undo and `.`.
        break_undo = false,
        -- Off by default while a macro records or runs, which would make the same keys
        -- give other text there.
        disable_in_macro = false,
    },
    config = function(_, opts)
        local autopairs = require("nvim-autopairs")
        local new_rule = require("nvim-autopairs.rule")
        local conditions = require("nvim-autopairs.conds")
        autopairs.setup(opts)

        -- Enter between two quotes is a line break in the string, not a block to open.
        for _, quote in ipairs({ '"', "'", "`" }) do
            for _, quote_rule in ipairs(autopairs.get_rules(quote)) do
                quote_rule:with_cr(conditions.none())
            end
        end

        local function not_in_raw_string(options)
            -- nil leaves the decision to the rule's other conditions.
            if is_in_raw_string(options) then return false end
        end
        -- For Backspace too (`with_del`): after a `"` as the text's last character it
        -- would see `""` and delete the closing one with it.
        for _, quote_rule in ipairs(autopairs.get_rules('"')) do
            quote_rule:with_pair(not_in_raw_string, 1):with_move(not_in_raw_string):with_del(not_in_raw_string)
        end

        -- Without this, a third backtick that doesn't open a block gets a fourth.
        for _, backtick_rule in ipairs(autopairs.get_rules("`")) do
            backtick_rule:with_pair(conditions.not_before_text("``"), 1)
        end

        local rules = {}

        -- Rust raw strings, with up to three `#`: `r#"…"#`, and with that also `br#"…"#`
        -- and `cr#"…"#`.
        for hash_count = 1, 3 do
            local hashes = ("#"):rep(hash_count)
            local opening, closing = "r" .. hashes .. '"', '"' .. hashes
            table.insert(rules, new_rule(opening, closing, "rust"):with_cr(conditions.none()))

            -- Typing the closing `"#` by hand leaves the string: the one that was added
            -- is deleted. An ending with key codes in it is typed as keys, and length 0
            -- keeps the cursor where they leave it. The conditions, in order: not in
            -- `r#"▮"#`, where a `#` is the text's first character; not halfway a longer
            -- ending, as `"#` is also how `"##` starts; only before the added ending.
            table.insert(
                rules,
                new_rule(closing, "", "rust")
                    :replace_endpair(function() return ("<Del>"):rep(#closing) end)
                    :set_end_pair_length(0)
                    :with_pair(conditions.not_before_text(opening .. hashes:sub(2)))
                    :with_pair(conditions.not_after_text(closing .. "#"))
                    :with_pair(conditions.after_text(closing))
                    :with_del(conditions.none())
                    :with_cr(conditions.none())
            )
        end

        -- Code blocks, in every filetype, for doc comments and agentic's prompt too. The
        -- closing line goes below right away, unlike in the plugin's own rule: then Enter
        -- after the language needs no mapping, and in Markdown bullets.vim has that key.
        autopairs.remove_rule("```")
        table.insert(
            rules,
            new_rule("```", "")
                :replace_endpair(add_closing_line_keys)
                :set_end_pair_length(0)
                :with_pair(opens_code_block)
                :with_del(conditions.none())
                :with_cr(conditions.none())
        )

        autopairs.add_rules(rules)
    end,
}
