-- Files over 1 MB skip the per-line scans that hung a one-line 10 MB json:
-- color swatches, sleuth's modeline scan, matchparen's long pair search.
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
        require('config.utils').guard_big_files()
        require('plugins.highlight_colors_setup')
      ]])
    end,
    post_once = child.stop,
  },
})

-- A one-line json array of about `kb` KB, then a modeline. One color only,
-- so the unguarded plugins fail fast; nested arrays feed matchparen's search.
local function write_json(kb)
  local file = vim.fn.tempname() .. '.json'
  local body = ('[],'):rep(math.ceil(kb * 1024 / 3))
  vim.fn.writefile({ '[{"c":"#ff0000"},' .. body .. '[]]', '// vim: set sw=3:' }, file)
  return file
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

-- Milliseconds matchparen takes with the cursor on the array's opening bracket.
local function matchparen_ms(file)
  child.cmd('edit ' .. file)
  return child.lua([[
    vim.treesitter.start()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local t = vim.uv.hrtime()
    vim.cmd('doautocmd matchparen CursorMoved')
    return (vim.uv.hrtime() - t) / 1e6
  ]])
end

-- Its pair search ran into the 300 ms timeout on every cursor move.
T['matchparen gives up early on a bracket in a file over 1 MB'] = function()
  local ms = matchparen_ms(write_json(1100))
  eq(ms < 150 and 'fast' or ('%d ms'):format(ms), 'fast')
end

return T
