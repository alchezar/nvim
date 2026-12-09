-- Makefile outline from custom/make_outline.lua, which feeds the <leader>o
-- picker: targets, their help text, the targets they call, banner sections.
local H = require('tests.helpers')
local eq = MiniTest.expect.equality
local child = H.new_child()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function() child.setup() end,
    post_once = child.stop,
  },
})

-- Outline of a buffer of `lines`: sections as `lnum # title`, targets as
-- `lnum indent name | desc | calls`.
local function outline(lines)
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  return child.lua([[
    return vim.tbl_map(function(it)
      if it.kind == 'section' then return ('%d # %s'):format(it.lnum, it.text) end
      return ('%d %d %s | %s | %s'):format(it.lnum, it.indent, it.name, it.desc, table.concat(it.calls, ' '))
    end, require('custom.make_outline').items(0))
  ]])
end

T['a target reads its help text after ## or from the comment above'] = function()
  eq(outline({
    'build: ## Build it',
    '\tcargo build',
    '# Run the tests',
    '# on all features',
    'test:',
    '\tcargo test',
    '# Detached by a blank line',
    '',
    'clean:',
  }), {
    '1 0 build | Build it | ',
    '5 0 test | Run the tests on all features | ',
    '9 0 clean |  | ',
  })
end

T['prerequisites and recursive make calls are the targets called'] = function()
  eq(outline({
    'ci: fmt lint | out ## CI',
    'one: ## One test',
    '\t@$(MAKE) test ARGS="$(filter-out $@,$(MAKECMDGOALS))"',
    'two:',
    '\tcd x && make -s lint ;  echo "make fmt"',
    '\t${MAKE} -C sub build',
    'inline: ; $(MAKE) fmt',
  }), {
    '1 0 ci | CI | fmt lint out',
    '2 0 one | One test | test',
    '4 0 two |  | lint',
    '7 0 inline |  | fmt',
  })
end

T['variables, special targets and the catch-all are no targets'] = function()
  eq(outline({
    'SHELL := /bin/bash',
    'PREFIX ?= $(HOME)/x',
    'A = b:c',
    'export PATH := $(PATH):/bin',
    '.PHONY: run',
    'run: VERBOSE = 1',
    'run: $(addprefix x, a b)',
    '%:',
    '\t@:',
    '%.o: %.c',
  }), { '7 0 run |  | $(addprefix x, a b)', '10 0 %.o |  | %.c' })
end

T['a recipe and a define body define no targets'] = function()
  eq(outline({
    'help:',
    '\t@echo "usage: make x"',
    'ifeq ($(CI),1)',
    '\t@echo ci: on',
    'endif',
    'define TEMPLATE',
    'gen: src',
    'endef',
    'last: \\',
    '  a \\',
    '  b',
  }), { '1 0 help |  | ', '9 0 last |  | a b' })
end

T['banner comments group the targets under them'] = function()
  eq(outline({
    'all: build',
    '# Build ----------',
    'build:',
    '##@ Testing',
    'test:',
    '# ==============',
    '# Release',
    '# ==============',
    'release:',
  }), {
    '1 0 all |  | build',
    '2 # Build',
    '3 1 build |  | ',
    '4 # Testing',
    '5 1 test |  | ',
    '7 # Release',
    '9 1 release |  | ',
  })
end

T['a call leads to the first rule line naming its target'] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { 'a b: c', 'b: d', '.PHONY: c', 'c:' })
  eq(child.lua([[
    local outline = require('custom.make_outline')
    local defs = outline.definitions(outline.items(0))
    return { defs.a.lnum, defs.b.lnum, defs.c.lnum, defs.d == nil, defs['.PHONY'] == nil }
  ]]), { 1, 1, 4, true, true })
end

return T
