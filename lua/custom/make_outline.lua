-- Outline of a Makefile for the <leader>o picker. Rules come with their help
-- text and the targets they call, grouped under section banner comments.

local M = {}

-- Conditionals may wrap recipe lines, so they leave the rule context open.
local CONDITIONALS = { ifeq = true, ifneq = true, ifdef = true, ifndef = true, ['else'] = true, endif = true }

-- Physical lines joined across backslash continuations, as make reads them.
-- `tab` marks a line that make would take as a recipe line.
local function logical_lines(bufnr)
  local out, open = {}, nil
  for lnum, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
    local cont = #(line:match('\\*$')) % 2 == 1
    local text = cont and line:sub(1, -2) or line
    if open then
      open.text = open.text .. ' ' .. vim.trim(text)
    else
      open = { lnum = lnum, text = text, tab = line:sub(1, 1) == '\t' }
      out[#out + 1] = open
    end
    if not cont then open = nil end
  end
  return out
end

-- Splits off the comment: `#` starts one anywhere unless escaped.
local function strip_comment(text)
  local at = 1
  while true do
    local hash = text:find('#', at, true)
    if not hash then return text, nil end
    if text:sub(hash - 1, hash - 1) ~= '\\' then
      return text:sub(1, hash - 1), text:sub(hash)
    end
    at = hash + 1
  end
end

-- First `:` or `=` outside $(...) and ${...}: what parts targets from
-- prerequisites, or a variable from its value.
local function split_at(text)
  local depth = 0
  for i = 1, #text do
    local c = text:sub(i, i)
    if (c == '(' or c == '{') and (depth > 0 or text:sub(i - 1, i - 1) == '$') then
      depth = depth + 1
    elseif (c == ')' or c == '}') and depth > 0 then
      depth = depth - 1
    elseif depth == 0 and (c == ':' or c == '=') then
      return i, c
    end
  end
end

-- Whitespace-separated words, keeping $(fn a, b) calls whole.
local function words(text)
  local out, word, depth = {}, '', 0
  for i = 1, #text do
    local c = text:sub(i, i)
    if c:match('%s') and depth == 0 then
      if word ~= '' then out[#out + 1] = word end
      word = ''
    else
      if (c == '(' or c == '{') and (depth > 0 or text:sub(i - 1, i - 1) == '$') then
        depth = depth + 1
      elseif (c == ')' or c == '}') and depth > 0 then
        depth = depth - 1
      end
      word = word .. c
    end
  end
  if word ~= '' then out[#out + 1] = word end
  return out
end

-- Comment text without its leading hashes.
local function comment_body(comment)
  return vim.trim((comment:gsub('^%s*#+', '')))
end

-- A comment made only of rule characters, like `# --------` or `#####`.
local function is_rule(comment)
  local s = comment:gsub('%s', '')
  return #s >= 4 and s:match('^#[-=*~_#]+$') ~= nil
end

-- Title of a banner comment: `# Build ----`, `# == Build ==`, `##@ Build`.
local function banner_title(comment)
  local title = comment:match('^%s*##@%s*(.-)%s*$')
  if title and title ~= '' then return title end
  return comment_body(comment):match('^[-=*~_#]*%s*(%w.-)%s*[-=*~_#][-=*~_#][-=*~_#]+$')
end

-- Targets a recipe runs through a recursive make: `$(MAKE) test`, or a bare
-- `make test` where a shell command starts. A call with -C or -f goes to
-- another Makefile, so its targets are not this file's.
local function make_calls(recipe, out)
  local starts = {}
  for pos in recipe:gmatch('%$[%(%{]MAKE[%)%}]()') do starts[#starts + 1] = pos end
  local init = 1
  while true do
    local s, e = recipe:find('%f[%w_]make%f[^%w_%-]', init)
    if not s then break end
    local before = recipe:sub(1, s - 1):gsub('%s+$', '')
    if before:match('^[@+%-]*$') or before:sub(-1):match('[;&|(`]') then starts[#starts + 1] = e + 1 end
    init = e + 1
  end
  for _, pos in ipairs(starts) do
    local found, skip = {}, false
    for _, arg in ipairs(words(recipe:sub(pos):match('^[^;&|`]*'))) do
      if arg:match('^%-[Cf]') or arg:match('^%-%-directory') or arg:match('^%-%-file') then
        found = {}
        break
      end
      if skip then
        skip = false -- the value of -I/-o/-W
      elseif arg:match('^%-[IoW]$') then
        skip = true
      elseif arg:match('^[%w_.][%w_.%-/]*$') and arg:match('%a') then
        found[#found + 1] = arg
      end
    end
    vim.list_extend(out, found)
  end
end

-- Outline in file order: { kind = 'section', lnum, text } and
-- { kind = 'target', lnum, name, names, desc, calls, indent }. `name` joins
-- the `names` a rule line defines; `calls` holds the prerequisites, then the
-- recursive make calls of the recipe.
function M.items(bufnr)
  local lines = logical_lines(bufnr)
  local out, pending, in_rule, current, in_define, section = {}, {}, false, nil, false, false

  local function add_calls(target, list)
    local seen = {}
    for _, c in ipairs(target.calls) do seen[c] = true end
    for _, c in ipairs(list) do
      if not seen[c] then
        seen[c] = true
        target.calls[#target.calls + 1] = c
      end
    end
  end

  for i, line in ipairs(lines) do
    local text = line.text
    if in_define then
      if vim.trim(text):match('^endef%f[%W]') then in_define = false end
    elseif line.tab and in_rule then
      if current then
        local calls = {}
        make_calls(text, calls)
        add_calls(current, calls)
      end
    elseif vim.trim(text) == '' then
      pending = {}
    elseif text:match('^%s*#') then
      local prev, next = lines[i - 1], lines[i + 1]
      local boxed = not is_rule(text) and prev and next and is_rule(prev.text) and is_rule(next.text)
      local title = boxed and comment_body(text) or banner_title(text)
      if title and title ~= '' then
        out[#out + 1] = { kind = 'section', lnum = line.lnum, text = title }
        section, pending = true, {}
      elseif is_rule(text) then
        pending = {}
      else
        pending[#pending + 1] = comment_body(text)
      end
    else
      local code, comment = strip_comment(text)
      local first, second = code:match('^%s*(%S+)%s*(%S*)')
      local above = pending
      pending = {}
      if first == 'define' or (second == 'define' and (first == 'export' or first == 'override' or first == 'private')) then
        in_define, in_rule, current = true, false, nil
      elseif first and CONDITIONALS[first] then
        -- keep the rule context: a conditional can sit inside a recipe
      elseif not first then
        in_rule, current = false, nil
      else
        local pos, sep = split_at(code)
        local rest = pos and code:sub(pos + 1) or ''
        if sep ~= ':' or rest:match('^:?:?=') then
          -- assignment (=, :=, ::=, ?=, +=, !=) or a bare function call
          in_rule, current = false, nil
        else
          in_rule, current = true, nil
          rest = rest:gsub('^:', '') -- double-colon rule
          local targets = vim.trim(code:sub(1, pos - 1)):gsub('&$', '')
          local prereqs, recipe = rest:match('^([^;]*);(.*)$')
          prereqs = prereqs or rest
          local inner, inner_sep = split_at(prereqs)
          -- static pattern rule `$(OBJS): %.o: %.c`
          if inner_sep == ':' then prereqs = prereqs:sub(inner + 1) end
          local names = vim.tbl_filter(function(name)
            return not name:match('^%.[A-Z_]+$') and name ~= '%'
          end, words(targets))
          -- `target: VAR = value` sets a variable and defines no rule.
          if inner_sep ~= '=' and #names > 0 then
            local desc = comment and comment_body(comment) or ''
            if desc == '' then desc = table.concat(above, ' ') end
            current = {
              kind = 'target',
              lnum = line.lnum,
              name = table.concat(names, ' '),
              names = names,
              desc = desc,
              calls = {},
              indent = section and 1 or 0,
            }
            add_calls(current, vim.tbl_filter(function(w) return w ~= '|' end, words(prereqs)))
            if recipe then
              local calls = {}
              make_calls(recipe, calls)
              add_calls(current, calls)
            end
            out[#out + 1] = current
          end
        end
      end
    end
  end
  return out
end

-- Target name -> the item of its first rule line, where a call to it leads.
function M.definitions(items)
  local defs = {}
  for _, it in ipairs(items) do
    if it.kind == 'target' then
      for _, name in ipairs(it.names) do defs[name] = defs[name] or it end
    end
  end
  return defs
end

return M
