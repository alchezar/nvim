-- Key tree of a JSON buffer for the <leader>o picker. Each row knows its
-- parent, so a filtered list can still show whose `name` it is.

local M = {}

-- Value text kept per row, so a huge string bloats neither rows nor sorter.
local VALUE_MAX = 200

local KINDS = {
  object = 'object',
  array = 'array',
  string = 'string',
  number = 'number',
  ['true'] = 'boolean',
  ['false'] = 'boolean',
  null = 'null',
}

-- Members of an object or array, comments left out.
local function members(node)
  local out = {}
  for child in node:iter_children() do
    if child:named() and child:type() ~= 'comment' then out[#out + 1] = child end
  end
  return out
end

-- Containers show their size and return it, scalars show their source text.
local function preview(node, src)
  local t = node:type()
  if t == 'object' or t == 'array' then
    local n = #members(node)
    return (t == 'object' and '{%d}' or '[%d]'):format(n), n
  end
  return (vim.treesitter.get_node_text(node, src):sub(1, VALUE_MAX):gsub('%s+', ' ')), nil
end

local function walk(node, depth, parent, out, src)
  local is_object = node:type() == 'object'
  local index = 0
  for _, member in ipairs(members(node)) do
    local key, value, at
    if not is_object then
      if KINDS[member:type()] then
        key, value, at = ('[%d]'):format(index), member, member
        index = index + 1
      end
    elseif member:type() == 'pair' then
      at, value = member:field('key')[1], member:field('value')[1]
      key = at and vim.treesitter.get_node_text(at, src):gsub('^"(.*)"$', '%1')
    end
    if key then
      local lnum, col = at:start()
      local path = key
      if parent then path = parent.path .. (is_object and '.' or '') .. key end
      local text, count = '', nil
      if value then text, count = preview(value, src) end
      local item = {
        lnum = lnum + 1,
        col = col + 1,
        depth = depth,
        key = key,
        index = not is_object,
        parent = parent,
        path = path,
        kind = value and KINDS[value:type()],
        text = text,
        count = count,
      }
      out[#out + 1] = item
      if item.kind == 'object' or item.kind == 'array' then
        walk(value, depth + 1, item, out, src)
      end
    end
  end
end

-- Rows in document order: { lnum, col, depth, key, index, parent, path, kind,
-- text, count }. Several top-level values (JSON lines) read as one array.
function M.items(bufnr)
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, 'json')
  if not ok or not parser then return {} end
  local root = parser:parse()[1]:root()
  local tops = members(root)
  local out = {}
  if #tops > 1 then
    walk(root, 0, nil, out, bufnr)
  elseif tops[1] and (tops[1]:type() == 'object' or tops[1]:type() == 'array') then
    walk(tops[1], 0, nil, out, bufnr)
  end
  return out
end

return M
