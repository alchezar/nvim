local colors = require('config.theme_colors')

vim.opt.termguicolors = true
vim.opt.guifont = "Iosevka Chill Nerd:h12"
vim.cmd("colorscheme kinder_theme")
vim.opt.clipboard = "unnamedplus"
vim.o.winborder = 'rounded'
-- Relative line numbers
vim.opt.number = true
vim.opt.relativenumber = true
-- 80 is only for Q (gq), nothing wraps while typing. FileType re-applies both, since
-- bundled ftplugins override them (rust.vim sets 100, markdown.vim adds 'tc').
vim.opt.textwidth = 80
-- One flag per call. Since 0.13 a string remove drops a substring, like :set-=
for _, flag in ipairs({ 't', 'c', 'a' }) do
  vim.opt.formatoptions:remove(flag)
end
vim.api.nvim_create_autocmd('FileType', {
  callback = function()
    vim.opt_local.textwidth = 80
    for _, flag in ipairs({ 't', 'c', 'a' }) do
      vim.opt_local.formatoptions:remove(flag)
    end
  end,
})
vim.opt.formatexpr = "v:lua.require'config.utils'.formatexpr()"
vim.opt.scrolloff = 2
-- CursorHold delay. The default 4 s makes the reference highlight feel broken.
vim.opt.updatetime = 100
-- Tabs / indent settings
vim.opt.tabstop = 4
vim.opt.shiftwidth = 4
vim.opt.softtabstop = 4
vim.opt.expandtab = true
-- Case-insensitive search; uppercase in pattern -> case-sensitive (smartcase)
vim.opt.ignorecase = true
vim.opt.smartcase = true
-- Whitespace display: trailing dots always; full whitespace in visual/insert modes
vim.opt.list = true
vim.opt.listchars = { trail = '·', tab = '  ' }
-- Blank out split separators (between editor splits, nvim-tree, dbui) - both directions.
vim.opt.fillchars:append(
  'vert: ,horiz: ,horizup: ,horizdown: ,vertleft: ,vertright: ,verthoriz: '
)
vim.api.nvim_create_autocmd('ModeChanged', {
  callback = function()
    local mode = vim.v.event.new_mode
    local show_all = mode:match('^[vV\22]') ~= nil or mode:match('^[iR]') ~= nil
    -- Window-local: listchars is global-local, a global set would leak the
    -- visual/insert expansion into other windows after picker/window switches.
    if show_all then
      local sw = vim.bo.shiftwidth
      if sw <= 0 then sw = vim.bo.tabstop end
      local lead = '│' .. string.rep('·', math.max(sw - 1, 0))
      vim.opt_local.listchars = { trail = '·', space = '·', tab = '→ ', leadmultispace = lead }
    else
      vim.opt_local.listchars = { trail = '·', tab = '  ' }
    end
    local ok, vc = pcall(require, 'virt-column')
    if ok then vc.update({ enabled = show_all }) end
  end,
})
-- Apply tab_spaces from rustfmt.toml to *.rs buffers
vim.api.nvim_create_autocmd('FileType', {
  pattern = 'rust',
  callback = function(args)
    require('config.utils').apply_rustfmt_indent(args.buf)
  end,
})
-- Visual lines move (for lines longer than terminal width)
vim.keymap.set('n', 'j', 'gj')
vim.keymap.set('n', 'k', 'gk')
-- Transparent background
vim.api.nvim_set_hl(0, "Normal", { bg = "NONE" })
vim.api.nvim_set_hl(0, "NormalFloat", { bg = "NONE" })
-- Transparent status line
vim.api.nvim_set_hl(0, "StatusLine", { bg = "NONE", fg = colors.gray })
vim.api.nvim_set_hl(0, "StatusLineNC", { bg = "NONE", fg = colors.dark })
-- Move the current line up/down
vim.api.nvim_set_keymap('n', '<C-k>', ":m .-2<Enter>", { noremap = true, silent = true })
vim.api.nvim_set_keymap('n', '<C-j>', ":m .+1<Enter>", { noremap = true, silent = true })
-- Move selected lines up/down
vim.api.nvim_set_keymap('v', '<C-k>', ":m '<-2<CR>gv", { noremap = true, silent = true })
vim.api.nvim_set_keymap('v', '<C-j>', ":m '>+1<CR>gv", { noremap = true, silent = true })

-- Vim UI2
-- Since 0.13 ui2 reads message timeout and cmdline height from 'messagesopt'
vim.opt.messagesopt:append('timeout:4500,maxheight:50')
require('vim._core.ui2').enable({
  enable = true,
  msg = {
    targets = "cmd",
    pager = { height = 0.5 },
    dialog = { height = 0.5 },
    msg = { height = 0.5 },
  },
})
