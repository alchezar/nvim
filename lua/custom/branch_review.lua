-- Branch review mode: see everything changed since the branch forked from its base
-- (committed + working + untracked), not just the working tree. Toggle :ReviewMode [base].
--   gutter signs  - gitsigns base switched to the fork point in the
--                   reviewed repo's buffers, so committed branch changes
--                   show as hunks; other repos keep the index. No diff
--                   window, no line backgrounds.
--   tree marks    - changed file names tinted; a folder holding a change is tinted too,
--                   so a change inside a collapsed dir is still visible.
--   rename patch  - gitsigns cannot resolve the base blob of a file renamed since the base;
--                   the ls_tree wrapper below fixes that, see its comment.
-- Base defaults to origin/HEAD (then main/master). Override with a branch (:ReviewMode dev),
-- a count (7<leader>gv = last 7 commits), or a commit hash to review up to and including it
-- (:ReviewMode 5628b47 == N<leader>gv when that hash is the Nth commit back from HEAD).

local theme = require('config.theme_colors')

local M = {}
local ns = vim.api.nvim_create_namespace('branch_review_tree')

M.active = false
---@type table<string, true>
M.changed = {} -- set: absolute path -> true, for every path that differs from the base
---@type string?
M.root = nil   -- toplevel of the reviewed repo
---@type string?
M.sha = nil    -- fork point its buffers diff against

vim.api.nvim_set_hl(0, 'BranchReviewFile', { fg = theme.purple, bold = true })
vim.api.nvim_set_hl(0, 'BranchReviewFolder', { fg = theme.purple })

-- Runs in the global cwd, which is the project root, so relative paths resolve against it.
local function git(args)
  local out = vim.fn.systemlist(vim.list_extend({ 'git' }, args))
  if vim.v.shell_error ~= 0 then return nil end
  return out
end

local function repo_root()
  local out = git({ 'rev-parse', '--show-toplevel' })
  return out and out[1] ~= '' and out[1] or nil
end

-- origin/HEAD points at the remote default branch; fall back to a local main/master.
local function default_base()
  local out = git({ 'symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD' })
  if out and out[1] and out[1] ~= '' then return out[1] end
  for _, b in ipairs({ 'main', 'master' }) do
    if git({ 'rev-parse', '--verify', '--quiet', b }) then return b end
  end
  return nil
end

---@class BranchReviewSnapshot
---@field root string
---@field sha string
---@field set table<string, true>

-- Resolve the fork point and collect every path differing from it.
---@return BranchReviewSnapshot? result, string? err
local function compute(base)
  local root = repo_root()
  if not root then return nil, 'not a git repository' end
  local mb = git({ 'merge-base', base, 'HEAD' })
  if not mb or not mb[1] then return nil, 'no merge-base with ' .. base end
  local set = {}
  for _, rel in ipairs(git({ 'diff', '--name-only', mb[1] }) or {}) do
    set[root .. '/' .. rel] = true
  end
  for _, rel in ipairs(git({ 'ls-files', '--others', '--exclude-standard' }) or {}) do
    set[root .. '/' .. rel] = true
  end
  return { root = vim.fs.normalize(root), sha = mb[1], set = set }
end

-- Map a user argument to the exclusive diff base, plus a label for messages.
--   branch / remote ref / relative notation (dev, origin/main, HEAD~4) - used as-is;
--   a bare commit-ish (a hash) means "review up to and including it", so its parent is the base.
local function resolve_base(arg)
  if arg:find('[~^]') then return arg, arg end
  for _, prefix in ipairs({ 'refs/heads/', 'refs/remotes/' }) do
    if git({ 'show-ref', '--verify', '--quiet', prefix .. arg }) then return arg, arg end
  end
  return arg .. '^', arg
end

