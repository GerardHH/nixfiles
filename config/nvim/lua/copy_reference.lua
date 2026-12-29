-- Copy a reference to the code under the cursor, `path/from/root/file.lua:42`, or
-- `file.lua:42-58` for a visual range, to the clipboard. For pointing an agent (or a
-- colleague in chat) at code: any agent and any chat take plain text, unlike
-- claudecode.nvim's @-mentions, which only reach Claude. Every function but
-- `copy_function` takes `{ full_path = true }` for the absolute path instead, for a
-- reader outside the repository (another project's agent, a shell elsewhere);
-- keymaps.lua binds it for the file's and the directory's path. `copy_function`
-- gives the function around the cursor as `path:line name`, `copy_symbol` the
-- symbol under it at its declaration, as `path:line name (what it is)`.

local M = {}

-- The directory the path is relative to: the git root, as that's what agents and git
-- diffs use, else the cwd for files outside a repository.
local function reference_root(buffer_number) return vim.fs.root(buffer_number, ".git") or vim.fn.getcwd() end

-- The current buffer's path, relative to the reference root or absolute with
-- `full_path`; nil (after a warning) for a buffer without a file. Shared by the line
-- references and the file-only copy so both name a file the same way. The symbol copy
-- passes `buffer_number` for a declaration in another file.
local function current_file_path(full_path, buffer_number)
    buffer_number = buffer_number or vim.api.nvim_get_current_buf()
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

-- Treesitter node types that are a function, method or lambda in the installed parsers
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

-- The text of a node in the given buffer: the symbol copy reads nodes in the buffer
-- of a declaration, which may not be the current one.
local function node_text(node, buffer_number) return vim.treesitter.get_node_text(node, buffer_number) end

-- A function node's own name, or nil for one without (a lambda, an anonymous
-- function). Most grammars have a `name` field; C and C++ bury it in the
-- `declarator` chain (`function_definition` → maybe `reference_declarator` or
-- `pointer_declarator` → `function_declarator` → identifier), where a
-- `reference_declarator` holds the next one without a field name.
local function own_function_name(function_node, buffer_number)
    local name_node = function_node:field("name")[1]
    if name_node then return node_text(name_node, buffer_number) end

    local declarator_node = function_node:field("declarator")[1]
    while declarator_node and declarator_node:type():find("declarator") do
        -- lambda_declarator holds only parameters: a lambda has no name of its own.
        if declarator_node:type() == "lambda_declarator" then return nil end
        declarator_node = declarator_node:field("declarator")[1]
            or declarator_node:named_child(declarator_node:named_child_count() - 1)
    end
    return declarator_node and node_text(declarator_node, buffer_number) or nil
end

