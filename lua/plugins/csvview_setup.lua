-- csvview: align CSV/TSV columns into a table; delimiter/comment hues from the theme.

local theme = require('config.theme_colors')

local function apply_csv_hl()
  -- Border glyphs and delimiters stay dim so the data, not the grid, leads.
  vim.api.nvim_set_hl(0, 'CsvViewDelimiter', { fg = theme.dark })
  vim.api.nvim_set_hl(0, 'CsvViewComment', { fg = theme.silver, italic = true })
end
vim.api.nvim_create_autocmd('ColorScheme', { callback = apply_csv_hl })
apply_csv_hl()

require('csvview').setup({
  view = {
    -- Draw real │ separators instead of just tinting commas (closest to a markdown table).
    display_mode = 'border',
  },
  parser = { comments = { '#', '//' } },
})

-- Auto-render on open.
vim.api.nvim_create_autocmd('FileType', {
  pattern = { 'csv', 'tsv' },
  callback = function() vim.cmd('CsvViewEnable') end,
})

-- Raw cursor line, markview hybrid-mode style. csvview aligns via inline virt_text and
-- draws │ via conceal extmarks; neither is reverted by Vim's concealcursor. We drop
-- only the layout (padding + │) on the cursor line so its raw text shows, while the
-- per-column field highlights still run and keep the columns colored like other rows.
local views = require('csvview.view')
local View = views.View
local NS = vim.api.nvim_create_namespace('csv_extmark') -- same namespace csvview registers

-- 1-indexed cursor line, but only when the buffer sits in the current window.
local function cursor_lnum(bufnr)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= bufnr then return nil end
  return vim.api.nvim_win_get_cursor(win)[1]
end

-- Since 1.4 one method draws a field's color, padding and │. On the cursor
-- line keep only the color, with csvview's own column palette.
local render_field = View._render_field
View._render_field = function(self, lnum, column_index, offset, end_col, ...)
  if cursor_lnum(self.bufnr) ~= lnum then
    return render_field(self, lnum, column_index, offset, end_col, ...)
  end
  local terminated = select(4, ...)
  if terminated then
    vim.api.nvim_buf_set_extmark(self.bufnr, NS, lnum - 1, offset, {
      end_col = end_col,
      hl_group = 'CsvViewCol' .. (column_index - 1) % 9,
      strict = false,
      undo_restore = false,
    })
  end
  return true, 0
end

-- Clear a line's marks and repaint it; the wrap above honors the cursor.
local function repaint(view, lnum)
  view:clear_line(lnum)
  view:render_lines(lnum, lnum)
end

vim.api.nvim_create_autocmd('User', {
  pattern = 'CsvViewAttach',
  callback = function(args)
    local bufnr = args.data
    local last
    local function refresh()
      local view = views.get(bufnr)
      if not view then return true end -- detached: tear this autocmd down
      local lnum = cursor_lnum(bufnr)
      if lnum and lnum ~= last then
        local prev = last
        last = lnum
        repaint(view, lnum)                  -- raw text, columns still colored
        if prev then repaint(view, prev) end -- previous line back to full layout
      end
    end
    refresh() -- strip layout from the line the cursor lands on at open
    vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, { buffer = bufnr, callback = refresh })
  end,
})
