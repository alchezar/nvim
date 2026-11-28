-- axum_router_tree.routes: full route paths read off the code that builds the
-- routers, across functions, modules and crates.
local H = require('tests.helpers')
local new_set, eq = MiniTest.new_set, MiniTest.expect.equality
local child = H.new_child()

local T = new_set({
  hooks = {
    pre_case = function() child.setup({ treesitter = true }) end,
    post_once = child.stop,
  },
})

-- Strings and lists of strings, flattened into one list of lines.
local function rs(...)
  local out = {}
  for _, part in ipairs({ ... }) do
    vim.list_extend(out, type(part) == 'table' and part or { part })
  end
  return out
end

local function handler(method, path, name)
  return { ('#[utoipa::path(%s, path = "%s")]'):format(method, path), ('async fn %s() {}'):format(name) }
end

-- A router fn mounting each `routes!(..)` group in `groups`.
local function router(groups)
  local chain = 'OpenApiRouter::new()'
  for _, g in ipairs(groups) do chain = chain .. ('.routes(routes!(%s))'):format(g) end
  return { 'pub fn router() -> OpenApiRouter {', '    ' .. chain, '}' }
end

local USERS = rs(handler('get', '/', 'list'), handler('post', '/', 'create'),
  handler('get', '/{id}', 'show'), router({ 'list, create', 'show' }))

-- A Cargo project holding `files` (path -> lines); returns its real path.
local function project(files)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  dir = assert(vim.uv.fs_realpath(dir))
  files['Cargo.toml'] = files['Cargo.toml'] or { '[package]', 'name = "app"' }
  for path, lines in pairs(files) do
    vim.fn.mkdir(vim.fs.dirname(dir .. '/' .. path), 'p')
    vim.fn.writefile(lines, dir .. '/' .. path)
  end
  return dir
end

