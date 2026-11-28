-- Full axum route paths rebuilt from the code that builds the routers, with
-- no compile step. Feeds custom.axum_routes.

local M = {}

local HTTP = {
  get = 'GET',
  post = 'POST',
  put = 'PUT',
  delete = 'DELETE',
  patch = 'PATCH',
  head = 'HEAD',
  options = 'OPTIONS',
  trace = 'TRACE',
}
local CTORS = {
  ['OpenApiRouter::new'] = true,
  ['OpenApiRouter::default'] = true,
  ['OpenApiRouter::with_openapi'] = true,
  ['Router::new'] = true,
  ['Router::default'] = true,
}
-- Stands in for a path piece the code computes at runtime.
local UNKNOWN = '…'
local WRAP = {
  parenthesized_expression = true,
  reference_expression = true,
  try_expression = true,
  await_expression = true,
  type_cast_expression = true,
  expression_statement = true,
  unsafe_block = true,
  async_block = true,
  else_clause = true,
}
local LOOPS = { for_expression = true, while_expression = true, loop_expression = true }

-- Helpers ---------------------------------------------------------------------

local function read(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local s = f:read('*a')
  f:close()
  return s
end

local function txt(node, src) return vim.treesitter.get_node_text(node, src) end

local function key(crate, mod) return crate .. '|' .. mod end

local function join(mod, seg) return mod == '' and seg or (mod .. '::' .. seg) end

local function parent(mod) return mod:match('^(.*)::[^:]+$') or '' end

local function push(map, k, v)
  map[k] = map[k] or {}
  table.insert(map[k], v)
end

local function split_path(s)
  local segs = {}
  for seg in s:gmatch('[^:%s]+') do segs[#segs + 1] = seg end
  return segs
end

local function named(node)
  local out = {}
  for c in node:iter_children() do
    local t = c:type()
    if c:named() and t ~= 'line_comment' and t ~= 'block_comment' then out[#out + 1] = c end
  end
  return out
end

local function string_value(node, src)
  local t = node:type()
  if t ~= 'string_literal' and t ~= 'raw_string_literal' then return nil end
  return txt(node, src):match('^r?#*"(.*)"#*$')
end

-- Index -----------------------------------------------------------------------

local function crates_of(tomls)
  local out = {}
  for _, toml in ipairs(tomls) do
    local section, pkg, lib
    for line in (read(toml) or ''):gmatch('[^\n]+') do
      local s = line:match('^%s*%[+([^%]]+)%]')
      if s then
        section = s
      else
        local name = line:match('^%s*name%s*=%s*"([^"]+)"')
        if name and section == 'package' then pkg = name end
        if name and section == 'lib' then lib = name end
      end
    end
    if pkg then
      local dir = vim.fs.dirname(toml)
      out[#out + 1] = {
        dir = dir,
        name = ((lib or pkg):gsub('-', '_')),
        has_lib = vim.uv.fs_stat(dir .. '/src/lib.rs') ~= nil,
      }
    end
  end
  table.sort(out, function(a, b) return #a.dir > #b.dir end)
  return out
end

-- Crate and module path of a file, nil when it is outside every `src/`.
local function locate(file, crates)
  for _, c in ipairs(crates) do
    local src = c.dir .. '/src/'
    if file:sub(1, #src) == src then
      local rel = file:sub(#src + 1):gsub('%.rs$', '')
      local segs = vim.split(rel, '/', { plain = true })
      if rel == 'lib' then return c.name, '' end
      if rel == 'main' then return c.has_lib and (c.name .. '#bin') or c.name, '' end
      if segs[1] == 'bin' then return c.name .. '#' .. rel, '' end
      if segs[#segs] == 'mod' then table.remove(segs) end
      return c.name, table.concat(segs, '::')
    end
  end
  return nil
end

local function parse_attr(a)
  a = a:gsub('//[^\n]*', '')
  local h = { methods = {} }
  local first = a:match('^#%[utoipa::path%(%s*([%a_]+)%s*[,%(]')
  if first and HTTP[first] then
    h.methods = { HTTP[first] }
  elseif first == 'method' then
    local list = a:match('^#%[utoipa::path%(%s*method%s*%(([^%)]*)%)') or ''
    for m in list:gmatch('%a+') do
      if HTTP[m] then table.insert(h.methods, HTTP[m]) end
    end
  else
    for verb, m in pairs(HTTP) do
      if a:find('[%(,]%s*' .. verb .. '%s*[,%)]') then table.insert(h.methods, m) end
    end
  end
  h.rel = a:match('%f[%w_]path%s*=%s*"([^"]*)"')
  local ctx = a:match('context_path%s*=%s*"([^"]*)"')
  if h.rel and ctx then h.rel = ctx .. h.rel end
  return h
end

-- Expand `a::{b, c::{self, d as e}, f::*}` into aliases and globs.
local function flatten_use(s, prefix, u)
  s = vim.trim((s:gsub('%s+', ' ')))
  local open = s:find('{', 1, true)
  if not open then
    local path, alias = s:match('^(.-) as ([%w_]+)$')
    local segs = vim.list_extend(vim.list_slice(prefix), split_path(path or s))
    local last = segs[#segs]
    if last == '*' then
      segs[#segs] = nil
      table.insert(u.globs, segs)
    elseif last then
      if last == 'self' then
        segs[#segs] = nil
        last = segs[#segs]
      end
      if alias ~= '_' and last then u.aliases[alias or last] = segs end
    end
    return
  end
  local head = vim.list_extend(vim.list_slice(prefix), split_path(s:sub(1, open - 1)))
  local depth, start = 0, open + 1
  for i = open + 1, #s do
    local c = s:sub(i, i)
    if c == '{' then
      depth = depth + 1
    elseif c == '}' and depth > 0 then
      depth = depth - 1
    elseif (c == ',' or c == '}') and depth == 0 then
      local part = vim.trim(s:sub(start, i - 1))
      if part ~= '' then flatten_use(part, head, u) end
      start = i + 1
      if c == '}' then break end
    end
  end
end

local function uses_of(ix, crate, mod)
  local k = key(crate, mod)
  ix.uses[k] = ix.uses[k] or { aliases = {}, globs = {} }
  return ix.uses[k]
end

-- True when an attribute right above `node` matches `pattern`.
local function has_attr(node, src, pattern)
  local prev = node:prev_named_sibling()
  while prev do
    local t = prev:type()
    if t == 'attribute_item' then
      if txt(prev, src):find(pattern) then return true end
    elseif t ~= 'line_comment' and t ~= 'block_comment' then
      return false
    end
    prev = prev:prev_named_sibling()
  end
  return false
end

-- Attributes and the `///` summary above a fn, the way utoipa reads them.
local function decorate(item, node, src)
  local prev = node:prev_named_sibling()
  local in_doc, doc_done
  while prev do
    local t = prev:type()
    if t == 'attribute_item' then
      local a = txt(prev, src)
      if a:find('^#%[utoipa::path') then item.handler = parse_attr(a) end
      if a:find('cfg%(test%)') or a:find('^#%[test%]') or a:find('::test%]') then
        item.in_test = true
      end
      doc_done = in_doc
    elseif t == 'line_comment' or t == 'block_comment' then
      local body = txt(prev, src):match('^///+%s*(.-)%s*$')
      if body and not doc_done then
        in_doc = true
        if body ~= '' then item.doc = body end
      else
        doc_done = in_doc
      end
    else
      break
    end
    prev = prev:prev_named_sibling()
  end
end

local function index_file(ix, path, crate, mod)
  local src = read(path)
  if not src then return end
  local parser = vim.treesitter.get_string_parser(src, 'rust')
  local root = parser:parse()[1]:root()
  -- Nodes die with their tree, so the parser has to outlive the index.
  table.insert(ix.keep, parser)
  local routerish = src:find('Router', 1, true) or src:find('routes!', 1, true)

  local function walk(node, m, in_test, impl_type)
    ix.mods[key(crate, m)] = true
    for child in node:iter_children() do
      local t = child:type()
      if t == 'function_item' then
        local name, body = child:field('name')[1], child:field('body')[1]
        if name and body then
          local ret = child:field('return_type')[1]
          local item = {
            kind = 'fn',
            name = txt(name, src),
            crate = crate,
            mod = m,
            file = path,
            line = child:start() + 1,
            body = body,
            src = src,
            ret = ret and txt(ret, src) or '',
            in_test = in_test,
            impl_type = impl_type,
            routerish = routerish and true or false,
          }
          decorate(item, child, src)
          push(ix.items, item.name, item)
          table.insert(ix.fns, item)
        end
      elseif t == 'use_declaration' then
        local arg = child:field('argument')[1]
        if arg then flatten_use(txt(arg, src), {}, uses_of(ix, crate, m)) end
      elseif t == 'const_item' or t == 'static_item' then
        local name, value = child:field('name')[1], child:field('value')[1]
        local s = name and value and string_value(value, src)
        if s then
          local n = txt(name, src)
          push(ix.items, n, {
            kind = 'const',
            name = n,
            crate = crate,
            mod = m,
            file = path,
            value = s,
            impl_type = impl_type,
          })
        end
      elseif t == 'mod_item' then
        local body, name = child:field('body')[1], child:field('name')[1]
        local test_only = name and has_attr(child, src, 'cfg%(test%)')
        if body and name then
          local n = txt(name, src)
          walk(body, join(m, n), in_test or test_only or n == 'tests' or n == 'test', nil)
        elseif test_only then
          -- `#[cfg(test)] mod fixtures;` makes a whole file test code.
          table.insert(ix.test_mods, key(crate, join(m, txt(name, src))))
        elseif name then
          -- `#[path = "auth.rs"] mod auth_routes;` names a file differently.
          local prev = child:prev_named_sibling()
          local file = prev and prev:type() == 'attribute_item'
              and txt(prev, src):match('^#%[path%s*=%s*"([^"]+)%.rs"%]')
          if file then
            local segs = vim.split(file, '/', { plain = true })
            table.insert(segs, 1, 'self')
            uses_of(ix, crate, m).aliases[txt(name, src)] = segs
          end
        end
      elseif t == 'impl_item' or t == 'trait_item' then
        local body = child:field('body')[1]
        local ty = child:field('type')[1] or child:field('name')[1]
        if body then walk(body, m, in_test, ty and txt(ty, src):match('^[%w_]+') or nil) end
      end
    end
  end

  local in_test = false
  for seg in mod:gmatch('[^:]+') do
    if seg == 'tests' or seg == 'test' then in_test = true end
  end
  walk(root, mod, in_test, nil)
end

local function index(tomls, files)
  local ix = { items = {}, fns = {}, uses = {}, mods = {}, crates = {}, keep = {}, test_mods = {} }
  local crates = crates_of(tomls)
  for _, c in ipairs(crates) do ix.crates[c.name] = true end
  for _, file in ipairs(files) do
    local crate, mod = locate(file, crates)
    if crate then index_file(ix, file, crate, mod) end
  end
  -- A test-only file may be indexed before the `mod` line that says so.
  for _, item in ipairs(ix.fns) do
    local k = key(item.crate, item.mod)
    for _, test_mod in ipairs(ix.test_mods) do
      if k == test_mod or vim.startswith(k, test_mod .. '::') then item.in_test = true end
    end
  end
  return ix
end

-- Name resolution -------------------------------------------------------------

local function is_type_seg(s) return s == 'Self' or s:match('^%u%l') ~= nil end

local resolve

local function walk_path(ix, crate, mod, rest, want, depth)
  if #rest == 0 then return nil end
  for i = 1, #rest - 1 do
    local child = join(mod, rest[i])
    if ix.mods[key(crate, child)] then
      mod = child
    else
      -- Not a module here, so it has to be a re-export of one.
      local u = ix.uses[key(crate, mod)]
      local alias = u and u.aliases[rest[i]]
      if not alias then return nil end
      local full = vim.list_extend(vim.list_slice(alias), rest, i + 1)
      return resolve(ix, full, { crate = crate, mod = mod }, want, depth + 1)
    end
  end
  local name = rest[#rest]
  for _, it in ipairs(ix.items[name] or {}) do
    if it.crate == crate and it.mod == mod and want(it) then return it end
  end
  local u = ix.uses[key(crate, mod)]
  if not u then return nil end
  local here = { crate = crate, mod = mod }
  local alias = u.aliases[name]
  if alias and not (#alias == 1 and alias[1] == name) then
    local r = resolve(ix, alias, here, want, depth + 1)
    if r then return r end
  end
  for _, g in ipairs(u.globs) do
    local r = resolve(ix, vim.list_extend(vim.list_slice(g), { name }), here, want, depth + 1)
    if r then return r end
  end
  return nil
end

local function assoc(ix, ty, name, ctx, want)
  if ty == 'Self' then ty = ctx.impl_type end
  if not ty then return nil end
  local found
  for _, it in ipairs(ix.items[name] or {}) do
    if it.impl_type == ty and want(it) then
      if it.crate == ctx.crate and it.mod == ctx.mod then return it end
      if found == nil then found = it else found = false end
    end
  end
  return found or nil
end

resolve = function(ix, segs, ctx, want, depth)
  depth = depth or 0
  local n = #segs
  if depth > 8 or n == 0 then return nil end
  if n >= 2 and is_type_seg(segs[n - 1]) then return assoc(ix, segs[n - 1], segs[n], ctx, want) end
  local first, crate, mod = segs[1], ctx.crate, ctx.mod
  if first == 'crate' then
    return walk_path(ix, crate, '', vim.list_slice(segs, 2), want, depth)
  elseif first == 'self' then
    return walk_path(ix, crate, mod, vim.list_slice(segs, 2), want, depth)
  elseif first == 'super' then
    local i = 1
    while segs[i] == 'super' do
      mod = parent(mod)
      i = i + 1
    end
    return walk_path(ix, crate, mod, vim.list_slice(segs, i), want, depth)
  elseif n > 1 and ix.crates[first] then
    return walk_path(ix, first, '', vim.list_slice(segs, 2), want, depth)
  end
  local u = ix.uses[key(crate, mod)]
  local alias = u and u.aliases[first]
  if alias and not (#alias == 1 and alias[1] == first) then
    local r = resolve(ix, vim.list_extend(vim.list_slice(alias), segs, 2), ctx, want, depth + 1)
    if r then return r end
  end
  local r = walk_path(ix, crate, mod, segs, want, depth)
  if not r and mod ~= '' then r = walk_path(ix, crate, '', segs, want, depth) end
  if r then return r end
  if n == 1 and u then
    for _, g in ipairs(u.globs) do
      r = resolve(ix, vim.list_extend(vim.list_slice(g), segs), ctx, want, depth + 1)
      if r then return r end
    end
  end
  return nil
end

local function common_prefix(a, b)
  local sa, sb = vim.split(a, '::', { plain = true }), vim.split(b, '::', { plain = true })
  local n = 0
  while sa[n + 1] and sa[n + 1] ~= '' and sa[n + 1] == sb[n + 1] do n = n + 1 end
  return n
end

-- Last resort when the module walk fails. Scores same-named items by how much
-- of the written qualifier shows up in their module path, then by closeness.
local function fuzzy(ix, segs, ctx, want)
  local n = #segs
  if n >= 2 and is_type_seg(segs[n - 1]) then return nil end
  local quals = {}
  for i = 1, n - 1 do
    local s = segs[i]
    if s ~= 'crate' and s ~= 'self' and s ~= 'super' then quals[#quals + 1] = s end
  end
  local best, best_score, tie
  for _, it in ipairs(ix.items[segs[n]] or {}) do
    if want(it) and not it.impl_type then
      local score, hit = 0, #quals == 0
      local modsegs = vim.split(it.mod, '::', { plain = true })
      for _, q in ipairs(quals) do
        if vim.tbl_contains(modsegs, q) or it.crate == q then
          score = score + 10
          hit = true
        end
      end
      if it.crate == ctx.crate then score = score + 1 end
      if it.file == ctx.file then score = score + 5 end
      score = score + 2 * common_prefix(it.mod, ctx.mod)
      if hit then
        if not best or score > best_score then
          best, best_score, tie = it, score, false
        elseif score == best_score then
          tie = true
        end
      end
    end
  end
  if best and not tie then return best end
  return nil
end

local function lookup(ix, path, ctx, want)
  local clean = path:gsub('::%s*%b<>', ''):gsub('%b<>', ''):gsub('%s+', '')
  local segs = split_path(clean)
  return resolve(ix, segs, ctx, want) or fuzzy(ix, segs, ctx, want)
end

local function is_const(it) return it.kind == 'const' end
local function is_handler(it) return it.kind == 'fn' and it.handler ~= nil and not it.in_test end
local function is_fn(it) return it.kind == 'fn' and not it.in_test end
local function is_router_fn(it)
  return it.kind == 'fn' and not it.in_test and it.ret:find('Router', 1, true) ~= nil
end

-- Evaluation ------------------------------------------------------------------
-- A router value is a list of { path, item, method, via }. nil is "no router".

local function union(a, b)
  if not a then return b end
  if not b then return a end
  local out = {}
  vim.list_extend(out, a)
  vim.list_extend(out, b)
  return out
end

-- Same rule as utoipa-axum and axum use when nesting.
local function nest_path(prefix, path)
  if path == '' then path = '/' end
  if prefix:sub(-1) == '/' then return prefix .. (path:gsub('^/+', '')) end
  if path == '/' then return prefix end
  return prefix .. path
end

local function nested(prefix, list, uncertain)
  local out = {}
  for _, e in ipairs(list) do
    out[#out + 1] = {
      path = nest_path(prefix, e.path),
      item = e.item,
      name = e.name,
      method = e.method,
      via = e.via,
      uncertain = e.uncertain or uncertain,
    }
  end
  return out
end

local eval, eval_block, eval_fn

local function str_arg(node, st)
  if not node then return nil end
  local t = node:type()
  if t == 'reference_expression' or t == 'parenthesized_expression' then
    return str_arg(named(node)[1], st)
  end
  local s = string_value(node, st.src)
  if s then return s end
  if t == 'identifier' or t == 'scoped_identifier' then
    local c = lookup(st.ix, txt(node, st.src), st.ctx, is_const)
    return c and c.value
  end
  return nil
end

-- The `routes!(..)` call inside an argument, looking through `.layer(..)` etc.
local function routes_macro(node, src)
  local t = node:type()
  if t == 'macro_invocation' then
    local name = node:field('macro')[1]
    if name and txt(name, src):match('routes$') then return node end
    return nil
  end
  if t == 'call_expression' then
    local f = node:field('function')[1]
    if f and f:type() == 'field_expression' then return routes_macro(f:field('value')[1], src) end
  end
  return nil
end

local function eval_routes(mac, st)
  local body = txt(mac, st.src):match('!%s*[%(%[{](.*)[%)%]}]%s*$') or ''
  local out = {}
  for part in body:gmatch('[^,]+') do
    local path = vim.trim(part)
    local h = path ~= '' and lookup(st.ix, path, st.ctx, is_handler)
    if h then
      out[#out + 1] = {
        path = h.handler.rel or UNKNOWN,
        item = h,
        via = 'routes!',
        uncertain = h.handler.rel == nil,
      }
    end
  end
  return out
end

-- `get(a).post(b)` -> { GET a, POST b }
local function method_handlers(node, st, out)
  if not node or node:type() ~= 'call_expression' then return out end
  local f = node:field('function')[1]
  if f:type() == 'generic_function' then f = f:field('function')[1] end
  local argn = node:field('arguments')[1]
  local args = argn and named(argn) or {}
  local verb
  if f:type() == 'field_expression' then
    verb = txt(f:field('field')[1], st.src)
    method_handlers(f:field('value')[1], st, out)
  else
    verb = txt(f, st.src):match('([%w_]+)$')
  end
  local method, arg = verb and HTTP[verb], args[1]
  if method and arg and (arg:type() == 'identifier' or arg:type() == 'scoped_identifier') then
    local name = txt(arg, st.src)
    out[#out + 1] = { method = method, name = name, item = lookup(st.ix, name, st.ctx, is_fn) }
  end
  return out
end

local function eval_call(node, st)
  local f = node:field('function')[1]
  local argn = node:field('arguments')[1]
  local args = argn and named(argn) or {}
  if f:type() == 'generic_function' then f = f:field('function')[1] end

  if f:type() == 'field_expression' then
    local recv = eval(f:field('value')[1], st)
    local method = txt(f:field('field')[1], st.src)
    if method == 'nest' then
      local sub = args[2] and eval(args[2], st)
      if not sub then return recv end
      local prefix = str_arg(args[1], st)
      return union(recv, nested(prefix or UNKNOWN, sub, prefix == nil))
    elseif method == 'merge' then
      return union(recv, args[1] and eval(args[1], st) or nil)
    elseif method == 'routes' then
      local mac = args[1] and routes_macro(args[1], st.src)
      if not mac then return recv end
      return union(recv or {}, eval_routes(mac, st))
    elseif method == 'route' then
      local hs = method_handlers(args[2], st, {})
      if #hs == 0 then return recv end
      local path = str_arg(args[1], st)
      local out = {}
      for _, h in ipairs(hs) do
        out[#out + 1] = {
          path = path or UNKNOWN,
          item = h.item,
          name = h.name,
          method = h.method,
          via = 'route',
          uncertain = path == nil,
        }
      end
      return union(recv or {}, out)
    end
    -- `.layer(..)`, `.with_state(..)`, `.split_for_parts()` keep the routes.
    return recv
  end

  local path = txt(f, st.src):gsub('::%s*%b<>', ''):gsub('%s+', '')
  local last2 = path:match('([%w_]+::[%w_]+)$')
  if last2 and CTORS[last2] then return {} end
  local value
  if f:type() == 'identifier' or f:type() == 'scoped_identifier' then
    local item = lookup(st.ix, path, st.ctx, is_router_fn)
    if item then value = eval_fn(st.ix, item) end
  end
  -- A wrapper such as `apply_headers(app)` hands its router argument back.
  for _, a in ipairs(args) do value = union(value, eval(a, st)) end
  return value
end

local function bind(pat, v, st)
  if not pat then return end
  local t = pat:type()
  if t == 'identifier' then
    st.env[txt(pat, st.src)] = v
  elseif t == 'tuple_pattern' then
    -- `let (router, api) = x.split_for_parts()` keeps the router first.
    bind(named(pat)[1], v, st)
  elseif t == 'mut_pattern' then
    local kids = named(pat)
    bind(kids[#kids], v, st)
  end
end

eval = function(node, st)
  if not node then return nil end
  local t = node:type()
  if t == 'call_expression' then
    return eval_call(node, st)
  elseif t == 'identifier' then
    return st.env[txt(node, st.src)]
  elseif t == 'block' then
    return eval_block(node, st)
  elseif t == 'if_expression' then
    -- Both branches count, so a route behind a condition is always listed.
    local alt = node:field('alternative')[1]
    return union(eval(node:field('consequence')[1], st), alt and eval(alt, st) or nil)
  elseif t == 'match_expression' then
    local out
    local body = node:field('body')[1]
    for _, arm in ipairs(body and named(body) or {}) do
      out = union(out, eval(arm:field('value')[1], st))
    end
    return out
  elseif t == 'return_expression' then
    st.returns = union(st.returns, eval(named(node)[1], st))
    return nil
  elseif t == 'tuple_expression' then
    for _, c in ipairs(named(node)) do
      local v = eval(c, st)
      if v then return v end
    end
    return nil
  elseif t == 'assignment_expression' then
    local left = node:field('left')[1]
    local v = eval(node:field('right')[1], st)
    if left and left:type() == 'identifier' then st.env[txt(left, st.src)] = v end
    return nil
  elseif LOOPS[t] then
    eval(node:field('body')[1], st)
    return nil
  elseif WRAP[t] then
    return eval(named(node)[1], st)
  end
  return nil
end

eval_block = function(node, st)
  local kids = named(node)
  local tail
  for i, c in ipairs(kids) do
    local t = c:type()
    if t == 'let_declaration' then
      bind(c:field('pattern')[1], eval(c:field('value')[1], st), st)
    elseif t == 'expression_statement' then
      local v = eval(c, st)
      if i == #kids and txt(c, st.src):sub(-1) ~= ';' then tail = v end
    elseif not (t:match('_item$') or t == 'use_declaration' or t == 'macro_definition') then
      local v = eval(c, st)
      if i == #kids then tail = v end
    end
  end
  return tail
end

eval_fn = function(ix, item)
  if item.value ~= nil then return item.value or nil end
  if item.busy then return {} end
  item.busy = true
  local st = { ix = ix, src = item.src, env = {}, ctx = item, returns = nil }
  local tail = eval_block(item.body, st)
  local value = union(tail, st.returns)
  -- Locals count too. `main` returns nothing, its router lives in a variable.
  local all = value
  for _, v in pairs(st.env) do all = union(all, v) end
  item.value, item.all, item.busy = value or false, all, nil
  return value
end

-- Assembly --------------------------------------------------------------------

-- Every caller sees a longer path than its callee, so the real URL is the one
-- no other candidate extends. Two survivors mean two mount points.
local function maximal(paths)
  local list = vim.tbl_keys(paths)
  table.sort(list)
  local out = {}
  for _, p in ipairs(list) do
    local np = p == '/' and '' or p
    local covered = false
    for _, q in ipairs(list) do
      local nq = q == '/' and '' or q
      if #nq > #np and (np == '' or nq:sub(- #np) == np) then covered = true end
    end
    if not covered then out[#out + 1] = p end
  end
  return out
end

local function build(tomls, files)
  local ix = index(tomls, files)
  local cands, order = {}, {}
  local function add(e, method)
    local id = e.item and (e.item.file .. ':' .. e.item.line) or ('?' .. (e.name or ''))
    local k = id .. '|' .. method
    if not cands[k] then
      cands[k] = { item = e.item, name = e.name, method = method, via = e.via, paths = {} }
      table.insert(order, k)
    end
    cands[k].paths[e.path] = true
    if e.uncertain then cands[k].uncertain = true end
  end

  for _, item in ipairs(ix.fns) do
    if item.routerish and not item.in_test then
      eval_fn(ix, item)
      for _, e in ipairs(item.all or {}) do
        if e.via == 'routes!' then
          for _, m in ipairs(e.item.handler.methods) do add(e, m) end
        elseif e.method then
          add(e, e.method)
        end
      end
    end
  end

  local routes = {}
  for _, k in ipairs(order) do
    local c = cands[k]
    local it = c.item
    table.insert(routes, {
      method = c.method,
      paths = maximal(c.paths),
      file = it and it.file,
      line = it and it.line,
      name = it and it.name or c.name,
      doc = it and it.doc,
      via = c.via,
      uncertain = c.uncertain,
    })
  end
  return routes
end

local function signature(files)
  local parts = {}
  for _, f in ipairs(files) do
    local st = vim.uv.fs_stat(f)
    if st then
      parts[#parts + 1] = ('%s %d.%d %d'):format(f, st.mtime.sec, st.mtime.nsec, st.size)
    end
  end
  return table.concat(parts, '\n')
end

local cache = {}

-- Routes mounted anywhere under `root`. Each is { method, paths, file, line,
-- name, doc, via, uncertain }. Rebuilt only when a Rust file changed on disk.
function M.routes(root)
  -- With no rust parser the picker still has the route comments to go by.
  local ok, loaded = pcall(vim.treesitter.language.add, 'rust')
  if not (ok and loaded) then return {} end
  local tomls = vim.fn.systemlist({ 'rg', '--files', '-g', 'Cargo.toml', root })
  if vim.v.shell_error ~= 0 or #tomls == 0 then return {} end
  local files = vim.fn.systemlist({ 'rg', '--files', '--type', 'rust', root })
  if vim.v.shell_error ~= 0 then return {} end
  -- rg walks in parallel, so its order changes from run to run.
  table.sort(tomls)
  table.sort(files)
  local sig = signature(tomls) .. '\n' .. signature(files)
  local hit = cache[root]
  if hit and hit.sig == sig then return hit.routes end
  local routes = build(tomls, files)
  cache[root] = { sig = sig, routes = routes }
  return routes
end

return M
