-- Copy a reference to the code under the cursor, `path/from/root/file.lua:42`, or
-- `file.lua:42-58` for a visual range, to the clipboard. For pointing an agent (or a
-- colleague in chat) at code: any agent and any chat take plain text, unlike
-- claudecode.nvim's @-mentions, which only reach Claude. Every function but
-- `copy_function` takes `{ full_path = true }` for the absolute path instead, for a
-- reader outside the repository (another project's agent, a shell elsewhere);
-- keymaps.lua binds it for the file's and the directory's path. `copy_function`
-- gives the function around the cursor as `path:line name`.

local M = {}

-- The directory the path is relative to: the git root, as that's what agents and git
-- diffs use, else the cwd for files outside a repository.
local function reference_root(buffer_number) return vim.fs.root(buffer_number, ".git") or vim.fn.getcwd() end

-- The current buffer's path, relative to the reference root or absolute with
-- `full_path`; nil (after a warning) for a buffer without a file. Shared by the line
-- references and the file-only copy so both name a file the same way.
local function current_file_path(full_path)
    local buffer_number = vim.api.nvim_get_current_buf()
    local absolute_path = vim.api.nvim_buf_get_name(buffer_number)
    if absolute_path == "" then
        vim.notify("Copy reference: buffer has no file", vim.log.levels.WARN)
        return nil
    end
    if full_path then return absolute_path end
    -- relpath gives nil for a file outside the root (e.g. a cwd elsewhere); keep the
    -- absolute path then, which still works as a reference.
    return vim.fs.relpath(reference_root(buffer_number), absolute_path) or absolute_path
end

-- Puts the text in the `+` register, which options/clipboard.lua routes to the
-- system clipboard (or OSC 52 in a container), and says what was copied.
local function copy_text(reference)
    vim.fn.setreg("+", reference)
    vim.notify("Copied " .. reference)
end

-- Builds "path:first" or "path:first-last" and copies it.
local function copy_lines(first_line, last_line, full_path)
    local reference_path = current_file_path(full_path)
    if not reference_path then return end

    local reference = reference_path .. ":" .. first_line
    if last_line ~= first_line then reference = reference .. "-" .. last_line end
    copy_text(reference)
end

-- Normal mode: the cursor's line.
---@param options? { full_path?: boolean }
function M.copy_cursor(options)
    local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
    copy_lines(cursor_line, cursor_line, (options or {}).full_path)
end

-- Visual mode: the selected lines, in either direction. `v` is the other end of the
-- selection while still in visual mode; leave visual mode afterwards, as `y` does.
---@param options? { full_path?: boolean }
function M.copy_selection(options)
    local anchor_line = vim.fn.line("v")
    local cursor_line = vim.fn.line(".")
    copy_lines(math.min(anchor_line, cursor_line), math.max(anchor_line, cursor_line), (options or {}).full_path)
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "n", false)
end

-- The current file's path alone, without a line: for naming a whole file.
---@param options? { full_path?: boolean }
function M.copy_file(options)
    local reference_path = current_file_path((options or {}).full_path)
    if reference_path then copy_text(reference_path) end
end

-- Treesitter node types that are a function, method or lambda in the parsers we use
-- (`function_definition`, `function_declaration`, `method_definition`, Rust's
-- `function_item`, Nix's `function_expression`, C++'s `lambda_expression`), matched
-- by name so other languages mostly work too. Calls, types and parameter lists
-- mention "function" as well, but aren't one.
local function is_function_node(node)
    local node_type = node:type()
    if not (node_type:find("function") or node_type:find("method") or node_type:find("lambda")) then return false end
    return not (
        node_type:find("call")
        or node_type:find("type")
        or node_type:find("parameter")
        or node_type:find("declarator")
    )
end

-- Node types around a function that name a scope worth putting in front of its name:
-- a C++ class or struct, a Python or Java class, a Rust impl. Namespaces and modules
-- are left out, as the path already says where the file is.
local function is_class_node(node)
    local node_type = node:type()
    return node_type:find("class") or node_type:find("struct") or node_type == "impl_item"
end

-- The text of a node in the current buffer.
local function node_text(node) return vim.treesitter.get_node_text(node, 0) end