-- Sorted `METHOD path handler` rows, with one more route field when asked.
local function routes(dir, extra)
  return child.lua([[
    local dir, extra = ...
    local out = {}
    for _, r in ipairs(require('custom.axum_router_tree').routes(dir)) do
      for _, p in ipairs(r.paths) do
        local row = ('%s %s %s'):format(r.method, p, r.name)
        if extra == 'file' then
          row = row .. ' ' .. vim.fs.basename(r.file)
        elseif extra then
          row = row .. ' ' .. tostring(r[extra])
        end
        out[#out + 1] = row
      end
    end
    table.sort(out)
    return out
  ]], { dir, extra or false })
end

local function nest_users(prefix)
  return rs('mod users;', 'pub fn router() -> OpenApiRouter {',
    ('    OpenApiRouter::new().nest(%s, users::router())'):format(prefix), '}')
end

T['a nested router puts its prefix before every handler path'] = function()
  local dir = project({ ['src/lib.rs'] = nest_users('"/users"'), ['src/users.rs'] = USERS })
  -- A handler at "/" takes the prefix as it is, with no trailing slash.
  eq(routes(dir), { 'GET /users list', 'GET /users/{id} show', 'POST /users create' })
end

T['a prefix added in main on a plain Router reaches the handlers'] = function()
  local dir = project({
    ['src/lib.rs'] = rs('pub const API_PREFIX: &str = "/api/v1";', nest_users('"/users"')),
    ['src/users.rs'] = USERS,
    ['src/main.rs'] = {
      '#[tokio::main]',
      'async fn main() {',
      '    let (api, _spec) = app::router().split_for_parts();',
      '    let mut app = Router::new().nest(app::API_PREFIX, api);',
      '    app = app.layer(trace());',
      '    serve(app).await;',
      '}',
    },
  })
  eq(routes(dir), { 'GET /api/v1/users list', 'GET /api/v1/users/{id} show', 'POST /api/v1/users create' })
end

T['merged and chained routers land under the same prefix'] = function()
  local dir = project({
    ['src/lib.rs'] = {
      'mod events;',
      'mod health;',
      'mod ideas;',
      'pub fn router() -> OpenApiRouter {',
      '    OpenApiRouter::new()',
      '        .nest("/events", events::router().merge(ideas::router()))',
      '        .merge(health::router())',
      '}',
    },
    ['src/events.rs'] = rs(handler('get', '/', 'list_events'), router({ 'list_events' })),
    ['src/ideas.rs'] = rs(handler('get', '/ideas', 'list_ideas'), router({ 'list_ideas' })),
    ['src/health.rs'] = rs(handler('get', '/health', 'health'), router({ 'health' })),
  })
  eq(routes(dir), { 'GET /events list_events', 'GET /events/ideas list_ideas', 'GET /health health' })
end

T['a router is found through use, pub use and #[path]'] = function()
  local dir = project({
    ['src/lib.rs'] = {
      'mod features;',
      '#[path = "auth.rs"]',
      'mod auth_routes;',
      'use crate::features::billing;',
      'pub fn router() -> OpenApiRouter {',
      '    OpenApiRouter::new()',
      '        .nest("/billing", billing::router())',
      '        .nest("/auth", auth_routes::router())',
      '}',
    },
    ['src/features/mod.rs'] = { 'pub mod billing;' },
    ['src/features/billing/mod.rs'] = { 'mod api;', 'pub use api::router;' },
    ['src/features/billing/api.rs'] = rs(handler('get', '/invoices', 'invoices'), router({ 'invoices' })),
    ['src/auth.rs'] = rs(handler('post', '/login', 'login'), router({ 'login' })),
  })
  eq(routes(dir), { 'GET /billing/invoices invoices', 'POST /auth/login login' })
end

T['same-named handlers stay with the router of their own module'] = function()
  local dir = project({
    ['src/lib.rs'] = {
      'mod orders;',
      'mod users;',
      'pub fn router() -> OpenApiRouter {',
      '    OpenApiRouter::new().nest("/orders", orders::router()).nest("/users", users::router())',
      '}',
    },
    ['src/orders.rs'] = rs(handler('get', '/', 'list'), router({ 'list' })),
    ['src/users.rs'] = rs(handler('get', '/', 'list'), router({ 'list' })),
  })
  eq(routes(dir, 'file'), { 'GET /orders list orders.rs', 'GET /users list users.rs' })
end

T['a handler imported from a sibling module is found by its path'] = function()
  local dir = project({
    ['src/lib.rs'] = { 'mod reports;' },
    ['src/reports/mod.rs'] = rs('mod handlers;', 'mod insights;', 'use self::insights as stats;',
      router({ 'handlers::summary', 'stats::run' })),
    ['src/reports/handlers.rs'] = handler('get', '/summary', 'summary'),
    ['src/reports/insights.rs'] = handler('post', '/run', 'run'),
  })
  eq(routes(dir, 'file'), { 'GET /summary summary handlers.rs', 'POST /run run insights.rs' })
end

T['a plain axum route needs no utoipa attr'] = function()
  local dir = project({
    ['src/lib.rs'] = {
      'async fn health() {}',
      'async fn show() {}',
      'async fn remove() {}',
      'pub fn router() -> Router {',
      '    let items = Router::new().route("/{id}", get(show).delete(remove));',
      '    Router::new().route("/health", routing::get(health)).nest("/items", items)',
      '}',
    },
  })
  eq(routes(dir), { 'DELETE /items/{id} remove', 'GET /health health', 'GET /items/{id} show' })
end

T['a prefix computed at runtime is left open and flagged'] = function()
  local dir = project({ ['src/lib.rs'] = nest_users('&prefix()'), ['src/users.rs'] = USERS })
  eq(routes(dir, 'uncertain'), { 'GET … list true', 'GET …/{id} show true', 'POST … create true' })
end

T['a wrapper fn and both branches of an if keep the routes'] = function()
  local dir = project({
    ['src/lib.rs'] = {
      'async fn ping() {}',
      'fn api() -> Router {',
      '    Router::new().route("/ping", get(ping))',
      '}',
      'fn secured(app: Router) -> Router {',
      '    app.layer(guard())',
      '}',
      'pub fn app(docs: bool) -> Router {',
      '    let router = Router::new().nest("/api", api());',
      '    let router = secured(router);',
      '    if docs {',
      '        router.merge(swagger())',
      '    } else {',
      '        router',
      '    }',
      '}',
    },
  })
  eq(routes(dir), { 'GET /api/ping ping' })
end

T['a router nested twice lists both mounts'] = function()
  local dir = project({
    ['src/lib.rs'] = {
      'mod users;',
      'pub fn router() -> OpenApiRouter {',
      '    OpenApiRouter::new().nest("/v1", users::router()).nest("/v2", users::router())',
      '}',
    },
    ['src/users.rs'] = rs(handler('get', '/users', 'list'), router({ 'list' })),
  })
  eq(routes(dir), { 'GET /v1/users list', 'GET /v2/users list' })
end

T['test code adds no mount point'] = function()
  local dir = project({
    ['src/lib.rs'] = rs(nest_users('"/users"'), {
      '#[cfg(test)]',
      'mod tests {',
      '    fn app() -> Router {',
      '        Router::new().nest("/under-test", super::router())',
      '    }',
      '}',
      '#[cfg(test)]',
      'mod support {',
      '    pub fn app() -> Router {',
      '        Router::new().nest("/support", super::router())',
      '    }',
      '}',
      '#[cfg(test)]',
      'mod fixtures;',
    }),
    ['src/fixtures/mod.rs'] = { 'mod server;' },
    ['src/fixtures/server.rs'] = {
      'pub fn app() -> Router {',
      '    Router::new().nest("/fixtures", crate::router())',
      '}',
    },
    ['src/users.rs'] = rs(handler('get', '/', 'list'), router({ 'list' })),
    ['tests/api.rs'] = { 'fn app() -> Router {', '    Router::new().nest("/integration", app::router())', '}' },
  })
  eq(routes(dir), { 'GET /users list' })
end

T['the utoipa attr is read in its longer forms'] = function()
  local dir = project({
    ['src/lib.rs'] = rs(
      { '#[utoipa::path(method(get, head), path = "/multi")]', 'async fn multi() {}' },
      { '#[utoipa::path(put, context_path = "/ctx", path = "/item")]', 'async fn scoped() {}' },
      {
        '#[utoipa::path(',
        '    post,',
        '    // path = "/old",',
        '    path = "/upload",',
        '    responses((status = 200, description = "see https://example.com")),',
        ')]',
        'pub(crate) async fn upload() {}',
      },
      router({ 'multi', 'scoped', 'upload' })),
  })
  eq(routes(dir), { 'GET /multi multi', 'HEAD /multi multi', 'POST /upload upload', 'PUT /ctx/item scoped' })
end

T['the summary is the first doc line above the attr'] = function()
  local dir = project({
    ['src/lib.rs'] = rs('// `GET /users`', '//', '/// Lists users.', '///', '/// Pages come sorted.',
      handler('get', '/users', 'list'), router({ 'list' })),
  })
  eq(routes(dir, 'doc'), { 'GET /users list Lists users.' })
end

T['a router from another workspace crate is found by crate name'] = function()
  local dir = project({
    ['Cargo.toml'] = { '[workspace]', 'members = ["crates/*"]' },
    ['crates/my-api/Cargo.toml'] = { '[package]', 'name = "my-api"' },
    ['crates/my-api/src/lib.rs'] = rs(handler('get', '/users', 'list'), router({ 'list' })),
    ['crates/server/Cargo.toml'] = { '[package]', 'name = "server"', '', '[[bin]]', 'name = "serve"' },
    ['crates/server/src/main.rs'] = {
      'fn main() {',
      '    let app = Router::new().nest("/api", my_api::router());',
      '    serve(app);',
      '}',
    },
  })
  eq(routes(dir), { 'GET /api/users list' })
end

T['the result is reused until a file changes'] = function()
  local dir = project({ ['src/lib.rs'] = nest_users('"/users"'), ['src/users.rs'] = USERS })
  eq(child.lua([[
    local dir = ...
    local tree = require('custom.axum_router_tree')
    local first, again = tree.routes(dir), tree.routes(dir)
    local lib = dir .. '/src/lib.rs'
    vim.fn.writefile(vim.tbl_map(function(l) return (l:gsub('"/users"', '"/people"')) end,
      vim.fn.readfile(lib)), lib)
    local after = tree.routes(dir)
    return { rawequal(first, again), rawequal(first, after), after[1].paths[1] }
  ]], { dir }), { true, false, '/people' })
end

T['outside a Cargo project there are no routes'] = function()
  local dir = project({ ['Cargo.toml'] = {}, ['src/lib.rs'] = nest_users('"/users"'), ['src/users.rs'] = USERS })
  vim.fn.delete(dir .. '/Cargo.toml')
  eq(routes(dir), {})
end

T['without the rust parser there are no routes'] = function()
  child.setup()
  local dir = project({ ['src/lib.rs'] = nest_users('"/users"'), ['src/users.rs'] = USERS })
  eq(routes(dir), {})
end

return T
