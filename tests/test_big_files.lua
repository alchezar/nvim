-- Files over 1 MB skip the per-line scans that hung a one-line 10 MB json:
-- color swatches, sleuth's modeline scan, matchparen's long pair search. The
-- treesitter captures under the cursor no longer walk the whole row.
local H = require('tests.helpers')
local eq = MiniTest.expect.equality
local child = H.new_child()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup({
        plugins = { 'nvim-highlight-colors', 'vim-sleuth' },
        treesitter = true,
      })
      child.lua([[
        _G.stock_captures = vim.treesitter.get_captures_at_pos
        require('config.utils').limit_captures_at_pos()
        require('config.utils').guard_big_files()
        require('plugins.highlight_colors_setup')
      ]])
    end,
    post_once = child.stop,
  },
})

-- A one-line json array of about `kb` KB of `item`, then a modeline. One
-- color only, so the unguarded plugins fail fast.
local function write_json(kb, item)
  item = item or '[],'
  local file = vim.fn.tempname() .. '.json'
  local body = item:rep(math.ceil(kb * 1024 / #item))
  vim.fn.writefile({ '[{"c":"#ff0000"},' .. body .. '[]]', '// vim: set sw=3:' }, file)
  return file
end

-- Nested like real data. Tree-sitter walks siblings one by one, so a flat
-- array of 300k items is slow for any lookup and hides the row-wide walk.
local function write_nested_json(kb)
  return write_json(kb, '[' .. ('{"n":[1,2]},'):rep(99) .. '{"n":[]}],')
end

local small, big
T['color swatches'] = MiniTest.new_set({
  hooks = { pre_once = function() small, big = write_json(8), write_json(1100) end },
})

-- Swatch extmarks the color plugin placed in `file` once it is open.
local function swatches(file)
  child.cmd('edit ' .. file)
  return child.lua([[
    local ns = vim.api.nvim_get_namespaces()['nvim-highlight-colors']
    return #vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {})
  ]])
end

T['color swatches']['paint a small file'] = function()
  eq(swatches(small), 1)
end

-- Before the guard, a one-line 10 MB json froze nvim on open: the plugin copies
-- the whole line twice for every color it finds.
T['color swatches']['skip a file over 1 MB'] = function()
  eq(swatches(big), 0)
end

-- The shiftwidth sleuth read from the modeline, or false when it never looked.
local function sleuth_modeline_sw(file)
  child.cmd('edit ' .. file)
  return child.lua([[
    local sw = vim.b.sleuth and vim.b.sleuth.declared.shiftwidth
    return sw and sw[2] == 'modeline' and sw[1] or false
  ]])
end

T['sleuth reads the modeline of a small file'] = function()
  eq(sleuth_modeline_sw(write_json(8)), 3)
end

-- Its modeline scan spent a second per 10 MB of a long line on every open.
T['sleuth skips the modeline scan of a file over 1 MB'] = function()
  eq(sleuth_modeline_sw(write_json(1100)), false)
end

-- Opens `file` with its treesitter tree fully parsed, as after a pause.
local function edit_parsed(file)
  child.cmd('edit ' .. file)
  child.lua([[
    vim.treesitter.start()
    vim.treesitter.get_parser(0):parse(true)
  ]])
end

-- Milliseconds matchparen takes with the cursor on the array's opening bracket.
local function matchparen_ms(file)
  edit_parsed(file)
  return child.lua([[
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local t = vim.uv.hrtime()
    vim.cmd('doautocmd matchparen CursorMoved')
    return (vim.uv.hrtime() - t) / 1e6
  ]])
end

-- Its pair search ran into the 300 ms timeout on every cursor move, and its
-- skip check took seconds a call through get_captures_at_cursor.
T['matchparen gives up early on a bracket in a file over 1 MB'] = function()
  local ms = matchparen_ms(write_nested_json(1100))
  eq(ms < 150 and 'fast' or ('%d ms'):format(ms), 'fast')
end

T['captures under the cursor match the stock lookup'] = function()
  -- Multi-line nodes, comments and strings, so ancestors span the position.
  local file = vim.fn.tempname() .. '.lua'
  vim.fn.writefile({
    '-- a comment',
    'local function f(a, b) -- trailing',
    '  local s = "str" .. [[',
    '    long string ]] .. 42',
    '  return { key = a, [b] = true, nil }',
    'end',
  }, file)
  edit_parsed(file)
  eq(child.lua([[
    local positions, captured, differ = 0, 0, 0
    for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      for col = 0, #line do
        local stock = _G.stock_captures(0, row - 1, col)
        local ours = vim.treesitter.get_captures_at_pos(0, row - 1, col)
        positions = positions + 1
        if #ours > 0 then captured = captured + 1 end
        if not vim.deep_equal(stock, ours) then differ = differ + 1 end
      end
    end
    return { most = captured > positions / 2, differ = differ }
  ]]), { most = true, differ = 0 })
end

-- The stock lookup walked every capture on the row: seconds per cursor move
-- in matchparen and the Neovide cursor color on a one-line 10 MB json.
T['captures under the cursor on a long line come back fast'] = function()
  edit_parsed(write_nested_json(1100))
  local ms = child.lua([[
    local t = vim.uv.hrtime()
    vim.treesitter.get_captures_at_pos(0, 0, 0)
    vim.treesitter.get_captures_at_pos(0, 0, 500000)
    return (vim.uv.hrtime() - t) / 1e6
  ]])
  eq(ms < 50 and 'fast' or ('%d ms'):format(ms), 'fast')
end

return T