-- A folder is marked when any changed path lives beneath it.
local function dir_has_change(node)
  local prefix = node.absolute_path .. '/'
  for path in pairs(M.changed) do
    if path:sub(1, #prefix) == prefix then return true end
  end
  return false
end

local function paint(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return end
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  if not M.active then return end

  local core = require('nvim-tree.core')
  local explorer = core.get_explorer()
  if not explorer then return end

  for line, node in pairs(explorer:get_nodes_by_line(core.get_nodes_starting_line())) do
    if node and node.absolute_path and node.name then
      local hl
      if node.type == 'directory' then
        if dir_has_change(node) then hl = 'BranchReviewFolder' end
      elseif M.changed[node.absolute_path] then
        hl = 'BranchReviewFile'
      end
      if hl then
        local text = vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)[1] or ''
        local s = text:find(node.name, 1, true)
        if s then
          vim.api.nvim_buf_set_extmark(bufnr, ns, line - 1, s - 1, {
            end_col = s - 1 + #node.name,
            hl_group = hl,
            priority = 300, -- above nvim-tree's own git/name highlight
          })
        end
      end
    end
  end
end

local function repaint_all()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == 'NvimTree' then
      paint(buf)
    end
  end
  -- Let other panels (feature_tree) recolor to the new review state.
  vim.api.nvim_exec_autocmds('User', { pattern = 'BranchReviewChanged', modeline = false })
end

-- Toplevel of the repo gitsigns tracks a buffer in; nil once its object closed.
local function toplevel(bcache)
  local repo = bcache.git_obj and bcache.git_obj.repo
  return repo and vim.fs.normalize(repo.toplevel)
end

-- A global base fails in other repos, where the sha is unknown, and gitsigns
-- stops at the first such buffer, so each buffer gets its own.
local function set_base(buf, base)
  if not vim.api.nvim_buf_is_loaded(buf) then return end
  vim.api.nvim_buf_call(buf, function()
    require('gitsigns').change_base(base, false, function(err)
      if not err then return end
      vim.schedule(function()
        local name = vim.api.nvim_buf_get_name(buf)
        vim.notify(('Branch review: %s: %s'):format(name, err), vim.log.levels.WARN)
      end)
    end)
  end)
end

-- Base the reviewed repo's buffers; those of `old_root` go back to the index.
local function rebase_all(old_root)
  for buf, bcache in pairs(require('gitsigns.cache').cache) do
    local top = toplevel(bcache)
    if M.active and top == M.root then
      set_base(buf, M.sha)
    elseif top and top == old_root then
      set_base(buf, nil)
    end
  end
end

-- A buffer attached during the review starts on the index. Only such buffers
-- are moved, so another base set by hand stays.
vim.api.nvim_create_autocmd('User', {
  group = vim.api.nvim_create_augroup('branch_review', { clear = true }),
  pattern = 'GitSignsUpdate',
  callback = function(ev)
    local buf = ev.data and ev.data.buffer
    if not M.active or not buf then return end
    local bcache = require('gitsigns.cache').cache[buf]
    if not bcache or bcache.git_obj.revision or toplevel(bcache) ~= M.root then return end
    vim.schedule(function()
      if M.active then set_base(buf, M.sha) end
    end)
  end,
})

-- Re-apply on every tree render so the marks survive reloads.
require('nvim-tree.api').events.subscribe('TreeRendered', function(payload)
  paint(payload and payload.bufnr)
end)

-- No base while active = turn off. A base (explicit or default) turns on / re-snapshots.
function M.toggle(base)
  local old_root = M.root
  if M.active and not base then
    M.active, M.changed, M.root, M.sha = false, {}, nil, nil
    rebase_all(old_root)
    repaint_all()
    vim.notify('Branch review off', vim.log.levels.INFO)
    return
  end

  base = base or default_base()
  if not base or base == '' then
    vim.notify('Branch review: no base branch found - pass one, e.g. :ReviewMode dev', vim.log.levels.WARN)
    return
  end

  local diff_base, label = resolve_base(base)
  local result, err = compute(diff_base)
  if not result then
    vim.notify('Branch review: ' .. tostring(err), vim.log.levels.WARN)
    return
  end

  M.active, M.changed, M.root, M.sha = true, result.set, result.root, result.sha
  rebase_all(old_root)
  repaint_all()
  local n = vim.tbl_count(result.set)
  vim.notify(('Branch review vs %s - %d changed file%s'):format(label, n, n == 1 and '' or 's'), vim.log.levels.INFO)
end

-- gitsigns finds a file's base blob with `git ls-tree <rev> <path>`; on a path renamed
-- since <rev> it falls back to a rename map keyed by repo-relative paths but hands it the
-- buffer's absolute path, so the lookup never hits and a renamed file gets no base here.
local repo = require('gitsigns.git.repo')
local ls_tree = repo.ls_tree
-- Idempotent: the rename retry inside ls_tree already passes a relative path.
repo.ls_tree = function(self, path, revision)
  local prefix = self.toplevel and (self.toplevel .. '/')
  local relpath = prefix and vim.startswith(path, prefix) and path:sub(#prefix + 1) or path
  local info, err = ls_tree(self, relpath, revision)
  -- On a rename hit the result carries the pre-rename path; keep the current one so
  -- gitsigns still tracks the file that exists on disk once the base goes back to index.
  if info then
    info.relpath = relpath
  end
  return info, err
end

vim.api.nvim_create_user_command('ReviewMode', function(opts)
  M.toggle(opts.args ~= '' and opts.args or nil)
end, { nargs = '?', desc = 'Toggle branch review vs a branch/ref, or up to & including a commit hash' })

return M
