-- Lexical fallback highlight for PL/pgSQL bodies ($$ ... $$).
-- The sql grammar can't parse plpgsql, so the sql-injection (after/queries/sql) leaves
-- procedural tokens (FOREACH/LOOP, calls in `x := f(...)`, strings, variables) uncaptured.
-- This paints them via buffer-local extmarks at a priority BELOW treesitter (100), so real
-- captures always win (valid SQL untouched) and nothing leaks to other buffers.
--
-- SQL injected into a Rust string shows the string's color wherever no sql
-- capture lands, so there a decoration provider paints exactly those tokens.

local theme = require('config.theme_colors')
local highlighter = require('vim.treesitter.highlighter')

local ns = vim.api.nvim_create_namespace('plpgsql_lexical')
local injected_ns = vim.api.nvim_create_namespace('plpgsql_injected')
local TS_PRIO = vim.hl and vim.hl.priorities.treesitter or 100
local PRIO = TS_PRIO - 10
-- Above the host string capture. Safe, since only uncaptured tokens get one.
local INJECTED_PRIO = TS_PRIO + 1

-- Whether a capture draws a color, per `capture.lang`; reset with the colors.
local fg_cache = {}

-- Custom groups: grey variables (built-in @variable is near-white), cyan types (match
-- @type.builtin.sql), orange parameters, teal $$ delimiters.
local function set_hl()
  vim.api.nvim_set_hl(0, 'PlpgsqlVariable', { fg = theme.gray })
  vim.api.nvim_set_hl(0, 'PlpgsqlType', { fg = theme.cyan })
  vim.api.nvim_set_hl(0, 'PlpgsqlParam', { fg = theme.orange })
  vim.api.nvim_set_hl(0, 'PlpgsqlDelim', { fg = theme.teal })
  fg_cache = {}
end
set_hl()
vim.api.nvim_create_autocmd('ColorScheme', { callback = set_hl })

-- Control/operator keywords the sql grammar routinely drops into ERROR (stay bare).
local KEYWORDS = {}
for _, k in ipairs({
  'IF', 'THEN', 'ELSE', 'ELSIF', 'ELSEIF', 'END', 'BEGIN', 'DECLARE', 'RETURN', 'RETURNS',
  'LOOP', 'FOREACH', 'CONTINUE', 'EXIT', 'WHILE', 'FOR', 'RAISE', 'EXECUTE', 'PERFORM',
  'NOTICE', 'EXCEPTION', 'CASE', 'WHEN', 'AND', 'OR', 'NOT', 'IS', 'NULL', 'IN', 'LIKE',
  'ILIKE', 'ESCAPE', 'ARRAY', 'BETWEEN',
}) do KEYWORDS[k] = true end

-- Types get their own color so they never fall back to the grey variable group.
local TYPES = {}
for _, t in ipairs({
  'TEXT', 'INTEGER', 'INT', 'BIGINT', 'SMALLINT', 'BOOLEAN', 'BOOL', 'NUMERIC', 'DECIMAL',
  'REAL', 'VARCHAR', 'CHAR', 'CHARACTER', 'DATE', 'TIMESTAMP', 'TIMESTAMPTZ', 'TIME',
  'UUID', 'JSONB', 'JSON', 'BYTEA', 'FLOAT', 'DOUBLE', 'SERIAL', 'BIGSERIAL', 'INTERVAL',
}) do TYPES[t] = true end

local function mark(buf, row, col, col_end, group)
  vim.api.nvim_buf_set_extmark(buf, ns, row, col, { end_col = col_end, hl_group = group, priority = PRIO })
end

