local M = {}

local colors = require('config.theme_colors')

-- Neovide fades only the default background (`neovide_normal_opacity`) and paints
-- explicit ones solid; this blend gives them the same fade. 0 in terminal nvim.
function M.bg_blend()
  local opacity = vim.g.neovide and vim.g.neovide_normal_opacity or 1
  return math.floor((1 - opacity) * 100 + 0.5)
end

-- Dim background for cursorline and code blocks. Neovide fades black via blend;
-- a terminal blends nothing, so there a lighter tone stands in for the fade.
function M.shade(extra)
  local hl = extra or {}
  hl.bg = vim.g.neovide and colors.black or colors.float
  hl.blend = M.bg_blend()
  return hl
end

-- Float yazi; open the chosen file.
function M.open_yazi()
  local tmp = vim.fn.tempname()
  local cwd = vim.fn.expand('%:p:h')
  if cwd == '' or vim.fn.isdirectory(cwd) == 0 then
    cwd = vim.fn.getcwd()
  end

  local buf = vim.api.nvim_create_buf(false, true)
  local has_statusline = vim.o.laststatus > 0 and 1 or 0
  local editor_h = vim.o.lines - vim.o.cmdheight - has_statusline
  local height = math.floor(editor_h * 0.9)
  local width = math.floor(vim.o.columns * 0.9)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((editor_h - height - 2) / 2),
    col = math.floor((vim.o.columns - width - 2) / 2),
    style = 'minimal',
    border = 'rounded',
  })

  vim.fn.jobstart({ 'yazi', '--chooser-file=' .. tmp, cwd }, {
    term = true,
    -- Read by yazi's smart-escape plugin, so <Esc> with nothing left to
    -- cancel quits here and stays a plain escape in yazi anywhere else.
    env = { YAZI_ESC_QUITS = '1' },
    on_exit = function()
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
      local f = io.open(tmp, 'r')
      if not f then return end
      local path = f:read('*l')
      f:close()
      os.remove(tmp)
      if path and path ~= '' then
        vim.cmd('edit ' .. vim.fn.fnameescape(path))
      end
    end,
  })

  vim.cmd('startinsert')
end

-- Lazygit config list for the float. The user's own files come first, then
-- `override`, a file written here that makes <Esc> quit at the top level.
local lazygit_user_config
local function lazygit_float_config(override)
  if not lazygit_user_config then
    lazygit_user_config = vim.env.LG_CONFIG_FILE or ''
    if lazygit_user_config == '' then
      local dir = vim.trim(vim.fn.system({ 'lazygit', '--print-config-dir' }))
      lazygit_user_config = dir .. '/config.yml'
    end
  end
  vim.fn.writefile({ 'quitOnTopLevelReturn: true' }, override)
  -- Lazygit refuses to start on a listed file that does not exist.
  local user = vim.tbl_filter(function(path) return vim.fn.filereadable(path) == 1 end,
    vim.split(lazygit_user_config, ',', { trimempty = true }))
  return table.concat(vim.list_extend(user, { override }), ',')
end

-- Float lazygit. Geometry is shifted slightly up.
function M.open_lazygit()
  local cwd = vim.fn.expand('%:p:h')
  if cwd == '' or vim.fn.isdirectory(cwd) == 0 then
    cwd = vim.fn.getcwd()
  end
  local override = vim.fn.tempname() .. '.yml'
  local config = lazygit_float_config(override)

  local buf = vim.api.nvim_create_buf(false, true)
  local has_statusline = vim.o.laststatus > 0 and 1 or 0
  local editor_h = vim.o.lines - vim.o.cmdheight - has_statusline
  local height = math.floor(editor_h * 0.9)
  local width = math.floor(vim.o.columns * 0.9)
  local row = math.max(0, math.floor(editor_h - height - 2) / 2)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = row,
    col = math.floor((vim.o.columns - width - 2) / 2),
    style = 'minimal',
    border = 'rounded',
  })

  vim.fn.jobstart({ 'lazygit' }, {
    cwd = cwd,
    term = true,
    env = { LG_CONFIG_FILE = config },
    on_exit = function()
      os.remove(override)
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
      vim.cmd('checktime')
    end,
  })

  vim.cmd('startinsert')
end

-- C/C++ source <-> header via clangd.
function M.switch_source_header()
  local clients = vim.lsp.get_clients({ bufnr = 0, name = 'clangd' })
  if #clients == 0 then
    vim.notify('clangd not attached', vim.log.levels.WARN)
    return
  end
  ---@diagnostic disable-next-line: param-type-mismatch
  clients[1]:request('textDocument/switchSourceHeader',
    vim.lsp.util.make_text_document_params(0),
    function(err, result)
      if err then
        vim.notify('switchSourceHeader: ' .. tostring(err), vim.log.levels.ERROR)
        return
      end
      if not result then
        vim.notify('No matching source/header file', vim.log.levels.INFO)
        return
      end
      vim.cmd.edit(vim.uri.to_fname(result))
    end, 0)
end

function M.toggle_inlay_hints()
  vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled())
end

-- diagnostic.goto_prev/next are deprecated in 0.11; jump{count} replaces them.
function M.diagnostic_prev()
  vim.diagnostic.jump({ count = -1 })
end

function M.diagnostic_next()
  vim.diagnostic.jump({ count = 1 })
end

