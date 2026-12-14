-- CSV tables from plugins/csvview_setup.lua. The cursor line shows its raw
-- text, every other line the aligned layout.
local H = require('tests.helpers')
local eq = MiniTest.expect.equality
local child = H.new_child()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup({ plugins = { 'csvview.nvim' } })
      child.o.lines, child.o.columns = 10, 60
      child.lua([[require('plugins.csvview_setup')]])
    end,
    post_once = child.stop,
  },
})

-- Screen text of rows 1-3 once csvview has drawn.
local function screen()
  return child.lua([[
    vim.wait(200)
    vim.cmd('redraw')
    local out = {}
    for row = 1, 3 do
      local line = {}
      for col = 1, 30 do line[#line + 1] = vim.fn.screenstring(row, col) end
      out[row] = vim.trim(table.concat(line))
    end
    return out
  ]])
end

T['the cursor line is raw, the rest aligned, and it follows the cursor'] = function()
  local file = vim.fn.tempname() .. '.csv'
  vim.fn.writefile({ 'name,n', 'a long name,1', 'b,22' }, file)
  child.cmd('edit ' .. file)
  local first = screen()
  child.type_keys('j')
  eq({ first, screen() }, {
    { 'name,n', 'a long name  │      1', 'b            │     22' },
    { 'name         │n', 'a long name,1', 'b            │     22' },
  })
end

T['the raw cursor line keeps its column colors'] = function()
  local file = vim.fn.tempname() .. '.csv'
  vim.fn.writefile({ 'name,n', 'a long name,1', 'b,22' }, file)
  child.cmd('edit ' .. file)
  child.type_keys('j')
  local marks = child.lua([[
    vim.wait(200)
    local ns = vim.api.nvim_create_namespace('csv_extmark')
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { 1, 0 }, { 1, -1 }, { details = true })) do
      local d = m[4]
      out[#out + 1] = { m[3], d.end_col or false, d.hl_group or false, d.virt_text ~= nil, d.conceal ~= nil }
    end
    table.sort(out, function(a, b) return a[1] < b[1] end)
    return out
  ]])
  eq(marks, { { 0, 11, 'CsvViewCol0', false, false }, { 12, 13, 'CsvViewCol1', false, false } })
end

return T
