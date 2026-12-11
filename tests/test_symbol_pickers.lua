-- The file structure and type declaration pickers from config/utils.lua, fed
-- by a fake server that knows the symbols of one rust file.
local H = require('tests.helpers')
local eq = MiniTest.expect.equality
local child = H.new_child()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup({ treesitter = true, plugins = { 'plenary.nvim', 'telescope.nvim' } })
      child.o.lines, child.o.columns = 30, 160
      child.lua([[require('plugins.telescope_setup')]])
    end,
    post_once = child.stop,
  },
})

local SRC = {
  'pub struct Point {',
  '    x: i32,',
  '}',
  'enum Dir { Up }',
  'impl Point {',
  '    pub fn len(&self) -> i32 { 0 }',
  '}',
  '#[tokio::test]',
  'async fn checks() {}',
  'fn helper() {}',
}

local function span(from, to)
  return { start = { line = from - 1, character = 0 }, ['end'] = { line = to - 1, character = 1 } }
end

-- A symbol of `kind` spanning lines `from`..`to` (1-based), its name on the
-- last line as rust-analyzer has it for an item under attributes.
local function sym(name, kind, from, to, children)
  return { name = name, kind = kind, range = span(from, to), selectionRange = span(to, to), children = children }
end

-- Opens SRC as src/lib.rs with its symbols known to a fake server.
local function project()
  local dir = assert(vim.uv.fs_realpath(vim.fn.tempname():match('.*/')))
  dir = dir .. '/' .. vim.fn.fnamemodify(vim.fn.tempname(), ':t')
  vim.fn.mkdir(dir .. '/src', 'p')
  vim.fn.writefile(SRC, dir .. '/src/lib.rs')
  child.lua('vim.cmd.cd(...)', { dir })
  child.cmd('edit src/lib.rs')
  child.lua('vim.treesitter.start()')
  local K = { Struct = 23, Field = 8, Enum = 10, EnumMember = 22, Object = 19, Function = 12 }
  local symbols = {
    sym('Point', K.Struct, 1, 1, { sym('x', K.Field, 2, 2) }),
    sym('Dir', K.Enum, 4, 4, { sym('Up', K.EnumMember, 4, 4) }),
    sym('impl Point', K.Object, 5, 5, { sym('len', K.Function, 6, 6) }),
    sym('checks', K.Function, 8, 9),
    sym('helper', K.Function, 10, 10),
  }
  local uri = vim.uri_from_fname(dir .. '/src/lib.rs')
  local function info(name, kind, line)
    return { name = name, kind = kind, location = { uri = uri, range = span(line, line) } }
  end
  H.start_fake_lsp(child, {
    ['textDocument/documentSymbol'] = symbols,
    ['workspace/symbol'] = { info('Point', K.Struct, 1), info('Dir', K.Enum, 4), info('helper', K.Function, 10) },
  }, { documentSymbolProvider = true, workspaceSymbolProvider = true })
  return dir
end

-- Picker rows once it has any, icons spelled out and spaces squeezed.
local function rows(open)
  return child.lua([[
    loadstring(...)()
    local out
    vim.wait(2000, function()
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        local b = vim.api.nvim_win_get_buf(w)
        if vim.bo[b].filetype == 'TelescopeResults' then
          out = vim.tbl_filter(function(r) return r ~= '' end, vim.api.nvim_buf_get_lines(b, 0, -1, false))
          return #out > 0
        end
      end
    end)
    for i, r in ipairs(out or {}) do
      r = r:gsub('\u{ea70}', 'pub'):gsub('\u{eae7}', 'priv'):gsub('[\128-\255]+', ''):gsub('%s+', ' ')
      out[i] = vim.trim(r)
    end
    return out
  ]], { open })
end

-- The file structure picker over SRC with the cursor on `cursor_line`. Rows
-- are found by a symbol's name, so the checks hold across row layouts; the
-- `impl Point` row never stands for Point.
local function structure(cursor_line)
  project()
  child.api.nvim_win_set_cursor(0, { cursor_line or 1, 0 })
  local list = rows([[require('config.utils').document_symbols()]])
  local function row(name)
    for _, r in ipairs(list) do
      if r:find('%f[%w]' .. name .. '%f[^%w]') and not r:find('impl') then return r end
    end
    return false
  end
  return row, list
end

local function has(r, word) return r and r:find('%f[%w]' .. word .. '%f[^%w]') ~= nil end

T['a rust symbol shows whether it is pub'] = function()
  local row = structure()
  eq({ has(row('Point'), 'pub'), has(row('Dir'), 'priv'), has(row('len'), 'pub'), has(row('helper'), 'priv') },
    { true, true, true, true })
