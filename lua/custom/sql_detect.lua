-- Tells SQL from other text in a Rust string, so queries/rust/injections.scm
-- can inject untagged SQL through the #sql-like? predicate registered here.
-- A string is SQL when it opens with an uppercase statement keyword and shows
-- one more sign of SQL after it. Extend the lists below as needed.

local M = {}

-- Words a statement opens with, and the fragments a query builder pushes
-- (FROM ..., UNION ALL ...). Uppercase only, since labels and prose in code
-- start with 'Update', 'Delete', 'commit' and the like.
M.first = {
  'SELECT', 'INSERT', 'UPDATE', 'DELETE', 'MERGE', 'WITH', 'VALUES',
  'FROM', 'UNION',
  'CREATE', 'ALTER', 'DROP', 'TRUNCATE', 'COMMENT', 'GRANT', 'REVOKE',
  'DO', 'CALL', 'EXPLAIN', 'ANALYZE', 'VACUUM', 'REFRESH', 'COPY', 'LOCK',
  'BEGIN', 'SET', 'RESET', 'SHOW', 'LISTEN', 'NOTIFY',
}

-- Uppercase words after the first one that confirm it is SQL. One alone, like
-- an HTTP method "DELETE" or "UPDATE must not ...", is not enough.
M.second = {
  'FROM', 'INTO', 'SET', 'WHERE', 'VALUES', 'RETURNING', 'JOIN', 'AS', 'ON',
  'USING', 'ORDER', 'GROUP', 'LIMIT', 'CONFLICT', 'EXISTS', 'IF', 'LOCAL',
  'TABLE', 'INDEX', 'VIEW', 'DATABASE', 'SCHEMA', 'TYPE', 'TRIGGER',
  'FUNCTION', 'SEQUENCE', 'EXTENSION', 'COLUMN', 'CONSTRAINT', 'POLICY',
}

-- Lua patterns that confirm it too: a `$1` placeholder, a `::type` cast, a
-- `$$` body, or a call right after the first word, as in `SELECT now()`.
M.signs = { '%$%d', '::%a', '%$%$', '^%s+[%w_.]+%(' }

local function set(list)
  local out = {}
  for _, w in ipairs(list) do out[w] = true end
  return out
end
local first, second = set(M.first), set(M.second)

-- Whether `text`, a string literal with or without its quotes, reads as SQL.
function M.is_sql(text)
  local body = text:gsub('^r?#*"', '', 1)
  -- Blank lines, whole-line `--` comments and the brackets of a subquery,
  -- as in `(SELECT COUNT(*) ...`, may come before the first word.
  local pos = 1
  repeat
    local moved = false
    local _, e = body:find('^%s+', pos)
    if e then pos, moved = e + 1, true end
    _, e = body:find('^%-%-[^\n]*', pos)
    if e then pos, moved = e + 1, true end
    _, e = body:find('^%(+', pos)
    if e then pos, moved = e + 1, true end
  until not moved

  local word = body:match('^(%u+)%f[^%w_]', pos)
  if not word or not first[word] then return false end

  local rest = body:sub(pos + #word)
  for w in rest:gmatch('%f[%w_](%u+)%f[^%w_]') do
    if second[w] then return true end
  end
  for _, sign in ipairs(M.signs) do
    if rest:find(sign) then return true end
  end
  return false
end

vim.treesitter.query.add_predicate('sql-like?', function(match, _, source, predicate)
  local nodes = match[predicate[2]]
  if not nodes then return false end
  for _, node in ipairs(type(nodes) == 'table' and nodes or { nodes }) do
    if not M.is_sql(vim.treesitter.get_node_text(node, source)) then return false end
  end
  return true
end, { force = true })

return M