-- Classifies one line's tokens and hands each to emit(col, col_end, group).
local function scan_line(line, params, emit)
  -- 1) string literals -> @string; mask them so their contents aren't rescanned below.
  local masked = line
  for _, q in ipairs({ "'", '"' }) do
    local pat = q .. '[^' .. q .. ']*' .. q
    for s, lit in line:gmatch('()(' .. pat .. ')') do
      emit(s - 1, s - 1 + #lit, '@string')
    end
    masked = masked:gsub(pat, function(m) return (' '):rep(#m) end)
  end
  -- 2) identifiers: parameter / keyword / type / call / everything else is a variable.
  for s, word, nxt in masked:gmatch('()([%a_][%w_]*)()') do
    local col, group = s - 1, 'PlpgsqlVariable'
    if params[word] then
      group = 'PlpgsqlParam'
    elseif KEYWORDS[word:upper()] then
      group = '@keyword'
    elseif TYPES[word:upper()] then
      group = 'PlpgsqlType'
    elseif masked:sub(nxt):match('^%s*%(') then
      group = '@function.call'
    end
    emit(col, col + #word, group)
  end
  -- 3) whole-word numbers (skip digits inside identifiers like i32) and procedural operators.
  for s, num in masked:gmatch('()(%d+)') do
    if not masked:sub(s - 1, s - 1):match('[%w_]') then emit(s - 1, s - 1 + #num, '@number') end
  end
  for s in masked:gmatch('():=') do emit(s - 1, s + 1, '@operator') end
  for s in masked:gmatch('()||') do emit(s - 1, s + 1, '@operator') end
end

-- Harvest parameter names from CREATE FUNCTION signatures under `root`; each
-- signature occurrence goes to paint(row, col, col_end, group).
local function collect_params(buf, root, paint)
  local params = {}
  local function walk(n)
    if n:type() == 'function_argument' then
      local a, b, c, d = n:range()
      if a == c then
        local text = vim.api.nvim_buf_get_text(buf, a, b, c, d, {})[1] or ''
        local lead, name = text:match('^(%s*)([%a_][%w_]*)')
        if name and not TYPES[name:upper()] then
          params[name] = true
          paint(a, b + #lead, b + #lead + #name, 'PlpgsqlParam')
        end
      end
    end
    for ch in n:iter_children() do walk(ch) end
  end
  walk(root)
  return params
end

local function refresh(buf)
  if vim.bo[buf].filetype ~= 'sql' then return end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local params = {}
  local ok, parser = pcall(vim.treesitter.get_parser, buf, 'sql')
  if ok and parser then -- since 0.12 a missing parser is nil, not an error
    params = collect_params(buf, parser:parse()[1]:root(), function(row, col, col_end, g)
      mark(buf, row, col, col_end, g)
    end)
  end
  local in_body = false
  for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if line:find('%$%$') then
      in_body = not in_body -- delimiter line: toggle body state, but do color the $$
      for s in line:gmatch('()%$%$') do mark(buf, i - 1, s - 1, s + 1, 'PlpgsqlDelim') end
    elseif in_body then
      scan_line(line, params, function(col, col_end, g) mark(buf, i - 1, col, col_end, g) end)
    end
  end
end

local group = vim.api.nvim_create_augroup('plpgsql_lexical', { clear = true })
vim.api.nvim_create_autocmd('FileType', {
  group = group,
  pattern = 'sql',
  callback = function(a) refresh(a.buf) end,
})
vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave' }, {
  group = group,
  callback = function(a) refresh(a.buf) end,
})

-- SQL injected into Rust strings ----------------------------------------------

-- Hosts whose injections put SQL inside a string literal.
local STRING_HOSTS = { rust = true }

-- Whether a capture draws a foreground; `@spell` and friends don't, so the
-- string color would still show under them.
local function has_fg(capture, lang)
  local key = capture .. '.' .. lang
  if fg_cache[key] == nil then
    local found, name = false, '@' .. key
    if capture:find('^_') or capture == 'spell' or capture == 'nospell' or capture == 'conceal' then
      name = nil
    end
    -- The highlighter falls back from @a.b.lang to @a.b, then to @a.
    while name do
      local hl = vim.api.nvim_get_hl(0, { name = name, link = false, create = false })
      if next(hl) then
        found = hl.fg ~= nil
        break
      end
      name = name:match('^(.+)%.[^.]+$')
    end
    fg_cache[key] = found
  end
  return fg_cache[key]
end

-- Per row, the column spans some capture of an sql tree colors. Nested trees
-- count too, since after/queries/sql re-injects ERROR zones as sql.
local function captured_spans(buf, sql, first, last)
  local spans = {}
  sql:for_each_tree(function(tstree, ltree)
    local root = tstree:root()
    local r1, _, r2 = root:range()
    if r2 < first or r1 > last then return end
    local lang = ltree:lang()
    local query = vim.treesitter.query.get(lang, 'highlights')
    if not query then return end
    for id, node, meta in query:iter_captures(root, buf, first, last + 1) do
      if has_fg(query.captures[id], lang) then
        local a, b, _, c, d = unpack(vim.treesitter.get_range(node, buf, meta and meta[id]))
        for row = math.max(a, first), math.min(c, last) do
          spans[row] = spans[row] or {}
          table.insert(spans[row], { row == a and b or 0, row == c and d or math.huge })
        end
      end
    end
  end)
  return spans
end

-- Marks every token of one injected range that no sql capture colors.
local function paint_range(buf, sql, tstree, range, rows)
  local first, first_col, last, last_col = range[1], range[2], range[4], range[5]
  local spans = captured_spans(buf, sql, first, last)
  local function paint(row, col, col_end, g)
    for _, s in ipairs(spans[row] or {}) do
      if col < s[2] and s[1] < col_end then return end
    end
    rows[row] = rows[row] or {}
    table.insert(rows[row], { col, col_end, g })
  end
  local params = collect_params(buf, tstree:root(), paint)
  for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, first, last + 1, false)) do
    local row = first + i - 1
    -- Blank the Rust around the string, keeping buffer columns.
    if row == last then line = line:sub(1, last_col) end
    if row == first then line = (' '):rep(first_col) .. line:sub(first_col + 1) end
    local function emit(col, col_end, g) paint(row, col, col_end, g) end
    for s in line:gmatch('()%$%$') do emit(s - 1, s + 1, 'PlpgsqlDelim') end
    -- Every line, not just bodies. Outside them a gap keeps the string color.
    scan_line(line, params, emit)
  end
