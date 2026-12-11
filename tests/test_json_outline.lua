-- Key tree of a JSON buffer from custom/json_outline.lua, which feeds the
-- <leader>o picker.
local H = require('tests.helpers')
local eq = MiniTest.expect.equality
local child = H.new_child()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function() child.setup({ treesitter = true }) end,
    post_once = child.stop,
  },
})

-- Rows of a buffer of `lines` as `lnum:col depth key | kind | text | path`.
local function outline(lines)
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  return child.lua([[
    return vim.tbl_map(function(it)
      return ('%d:%d %d %s | %s | %s | %s'):format(
        it.lnum, it.col, it.depth, it.key, it.kind, it.text, it.path)
    end, require('custom.json_outline').items(0))
  ]])
end

T['keys nest with their kind, value and path'] = function()
  eq(outline({
    '{',
    '  "name": "app",',
    '  "deps": { "vue": "^3" },',
    '  "servers": [',
    '    { "port": 80, "tls": false },',
    '    null',
    '  ]',
    '}',
  }), {
    '2:3 0 name | string | "app" | name',
    '3:3 0 deps | object | {1} | deps',
    '3:13 1 vue | string | "^3" | deps.vue',
    '4:3 0 servers | array | [2] | servers',
    '5:5 1 [0] | object | {2} | servers[0]',
    '5:7 2 port | number | 80 | servers[0].port',
    '5:19 2 tls | boolean | false | servers[0].tls',
    '6:5 1 [1] | null | null | servers[1]',
  })
end

T['comments are no members and shift no index'] = function()
  eq(outline({
    '{',
    '  // the list',
    '  "list": [ /* first */ 1, 2 ]',
    '}',
  }), {
    '3:3 0 list | array | [2] | list',
    '3:25 1 [0] | number | 1 | list[0]',
    '3:28 1 [1] | number | 2 | list[1]',
  })
end

T['several top-level values read as an array'] = function()
  eq(outline({ '{ "a": 1 }', '{ "a": 2 }' }), {
    '1:1 0 [0] | object | {1} | [0]',
    '1:3 1 a | number | 1 | [0].a',
    '2:1 0 [1] | object | {1} | [1]',
    '2:3 1 a | number | 2 | [1].a',
  })
  eq(outline({ '"just a string"' }), {})
end

T['an empty key keeps its place in the path and a long value is cut'] = function()
  local rows = outline({ '{ "": { "s": "' .. ('x'):rep(300) .. '" } }' })
  eq(rows, {
    '1:3 0  | object | {1} | ',
    '1:9 1 s | string | "' .. ('x'):rep(199) .. ' | .s',
  })
end

return T