-- The name a nameless function is bound to, from the node that holds it: Lua's
-- `local f = function() end` (assignment → variable_list's `name`) or table field
-- `f = function() end` (`name`), Nix's `f = x: …` (`attrpath`), C++'s
-- `auto f = [] {}` (init_declarator's `declarator`), JavaScript's and Python's
-- assignments (`name`, `left`). Nil when it's an argument to a call, as a callback.
local function bound_function_name(function_node, buffer_number)
    local holder_node = function_node:parent()
    -- Lua wraps the right-hand side of an assignment in an expression_list.
    if holder_node and holder_node:type() == "expression_list" then holder_node = holder_node:parent() end
    if not holder_node then return nil end

    for _, field_name in ipairs({ "name", "attrpath", "key", "left", "declarator" }) do
        local name_node = holder_node:field(field_name)[1]
        if name_node and name_node:id() ~= function_node:id() then return node_text(name_node, buffer_number) end
    end
    -- Lua's assignment_statement keeps its names in a variable_list child, unnamed.
    for child_node in holder_node:iter_children() do
        if child_node:type() == "variable_list" then
            local name_node = child_node:field("name")[1]
            if name_node then return node_text(name_node, buffer_number) end
        end
    end
    return nil
end

-- Parses a buffer and returns its parser, or nil for a buffer treesitter can't
-- parse. Parsing first matters: get_node returns nil for a buffer the highlighter
-- hasn't parsed yet, such as one the symbol copy just loaded for a declaration in
-- another file, which may also have no `filetype` yet (hence the match on its name).
local function parse_buffer(buffer_number)
    local filetype = vim.bo[buffer_number].filetype
    if filetype == "" then filetype = vim.filetype.match({ buf = buffer_number }) or "" end
    local language = vim.treesitter.language.get_lang(filetype)
    if not language then return nil end
    local parser_found, parser = pcall(vim.treesitter.get_parser, buffer_number, language)
    if not parser_found or not parser then return nil end
    parser:parse()
    return parser
end

-- What joins a class to its member: `::` in C, C++ and Rust, `.` elsewhere.
local function scope_separator(language) return vim.tbl_contains({ "c", "cpp", "rust" }, language) and "::" or "." end

-- Puts the classes, structs and impls around `start_node` in front of `name`
-- (`Greeter::greet`), unless the name is qualified already, as an out-of-line C++
-- definition (`ns::Greeter::greet`) is.
local function qualify_with_classes(name, start_node, buffer_number, language)
    local separator = scope_separator(language)
    if name:find(separator, 1, true) then return name end
    local enclosing_node = start_node
    while enclosing_node do
        if is_class_node(enclosing_node) then
            -- Rust's impl_item names its type in `type`, the others in `name`.
            local class_name_node = enclosing_node:field("name")[1] or enclosing_node:field("type")[1]
            if class_name_node then name = node_text(class_name_node, buffer_number) .. separator .. name end
        end
        enclosing_node = enclosing_node:parent()
    end
    return name
end

-- The innermost named function around `start_node`, with its classes in front
-- (`Greeter::greet` in C++ and Rust, `Foo.bar` elsewhere), and the line it starts on.
-- Nameless functions (callbacks, lambdas passed along) are skipped for the next one
-- out. Nil when there is no named function around it.
local function enclosing_function(start_node, buffer_number, language)
    -- Whether a function sits inside another one: a nameless function bound to a
    -- name there (`auto add = [] …` in a C++ method, `local add = function` in Lua)
    -- is a local of that function, not a member, so it's skipped for the function
    -- around it instead of showing up as `Greeter::add`.
    local function inside_function(node)
        local ancestor_node = node:parent()
        while ancestor_node do
            if is_function_node(ancestor_node) then return true end
            ancestor_node = ancestor_node:parent()
        end
        return false
    end

    local enclosing_node = start_node
    while enclosing_node do
        if is_function_node(enclosing_node) then
            local function_name = own_function_name(enclosing_node, buffer_number)
            if not function_name and not inside_function(enclosing_node) then
                function_name = bound_function_name(enclosing_node, buffer_number)
            end
            if function_name then
                local qualified_name = qualify_with_classes(function_name, enclosing_node, buffer_number, language)
                -- The node too, so the symbol copy can tell whether an argument is this
                -- function's own or a nameless one's inside it.
                return qualified_name, enclosing_node:start() + 1, enclosing_node
            end
        end
        enclosing_node = enclosing_node:parent()
    end
    return nil
end

-- The function around the cursor as `path:line name`: the line where it starts, so
-- the reference opens with `gF` or a click like the line references, and the name,
-- which still finds the function once the line has moved.
function M.copy_function()
    local parser = parse_buffer(0)
    local function_name, function_line
    if parser then
        function_name, function_line = enclosing_function(vim.treesitter.get_node(), 0, parser:lang())
    end
    if not function_name then
        vim.notify("Copy reference: no named function at the cursor", vim.log.levels.WARN)
        return
    end
    local reference_path = current_file_path(false)
    if reference_path then copy_text(reference_path .. ":" .. function_line .. " " .. function_name) end
end

-- Where the symbol under the cursor is declared, from the language servers' go to
-- definition: its buffer (loaded, as it may be another file), and its 0-based row
-- and byte column. Nil without a server that answers within a second; the symbol
-- copy then takes the cursor itself as the declaration. A sync request keeps the
-- copy a plain key press; it only waits on a server that's slow to answer.
local function lsp_declaration()
    if #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/definition" }) == 0 then return nil end
    local responses = vim.lsp.buf_request_sync(
        0,
        "textDocument/definition",
        function(client) return vim.lsp.util.make_position_params(0, client.offset_encoding) end,
        1000
    )
    for client_id, response in pairs(responses or {}) do
        local locations = response.result
        -- A server may answer with one Location instead of a list.
        if locations and (locations.uri or locations.targetUri) then locations = { locations } end
        local client = vim.lsp.get_client_by_id(client_id)
        if client and locations and not vim.tbl_isempty(locations) then
            -- locations_to_items turns the server's position encoding into byte
            -- columns, which treesitter takes.
            local declaration = vim.lsp.util.locations_to_items(locations, client.offset_encoding)[1]
            if declaration then
                local declaration_buffer = vim.fn.bufadd(declaration.filename)
                vim.fn.bufload(declaration_buffer)
                return declaration_buffer, declaration.lnum - 1, declaration.col - 1
            end
        end
    end
    return nil
end

-- Node types that are a name rather than a keyword, operator or literal: Lua's and
-- C++'s `identifier`, C++'s `field_identifier`, bash's `variable_name` and `word`.
local function is_name_node(node)
    local node_type = node:type()
    return node_type:find("identifier") or node_type:find("name") or node_type == "word"
end

-- Describes the declaration at a position as `path:line text`, after what it is:
-- - a function's own name: as `copy_function` does, `path:line Greeter::greet`;
-- - an argument: `path:line x (argument of Greeter::greet)`, or "argument in" when
--   it belongs to a nameless callback inside that function;
-- - a local: `path:line total (local in Greeter::greet)`; with `from_cursor` (no
--   language server found the declaration) the position may be a use of anything,
--   so it says only `(in Greeter::greet)`;
-- - outside any function: the name with its classes, `path:line Greeter::count_`,
--   or alone for a global.
-- Which one follows from the path up the tree to the innermost function: through a
-- parameter list (Nix: its `universal` argument or `formals`) it's an argument,
-- through its `body` a local, else it's the function's own name.
local function describe_declaration(buffer_number, row, column, from_cursor)
    local parser = parse_buffer(buffer_number)
    if not parser then return nil end
    local language = parser:lang()
    local symbol_node = vim.treesitter.get_node({ bufnr = buffer_number, pos = { row, column } })
    if not symbol_node or not is_name_node(symbol_node) then return nil end
    local symbol_name = node_text(symbol_node, buffer_number)
    local symbol_line = row + 1

    local child_node, enclosing_node = symbol_node, symbol_node:parent()
    local in_arguments = false
    while enclosing_node and not is_function_node(enclosing_node) do
        if enclosing_node:type():find("parameter") or enclosing_node:type():find("formal") then in_arguments = true end
        child_node, enclosing_node = enclosing_node, enclosing_node:parent()
    end
    if not enclosing_node then
        return symbol_line, qualify_with_classes(symbol_name, symbol_node, buffer_number, language)
    end

    local innermost_function = enclosing_node
    local body_node = innermost_function:field("body")[1]
    local in_body = body_node ~= nil and child_node:equal(body_node)
    local universal_node = innermost_function:field("universal")[1]
    in_arguments = in_arguments or (universal_node ~= nil and child_node:equal(universal_node))

    local function_name, function_line, named_function = enclosing_function(innermost_function, buffer_number, language)
    if not in_arguments and not in_body then
        -- The function's own name: describe it as the function copy would.
        if function_name then return function_line, function_name end
        return symbol_line, symbol_name
    end
    if not function_name then return symbol_line, symbol_name end
    if in_arguments then
        -- "of" when the argument is the named function's own, "in" when it belongs
        -- to a nameless function inside it, such as a callback or a local lambda.
        local relation = named_function ~= nil and named_function:equal(innermost_function) and "of" or "in"
        return symbol_line, symbol_name .. " (argument " .. relation .. " " .. function_name .. ")"
    end
    local scope_word = from_cursor and "in" or "local in"
    return symbol_line, symbol_name .. " (" .. scope_word .. " " .. function_name .. ")"
end

-- The symbol under the cursor (function, argument, local, member or global) as
-- `path:line name`, at its declaration: found through the language server when one
-- is attached, else the cursor itself is taken as the declaration, which is right
-- when it's on the declaration and still names the symbol elsewhere.
function M.copy_symbol()
    local declaration_buffer, declaration_row, declaration_column = lsp_declaration()
    local from_cursor = declaration_buffer == nil
    if from_cursor then
        local cursor_position = vim.api.nvim_win_get_cursor(0)
        declaration_buffer, declaration_row, declaration_column =
            vim.api.nvim_get_current_buf(), cursor_position[1] - 1, cursor_position[2]
    end
    local declaration_line, description =
        describe_declaration(declaration_buffer, declaration_row, declaration_column, from_cursor)
    if not declaration_line then
        vim.notify("Copy reference: no symbol at the cursor", vim.log.levels.WARN)
        return
    end
    local reference_path = current_file_path(false, declaration_buffer)
    if reference_path then copy_text(reference_path .. ":" .. declaration_line .. " " .. description) end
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
