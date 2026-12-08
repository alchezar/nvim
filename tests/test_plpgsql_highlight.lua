-- plpgsql_highlight paints $$ bodies the sql grammar cannot parse; the group
-- each word ends up with is what the reader sees.
local H = require('tests.helpers')
local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local child = H.new_child()

local T = new_set({ hooks = { post_once = child.stop } })

local FUNC = {
  'SELECT 1;',
  'CREATE FUNCTION add_tag(p_tag TEXT) RETURNS void AS $$',
  'DECLARE n INT := 0;',
  'BEGIN',
  "  FOREACH x IN ARRAY tags LOOP n := n + 1; END LOOP;",
  "  RAISE NOTICE 'tag %', p_tag;",
  '  PERFORM notify_all(p_tag);',
  'END;',
  '$$ LANGUAGE plpgsql;',
}

-- Group of each { row, word } (1-based) from the module's marks.
local function groups(lines, words)
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  child.cmd('setlocal filetype=sql')
  return child.lua([[
    local words = ...
    local ns = vim.api.nvim_get_namespaces().plpgsql_lexical
    local marks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
    local out = {}
    for _, w in ipairs(words) do
      local row, word = w[1], w[2]
      local col = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]:find(word, 1, true) - 1
      out[#out + 1] = word .. '=-'
      for _, m in ipairs(marks) do
        if m[2] == row - 1 and m[3] == col then out[#out] = word .. '=' .. m[4].hl_group end
      end
    end
    return out
  ]], { words })
end

local WORDS = {
  { 1, 'SELECT' }, { 2, '$$' }, { 5, 'FOREACH' }, { 5, 'tags' }, { 6, "'tag %'" },
  { 6, 'p_tag' }, { 7, 'notify_all' }, { 3, 'INT' },
}

local WANT = {
  'SELECT=-', '$$=PlpgsqlDelim', 'FOREACH=@keyword', 'tags=PlpgsqlVariable',
  "'tag %'=@string", 'p_tag=PlpgsqlParam', 'notify_all=@function.call', 'INT=PlpgsqlType',
}

T['paints body tokens, leaves SQL outside alone'] = function()
  child.setup({ treesitter = true })
  child.lua([[require('plugins.plpgsql_highlight')]])
  eq(groups(FUNC, WORDS), WANT)
end

-- Before 6fb2b62, since 0.12 a missing sql parser is nil, not an error, and the
-- FileType handler crashed. The body is still painted, minus parameters.
T['works without the sql parser'] = function()
  child.setup()
  child.lua([[require('plugins.plpgsql_highlight')]])
  local got = groups(FUNC, { { 2, '$$' }, { 5, 'FOREACH' }, { 6, 'p_tag' } })
  eq(got, { '$$=PlpgsqlDelim', 'FOREACH=@keyword', 'p_tag=PlpgsqlVariable' })
  eq(child.v.errmsg, '')
end

-- The same kind of function in a tagged Rust string, as sync_itinerary_tests.rs
-- writes it.
local RUST = {
  'fn f(pool: &PgPool) {',
  '    sqlx::raw_sql(AssertSqlSafe(',
  '        //language=sql',
  '        r"',
  '            CREATE FUNCTION f() RETURNS trigger AS $$',
  '            BEGIN',
  "                IF nextval('s') = 1 THEN",
  "                    RAISE EXCEPTION 'refused';",
  '                END IF;',
  '                RETURN NEW;',
  '            END',
  '            $$ LANGUAGE plpgsql;',
  '            DROP TRIGGER IF EXISTS t ON items;',
  '        "',
  '        .to_string(),',
  '    ));',
  '}',
}

local function rust_buffer()
  child.setup({ treesitter = true })
  child.lua([[require('plugins.plpgsql_highlight')]])
  child.api.nvim_buf_set_lines(0, 0, -1, false, RUST)
  child.cmd('setlocal filetype=rust')
  child.lua([[
    vim.treesitter.start(0, 'rust')
    vim.treesitter.get_parser(0):parse(true)
  ]])
end

-- Screen attribute of each { row, word } (1-based), as drawn now.
local function attrs(words)
  return child.lua([[
    vim.cmd('redraw!')
    local out = {}
    for _, w in ipairs(...) do
      local col = vim.fn.getline(w[1]):find(w[2], 1, true)
      local p = vim.fn.screenpos(0, w[1], col)
      out[#out + 1] = vim.fn.screenattr(p.row, p.col)
    end
    return out
  ]], { words })
end

-- A word the sql grammar leaves uncaptured used to keep the color of the Rust
-- string around it, as if it were not SQL at all.
T['bare words of SQL in a Rust string lose the string color'] = function()
  rust_buffer()
  local words = {
    { 5, '$$' }, { 7, 'IF' }, { 7, 'nextval' }, { 8, 'RAISE' }, { 8, 'EXCEPTION' },
    { 9, 'IF' }, { 11, 'END' }, { 12, 'plpgsql' }, { 13, 'TRIGGER' }, { 13, 'items' },
  }
  local got = attrs(vim.list_extend({ { 4, 'r"' }, { 8, "'refused'" } }, words))
  local string_attr, still = got[1], {}
  for i, w in ipairs(words) do
    if got[i + 2] == string_attr then still[#still + 1] = w[2] end
  end
  eq(still, {})
  -- An SQL string stays a string.
  eq(got[2], string_attr)
end

-- Words sql colors itself look the same with the painter as without it.
T['SQL in a Rust string keeps the colors sql gives it'] = function()
  rust_buffer()
  local words = { { 5, 'CREATE' }, { 5, 'trigger' }, { 6, 'BEGIN' }, { 12, 'LANGUAGE' }, { 13, 'DROP' } }
  local with = attrs(words)
  child.lua([[
    local ns = vim.api.nvim_get_namespaces().plpgsql_injected
    vim.api.nvim_set_decoration_provider(ns, {})
  ]])
  eq(attrs(words), with)
end

return T