-- A function node's own name, or nil for one without (a lambda, an anonymous
-- function). Most grammars have a `name` field; C and C++ bury it in the
-- `declarator` chain (`function_definition` → maybe `reference_declarator` or
-- `pointer_declarator` → `function_declarator` → identifier), where a
-- `reference_declarator` holds the next one without a field name.
local function own_function_name(function_node)
    local name_node = function_node:field("name")[1]
    if name_node then return node_text(name_node) end

    local declarator_node = function_node:field("declarator")[1]
    while declarator_node and declarator_node:type():find("declarator") do
        -- lambda_declarator holds only parameters: a lambda has no name of its own.
        if declarator_node:type() == "lambda_declarator" then return nil end
        declarator_node = declarator_node:field("declarator")[1]
            or declarator_node:named_child(declarator_node:named_child_count() - 1)
    end
    return declarator_node and node_text(declarator_node) or nil
end

-- The name a nameless function is bound to, from the node that holds it: Lua's
-- `local f = function() end` (assignment → variable_list's `name`) or table field
-- `f = function() end` (`name`), Nix's `f = x: …` (`attrpath`), C++'s
-- `auto f = [] {}` (init_declarator's `declarator`), JavaScript's and Python's
-- assignments (`name`, `left`). Nil when it's an argument to a call, as a callback.
local function bound_function_name(function_node)
    local holder_node = function_node:parent()
    -- Lua wraps the right-hand side of an assignment in an expression_list.
    if holder_node and holder_node:type() == "expression_list" then holder_node = holder_node:parent() end
    if not holder_node then return nil end

    for _, field_name in ipairs({ "name", "attrpath", "key", "left", "declarator" }) do
        local name_node = holder_node:field(field_name)[1]
        if name_node and name_node:id() ~= function_node:id() then return node_text(name_node) end
    end
    -- Lua's assignment_statement keeps its names in a variable_list child, unnamed.
    for child_node in holder_node:iter_children() do
        if child_node:type() == "variable_list" then
            local name_node = child_node:field("name")[1]
            if name_node then return node_text(name_node) end
        end
    end
    return nil
end

-- The innermost named function around the cursor, with the classes around it in
-- front (`Greeter::greet` in C++ and Rust, `Foo.bar` elsewhere), and the line it
-- starts on. Nameless functions (callbacks, lambdas passed along) are skipped for
-- the next one out. Nil when the cursor isn't in a named function or the buffer has
-- no treesitter parser.
local function function_at_cursor()
    -- Parse first: get_node returns nil for a buffer the highlighter hasn't parsed yet.
    local parser_found, parser = pcall(vim.treesitter.get_parser, 0)
    if not parser_found or not parser then return nil end
    parser:parse()

    local enclosing_node = vim.treesitter.get_node()
    local function_name, function_node
    while enclosing_node and not function_name do
        if is_function_node(enclosing_node) then
            function_name = own_function_name(enclosing_node) or bound_function_name(enclosing_node)
            function_node = enclosing_node
        end
        enclosing_node = enclosing_node:parent()
    end
    if not function_name then return nil end

    -- An out-of-line C++ definition (`ns::Greeter::greet`) is qualified already.
    local separator = vim.tbl_contains({ "c", "cpp", "rust" }, vim.bo.filetype) and "::" or "."
    if not function_name:find(separator, 1, true) then
        while enclosing_node do
            if is_class_node(enclosing_node) then
                -- Rust's impl_item names its type in `type`, the others in `name`.
                local class_name_node = enclosing_node:field("name")[1] or enclosing_node:field("type")[1]
                if class_name_node then function_name = node_text(class_name_node) .. separator .. function_name end
            end
            enclosing_node = enclosing_node:parent()
        end
    end
    return function_name, function_node:start() + 1
end

-- The function around the cursor as `path:line name`: the line where it starts, so
-- the reference opens with `gF` or a click like the line references, and the name,
-- which still finds the function once the line has moved.
function M.copy_function()
    local function_name, function_line = function_at_cursor()
    if not function_name then
        vim.notify("Copy reference: no named function at the cursor", vim.log.levels.WARN)
        return
    end
    local reference_path = current_file_path(false)
    if reference_path then copy_text(reference_path .. ":" .. function_line .. " " .. function_name) end
end

-- The directory the current file is in: for naming a module or package rather than
-- one file. Relative to the reference root like the other copies, so a file at the
-- root itself gives ".".
---@param options? { full_path?: boolean }
function M.copy_directory(options)
    local reference_path = current_file_path((options or {}).full_path)
    if reference_path then copy_text(vim.fs.dirname(reference_path)) end
end

return M
