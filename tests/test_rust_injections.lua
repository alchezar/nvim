-- SQL (and redis Lua) injected into Rust strings by queries/rust,
-- checked by the captures that actually paint the first keyword.
local H = require('tests.helpers')
local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local child = H.new_child()

local T = new_set({
  hooks = {
    pre_case = function() child.setup({ treesitter = true }) end,
    post_once = child.stop,
  },
})

local function captures(lines, needle) return H.captures(child, 'rust', lines, needle) end

local function has(caps, prefix)
  for _, c in ipairs(caps) do
    if c:sub(1, #prefix) == prefix then return true end
  end
  return false
end

T['SQL keyword'] = new_set({
  parametrize = {
    { 'sqlx macro',           { 'let r = sqlx::query!("SELECT id FROM users");' } },
    -- Before ca41487, a multi-line plain string got no SQL region at all.
    { 'multi-line string',    { 'let r = sqlx::query!("', '    SELECT id FROM users', '");' } },
    { 'raw string',           { 'let r = sqlx::query!(r#"SELECT id FROM users"#);' } },
    { 'bare macro',           { 'let r = query_as!(User, "SELECT id FROM users");' } },
    { 'function form',        { 'let n = sqlx::query_scalar::<_, i64>("SELECT count(*) FROM users");' } },
    { 'QueryBuilder',         { 'let mut qb = QueryBuilder::new("SELECT id FROM users");' } },
    { 'tagged format!',       { 'let q = format!(/* language=sql */ "SELECT id FROM {t}");' } },
    -- 3a67ee0. A `\` continuation split the string, losing words.
    { 'tagged binding',       { '// language=sql', 'let q = "SELECT id \\', '    FROM users";' },       'FROM' },
    { 'tagged call argument', { 'qb.push(/* language=sql */ "SELECT id FROM users");' } },
    -- The tagged string is the receiver of a method call, not the argument.
    { 'tagged receiver', { 'sqlx::raw_sql(AssertSqlSafe(', '    //language=sql',
      '    r"SELECT id FROM users"', '    .to_string(),', '));' } },
    { 'tagged plain receiver', { 'qb.push(/* language=sql */ "SELECT id FROM users".to_owned());' } },
    { 'tagged let receiver',   { '// language=sql', 'let q = r"SELECT id FROM users".to_string();' } },
    { 'wrapped let receiver',  { 'let q =', '    // language=sql', '    "SELECT id FROM users".to_string();' } },
    -- The tag right above a string the binding, call and macro forms do not
    -- reach: the value of a block or a match arm, a tuple element.
    { 'tagged block value', { 'let q = match m {', '    A => {', '        // language=sql',
      '        r"SELECT id FROM users"', '    }', '};' } },
    { 'tagged match arm', { 'let q = match m {', '    A =>', '        // language=sql',
      '        "SELECT id FROM users",', '};' } },
    { 'tagged tuple element', { 'let c = [(', '    "case",', '    // language=sql',
      '    r"SELECT id FROM users",', ')];' } },
    { 'tagged nested macro', { 'let c = vec![(', '    "case",', '    // language=sql',
      '    r"SELECT id FROM users",', ')];' } },
    -- Untagged strings read as SQL by custom/sql_detect.
    { 'untagged binding',  { 'let q = "SELECT id FROM users";' } },
    { 'untagged receiver', { 'qb.push(r"SELECT id FROM users".to_string());' } },
    { 'untagged block value', { 'let q = match m {', '    A => {', '        r"UPDATE days SET x = 1"',
      '    }', '};' }, 'UPDATE' },
    { 'untagged tuple element', { 'let c = [(', '    "case",', '    r"DELETE FROM days",', ')];' },
      'DELETE' },
    { 'untagged in format!',            { 'let q = format!(r"SELECT id FROM {t}");' } },
    { 'comment before the statement', { 'let q = r"', '    -- the oldest first',
      '    SELECT id FROM users', '";' } },
    { 'placeholder as the second sign', { 'let q = r"SELECT $1::date";' } },
    -- Fragments a query builder pushes, and a subquery in brackets. The sql
    -- grammar cannot parse a leading FROM or UNION, tag or no tag, so a word
    -- after it is checked.
    { 'fragment opening with FROM', { 'qb.push(r"', '    FROM users u', '    JOIN teams t ON t.id = u.team_id',
      '");' }, 'JOIN' },
    { 'fragment opening with UNION', { 'qb.push(r"', '    UNION ALL', '    SELECT id FROM users', '");' },
      'SELECT' },
    { 'subquery in brackets', { 'const N: &str = r"(SELECT COUNT(*) FROM days d)";' } },
    -- Text that does not read as SQL takes an SQL spot or the tag.
    { 'lowercase sqlx macro', { 'let r = sqlx::query!("select id from users");' },    'select' },
    { 'lowercase sqlx function', { 'let n = sqlx::query_scalar("select count(*) from users");' },
      'select' },
    { 'tagged lowercase binding', { '// language=sql', 'let q = "select id from users";' }, 'select' },
    { 'tagged lowercase tuple element', { 'let c = [(', '    "case",', '    // language=sql',
      '    r"select id from users",', ')];' }, 'select' },
    { 'tagged lowercase argument', { 'qb.push(/* language=sql */ "select id from users");' },
      'select' },
  },
})

T['SQL keyword']['is highlighted as SQL'] = function(_, lines, needle)
  local caps = captures(lines, needle or 'SELECT')
  eq({ sql = has(caps, 'sql:keyword'), caps = caps }, { sql = true, caps = caps })
end

T['plain Rust string stays Rust'] = new_set({
  parametrize = {
    { 'keyword alone in a macro',  { 'println!("SELECT {}", id);' } },
    { 'capitalized label',         { 'let t = "Update Trip";' },                                   'Update' },
    { 'HTTP method',               { 'let m = "DELETE";' },                                        'DELETE' },
    { 'message in a macro',        { 'assert!(ok, "UPDATE must not overwrite pending_delete");' }, 'UPDATE' },
    { 'lowercase untagged',        { 'let q = "select id from users";' },                          'select' },
    { 'keyword alone in brackets', { 'let t = "(FROM)";' },                                        'FROM' },
  },
})

T['plain Rust string stays Rust']['has no SQL'] = function(_, lines, needle)
  eq(has(captures(lines, needle or 'SELECT'), 'sql:'), false)
end

-- Two patterns matching one string would make nvim parse and paint it twice.
T['each SQL string is injected once'] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, {
    'fn f() {',
    '    sqlx::query!("SELECT 1 FROM a");',
    '    sqlx::query_scalar(r"SELECT 2 FROM b");',
    '    QueryBuilder::new("SELECT 3 FROM c");',
    '    let q = format!(r"SELECT 4 FROM {t}");',
    '    // language=sql',
    '    let q = r"SELECT 5 FROM e";',
    '    qb.push(/* language=sql */ "SELECT 6 FROM f");',
    '    let x = match m { A => r"SELECT 7 FROM g" };',
    '    let y = vec![(/* language=sql */ r"SELECT 8 FROM h")];',
    '}',
  })
  child.cmd('noautocmd setlocal filetype=rust')
  eq(child.lua([[
    vim.treesitter.start(0, 'rust')
    local parser = vim.treesitter.get_parser(0)
    parser:parse(true)
    local n = 0
    parser:for_each_tree(function(_, ltree)
      if ltree:lang() == 'sql' then n = n + 1 end
    end)
    return n
  ]]), 8)
end

T['redis Script body is Lua'] = function()
  local caps = captures({ [[let s = redis::Script::new(r"return redis.call('GET', KEYS[1])");]] }, 'return')
  eq({ lua = has(caps, 'lua:keyword'), caps = caps }, { lua = true, caps = caps })
end

return T