end

T['a row leads with its line number'] = function()
  local row = structure()
  eq({ row('Point'):match('%d+'), row('checks'):match('%d+'), row('helper'):match('%d+') }, { '1', '9', '10' })
end

T['a fn under a test attribute is labelled test'] = function()
  local row = structure()
  eq({ has(row('checks'), 'test'), has(row('helper'), 'test') }, { true, false })
end

T['a fn of an impl is labelled method'] = function()
  local row = structure()
  eq({ has(row('len'), 'method'), has(row('helper'), 'function') }, { true, true })
end

T['struct fields stay out'] = function()
  local row = structure()
  eq({ row('x'), has(row('Point'), 'struct') }, { false, true })
end

T['enum variants stay out'] = function()
  local row = structure()
  eq({ row('Up'), has(row('Dir'), 'enum') }, { false, true })
end

T['the picker starts on the symbol around the cursor'] = function()
  local _, list = structure(7)
  local selected = vim.tbl_filter(function(r) return r:sub(1, 1) == '>' end, list)
  eq(#selected == 1 and has(selected[1], 'len'), true)
end

T['type declarations list only the types of the project'] = function()
  project()
  local list = rows([[require('config.utils').type_declarations()]])
  eq({ #list, has(list[1], 'Point'), has(list[2], 'Dir') }, { 2, true, true })
end

T['a type declaration row shows its kind and place'] = function()
  project()
  eq(rows([[require('config.utils').type_declarations()]]),
    { '> struct Point lib.rs:1\\src', 'enum Dir lib.rs:4\\src' })
end

-- Markdown has no server here; the outline comes from the buffer itself.
T['a markdown file lists its headings and enter jumps to one'] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { '# Guide', 'Intro.', '## Install', 'Steps.', '## Usage' })
  child.cmd('setfiletype markdown')
  child.api.nvim_win_set_cursor(0, { 4, 0 })
  local list = rows([[require('config.utils').document_symbols()]])
  child.cmd('stopinsert')
  child.type_keys('<CR>')
  child.lua('vim.wait(100)')
  eq({ list, child.api.nvim_win_get_cursor(0)[1] },
    { { '1 Guide', '> 3 Install', '5 Usage' }, 3 })
end

-- Makefile has no server either: targets, help text and calls from the buffer.
local MAKEFILE = {
  'all: build',
  '# Build ----------',
  'build: ## Build it',
  '\tcargo build',
  'ci: build out.txt ## CI run',
  '\t$(MAKE) lint',
  'lint: ## Lint it',
}

-- The Makefile picker over MAKEFILE with the cursor on `cursor_line`.
local function make_rows(cursor_line)
  child.api.nvim_buf_set_lines(0, 0, -1, false, MAKEFILE)
  child.cmd('setfiletype make')
  child.api.nvim_win_set_cursor(0, { cursor_line, 0 })
  local list = rows([[require('config.utils').document_symbols()]])
  child.cmd('stopinsert')
  return list
end

-- Cursor line after `keys` in the picker.
local function jump(...)
  child.type_keys(...)
  child.lua('vim.wait(100)')
  return child.api.nvim_win_get_cursor(0)[1]
end

T['a makefile lists each target with the targets it calls under it'] = function()
  eq(make_rows(1), {
    '> 1 all', '3 -> build Build it',
    '2 Build',
    '3 build Build it',
    '5 ci CI run', '3 -> build Build it', '-> out.txt', '7 -> lint Lint it',
    '7 lint Lint it',
  })
end

T['the makefile picker starts on the target, not on a call to it'] = function()
  local selected = vim.tbl_filter(function(r) return r:sub(1, 1) == '>' end, make_rows(4))
  eq(selected, { '> 3 build Build it' })
end

T['enter on a call jumps to the called target'] = function()
  make_rows(5)
  eq(jump('<Down>', '<Down>', '<Down>', '<CR>'), 7)
end

T['a call to no target of the file leads to the rule naming it'] = function()
  make_rows(1)
  eq(jump('<Down>', '<Down>', '<Down>', '<Down>', '<Down>', '<Down>', '<CR>'), 5)
end

T['a filtered makefile list keeps each target with its calls'] = function()
  make_rows(1)
  child.type_keys('i', 'lint')
  local list = child.lua([[
    local out
    vim.wait(2000, function()
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        local b = vim.api.nvim_win_get_buf(w)
        if vim.bo[b].filetype == 'TelescopeResults' then
          out = vim.tbl_filter(function(r) return r:match('%S') end, vim.api.nvim_buf_get_lines(b, 0, -1, false))
          return #out == 5
        end
      end
    end)
    return vim.tbl_map(function(r) return vim.trim((r:gsub('^>', ''):gsub('%s+', ' '))) end, out or {})
  ]])
  eq(list, { '7 lint Lint it', '5 ci CI run', '3 -> build Build it', '-> out.txt', '7 -> lint Lint it' })
end

-- JSON has no server either: the key tree comes from the json parser.
local JSON = {
  '{',
  '  "name": "app",',
  '  "servers": [',
  '    { "port": 80 },',
  '    { "port": 81 }',
  '  ]',
  '}',
}

-- The JSON picker over `lines` with the cursor at `pos`.
local function json_rows(lines, pos)
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  child.cmd('setfiletype json')
  child.api.nvim_win_set_cursor(0, pos)
  local list = rows([[require('config.utils').document_symbols()]])
  child.cmd('stopinsert')
  return list
end

T['a json file lists its key tree and enter jumps to the key'] = function()
  eq(json_rows(JSON, { 1, 0 }), {
    '> 2 name "app"',
    '3 servers [2]',
    '4 [0] {1}', '4 port 80',
    '5 [1] {1}', '5 port 81',
  })
  child.type_keys('3j', '<CR>')
  child.lua('vim.wait(100)')
  eq(child.api.nvim_win_get_cursor(0), { 4, 6 })
end

T['a minified json line starts on the key under the cursor'] = function()
  local selected = vim.tbl_filter(function(r) return r:sub(1, 1) == '>' end,
    json_rows({ '{"a":{"b":1,"c":2}}' }, { 1, 16 }))
  eq(selected, { '> 1 c 2' })
  eq(jump('<CR>'), 1)
  eq(child.api.nvim_win_get_cursor(0), { 1, 12 })
end

-- Picker rows once `n` of them are left after typing into the prompt.
local function prompt_rows(n)
  return child.lua([[
    local n, out = ...
    vim.wait(2000, function()
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        local b = vim.api.nvim_win_get_buf(w)
        if vim.bo[b].filetype == 'TelescopeResults' then
          out = vim.tbl_filter(function(r) return r:match('%S') end, vim.api.nvim_buf_get_lines(b, 0, -1, false))
          return #out == n
        end
      end
    end)
    return vim.tbl_map(function(r) return vim.trim((r:gsub('^>', ''):gsub('%s+', ' '))) end, out or {})
  ]], { n })
end

T['a filtered json row names its parents'] = function()
  json_rows(JSON, { 1, 0 })
  child.type_keys('i', 'port')
  eq(prompt_rows(2), { '4 port\\[0]\\servers 80', '5 port\\[1]\\servers 81' })
end

-- `big` has 21 members, one over the fold limit, and `small` has 20.
local FOLD = { '{', '  "big": [' }
for i = 1, 20 do FOLD[#FOLD + 1] = ('    %d,'):format(i) end
vim.list_extend(FOLD, { '    "needle"', '  ],', '  "small": [' .. ('0, '):rep(19) .. '0]', '}' })

-- Rows after `keys` in the picker, until the list settles.
local function after(...)
  child.type_keys(...)
  child.lua('vim.wait(200)')
  return rows('')
end

T['a json array over 20 members opens folded and zo opens it'] = function()
  local list = json_rows(FOLD, { 1, 0 })
  eq({ list[1], list[2], list[3] }, { '> 2 big [21]', '25 small [20]', '25 [0] 0' })
  list = after('zo')
  eq({ list[1], list[2], list[23] }, { '> 2 big [21]', '3 [0] 1', '25 small [20]' })
end

T['the key under the cursor comes out of its fold'] = function()
  local list = json_rows(FOLD, { 17, 4 })
  eq(vim.tbl_filter(function(r) return r:sub(1, 1) == '>' end, list), { '> 17 [14] 15' })
end

T['a fold key on a leaf folds its container and selects it'] = function()
  json_rows(FOLD, { 17, 4 })
  local list = after('za')
  eq({ list[1], list[2] }, { '> 2 big [21]', '25 small [20]' })
  list = after('zM')
  eq(list, { '> 2 big [21]', '25 small [20]' })
  list = after('zR')
  eq({ list[2], list[23] }, { '3 [0] 1', '25 small [20]' })
end

T['a filter searches inside a fold'] = function()
  json_rows(FOLD, { 1, 0 })
  child.type_keys('i', 'needle')
  eq(prompt_rows(1), { '23 [20]\\big "needle"' })
end

return T