end

-- Per buffer, the marks of each painted range, valid while the trees are.
local cache = {}

-- Lazy parsing replaces and adds sql trees between redraws, so the cache lives
-- exactly as long as the set of trees it was built from.
local function fresh_cache(buf, sql)
  local trees, n, same = {}, 0, cache[buf] ~= nil
  sql:for_each_tree(function(t)
    n, trees[t] = n + 1, true
    if same and not cache[buf].trees[t] then same = false end
  end)
  if not same or n ~= cache[buf].n then
    cache[buf] = { trees = trees, n = n, done = {}, rows = {} }
  end
  return cache[buf]
end

local function on_win(_, _, buf, toprow, botrow)
  local hl = highlighter.active[buf]
  if not hl or not STRING_HOSTS[hl.tree:lang()] then return false end
  local sql = hl.tree:children().sql
  if not sql then return false end
  local c = fresh_cache(buf, sql)
  local trees = sql:trees()
  for i, region in pairs(sql:included_regions()) do
    for _, range in ipairs(trees[i] and region or {}) do
      local key = range[3] .. ':' .. range[6]
      if range[4] >= toprow and range[1] <= botrow and not c.done[key] then
        c.done[key] = true
        paint_range(buf, sql, trees[i], range, c.rows)
      end
    end
  end
  return next(c.rows) ~= nil
end

local function on_line(_, _, buf, row)
  for _, m in ipairs(cache[buf] and cache[buf].rows[row] or {}) do
    vim.api.nvim_buf_set_extmark(buf, injected_ns, row, m[1], {
      end_col = m[2],
      hl_group = m[3],
      priority = INJECTED_PRIO,
      ephemeral = true,
    })
  end
end

vim.api.nvim_set_decoration_provider(injected_ns, { on_win = on_win, on_line = on_line })
vim.api.nvim_create_autocmd('BufUnload', {
  group = group,
  callback = function(a) cache[a.buf] = nil end,
})