-- Hunk jumps for ]g/[g; nav_hunk supersedes the deprecated next_hunk/prev_hunk.
function M.git_hunk_prev()
  require('gitsigns').nav_hunk('prev')
end

function M.git_hunk_next()
  require('gitsigns').nav_hunk('next')
end

-- Break a one-line fn signature so each param sits on its own line.
-- Depth tracking keeps generics/tuples (Result<T, E>, (A, B)) intact.
local function split_signature(line)
  local fn_at = line:find('%f[%w]fn%f[%W]')
  if not fn_at then return nil end

  -- The param list opens at the first `(` outside generics: `pub(crate) fn` and
  -- `fn f<F: Fn(u32)>(..)` both put an earlier paren on the line.
  local open, angle = nil, 0
  for i = fn_at, #line do
    local c = line:sub(i, i)
    if c == '<' then
      angle = angle + 1
    elseif c == '>' and line:sub(i - 1, i - 1) ~= '-' then
      if angle > 0 then angle = angle - 1 end
    elseif c == '(' and angle == 0 then
      open = i
      break
    end
  end
  if not open then return nil end

  local depth, close = 0, nil
  for i = open, #line do
    local c = line:sub(i, i)
    if c == '(' then
      depth = depth + 1
    elseif c == ')' then
      depth = depth - 1
      if depth == 0 then
        close = i
        break
      end
    end
  end
  if not close then return nil end

  local inner = line:sub(open + 1, close - 1)
  if inner:gsub('%s', '') == '' then return nil end

  local params, last = {}, 1
  local a, b, c2, p = 0, 0, 0, 0 -- angle, bracket, brace, paren depth
  for i = 1, #inner do
    local ch = inner:sub(i, i)
    if ch == '<' then
      a = a + 1
    elseif ch == '>' then
      if a > 0 then a = a - 1 end
    elseif ch == '[' then
      b = b + 1
    elseif ch == ']' then
      if b > 0 then b = b - 1 end
    elseif ch == '{' then
      c2 = c2 + 1
    elseif ch == '}' then
      if c2 > 0 then c2 = c2 - 1 end
    elseif ch == '(' then
      p = p + 1
    elseif ch == ')' then
      if p > 0 then p = p - 1 end
    elseif ch == ',' and a == 0 and b == 0 and c2 == 0 and p == 0 then
      table.insert(params, inner:sub(last, i - 1))
      last = i + 1
    end
  end
  table.insert(params, inner:sub(last))
  if #params < 2 then return nil end

  local out = { line:sub(1, open) }
  for _, param in ipairs(params) do
    table.insert(out, '    ' .. vim.trim(param) .. ',')
  end
  table.insert(out, line:sub(close))
  return out
end

local function reflow_signatures(lines)
  local out = {}
  for _, l in ipairs(lines) do
    local split = split_signature(l)
    if split then vim.list_extend(out, split) else table.insert(out, l) end
  end
  return out
end

-- Line diagnostics plus the LSP hover of `win`'s cursor, as markdown lines. Async:
-- `on_done` runs once every hover client has answered, with `{}` when nothing replied.
function M.hover_lines(win, on_done)
  local bufnr = vim.api.nvim_win_get_buf(win)
  local lnum = vim.api.nvim_win_get_cursor(win)[1] - 1
  local diags = vim.diagnostic.get(bufnr, { lnum = lnum })

  local prefix = {}
  for _, d in ipairs(diags) do
    local sev = ({ 'ERROR', 'WARN', 'INFO', 'HINT' })[d.severity] or 'INFO'
    local src = d.source and (' (' .. d.source .. ')') or ''
    for i, msg_line in ipairs(vim.split(d.message, '\n', { plain = true })) do
      if i == 1 then
        table.insert(prefix, string.format('**[%s]**%s %s', sev, src, msg_line))
      else
        table.insert(prefix, msg_line)
      end
    end
  end

  -- SQL first: no language server documents the language itself, and inside an
  -- injected query the buffer's own server (rust-analyzer) sees only a string literal.
  -- Required lazily - the index module reaches back into this one for the project root.
  local sql = require('custom.sql_hover').lines(win)
  if sql then
    if #prefix > 0 then table.insert(prefix, '---') end
    vim.list_extend(prefix, sql)
    on_done(prefix)
    return
  end

  local clients = vim.lsp.get_clients({ bufnr = bufnr, method = 'textDocument/hover' })
  if #clients == 0 then
    on_done(prefix)
    return
  end

  -- Query all hover clients; first non-empty wins (hybrid Vue: vue_ls returns null in <script>).
  local remaining = #clients
  local hover_lines = nil
  for _, client in ipairs(clients) do
    local params = vim.lsp.util.make_position_params(win, client.offset_encoding)
    client:request('textDocument/hover', params, function(err, result)
      if not hover_lines and not err and result and result.contents then
        local h = vim.lsp.util.convert_input_to_markdown_lines(result.contents)
        if #h > 0 then hover_lines = reflow_signatures(h) end
      end
      remaining = remaining - 1
      if remaining == 0 then
        local lines = {}
        vim.list_extend(lines, prefix)
        if hover_lines then
          if #lines > 0 then table.insert(lines, '---') end
          vim.list_extend(lines, hover_lines)
        end
        on_done(lines)
      end
    end, bufnr)
  end
end

-- std types that only wrap the one being read about: for `Option<T>` the doc wanted
-- is T's. Global and RandomState are default params the source never spells
-- (`Vec<T, Global>`, `HashMap<K, V, RandomState>`).
local STD_WRAPPERS = {
  Option = true,
  Result = true,
  Box = true,
  Rc = true,
  Arc = true,
  Vec = true,
  VecDeque = true,
  Cell = true,
  RefCell = true,
  Mutex = true,
  RwLock = true,
  Pin = true,
  Cow = true,
}
local STD_DEFAULTS = { Global = true, RandomState = true }

-- rust-analyzer walks the whole type, outer first: `Option<Foo>` answers Option and
-- Foo. The project's (and crates') own types win; std ones only when nothing else is
-- there, and then without the wrapper around the one that matters.
local function pick_type_targets(locations)
  local own, std = {}, {}
  for _, loc in ipairs(locations) do
    local uri = loc.targetUri or loc.uri
    local range = loc.targetSelectionRange or loc.range
    if uri and range then
      local target = { uri = uri, position = range.start }
      local fname = vim.uri.to_fname(uri)
      if fname:find('/lib/rustlib/src/rust/library/', 1, true) then
        local ok, file = pcall(vim.fn.readfile, fname, '', range.start.line + 1)
        target.name = ok and (file[#file] or ''):sub(range.start.character + 1):match('^[%w_]+')
        if not STD_DEFAULTS[target.name] then table.insert(std, target) end
      else
        table.insert(own, target)
      end
    end
  end
  if #own > 0 then return own end
  local inner = vim.tbl_filter(function(t) return not STD_WRAPPERS[t.name] end, std)
  return #inner > 0 and inner or { std[1] }
end

-- Hovers of the types behind `win`'s cursor (a field, a local, a method call's
-- result), one list of markdown lines per type. Async: `on_done` gets `{}` when none.
function M.type_hovers(win, on_done)
  local bufnr = vim.api.nvim_win_get_buf(win)
  local client = vim.lsp.get_clients({ bufnr = bufnr, method = 'textDocument/typeDefinition' })[1]
  if not client then
    on_done({})
    return
  end
  local params = vim.lsp.util.make_position_params(win, client.offset_encoding)
  client:request('textDocument/typeDefinition', params, function(err, result)
    if err or type(result) ~= 'table' then
      on_done({})
      return
    end
    -- The spec also allows a bare Location instead of a list.
    if result.uri or result.targetUri then result = { result } end
    local targets = pick_type_targets(result)
    if #targets == 0 then
      on_done({})
      return
    end

    -- The definition may sit in a file nobody opened (std, a crate); rust-analyzer
    -- answers for it all the same.
    local docs, remaining = {}, #targets
    for i, target in ipairs(targets) do
      local hover_params = { textDocument = { uri = target.uri }, position = target.position }
      client:request('textDocument/hover', hover_params, function(herr, hover)
        if not herr and hover and hover.contents then
          docs[i] = reflow_signatures(vim.lsp.util.convert_input_to_markdown_lines(hover.contents))
        end
        remaining = remaining - 1
        if remaining > 0 then return end
        local found = {}
        for j = 1, #targets do
          if docs[j] and #docs[j] > 0 then table.insert(found, docs[j]) end
        end
        on_done(found)
      end, bufnr)
    end
  end, bufnr)
end

-- Markdown prose carries no treesitter group of its own, so it falls back to Normal,
-- which the theme leaves without a foreground (so: white). One blanket below
-- treesitter's priority grays it; headings, code and links keep their own colors.
local prose_ns = vim.api.nvim_create_namespace('hover_prose')

local function apply_prose_hl()
  vim.api.nvim_set_hl(0, 'HoverProse', { fg = colors.gray --[[@as string]] })
  vim.api.nvim_set_hl(0, 'HoverModulePath', { fg = colors.dark --[[@as string]] })
end
vim.api.nvim_create_autocmd('ColorScheme', { callback = apply_prose_hl })
apply_prose_hl()

-- `---` before the hover is normalized, a full-width run of box glyphs after.
local function is_divider(line)
  return line == '---' or (line ~= '' and (line:gsub('\u{2500}', '')) == '')
end

-- rust-analyzer opens a hover with the item's module path in a code block of its own.
-- Injected rust colors it (`@variable.rust` is white), but it is context, not the item.
-- Every section can open with one: the hover panel stacks the type's hover below.
local function module_path_rows(lines)
  local rows, start = {}, 1
  for i = 1, #lines + 1 do
    if i > #lines or is_divider(lines[i]) then
      local path = lines[start + 1] or ''
      if (lines[start] or ''):match('^```') and start + 2 < i and lines[start + 2]:match('^```%s*$')
          and path ~= '' and not path:find('%s') then
        -- A single block is the item itself (`u32`), not the module around it.
        for j = start + 4, i - 1 do
          if lines[j]:match('^```%a') then
            table.insert(rows, start + 1)
            break
          end
        end
      end
      start = i + 1
    end
  end
  return rows
end

-- Gray the plain text of a rendered markdown buffer (hover float or panel). `ns` lets
-- a caller that clears its own namespace on redraw drop this along with it.
function M.gray_prose(bufnr, ns)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local last = lines[#lines]
  if not last then return end
  -- A reused float (same `focus_id`) would otherwise stack a blanket per call.
  if not ns then vim.api.nvim_buf_clear_namespace(bufnr, prose_ns, 0, -1) end
  vim.api.nvim_buf_set_extmark(bufnr, ns or prose_ns, 0, 0, {
    end_row = #lines - 1,
    end_col = #last,
    hl_group = 'HoverProse',
    priority = 90,
  })
  -- Above treesitter's priority, unlike the blanket: this one has to win over rust.
  for _, path_row in ipairs(module_path_rows(lines)) do
    vim.api.nvim_buf_set_extmark(bufnr, ns or prose_ns, path_row - 1, 0,
      { end_col = #lines[path_row], hl_group = 'HoverModulePath', priority = 150 })
  end
end

-- Hover float with line diagnostics prepended.
function M.hover()
  M.hover_lines(0, function(lines)
    if #lines == 0 then return end
    local fbuf = vim.lsp.util.open_floating_preview(lines, 'markdown', {
      border = 'rounded',
      max_width = 80,
      focus_id = 'kinder-hover',
    })
    M.gray_prose(fbuf)
  end)
end

-- Leading `//!` block of a Rust file. Blanks, attributes and plain `//` comments may
-- come first; anything else ends the search.
local function rust_module_doc(lines)
  local doc, started = {}, false
  for _, line in ipairs(lines) do
    local trimmed = vim.trim(line)
    local content = trimmed:match('^//!(.*)')
    if content then
      started = true
      table.insert(doc, (content:gsub('^ ', '')))
    elseif started or not (trimmed == '' or trimmed:match('^#!') or trimmed:match('^//')) then
      break
    end
  end
  return doc
end

-- Header comment a buffer opens with: the `//!` module doc in Rust, elsewhere the run
-- of line comments at the top ('commentstring'). Empty when the file has none.
function M.file_header_doc(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, 100, false)
  if vim.bo[bufnr].filetype == 'rust' then return rust_module_doc(lines) end

  local prefix = (vim.bo[bufnr].commentstring or ''):match('^(.-)%s*%%s')
  if not prefix or prefix == '' then return {} end
  local doc, started = {}, false
  for _, line in ipairs(lines) do
    local trimmed = vim.trim(line)
    if vim.startswith(trimmed, prefix) then
      started = true
      table.insert(doc, (trimmed:sub(#prefix + 1):gsub('^ ', '')))
    elseif started or not (trimmed == '' or trimmed:match('^#!')) then
      break
    end
  end
  return doc
end

-- Preview a Rust file's leading `//!` module doc in a hover float (like `gh` on code).
-- Shared by nvim-tree and the feature-tree panel, so it takes a plain path.
function M.module_doc_float(path)
  local read_ok, file_lines = pcall(vim.fn.readfile, path, '', 100)
  if not read_ok then return end

  local doc = rust_module_doc(file_lines)
  if #doc == 0 then
    vim.notify('No //! module doc in ' .. vim.fn.fnamemodify(path, ':t'), vim.log.levels.INFO)
    return
  end
  local fbuf = vim.lsp.util.open_floating_preview(doc, 'markdown', {
    border = 'rounded',
    max_width = 80,
    focus_id = 'kinder-tree-doc',
  })
  M.gray_prose(fbuf)
end

-- nvim-tree `gh`: hover the //! doc of the file under the cursor.
function M.tree_module_doc()
  local ok, api = pcall(require, 'nvim-tree.api')
  if not ok then return end
  local node = api.tree.get_node_under_cursor()
  if node and node.type == 'file' and node.absolute_path then M.module_doc_float(node.absolute_path) end
end

-- Row a <LeftRelease> landed on in the current window; nil if the press was dragged out or hit
-- below the last line (getmousepos clamps `line` there, but its real screen row gives it away).
function M.clicked_line()
  local pos = vim.fn.getmousepos()
  if pos.winid ~= vim.api.nvim_get_current_win() then return end
  if vim.fn.screenpos(pos.winid, pos.line, 1).row ~= pos.screenrow then return end
  return pos.line
end

-- Jump to the trait method backing the symbol under cursor.
-- Plain LSP defn/decl misbehaves (inherent impls shadow, #[async_trait] -> ~/.cargo/registry).
function M.go_to_interface()
  local method_name = vim.fn.expand('<cword>')
  if method_name == '' then
    vim.notify('No word under cursor', vim.log.levels.WARN)
    return
  end
  local save_pos = vim.api.nvim_win_get_cursor(0)

  -- Find nearest `impl ... for ...` above cursor; skip inherent impls (no `for`).
  local impl_text
  for l = save_pos[1], 1, -1 do
    local text = vim.fn.getline(l)
    if text:match('^%s*impl[%s<].-%sfor%s') then
      impl_text = text
      break
    end
  end
  if not impl_text then
    vim.notify('Not inside an `impl Trait for ...` block', vim.log.levels.WARN)
    return
  end

  -- Extract trait name from "impl [<gens>] [path::]Trait[<gens>] for ...".
  -- `impl<T>` takes no space, and its generics may nest (`<T: Into<U>>`).
  local before_for = impl_text:match('^%s*impl%s*(.-)%s+for%s')
  if not before_for then
    vim.notify('Could not parse impl line: ' .. impl_text, vim.log.levels.WARN)
    return
  end
  before_for = before_for:gsub('^%b<>%s*', '')
  -- The trait is the last segment of its path, `geo::Shape` -> `Shape`.
  local trait_name = (before_for:match('^[%w_:]+') or ''):match('([%w_]+)$')
  if not trait_name then
    vim.notify('Could not extract trait name from: ' .. impl_text, vim.log.levels.WARN)
    return
  end

  local function jump_to_method_in_buffer(start_line)
    vim.api.nvim_win_set_cursor(0, { start_line, 0 })
    vim.fn.search('\\<fn\\s\\+' .. vim.fn.escape(method_name, '\\/') .. '\\>', 'cW')
  end

  -- Try current file first (common case: trait and impl colocated).
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local trait_line = vim.fn.search('\\v<trait>\\s+' .. trait_name .. '>', 'cW')
  if trait_line > 0 then
    jump_to_method_in_buffer(trait_line)
    return
  end

  -- Fall back to LSP workspace symbols (trait in another file).
  vim.api.nvim_win_set_cursor(0, save_pos)
  local clients = vim.lsp.get_clients({ bufnr = 0, method = 'workspace/symbol' })
  if #clients == 0 then
    vim.notify('trait `' .. trait_name .. '` not in current file; no workspace symbol LSP',
      vim.log.levels.WARN)
    return
  end
  clients[1]:request('workspace/symbol', { query = trait_name }, function(err, result)
    if err or not result or vim.tbl_isempty(result) then
      vim.notify('trait `' .. trait_name .. '` not found', vim.log.levels.WARN)
      return
    end
    -- Prefer exact name match of kind Interface (11) or Class (5).
    local target
    for _, sym in ipairs(result) do
      if sym.name == trait_name and (sym.kind == 11 or sym.kind == 5) then
        target = sym
        break
      end
    end
    target = target or result[1]
    local loc = target.location
    if not loc then
      vim.notify('Workspace symbol had no location', vim.log.levels.WARN)
      return
    end
    vim.cmd('edit ' .. vim.fn.fnameescape(vim.uri.to_fname(loc.uri)))
    jump_to_method_in_buffer(loc.range.start.line + 1)
  end, 0)
end

-- Past this size, plugins that copy or regex whole lines stall. A one-line
-- 10 MB json hung color highlighting for minutes.
local BIG_FILE_BYTES = 1024 * 1024

-- True when the buffer holds more than BIG_FILE_BYTES.
function M.is_big_buffer(bufnr)
  if bufnr == nil or bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end
  if not vim.api.nvim_buf_is_loaded(bufnr) then return false end
  local lines = vim.api.nvim_buf_line_count(bufnr)
  return vim.api.nvim_buf_get_offset(bufnr, lines) > BIG_FILE_BYTES
end

-- Tune sleuth and matchparen per file before it is read. The buffer is still
-- empty then, so the size comes from disk.
function M.guard_big_files()
  vim.api.nvim_create_autocmd('BufReadPre', {
    callback = function(args)
      local big = vim.fn.getfsize(args.match) > BIG_FILE_BYTES
      local b = vim.b[args.buf]
      -- Sleuth's modeline scan regexes whole lines, a second per 10 MB.
      b.sleuth_modelines = big and 0 or nil
      -- On a long line matchparen burns its 300 ms timeout per cursor move.
      b.matchparen_timeout = big and 20 or nil
      b.matchparen_insert_timeout = big and 20 or nil
    end,
  })
end

-- Stock vim.treesitter.get_captures_at_pos walks every capture on the row, so
-- a cursor on a one-line 10 MB json cost seconds in matchparen's skip check
-- and the Neovide cursor color. Same captures, searched in one column only.
function M.limit_captures_at_pos()
  local ts = vim.treesitter
  -- nvim 0.13 searches one column itself (get_captures), and its results
  -- carry node ranges this copy lacks.
  if ts.get_captures then return end
  ---@diagnostic disable-next-line: duplicate-set-field
  ts.get_captures_at_pos = function(buf, row, col)
    if buf == nil or buf == 0 then buf = vim.api.nvim_get_current_buf() end
    local highlighter = ts.highlighter.active[buf]
    if not highlighter then return {} end
    local matches = {}
    highlighter.tree:for_each_tree(function(tstree, tree)
      if not tstree then return end
      local root = tstree:root()
      local root_start_row, _, root_end_row, _ = root:range()
      if root_start_row > row or root_end_row < row then return end
      local lang = tree:lang()
      local query = ts.query.get(lang, 'highlights')
      if not query then return end
      local range = { start_col = col, end_col = col + 1 }
      for id, node, metadata, match in query:iter_captures(root, buf, row, row, range) do
        local capture = query.captures[id]
        if capture and ts.is_in_node_range(node, row, col) then
          local _, pattern_id = match:info()
          matches[#matches + 1] = {
            capture = capture,
            metadata = metadata,
            lang = lang,
            id = id,
            pattern_id = pattern_id,
          }
        end
      end
    end)
    return matches
  end
end

-- Apply `tab_spaces` from the nearest rustfmt.toml.
function M.apply_rustfmt_indent(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == '' then return end
  local found = vim.fs.find('rustfmt.toml', { upward = true, path = vim.fs.dirname(path) })[1]
  if not found then return end
  for line in io.lines(found) do
    local n = line:match('^%s*tab_spaces%s*=%s*(%d+)')
    if n then
      local sw                  = tonumber(n) --[[@as integer]]
      vim.bo[bufnr].shiftwidth  = sw
      vim.bo[bufnr].softtabstop = sw
      vim.bo[bufnr].tabstop     = sw
      return
    end
  end
end

function M.format()
  require('conform').format({ async = true, lsp_format = 'fallback' })
end

-- Table blocks touching lines [first, last]. A block is a run of lines with a '|' holding
-- a delimiter row (`|---|:-:|`, `--- | ---`), behind any comment or quote leader.
local function table_blocks(first, last)
  local count = vim.api.nvim_buf_line_count(0)
  local function pipe(n) return vim.fn.getline(n):find('|', 1, true) ~= nil end
  local function delimiter(n)
    local line = vim.fn.getline(n)
    return line:find('-', 1, true) ~= nil and line:match('^[%s/#>*;%%"!]*[|:%-%s]+$') ~= nil
  end
  local blocks, n = {}, first
  while n <= last do
    if pipe(n) then
      -- The run may reach past the range, and its delimiter row with it.
      local s, e = n, n
      while s > 1 and pipe(s - 1) do s = s - 1 end
      while e < count and pipe(e + 1) do e = e + 1 end
      for d = s, e do
        if delimiter(d) then
          blocks[#blocks + 1] = { first = s, last = e, header = d - 1 }
          break
        end
      end
      n = e + 1
    else
      n = n + 1
    end
  end
  return blocks
end

-- Cells of a table row, split on unescaped pipes. Outer pipes are dropped, cells trimmed.
local function row_cells(text)
  text = vim.trim(text)
  local cells, from, i = {}, 1, 1
  while i <= #text do
    local c = text:sub(i, i)
    if c == '|' then
      cells[#cells + 1] = vim.trim(text:sub(from, i - 1))
      from = i + 1
    end
    i = i + (c == '\\' and 2 or 1)
  end
  cells[#cells + 1] = vim.trim(text:sub(from))
  if text:sub(1, 1) == '|' then table.remove(cells, 1) end
  if text:sub(-1) == '|' and cells[#cells] == '' then table.remove(cells) end
  return cells
end

-- Table rows padded into columns the way prettier lays them out (`| a   |`, min width 3).
-- nil when the rows do not parse as a table.
local function aligned_table(lines)
  -- Leader every row shares, like an indent, `>` or `///`.
  local prefix = lines[1]:match('^[%s/#>*;%%"!%-]*')
  for i = 2, #lines do
    local lead, n = lines[i]:match('^[%s/#>*;%%"!%-]*'), 0
    while n < #prefix and prefix:byte(n + 1) == lead:byte(n + 1) do n = n + 1 end
    prefix = prefix:sub(1, n)
  end
  local rows, widths = {}, {}
  for i, line in ipairs(lines) do
    rows[i] = row_cells(line:sub(#prefix + 1))
    if i ~= 2 then
      for c, cell in ipairs(rows[i]) do
        widths[c] = math.max(widths[c] or 3, vim.fn.strdisplaywidth(cell))
      end
    end
  end
  local delim = rows[2]
  if not delim or #delim == 0 or #rows[1] ~= #delim then return nil end
  for _, cell in ipairs(delim) do
    if not cell:match('^:?%-+:?$') then return nil end
  end

  local out = {}
  for i, cells in ipairs(rows) do
    local parts = {}
    for c, cell in ipairs(cells) do
      local w, mark = widths[c] or 3, delim[c] or ''
      local left, right = mark:sub(1, 1) == ':', mark:sub(-1) == ':'
      if i == 2 then
        parts[c] = (left and ':' or '-') .. ('-'):rep(w - 2) .. (right and ':' or '-')
      else
        local pad = w - vim.fn.strdisplaywidth(cell)
        local before = right and (left and math.floor(pad / 2) or pad) or 0
        parts[c] = (' '):rep(before) .. cell .. (' '):rep(pad - before)
      end
    end
    out[i] = prefix .. '| ' .. table.concat(parts, ' | ') .. ' |'
  end
  return out
end

-- 'formatexpr' behind Q. Tables it touches get aligned whole, built-in gq wraps only the
-- text between them (it would join table rows). LSP range formatting wins where offered.
function M.formatexpr()
  -- Typing past 'textwidth' calls this too; without 't'/'c' the built-in leaves it be.
  local mode = vim.fn.mode()
  if mode == 'i' or mode == 'R' then return 1 end
  if next(vim.lsp.get_clients({ bufnr = 0, method = 'textDocument/rangeFormatting' })) then
    return vim.lsp.formatexpr()
  end
  local buf = vim.api.nvim_get_current_buf()
  local first, last = vim.v.lnum, vim.v.lnum + vim.v.count - 1
  local blocks = table_blocks(first, last)
  -- gw counts inline virtual text into the line width, and markview draws plenty of it.
  local ok, mv_state = pcall(require, 'markview.state')
  local markview = ok and mv_state.buf_attached(buf)
  if #blocks == 0 and not markview then return 1 end
  if markview then require('markview.actions').clear(buf) end

  local skip = {}
  for _, b in ipairs(blocks) do
    for n = math.max(b.first, first), math.min(b.last, last) do skip[n] = true end
    if b.header >= b.first and b.header <= last then
      local lines = vim.api.nvim_buf_get_lines(0, b.header - 1, b.last, false)
      local aligned = aligned_table(lines)
      if aligned and not vim.deep_equal(aligned, lines) then
        vim.api.nvim_buf_set_lines(0, b.header - 1, b.last, false, aligned)
      end
    end
  end

  -- Bottom-up, so line numbers above stay valid. gw ignores 'formatexpr'.
  local count = vim.api.nvim_buf_line_count(0)
  local e = last
  while e >= first do
    if skip[e] then
      e = e - 1
    else
      local s = e
      while s > first and not skip[s - 1] do s = s - 1 end
      vim.cmd(('keepjumps normal! %dGgw%dG'):format(s, e))
      e = s - 1
    end
  end
  -- gq leaves the cursor on the first non-blank of the last formatted line.
  vim.api.nvim_win_set_cursor(0, { last + vim.api.nvim_buf_line_count(0) - count, 0 })
  vim.cmd('normal! ^')
  if markview then require('markview.actions').render(buf) end
  return 0
end

-- A restarted server's stale diagnostics linger in every OTHER buffer until it re-analyzes; clear
-- this client's push+pull namespaces (nvim.lsp.<name>.<id>[.<pull>]) across all buffers so phantom
-- errors vanish everywhere at once, not just the focused file.
local function reset_client_diagnostics(client_id, client_name)
  local prefix = ('nvim.lsp.%s.%d'):format(client_name, client_id)
  for ns_id, ns in pairs(vim.diagnostic.get_namespaces()) do
    if ns.name and (ns.name == prefix or vim.startswith(ns.name, prefix .. '.')) then
      vim.diagnostic.reset(ns_id) -- nil bufnr == all buffers
    end
  end
end

-- Stop all LSP clients on the buffer, wait for full exit, then re-fire FileType to re-attach.
-- With zero clients (server died / buffer detached on return) re-fire FileType to re-attach.
function M.restart_buf_lsp()
  local bufnr = vim.api.nvim_get_current_buf()
  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  if #clients == 0 then
    if vim.bo[bufnr].buftype ~= '' or vim.bo[bufnr].filetype == '' then
      vim.notify('No LSP clients attached to this buffer', vim.log.levels.WARN)
      return
    end
    vim.notify('No LSP clients - re-attaching')
    vim.api.nvim_exec_autocmds('FileType', { buffer = bufnr, modeline = false })
    return
  end
  local names, ids = {}, {}
  for _, c in ipairs(clients) do
    table.insert(names, c.name)
    table.insert(ids, c.id)
    c:stop()
    reset_client_diagnostics(c.id, c.name) -- wipe phantom errors in every file, not just this one
  end
  vim.notify('Restarting LSP: ' .. table.concat(names, ', '))

  local function wait_and_reattach(attempt)
    for _, id in ipairs(ids) do
      if vim.lsp.get_client_by_id(id) then
        if attempt < 30 then
          vim.defer_fn(function() wait_and_reattach(attempt + 1) end, 100)
        else
          vim.notify('Timed out waiting for LSP to stop', vim.log.levels.WARN)
        end
        return
      end
    end
    vim.api.nvim_exec_autocmds('FileType', { buffer = bufnr, modeline = false })
  end
  wait_and_reattach(0)
end

-- Wipe the current buffer and reopen the same file, for a fully fresh buffer state.
-- A scratch buffer parks the window so the original can be force-wiped without closing it.
function M.reload_buf()
  local old = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(old)
  if name == '' or vim.bo[old].buftype ~= '' then
    vim.notify('Not a file buffer', vim.log.levels.WARN)
    return
  end
  if vim.bo[old].modified then
    vim.notify('Buffer has unsaved changes - save first', vim.log.levels.WARN)
    return
  end
  local pos = vim.api.nvim_win_get_cursor(0)
  local scratch = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(0, scratch)
  vim.api.nvim_buf_delete(old, { force = true })
  vim.cmd('edit ' .. vim.fn.fnameescape(name))
  -- :edit reuses the empty scratch (loading the file into it); only wipe it
  -- when a separate buffer was opened instead, or we'd delete the reload.
  local cur = vim.api.nvim_get_current_buf()
  if cur ~= scratch and vim.api.nvim_buf_is_valid(scratch) then
    vim.api.nvim_buf_delete(scratch, { force = true })
  end
  pcall(vim.api.nvim_win_set_cursor, 0, pos)
end

-- Force nvim-tree to re-run git status. macOS fsevents can miss the atomic
-- .git/index rename-replace after external git ops, leaving stale/missing git
-- highlight in the tree; this re-reads the whole tree and its git state.
function M.reload_tree_git()
  local ok, api = pcall(require, 'nvim-tree.api')
  if not ok then
    vim.notify('nvim-tree not loaded', vim.log.levels.WARN)
    return
  end
  api.tree.reload()
  vim.notify('nvim-tree: git status reloaded', vim.log.levels.INFO)
end

-- Open a path from clipboard. Accepts `path`, `path:line`, `path:line:col`.
function M.open_clipboard_path()
  local raw = vim.trim(vim.fn.getreg('+'))
  local file, line, col = raw:match('^(.-):(%d+):(%d+)$')
  if not file then file, line = raw:match('^(.-):(%d+)$') end
  if not file then file = raw end
  file = vim.fn.expand(file)
  if vim.fn.filereadable(file) == 0 then
    vim.notify('File not found: ' .. file, vim.log.levels.WARN)
    return
  end
  vim.cmd.edit(vim.fn.fnameescape(file))
  if line then
    vim.api.nvim_win_set_cursor(0, { tonumber(line), tonumber(col or 1) - 1 })
  end
end

function M.yank_to_clipboard(text)
  vim.fn.setreg('+', text)
  vim.notify('Copied: ' .. text)
end

function M.find_files_in_home()
  require('telescope.builtin').find_files({
    cwd = vim.env.HOME,
    hidden = true,
    no_ignore = true,
    prompt_title = 'Find files ($HOME)',
  })
end

-- Markers used by auto_cd_to_project_root.
M.project_root_markers = {
  '.git',
  'CMakeLists.txt',
  'Cargo.lock',
  'package.json',
  'pyproject.toml',
  'go.mod',
  '.clangd',
  'compile_commands.json',
}

-- Project root for a buffer by the markers above (nil if none / scratch buf).
function M.project_root(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == '' or vim.bo[bufnr].buftype ~= '' then return nil end
  return vim.fs.root(bufnr, M.project_root_markers)
end

-- Global cd (not lcd): a single cwd shared by all windows keeps nvim-tree's
-- root and its focus-reload check (getcwd == tree root) consistent. A window-local
-- lcd would diverge from the tree window's cwd and trigger a full reload on every focus.
function M.auto_cd_to_project_root(bufnr)
  local root = M.project_root(bufnr)
  if not root then
    -- No project marker: fall back to the file's own dir so the tree still follows it.
    local path = vim.api.nvim_buf_get_name(bufnr)
    if path ~= '' and vim.bo[bufnr].buftype == '' then
      root = vim.fs.dirname(path)
    end
  end
  -- Against the global cwd, not getcwd(): startify lcd's to the opened file's dir,
  -- and that local cwd would read as "already there" while the global stays behind.
  if root and root ~= vim.fn.getcwd(-1, -1) then
    vim.cmd.cd(root)
  end
end

-- Plugins still set a window-local cwd (startify tcd); cd clears it.
function M.drop_window_local_cwd()
  if vim.fn.haslocaldir() == 1 then
    vim.cmd.cd(vim.fn.getcwd(-1, -1))
  end
end

-- Resolve fg of the highlight under cursor.
local function cursor_color_at_pos()
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local items = vim.inspect_pos(0, row, col)
  for _, list in ipairs({ items.semantic_tokens, items.treesitter, items.syntax, items.extmarks }) do
    for i = #list, 1, -1 do
      local entry = list[i]
      local name = entry.opts and entry.opts.hl_group or entry.hl_group
      if name then
        local hl = vim.api.nvim_get_hl(0, { name = name, link = false })
        if hl.fg then return string.format('#%06x', hl.fg) end
      end
    end
  end
  local normal = vim.api.nvim_get_hl(0, { name = 'Normal', link = false })
  return normal.fg and string.format('#%06x', normal.fg) or colors.fg
end

-- Make Cursor inherit fg of the char under it.
function M.update_cursor_color()
  local fg = cursor_color_at_pos()
  local normal = vim.api.nvim_get_hl(0, { name = 'Normal', link = false })
  local bg = normal.bg and string.format('#%06x', normal.bg) or colors.bg
  vim.api.nvim_set_hl(0, 'Cursor', { bg = fg, fg = bg })
end

-- Run SQL in the dbee editor (selection in visual mode, else statement under cursor).
-- dbee actions silently no-op without a connection; warn explicitly to avoid mystery hangs.
function M.dbee_run()
  local api = require('dbee').api
  if not api.core.get_current_connection() then
    vim.notify('Dbee: no active connection. Press <CR> on a connection node in the drawer.',
      vim.log.levels.WARN)
    return
  end
  local mode = vim.fn.mode()
  local action = (mode == 'v' or mode == 'V' or mode == '\22')
      and 'run_selection' or 'run_under_cursor'
  api.ui.editor_do_action(action)
  -- Result float starts hidden; un-hide after kicking off the query.
  pcall(function() require('plugins.dbee').show_result() end)
end

-- Jump straight to the feature-tree panel in the sidebar, if it's open.
function M.focus_feature_panel()
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == 'FeatureTree' then
      vim.api.nvim_set_current_win(w)
      return
    end
  end
  vim.notify('Feature panel is not open', vim.log.levels.INFO)
end

-- Toggle focus: normal -> first focusable float, float -> previous window.
function M.focus_floating()
  if vim.api.nvim_win_get_config(0).relative ~= '' then
    vim.cmd('wincmd p')
    return
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local cfg = vim.api.nvim_win_get_config(win)
    if cfg.relative ~= '' and cfg.focusable ~= false then
      vim.api.nvim_set_current_win(win)
      return
    end
  end
  vim.notify('No floating window', vim.log.levels.INFO)
end

-- <Esc> closes the focused float. A buffer that maps `q` (hover, gitsigns
-- preview) closes by that mapping, so the float's own cleanup still runs.
function M.close_float()
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_config(win).relative == '' then return end
  if vim.fn.maparg('q', 'n', false, true).buffer == 1 then
    vim.api.nvim_feedkeys('q', 'm', false)
    return
  end
  -- A terminal's job would live on, hidden, once its window is gone.
  local buf = vim.api.nvim_win_get_buf(win)
  if vim.bo[buf].buftype == 'terminal' then vim.fn.jobstop(vim.bo[buf].channel) end
  if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, false) end
end

-- Gitsigns preview_hunk sizes the float to the longest line; clamp width and
-- soft-wrap so long hunks don't run off-screen.
function M.gitsigns_preview_hunk()
  local prior = {}
  for _, w in ipairs(vim.api.nvim_list_wins()) do prior[w] = true end

  require('gitsigns').preview_hunk()

  vim.schedule(function()
    local max_w = math.max(20, math.floor(vim.o.columns * 0.8))
    -- The float is anchored to the cursor row, so each side has its own row
    -- budget; one row of each goes to the border enclosing the content.
    local has_statusline = vim.o.laststatus > 0 and 1 or 0
    local editor_h = vim.o.lines - vim.o.cmdheight - has_statusline
    local cursor_row = vim.fn.win_screenpos(0)[1] + vim.fn.winline() - 1
    local below, above = editor_h - cursor_row, cursor_row - 3
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      -- Only the gitsigns popup, never the full-screen backdrop float that pops
      -- up alongside it (it is also "new" and wider than max_w).
      if not prior[win] and vim.w[win].gitsigns_preview ~= nil then
        local cfg = vim.api.nvim_win_get_config(win)
        if cfg.relative ~= '' and cfg.width and cfg.width > max_w then
          cfg.width = max_w
          vim.api.nvim_win_set_config(win, cfg)
          vim.api.nvim_set_option_value('wrap', true, { win = win })
          vim.api.nvim_set_option_value('linebreak', true, { win = win })
          -- Wrapped lines need more rows than gitsigns sized the float for, so
          -- re-measure or the hunk gets cut off at "@@@".
          local wanted = vim.api.nvim_win_text_height(win, {}).all
          if wanted > below and above > below then
            cfg.height = math.max(1, math.min(wanted, above))
            cfg.row = cfg.row - cfg.height - 1 -- flip above the cursor, border included
          else
            cfg.height = math.max(1, math.min(wanted, below))
          end
          vim.api.nvim_win_set_config(win, cfg)
        end
      end
    end
  end)
end

-- Active keyboard layout, cached so the layout-aware keymaps below never shell
-- out on the hot path. A libuv timer refreshes it in the background (async
-- vim.system, non-blocking); polling pauses while nvim is unfocused.
local has_im_select = vim.fn.executable('im-select') == 1
local kbd_layout = ''
local function refresh_layout()
  if not has_im_select then return end
  vim.system({ 'im-select' }, { text = true }, function(r)
    if r.code == 0 then kbd_layout = vim.trim(r.stdout) end
  end)
end
local function on_ukrainian() return kbd_layout:find('Ukrainian', 1, true) ~= nil end

function M.watch_kbd_layout()
  if not has_im_select then return end
  local timer = vim.uv.new_timer()
  refresh_layout()
  if not timer then return end
  local function poll()
    if not timer:is_active() then timer:start(0, 300, vim.schedule_wrap(refresh_layout)) end
  end
  poll()
  vim.api.nvim_create_autocmd('FocusGained', {
    callback = function()
      refresh_layout(); poll()
    end
  })
  vim.api.nvim_create_autocmd('FocusLost', { callback = function() timer:stop() end })
end

-- These keys print the same char in both layouts but on different physical keys,
-- so langmap can't tell them apart. On Ukrainian the QWERTY-position command is
-- unreachable, so resolve to it; on any latin layout keep the key's own char.
function M.key_dollar() return on_ukrainian() and '$' or ';' end -- укр Shift+4 prints ;

function M.key_caret() return on_ukrainian() and '^' or ':' end  -- укр Shift+6 prints :

function M.key_at() return on_ukrainian() and '@' or '"' end     -- укр Shift+2 prints "

-- Search selection literally (\V) so regex metacharacters match as-is.
function M.search_visual(forward)
  vim.cmd('normal! "vy')
  local text = vim.fn.getreg('v')
  if text == '' then return end
  vim.fn.setreg('/', [[\V]] .. vim.fn.escape(text, [[\/]]))
  vim.cmd('normal! ' .. (forward and 'n' or 'N'))
end

-- macOS Speak-selection (Option+Esc) only reads the window title in Neovide: the
-- GPU-drawn grid exposes no AXSelectedText, so hand the selection to the same speaker
-- the Hammerspoon hotkey uses. Pressing it again stops playback, the way the system hotkey does.
-- Voices, rates and the per-word language split live in the script, shared with Hammerspoon.
local speech_script = vim.fn.expand('~/.hammerspoon/speak.js')
local speech_job
local speech_watches_exit

-- The speaker outlives nvim, so a quit mid-sentence would keep talking with no way to stop it.
local function speech_stop_on_exit()
  if speech_watches_exit then return end
  speech_watches_exit = vim.api.nvim_create_autocmd('VimLeavePre', {
    callback = function()
      if speech_job then speech_job:kill('sigterm') end
    end,
  })
end

-- The voice pauses at every newline, so join each paragraph into one line; blank lines still separate them.
local function speech_paragraphs(lines)
  local paragraphs, current = {}, {}
  local function flush()
    if #current > 0 then
      table.insert(paragraphs, table.concat(current, ' '))
      current = {}
    end
  end
  for _, line in ipairs(lines) do
    line = vim.trim(line)
    if line == '' then flush() else table.insert(current, line) end
  end
  flush()
  return table.concat(paragraphs, '\n')
end

function M.speak_selection()
  if speech_job then
    speech_job:kill('sigterm')
    speech_job = nil
    return
  end
  local mode = vim.fn.mode()
  if not (mode == 'v' or mode == 'V' or mode == '\22') then return end
  local lines = vim.fn.getregion(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = mode })
  vim.cmd('normal! \27') -- <Esc>: drop the selection, playback has the text now
  local text = speech_paragraphs(lines)
  if text == '' or not vim.uv.fs_stat(speech_script) then return end

  local cmd = { 'osascript', '-l', 'JavaScript', speech_script, text }

  speech_stop_on_exit()
  speech_job = vim.system(cmd, {}, vim.schedule_wrap(function(r)
    speech_job = nil
    if r.code ~= 0 and r.signal == 0 then
      vim.notify('speak: ' .. vim.trim(r.stderr or ''), vim.log.levels.WARN)
    end
  end))
end

-- Skips a qualified name whose whole line is import punctuation: it sits in a (possibly multi-line)
-- `use` block, which a one-line `%(use )@<!` lookbehind cannot see.
function M.search_rust_idioms()
  local qualified = [[<%([a-z]\w*::)+[A-Z]\w*[a-z]\w*>]]
  local import = [[%([a-zA-Z0-9_:{}]|,\s*)*]]
  local variant = [[%(::[A-Z])@!]]
  local quoted = [[%(^[^`]*%(`[^`]*`[^`]*)*`[^`]*)@<!]]
  vim.api.nvim_feedkeys([[/\C\vlet (mut )?\w*:%(:)@!]] ..
    [[|%(%(]] .. qualified .. variant .. import .. [[[,;]?\s*$)@!]] ..
    [[|%(^\s*%(pub%(\(\w+\))?\s+)?%(use\s+)?]] .. import .. [[)@<!)]] ..
    [[%(::)@<!]] .. qualified .. quoted ..
    [[|\&mut \*\*?\w*tx>]] ..
    [[|<use std::\{]] .. '\r', 'n', false)
end

-- Digits before gv are a native count (7<leader>gv -> HEAD~7). With none, prompt for a base:
-- a number is HEAD~N, other text is a branch, empty toggles off / falls back to origin/HEAD.
function M.branch_review_toggle()
  local br = require('custom.branch_review')
  local n = vim.v.count
  if n > 0 then return br.toggle('HEAD~' .. n) end
  vim.ui.input({ prompt = 'Review base (num=commits, text=branch): ' }, function(input)
    if input == nil then return end
    input = vim.trim(input)
    if input == '' then return br.toggle() end
    br.toggle(tonumber(input) and ('HEAD~' .. input) or input)
  end)
end

-- M.document_symbols kind column: palette color per kind, matching how the theme
-- paints each one in Rust code (see colors/kinder_theme.lua).
local SYMBOL_KIND_COLORS = {
  Function = 'green',
  Method = 'emerald',
  Constructor = 'emerald',
  Struct = 'blue',
  Class = 'blue',
  Object = 'blue',
  Interface = 'teal',
  TypeParameter = 'blue',
  Enum = 'cyan',
  EnumMember = 'pink',
  Field = 'gray',
  Property = 'gray',
  Constant = 'lime',
  Variable = 'white',
  Module = 'dark',
  Namespace = 'dark',
  Package = 'dark',
}
-- Markdown outline: H1..H6 in the colors markview paints them (plugins/markdown.lua).
local HEADING_COLORS = { 'red', 'orange', 'yellow', 'green', 'blue', 'purple' }

-- Path relative to cwd; outside cwd falls back to `~`-form. Already-relative
-- paths pass through: `:~` would expand them against cwd first.
function M.relpath(path)
  local cwd = vim.fn.getcwd()
  if path:sub(1, #cwd + 1) == cwd .. '/' then return path:sub(#cwd + 2) end
  if path:sub(1, 1) ~= '/' then return path end
  return vim.fn.fnamemodify(path, ':~')
end

local PATH_ARROW = '\\'

-- Mirrored path for picker rows: file name first, then its parents from the
-- nearest one out to the root, so a narrow window cuts the root and never the
-- file. The `\` separators mark it as mirrored - no real path runs this way.
-- `opts.suffix` (`:lnum`) rides along with the file name; `opts.name_hl` colors it.
-- `opts.prefix` (project and file icons) leads the row ahead of the file name.
-- `opts.sep_hl`/`opts.tail_hl` retarget the trail for callers outside telescope.
function M.mirror_path(path, opts)
  opts          = opts or {}
  local sep_hl  = opts.sep_hl or 'TelescopePathSep'
  local tail_hl = opts.tail_hl or 'TelescopeResultsComment'
  local parts   = vim.split(M.relpath(path), '/', { plain = true, trimempty = true })
  local name    = table.remove(parts) or path
  local prefix  = opts.prefix or ''
  local text    = prefix .. name .. (opts.suffix or '')
  local name_to = #prefix + #name
  local style   = {}
  if opts.name_hl then style[#style + 1] = { { #prefix, name_to }, opts.name_hl } end
  if opts.suffix then style[#style + 1] = { { name_to, #text }, 'TelescopeResultsLineNr' } end
  for i = #parts, 1, -1 do
    local at = #text
    text = text .. PATH_ARROW .. parts[i]
    style[#style + 1] = { { at, at + #PATH_ARROW }, sep_hl }
    style[#style + 1] = { { at + #PATH_ARROW, #text }, tail_hl }
  end
  return text, style
end

-- `path_display` hook: telescope hands over an absolute path and applies the style.
function M.mirror_path_display(_, path)
  return M.mirror_path(path)
end

-- Projects from config/projects.lua, longest root first so a nested project
-- wins over its parent. Read once, like the require cache it comes from.
local projects
local function load_projects()
  if projects then return projects end
  projects = { list = {}, width = 0 }
  local ok, groups = pcall(require, 'config.projects')
  if not ok or type(groups) ~= 'table' then return projects end
  for key, group in pairs(groups) do
    if key ~= '_order' and type(group) == 'table' then
      for _, item in ipairs(group) do
        local path = type(item) == 'table' and item.path or item
        if type(path) == 'string' then
          local icon = type(item) == 'table' and item.icon or nil
          table.insert(projects.list, { root = vim.fs.normalize(path), icon = icon })
          if icon then projects.width = math.max(projects.width, vim.api.nvim_strwidth(icon)) end
        end
      end
    end
  end
  table.sort(projects.list, function(a, b) return #a.root > #b.root end)
  return projects
end

-- Icon of the project holding `path`, padded to the widest one plus a two-space
-- gap so the file icons stay aligned. Blank outside an iconed project, '' with no icons at all.
function M.project_icon(path)
  local p = load_projects()
  if p.width == 0 then return '' end
  local abs = vim.fs.normalize(vim.fn.fnamemodify(path, ':p'))
  local icon
  for _, proj in ipairs(p.list) do
    if abs == proj.root or abs:sub(1, #proj.root + 1) == proj.root .. '/' then
      icon = proj.icon
      break
    end
  end
  icon = icon or ''
  return icon .. string.rep(' ', p.width - vim.api.nvim_strwidth(icon) + 2)
end

-- `path_display` for oldfiles, which mixes files of several projects. The picker
-- runs with `disable_devicons`, so the file icon is drawn here after the project one.
function M.project_path_display(_, path)
  local project = M.project_icon(path)
  local icon, icon_hl = require('telescope.utils').get_devicons(path)
  icon = icon or ''
  local text, style = M.mirror_path(path, { prefix = project .. (icon ~= '' and icon .. ' ' or '') })
  if icon_hl then table.insert(style, 1, { { #project, #project + #icon }, icon_hl }) end
  return text, style
end

local function set_symbol_hl()
  vim.api.nvim_set_hl(0, 'TelescopePathSep', { fg = colors.silver })
  vim.api.nvim_set_hl(0, 'TelescopeSymbolPublic', { fg = colors.green })
  vim.api.nvim_set_hl(0, 'TelescopeSymbolPrivate', { fg = colors.silver })
  vim.api.nvim_set_hl(0, 'TelescopeSymbolKindTest', { fg = colors.emerald })
  for kind, color in pairs(SYMBOL_KIND_COLORS) do
    vim.api.nvim_set_hl(0, 'TelescopeSymbolKind' .. kind, { fg = colors[color] --[[@as string]] })
  end
  for level, color in ipairs(HEADING_COLORS) do
    vim.api.nvim_set_hl(0, 'TelescopeSymbolHeading' .. level,
      { fg = colors[color] --[[@as string]], bold = true })
  end
  -- Makefile outline: targets green like makeTarget (Function) in the buffer.
  vim.api.nvim_set_hl(0, 'TelescopeMakeSection', { fg = colors.orange, bold = true })
  vim.api.nvim_set_hl(0, 'TelescopeMakeTarget', { fg = colors.green })
  vim.api.nvim_set_hl(0, 'TelescopeMakeCall', { fg = colors.cyan })
  -- JSON outline: keys and values as the json buffer paints them.
  vim.api.nvim_set_hl(0, 'TelescopeJsonKey', { link = '@property.json' })
  vim.api.nvim_set_hl(0, 'TelescopeJsonString', { link = '@string.json' })
  vim.api.nvim_set_hl(0, 'TelescopeJsonNumber', { link = '@number.json' })
  vim.api.nvim_set_hl(0, 'TelescopeJsonBoolean', { link = '@boolean.json' })
  vim.api.nvim_set_hl(0, 'TelescopeJsonNull', { link = '@constant.builtin.json' })
end
set_symbol_hl()
vim.api.nvim_create_autocmd('ColorScheme', { callback = set_symbol_hl })

-- Telescope stores the kind icon-prefixed; map that exact string to our hl group.
local symbol_kind_hl = {}
do
  local icons = require('config.lsp_icons').icons
  for kind in pairs(SYMBOL_KIND_COLORS) do
    symbol_kind_hl[(icons[kind] or '') .. kind] = 'TelescopeSymbolKind' .. kind
  end
end
-- Kind column width in both symbol pickers, sized to the widest label `typeparameter` plus its icon.
local KIND_WIDTH = 16

-- Preview the live, LSP-attached buffer instead of a disk copy, so the code
-- keeps its real treesitter + semantic-token highlighting and diagnostics.
local function live_buffer_previewer(bufnr, title)
  return require('telescope.previewers').new({
    title = title or 'File structure',
    preview_fn = function(self, entry, status)
      local win = status.layout.preview and status.layout.preview.winid
      if not win or not vim.api.nvim_win_is_valid(win) or not vim.api.nvim_buf_is_valid(bufnr) then
        return
      end
      self.state = self.state or {}
      self.state.winid = win
      if vim.api.nvim_win_get_buf(win) ~= bufnr then
        vim.api.nvim_win_set_buf(win, bufnr)
      end
      vim.wo[win].number, vim.wo[win].cursorline, vim.wo[win].wrap = true, true, false
      pcall(vim.api.nvim_win_set_cursor, win, { entry.lnum or 1, math.max((entry.col or 1) - 1, 0) })
      vim.api.nvim_win_call(win, function() vim.cmd('normal! zz') end)
    end,
    -- <C-d>/<C-u> scroll the preview via Ctrl-E/Ctrl-Y on its window.
    scroll_fn = function(self, direction)
      if not (self.state and self.state.winid) then return end
      local key = direction > 0 and '\5' or '\25'
      pcall(vim.api.nvim_win_call, self.state.winid, function()
        vim.cmd('normal! ' .. math.abs(direction) .. key)
      end)
    end,
    -- Telescope wipes whatever buffer sits in the preview window on close; swap
    -- the live buffer out for a scratch first so the real one survives.
    teardown = function(self)
      local win = self.state and self.state.winid
      if win and vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_set_buf, win, vim.api.nvim_create_buf(false, true))
      end
    end,
  })
end

-- Exposed so other pickers (axum_routes) reuse the live LSP-highlighted preview.
M.live_buffer_previewer = live_buffer_previewer

-- A #[test] / #[*::test] (sqlx, tokio, ...) attribute above a fn relabels its
-- kind column "test"; scan upward past attrs and doc comments to the real code.
local function fn_is_test(bufnr, lnum)
  for ln = lnum - 1, math.max(lnum - 15, 1), -1 do
    local trimmed = (vim.api.nvim_buf_get_lines(bufnr, ln - 1, ln, false)[1] or ''):match('^%s*(.-)%s*$')
    if trimmed == '' or trimmed:match('^//') then -- blank or comment: keep scanning
    elseif trimmed:match('^#!?%[') then
      local attr = trimmed:match('^#!?%[%s*([%w_:]+)')
      if attr and attr:match('[%w_]+$') == 'test' then return true end
    else
      return false -- hit real code before any test attr
    end
  end
  return false
end

-- rust-analyzer reports every fn as Function; ones sitting directly in an
-- impl/trait body are methods, so climb treesitter parents to tell them apart.
local function fn_is_method(bufnr, lnum, col)
  local ok, node = pcall(vim.treesitter.get_node, { bufnr = bufnr, pos = { lnum - 1, col } })
  node = ok and node or nil
  while node do
    local t = node:type()
    if t == 'function_item' or t == 'function_signature_item' then
      local list = node:parent()
      local holder = list and list:parent()
      local ht = holder and holder:type()
      return ht == 'impl_item' or ht == 'trait_item'
    end
    node = node:parent()
  end
  return false
end

-- Land the picker on a chosen entry instead of the first row; runs once after
-- results first load. `better(entry, best)` tells which candidate wins.
local function focus_entry(opts, better)
  local placed = false
  opts.on_complete = {
    function(picker)
      if placed then return end
      placed = true
      local best_index, best
      for index = 1, picker.manager:num_results() do
        local entry = picker.manager:get_entry(index)
        if entry and better(entry, best) then best_index, best = index, entry end
      end
      if best_index then picker:set_selection(picker:get_row(best_index)) end
    end,
  }
end

-- Symbol enclosing the cursor: greatest start line still <= the cursor.
-- A `no_focus` row only points at another row's line (a make call), so the
-- focus skips it.
local function focus_symbol_at_cursor(opts)
  local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
  focus_entry(opts, function(entry, best)
    return entry.lnum ~= nil and not entry.no_focus and entry.lnum <= cursor_line
        and (not best or entry.lnum > best.lnum)
  end)
end

-- Exposed so other pickers (axum_routes) reuse the same cursor-focus behaviour.
M.focus_symbol_at_cursor = focus_symbol_at_cursor

-- Struct fields and enum variants swell the symbol list; hide them. Flip to true to show them.
local SHOW_MEMBERS = false

-- Cursor by line and column, for outlines that keep several rows on one
-- line. A cursor in the indent stands on the line's first row.
local function cursor_pos()
  local lnum, col = unpack(vim.api.nvim_win_get_cursor(0))
  return lnum, math.max(col + 1, vim.api.nvim_get_current_line():find('%S') or 1)
end

-- Whether `row` sits at or before (lnum, col) and after `best`.
local function nearer_before(row, best, lnum, col)
  if row.lnum > lnum or (row.lnum == lnum and row.col > col) then return false end
  return not best or row.lnum > best.lnum
      or (row.lnum == best.lnum and row.col > best.col)
end

local function focus_at_cursor_pos(opts)
  local lnum, col = cursor_pos()
  focus_entry(opts, function(entry, best) return nearer_before(entry, best, lnum, col) end)
end

-- Jump-to-line picker over an outline parsed out of the buffer itself (no
-- LSP for it here), starting on the row around the cursor. `extra.focus`
-- picks that row, `extra.hidden(value)` drops a row from the unfiltered list
-- and `extra.attach(prompt_bufnr, map)` adds keys.
local function outline_picker(bufnr, items, entry_maker, extra)
  extra = extra or {}
  local opts = {}
  local focus = extra.focus or focus_symbol_at_cursor
  focus(opts)
  local sorter = require('telescope.config').values.generic_sorter(opts)
  if extra.hidden then
    -- A -1 score would land in the discard cache and stay out of every
    -- longer prompt. A filter result does not, so typing searches them.
    local base = sorter.filter_function
    sorter.filter_function = function(self, prompt, entry, ...)
      if prompt == '' and extra.hidden(entry.value) then return -1, prompt end
      if base then return base(self, prompt, entry, ...) end
      return 0, prompt
    end
  end
  require('telescope.pickers').new(opts, {
    prompt_title = 'File structure',
    previewer = live_buffer_previewer(bufnr),
    sorter = sorter,
    finder = require('telescope.finders').new_table({ results = items, entry_maker = entry_maker }),
    attach_mappings = function(prompt_bufnr, map)
      require('telescope.actions').select_default:replace(function()
        local entry = require('telescope.actions.state').get_selected_entry()
        require('telescope.actions').close(prompt_bufnr)
        if entry then
          vim.api.nvim_win_set_cursor(0, { entry.lnum, (entry.col or 1) - 1 })
          vim.cmd('normal! zz')
        end
      end)
      if extra.attach then extra.attach(prompt_bufnr, map) end
      return true
    end,
  }):find()
end

local function markdown_outline(bufnr)
  local headings = require('custom.markdown_outline').headings(bufnr)
  if #headings == 0 then
    vim.notify('No headings in this buffer', vim.log.levels.INFO)
    return
  end
  local displayer = require('telescope.pickers.entry_display').create({
    separator = ' ',
    items = { { width = 5, right_justify = true }, { remaining = true } },
  })
  outline_picker(bufnr, headings, function(h)
    return {
      value = h,
      ordinal = h.text,
      lnum = h.lnum,
      col = 1,
      display = function(e)
        return displayer({
          { tostring(e.lnum),                           'TelescopeResultsLineNr' },
          { ('  '):rep(e.value.indent) .. e.value.text, 'TelescopeSymbolHeading' .. e.value.level },
        })
      end,
    }
  end)
end

-- Makefile rows: each target with its help text, then a row per target it
-- calls, which leads to that target's own rule.
local MAKE_NAME_MAX = 30

local function make_outline(bufnr)
  local outline = require('custom.make_outline')
  local items = outline.items(bufnr)
  local defs = outline.definitions(items)
  local rows, name_w = {}, 0
  for _, it in ipairs(items) do
    rows[#rows + 1] = it
    if it.kind == 'target' then
      name_w = math.max(name_w, 2 * it.indent + vim.fn.strdisplaywidth(it.name))
      for _, call in ipairs(it.calls) do
        rows[#rows + 1] = { kind = 'call', name = call, parent = it, def = defs[call] }
        name_w = math.max(name_w, 2 * it.indent + 5 + vim.fn.strdisplaywidth(call))
      end
    end
  end
  if name_w == 0 then
    vim.notify('No targets in this buffer', vim.log.levels.INFO)
    return
  end
  local display_ = require('telescope.pickers.entry_display')
  local line_hl = 'TelescopeResultsLineNr'
  local row_display = display_.create({
    separator = ' ',
    items = {
      { width = 5,                                  right_justify = true },
      { width = math.min(name_w, MAKE_NAME_MAX) + 1 },
      { remaining = true },
    },
  })
  local section_display = display_.create({
    separator = ' ',
    items = { { width = 5, right_justify = true }, { remaining = true } },
  })
  -- Call rows share their target's ordinal, so a filtered list keeps each
  -- target together with its calls.
  local function ordinal(it)
    return table.concat({ it.name, it.desc, table.concat(it.calls, ' ') }, ' ')
  end
  outline_picker(bufnr, rows, function(it)
    if it.kind == 'section' then
      return {
        value = it,
        ordinal = it.text,
        lnum = it.lnum,
        col = 1,
        display = function()
          return section_display({ { tostring(it.lnum), line_hl }, { it.text, 'TelescopeMakeSection' } })
        end,
      }
    end
    if it.kind == 'target' then
      return {
        value = it,
        ordinal = ordinal(it),
        lnum = it.lnum,
        col = 1,
        display = function()
          return row_display({
            { tostring(it.lnum),                line_hl },
            { ('  '):rep(it.indent) .. it.name, 'TelescopeMakeTarget' },
            it.desc,
          })
        end,
      }
    end
    -- A call to no target of this file (a file, a variable) stays muted and
    -- leads back to the rule that names it.
    local def = it.def
    local pad = ('  '):rep(it.parent.indent + 1)
    local text = pad .. '-> ' .. it.name
    local name_hl = def and 'TelescopeMakeCall' or 'TelescopeResultsComment'
    return {
      value = it,
      ordinal = ordinal(it.parent),
      lnum = def and def.lnum or it.parent.lnum,
      col = 1,
      no_focus = true,
      display = function()
        return row_display({
          def and { tostring(def.lnum), line_hl } or '',
          {
            text,
            function()
              return { { { #pad, #pad + 2 }, 'TelescopeResultsComment' }, { { #pad + 3, #text }, name_hl } }
            end,
          },
          { def and def.desc or '', 'TelescopeResultsComment' },
        })
      end,
    }
  end)
end

-- JSON rows: the key tree, then under a filter, where the tree is gone, each
-- key with its parents mirrored after it like mirror_path.
local JSON_KEY_MAX, JSON_PATH_MAX = 30, 40
-- Arrays and objects with more members than this open folded.
local JSON_FOLD_OVER = 20
-- nvim-tree's expander arrows, as in the feature tree panel.
local JSON_ARROW_CLOSED, JSON_ARROW_OPEN = '\u{F460}', '\u{F47C}'
local JSON_VALUE_HL = {
  string = 'TelescopeJsonString',
  number = 'TelescopeJsonNumber',
  boolean = 'TelescopeJsonBoolean',
  null = 'TelescopeJsonNull',
}

-- An empty key is legal JSON (package-lock has one) and needs to show.
local function json_label(it) return it.key == '' and '""' or it.key end

-- Cuts a cell to `max` columns here, so its styles stay inside it.
local function json_cell(text, style, max)
  local cut = require('telescope.pickers.entry_display').truncate(text, max)
  for _, s in ipairs(style) do
    s[1] = { math.min(s[1][1], #cut), math.min(s[1][2], #cut) }
  end
  return { cut, function() return style end }
end

-- Indented key behind a fold arrow on non-empty containers.
local function json_tree_cell(it, key_hl, folded)
  local pad = ('  '):rep(it.depth)
  local arrow = '  '
  if (it.count or 0) > 0 then
    arrow = (folded[it] and JSON_ARROW_CLOSED or JSON_ARROW_OPEN) .. ' '
  end
  local text = pad .. arrow .. json_label(it)
  local at = #pad + #arrow
  return json_cell(text, {
    { { #pad, at },  'TelescopeResultsComment' },
    { { at, #text }, key_hl },
  }, JSON_KEY_MAX)
end

-- `key\parent\...\root`, the context a filtered row keeps.
local function json_path_cell(it, key_hl)
  local text = json_label(it)
  local style = { { { 0, #text }, key_hl } }
  local p = it.parent
  while p do
    local at = #text
    text = text .. PATH_ARROW .. json_label(p)
    style[#style + 1] = { { at, at + #PATH_ARROW }, 'TelescopePathSep' }
    style[#style + 1] = { { at + #PATH_ARROW, #text }, 'TelescopeResultsComment' }
    p = p.parent
  end
  return json_cell(text, style, JSON_PATH_MAX)
end

-- Feature tree fold keys plus zo/zc/zR/zM. A leaf folds its container, and
-- the selection climbs to the nearest row still shown.
local function json_fold_keys(items, folded)
  return function(prompt_bufnr, map)
    local state = require('telescope.actions.state')
    local picker = state.get_current_picker(prompt_bufnr)
    local keep
    picker:register_completion_callback(function(p)
      local want = keep
      keep = nil
      if not want then return end
      local index = {}
      for i = 1, p.manager:num_results() do index[p.manager:get_entry(i).value] = i end
      while want and not index[want] do want = want.parent end
      if want then p:set_selection(p:get_row(index[want])) end
    end)
    local function fold(change)
      return function()
        local entry = state.get_selected_entry()
        if not entry then return end
        change(entry.value)
        keep = entry.value
        picker:refresh()
      end
    end
    local function own(it) return (it.count or 0) > 0 and it or it.parent end
    local toggle = fold(function(it)
      local t = own(it)
      if t then folded[t] = not folded[t] or nil end
    end)
    map('n', '<Tab>', toggle)
    map('n', 'za', toggle)
    map('n', 'zo', fold(function(it)
      local t = own(it)
      if t then folded[t] = nil end
    end))
    map('n', 'zc', fold(function(it)
      local t = (it.count or 0) > 0 and not folded[it] and it or it.parent
      if t then folded[t] = true end
    end))
    map('n', 'zR', fold(function()
      for it in pairs(folded) do folded[it] = nil end
    end))
    map('n', 'zM', fold(function()
      for _, it in ipairs(items) do
        if (it.count or 0) > 0 then folded[it] = true end
      end
    end))
  end
end

local function json_outline(bufnr)
  local items = require('custom.json_outline').items(bufnr)
  if #items == 0 then
    vim.notify('No keys in this buffer', vim.log.levels.INFO)
    return
  end
  -- Parents come before their children, so each chain width builds on one.
  local chain_w, tree_w, path_w = {}, 0, 0
  for _, it in ipairs(items) do
    local w = vim.fn.strdisplaywidth(json_label(it))
    chain_w[it] = w + (it.parent and 1 + chain_w[it.parent] or 0)
    tree_w = math.max(tree_w, 2 * it.depth + 2 + w)
    path_w = math.max(path_w, chain_w[it])
  end
  local function displayer(key_w)
    return require('telescope.pickers.entry_display').create({
      separator = ' ',
      items = { { width = 5, right_justify = true }, { width = key_w + 1 }, { remaining = true } },
    })
  end
  local folded = {}
  for _, it in ipairs(items) do
    if (it.count or 0) > JSON_FOLD_OVER then folded[it] = true end
  end
  -- The key under the cursor comes out of its folds.
  local cur_lnum, cur_col = cursor_pos()
  local here
  for _, it in ipairs(items) do
    if nearer_before(it, here, cur_lnum, cur_col) then here = it end
  end
  local p = here and here.parent
  while p do
    folded[p] = nil
    p = p.parent
  end
  local function hidden(it)
    local up = it.parent
    while up and not folded[up] do up = up.parent end
    return up ~= nil
  end
  local tree_display = displayer(math.min(tree_w, JSON_KEY_MAX))
  local path_display = displayer(math.min(path_w, JSON_PATH_MAX))
  outline_picker(bufnr, items, function(it)
    local scalar = JSON_VALUE_HL[it.kind] ~= nil
    local key_hl = it.index and 'TelescopeResultsComment' or 'TelescopeJsonKey'
    local value = { it.text, JSON_VALUE_HL[it.kind] or 'TelescopeResultsComment' }
    local lnum = { tostring(it.lnum), 'TelescopeResultsLineNr' }
    return {
      value = it,
      ordinal = scalar and it.path .. ' ' .. it.text or it.path,
      lnum = it.lnum,
      col = it.col,
      -- Telescope redraws rows on every prompt change, so the form follows it.
      display = function(_, picker)
        local ok, prompt = pcall(picker._get_prompt, picker)
        if ok and prompt ~= '' then
          return path_display({ lnum, json_path_cell(it, key_hl), value })
        end
        return tree_display({ lnum, json_tree_cell(it, key_hl, folded), value })
      end,
    }
  end, { focus = focus_at_cursor_pos, hidden = hidden, attach = json_fold_keys(items, folded) })
end

-- File structure (Telescope). Rust only: prefix each symbol with a visibility
-- marker read off the `pub` keyword on its source line.
function M.document_symbols()
  local builtin = require('telescope.builtin')
  local bufnr = vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype == 'markdown' then return markdown_outline(bufnr) end
  if vim.bo[bufnr].filetype == 'make' then return make_outline(bufnr) end
  -- jsonc parses with the json parser.
  if vim.bo[bufnr].filetype == 'json' or vim.bo[bufnr].filetype == 'jsonc' then
    return json_outline(bufnr)
  end
  -- nil key = no filter; icon-prefixed kind name matches how lsp_icons patched it.
  local icons = require('config.lsp_icons').icons
  local ignore_symbols = SHOW_MEMBERS and nil
      or { icons.Field .. 'Field', icons.EnumMember .. 'EnumMember' }
  if vim.bo[bufnr].filetype ~= 'rust' then
    local opts = { previewer = live_buffer_previewer(bufnr), ignore_symbols = ignore_symbols }
    focus_symbol_at_cursor(opts)
    return builtin.lsp_document_symbols(opts)
  end
  -- Columns are line number, visibility marker, kind, name.
  local displayer = require('telescope.pickers.entry_display').create({
    separator = ' ',
    items = { { width = 5, right_justify = true }, { width = 2 }, { width = KIND_WIDTH }, { remaining = true } },
  })
  -- path_display hidden: every symbol lives in this one buffer, so drop the column.
  local opts = {
    bufnr = bufnr,
    path_display = { 'hidden' },
    previewer = live_buffer_previewer(bufnr),
    ignore_symbols =
        ignore_symbols
  }
  local default = require('telescope.make_entry').gen_from_lsp_symbols(opts)
  opts.entry_maker = function(line)
    local entry = default(line)
    if not entry then return entry end
    local src = vim.api.nvim_buf_get_lines(bufnr, entry.lnum - 1, entry.lnum, false)[1] or ''
    local pub = src:match('^%s*pub') ~= nil
    local icon = pub and '\u{ea70}' or '\u{eae7}' -- 󰈈 eye / 󰈉 eye-closed
    local hl = pub and 'TelescopeSymbolPublic' or 'TelescopeSymbolPrivate'
    -- symbol_type carries an icon prefix (lsp_icons patches SymbolKind), so match
    -- the trailing kind word and relabel "function" -> "test" / "method".
    local is_fn = entry.symbol_type:match('Function$') ~= nil
    local is_test = is_fn and fn_is_test(bufnr, entry.lnum)
    local is_method = is_fn and not is_test
        and fn_is_method(bufnr, entry.lnum, (src:find('%S') or 1) - 1)
    entry.display = function(e)
      local kind_col = is_test
          and { (e.symbol_type:lower():gsub('function$', 'test')), 'TelescopeSymbolKindTest' }
          or is_method
          and { icons.Method .. 'method', 'TelescopeSymbolKindMethod' }
          or { e.symbol_type:lower(), symbol_kind_hl[e.symbol_type] }
      return displayer({ { tostring(e.lnum), 'TelescopeResultsLineNr' }, { icon, hl }, kind_col, e.symbol_name })
    end
    return entry
  end
  focus_symbol_at_cursor(opts)
  builtin.lsp_document_symbols(opts)
end

-- Project-wide type declarations (struct/enum/trait/alias/class) via LSP. The
-- `symbols` filter must use icon-prefixed kind names since lsp_icons patches them.
function M.type_declarations()
  local icons = require('config.lsp_icons').icons
  local kinds = { 'Struct', 'Enum', 'Interface', 'TypeParameter', 'Class' }
  local symbols = vim.tbl_map(function(k) return icons[k] .. k end, kinds)
  -- Columns are kind (palette-colored like document_symbols), name, mirrored path.
  -- The path goes last so a narrow window cuts only its root.
  local displayer = require('telescope.pickers.entry_display').create({
    separator = '  ',
    items = { { width = KIND_WIDTH }, { width = 50 }, { remaining = true } },
  })
  local opts = { symbols = symbols }
  local default = require('telescope.make_entry').gen_from_lsp_symbols(opts)
  opts.entry_maker = function(line)
    local entry = default(line)
    if not entry then return entry end
    entry.display = function(e)
      local path, style = M.mirror_path(e.filename, {
        suffix  = ':' .. e.lnum,
        name_hl = 'TelescopeResultsFileName',
      })
      return displayer({
        { e.symbol_type:lower(), symbol_kind_hl[e.symbol_type] },
        e.symbol_name,
        { path,                  function() return style end },
      })
    end
    return entry
  end
  require('telescope.builtin').lsp_dynamic_workspace_symbols(opts)
end

-- Neovide smears cursorline into ghost bands during smooth (touchpad) scroll. Hide cursorline
-- in every window that has it on (tree, feature panel, blame and the code pane blame pairs
-- with) while it is scrolling, and restore it once scrolling settles. Neovide-only.
function M.dim_cursorline_while_scrolling()
  local timers = {} -- winid -> reused uv debounce timer
  local hidden = {} -- winid -> true while we have hidden its cursorline
  local own = false -- true while we flip cursorline ourselves
  local function set_cursorline(win, on)
    own = true
    vim.wo[win].cursorline = on
    own = false
  end
  -- Someone else set cursorline mid-scroll (blame closed, panel left its tree). Their value wins,
  -- so drop our pending restore instead of freezing a stale cursorline on.
  vim.api.nvim_create_autocmd('OptionSet', {
    pattern = 'cursorline',
    callback = function()
      local win = vim.api.nvim_get_current_win() -- OptionSet runs in the target window
      if own or not hidden[win] then return end
      hidden[win] = nil
      timers[win]:stop()
    end,
  })
  vim.api.nvim_create_autocmd('WinScrolled', {
    callback = function()
      for id in pairs(vim.v.event) do
        local win = tonumber(id) -- keys are window ids (+ 'all', which tonumber drops)
        if win and vim.api.nvim_win_is_valid(win) and (hidden[win] or vim.wo[win].cursorline) then
          set_cursorline(win, false)
          hidden[win] = true
          timers[win] = timers[win] or vim.uv.new_timer()
          timers[win]:stop()
          timers[win]:start(180, 0, vim.schedule_wrap(function()
            if not hidden[win] then return end
            hidden[win] = nil
            if not vim.api.nvim_win_is_valid(win) then return end
            -- Respect a window that asked to keep cursorline off (e.g. feature panel on a
            -- file not in its tree); don't restore it against that wish.
            local ok, suppressed = pcall(vim.api.nvim_win_get_var, win, 'ft_no_cursorline')
            if not (ok and suppressed) then set_cursorline(win, true) end
          end))
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd('WinClosed', {
    callback = function(args)
      local win = tonumber(args.match)
      if win and timers[win] then
        timers[win]:stop()
        timers[win]:close()
        timers[win], hidden[win] = nil, nil
      end
    end,
  })
end

-- git-diff tint for buffer names in the buffers picker: modified=blue, added=green,
-- untracked=red - same overlay as the feature tree. Re-applied on ColorScheme.
local BUF_GIT_HL = {
  dirty = 'TelescopeBufferGitDirty',
  new = 'TelescopeBufferGitNew',
  untracked = 'TelescopeBufferGitUntracked',
}
local function apply_buffer_git_hl()
  vim.api.nvim_set_hl(0, 'TelescopeBufferGitDirty', { fg = colors.blue })
  vim.api.nvim_set_hl(0, 'TelescopeBufferGitNew', { fg = colors.green })
  vim.api.nvim_set_hl(0, 'TelescopeBufferGitUntracked', { fg = colors.red })
end
vim.api.nvim_create_autocmd('ColorScheme', { callback = apply_buffer_git_hl })
apply_buffer_git_hl()

-- Working-tree state ('dirty'|'new'|'untracked') per absolute path, from the cwd repo.
local function buffer_git_status()
  local dotgit = vim.fs.find('.git', { path = vim.uv.cwd(), upward = true })[1]
  local root = dotgit and vim.fs.dirname(dotgit)
  if not root then return {} end
  local out = vim.fn.systemlist({ 'git', '-C', root, 'status', '--porcelain', '--no-renames' })
  if vim.v.shell_error ~= 0 then return {} end
  local map = {}
  for _, line in ipairs(out) do
    local code, rel = line:sub(1, 2), line:sub(4)
    local st = code == '??' and 'untracked'
        or (code:find('A') and 'new')
        or (code:find('[MDC]') and 'dirty')
        or nil
    if st then map[vim.fs.normalize(root .. '/' .. rel)] = st end
  end
  return map
end

-- builtin.buffers with a mirrored path and each file name tinted by its git-diff
-- state. Wraps the stock entry_maker so the bufnr/flags/icon/path layout stays identical.
function M.buffers(opts)
  opts = opts or {}
  local telutils = require('telescope.utils')
  local strings = require('plenary.strings')
  local status = buffer_git_status()
  local icon_width = strings.strdisplaywidth((telutils.get_devicons('fname', opts.disable_devicons)))
  -- builtin.buffers merges pickers config into a *new* opts table before setting bufnr_width;
  -- our entry_maker closes over this one, so seed the width here or the displayer gets nil.
  local cur = vim.api.nvim_get_current_buf()
  local max_bufnr = 1
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.fn.buflisted(b) == 1 and not (opts.ignore_current_buffer and b == cur) then
      max_bufnr = math.max(max_bufnr, b)
    end
  end
  opts.bufnr_width = opts.bufnr_width or #tostring(max_bufnr)
  local displayer -- built lazily on the first entry, once bufnr_width is known
  local default
  opts.entry_maker = function(element)
    default = default or require('telescope.make_entry').gen_from_buffer(opts)
    local entry = default(element)
    if not entry then return entry end
    local st = entry.path and status[vim.fs.normalize(entry.path)]
    -- Project icon shares the file icon's column; every prefix is the same width.
    local project = M.project_icon(entry.filename)
    displayer = displayer or require('telescope.pickers.entry_display').create({
      separator = ' ',
      items = {
        { width = opts.bufnr_width }, { width = 4 },
        { width = vim.api.nvim_strwidth(project) + icon_width }, { remaining = true },
      },
    })
    entry.display = function(e)
      -- Mirrored path so the name leads; git-touched files tint it by diff state.
      local name, style = M.mirror_path(e.filename, {
        suffix  = not opts.disable_coordinates and (':' .. e.lnum) or nil,
        name_hl = st and BUF_GIT_HL[st] or nil,
      })
      local icon, icon_hl = telutils.get_devicons(e.filename, opts.disable_devicons)
      return displayer({
        { e.bufnr,         'TelescopeResultsNumber' },
        { e.indicator,     'TelescopeResultsComment' },
        { project .. icon, icon_hl and function() return { { { #project, #project + #icon }, icon_hl } } end },
        { name,            function() return style end },
      })
    end
    return entry
  end
  require('telescope.builtin').buffers(opts)
end

-- builtin.git_status, but landing on the current file when it is among the
-- changed ones; falls back to the first row otherwise. The preview swaps the
-- stock diff coloring for real syntax plus add/delete backgrounds.
function M.git_status(opts)
  opts = opts or {}
  local name = vim.api.nvim_buf_get_name(0)
  local current = name ~= '' and vim.fs.normalize(vim.fn.fnamemodify(name, ':p')) or nil
  if current then
    focus_entry(opts, function(entry)
      return entry.path ~= nil and vim.fs.normalize(entry.path) == current
    end)
  end
  opts.previewer = opts.previewer or require('custom.git_diff_preview').git_status(opts)
  require('telescope.builtin').git_status(opts)
end

return M
