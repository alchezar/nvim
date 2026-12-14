-- Rustaceanvim auto-configures rust-analyzer.
vim.g.rustaceanvim = {
  server = {
    settings = {
      ['rust-analyzer'] = {
        checkOnSave = true,
        -- RUSTFLAGS surfaces redundant path prefixes; rustc's unused_qualifications is allow-by-default
        -- and check.extraArgs does not reach clippy through rustaceanvim.
        check = { command = 'clippy', extraEnv = { RUSTFLAGS = '-Wunused_qualifications' } },
        -- Own target dir: RA and the Makefile pass different RUSTFLAGS, so a shared one costs a rebuild on every switch.
        cargo = { allFeatures = true, targetDir = true, extraEnv = { CARGO_INCREMENTAL = '0' } },
        -- Default limit of 128 is eaten by dependency modules, hiding workspace types.
        workspace = { symbol = { search = { limit = 4096, scope = 'workspace', kind = 'only_types' } } },
        -- Suppress dim/underline on #[cfg]-gated branches. Newer rust-analyzer
        -- reports the code as `inactive_code`, older as `inactive-code`.
        diagnostics = { disabled = { 'inactive-code', 'inactive_code' } },
        -- Defaults of 5 truncate wider structs and enums to `/* ... */` in hover.
        hover = { show = { fields = 128, enumVariants = 128, traitAssocItems = 32 } },
        semanticHighlighting = {
          strings = { enable = false },
        },
        inlayHints = {
          chainingHints = { enable = false },
        },
        lens = {
          enable = true,
          references = { adt = { enable = true }, enumVariant = { enable = true }, method = { enable = true }, trait = { enable = true } },
        },
        -- Full, named-parameter signatures in completion docs (closer to hover).
        completion = {
          fullFunctionSignatures = { enable = true },
        },
      },
    },
  },
}

-- #[utoipa::path] & co. expand qualified paths but stamp them with our bare token's span,
-- so unused_qualifications fires on an identifier with no `::` - an unactionable false positive.
-- Keep only hits whose flagged text actually contains `::` (the segments rustc says to remove).
local function unused_qual_actionable(uri, d)
  local r = d.range
  local bufnr = vim.uri.to_buf(uri)
  vim.fn.bufload(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, r.start.line, r['end'].line + 1, false)
  if not lines[1] then return true end
  local seg = #lines == 1 and lines[1]:sub(r.start.character + 1, r['end'].character)
      or table.concat(lines, '\n')
  return seg:find('::', 1, true) ~= nil
end

local rust_publish = vim.lsp.handlers['textDocument/publishDiagnostics']
---@diagnostic disable-next-line: duplicate-set-field
vim.lsp.handlers['textDocument/publishDiagnostics'] = function(err, result, ctx)
  local client = vim.lsp.get_client_by_id(ctx.client_id)
  if client and client.name == 'rust-analyzer' and result and result.diagnostics then
    result.diagnostics = vim.tbl_filter(function(d)
      local code = type(d.code) == 'table' and d.code.value or d.code
      if code ~= 'unused_qualifications' then return true end
      return unused_qual_actionable(result.uri, d)
    end, result.diagnostics)
  end
  return rust_publish(err, result, ctx)
end

-- Default capabilities for all servers (cmp_nvim_lsp).
vim.lsp.config('*', {
  capabilities = require('cmp_nvim_lsp').default_capabilities(),
})

-- TS / JS / Vue: ts_ls owns <script> via @vue/typescript-plugin.
local ts_inlay_hints = {
  includeInlayParameterNameHints = 'all',
  includeInlayFunctionParameterTypeHints = true,
  includeInlayVariableTypeHints = true,
  includeInlayPropertyDeclarationTypeHints = true,
  includeInlayFunctionLikeReturnTypeHints = true,
  includeInlayEnumMemberValueHints = true,
}
vim.lsp.config('ts_ls', {
  init_options = {
    plugins = {
      {
        name = '@vue/typescript-plugin',
        location = '/opt/homebrew/lib/node_modules/@vue/typescript-plugin',
        languages = { 'javascript', 'typescript', 'vue' },
      },
    },
  },
  filetypes = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact', 'vue' },
  settings = {
    typescript = { inlayHints = ts_inlay_hints },
    javascript = { inlayHints = ts_inlay_hints },
  },
})
vim.lsp.enable('ts_ls')

-- Volar in hybrid mode: ts_ls -> TS, vue_ls -> template/style.
vim.lsp.config('vue_ls', {})
vim.lsp.enable('vue_ls')

-- ESLint: only attach when a config exists; otherwise the server spams diagnostic errors.
vim.lsp.config('eslint', {
  root_dir = function(bufnr, on_dir)
    local fname = vim.api.nvim_buf_get_name(bufnr)
    local root = vim.fs.root(fname, {
      '.eslintrc', '.eslintrc.js', '.eslintrc.cjs', '.eslintrc.mjs',
      '.eslintrc.json', '.eslintrc.yaml', '.eslintrc.yml',
      'eslint.config.js', 'eslint.config.cjs', 'eslint.config.mjs',
      'eslint.config.ts',
    })
    if root then on_dir(root) end
  end,
  settings = {
    useFlatConfig = true,
    experimental = { useFlatConfig = true },
    workingDirectories = { mode = 'auto' },
  },
})
vim.lsp.enable('eslint')

-- TOML via `taplo` CLI (brew install taplo).
vim.lsp.config('taplo', {
  settings = {
    evenBetterToml = {
      schema = { enabled = true, catalogs = { 'https://www.schemastore.org/api/json/catalog.json' } },
      formatter = { alignEntries = false, alignComments = true, reorderKeys = false },
    },
  },
})
vim.lsp.enable('taplo')

-- Python: basedpyright (types) + ruff (lint/imports).
-- Resolve interpreter: $VIRTUAL_ENV -> .venv/venv in root -> system.
local function find_project_python(root)
  local venv = os.getenv('VIRTUAL_ENV')
  if venv and vim.fn.executable(venv .. '/bin/python') == 1 then
    return venv .. '/bin/python'
  end
  if root then
    for _, name in ipairs({ '.venv', 'venv', '.virtualenv' }) do
      local py = root .. '/' .. name .. '/bin/python'
      if vim.fn.executable(py) == 1 then return py end
    end
  end
  return nil
end

vim.lsp.config('basedpyright', {
  -- Prefer Python project markers over outer .git; otherwise monorepos with nested venvs miss the venv.
  root_dir = function(bufnr, on_dir)
    local fname = vim.api.nvim_buf_get_name(bufnr)
    local root = vim.fs.root(fname, {
      'pyproject.toml', 'setup.py', 'setup.cfg',
      'pyrightconfig.json', 'Pipfile', '.venv', 'venv',
    }) or vim.fs.root(fname, { '.git' }) or vim.fn.getcwd()
    on_dir(root)
  end,
  settings = {
    basedpyright = {
      -- ruff owns import organization.
      disableOrganizeImports = true,
    },
    python = {
      analysis = {
        typeCheckingMode = 'basic',
        autoSearchPaths = true,
        useLibraryCodeForTypes = true,
        diagnosticMode = 'openFilesOnly',
        inlayHints = {
          variableTypes = true,
          functionReturnTypes = true,
          callArgumentNames = true,
          pytestParameters = true,
        },
      },
    },
  },
  before_init = function(params, config)
    local root = params.workspaceFolders
        and params.workspaceFolders[1]
        and vim.uri.to_fname(params.workspaceFolders[1].uri)
        or vim.fn.getcwd()
    local py = find_project_python(root)
    if py then
      local python = config.settings.python --[[@as table]]
      python.pythonPath = py
    end
  end,
})
vim.lsp.enable('basedpyright')

vim.lsp.config('ruff', {})
vim.lsp.enable('ruff')

vim.api.nvim_create_autocmd('LspAttach', {
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client then return end
    -- basedpyright owns hover; ruff's would shadow it.
    if client.name == 'ruff' then
      client.server_capabilities.hoverProvider = false
    end
    -- Hybrid Vue: ts_ls inlay hints use virtual-doc positions that don't map to .vue -> "Invalid 'col'".
    if vim.bo[args.buf].filetype == 'vue' and (client.name == 'ts_ls' or client.name == 'vue_ls') then
      client.server_capabilities.inlayHintProvider = false
    end
    -- Highlight other uses of the symbol under the cursor once it rests there.
    if client:supports_method('textDocument/documentHighlight', args.buf) then
      local group = vim.api.nvim_create_augroup('kinder_lsp_references_' .. args.buf, { clear = true })
      vim.api.nvim_create_autocmd({ 'CursorHold', 'CursorHoldI' }, {
        group = group,
        buffer = args.buf,
        -- Inside an injected SQL query the names come from treesitter, not the server.
        callback = function()
          if not require('custom.sql_references').highlight(args.buf) then
            vim.lsp.buf.document_highlight()
          end
        end,
      })
      -- Keep the marks while the cursor stays on the same word, else they blink.
      vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
        group = group,
        buffer = args.buf,
        callback = function()
          if not require('custom.lsp_reference_tint').under_cursor(args.buf) then
            vim.lsp.buf.clear_references()
          end
        end,
      })
    end
  end,
})

-- Drop the reference autocmds when the last client that answered them leaves.
vim.api.nvim_create_autocmd('LspDetach', {
  callback = function(args)
    local left = vim.tbl_filter(function(c)
      return c.id ~= args.data.client_id
    end, vim.lsp.get_clients({ bufnr = args.buf, method = 'textDocument/documentHighlight' }))
    if #left > 0 then return end
    pcall(vim.api.nvim_del_augroup_by_name, 'kinder_lsp_references_' .. args.buf)
    vim.lsp.buf.clear_references()
  end,
})

-- Lua via `lua-language-server` (brew install lua-language-server).
vim.lsp.config('lua_ls', {
  -- A .luarc.json in the project wins; on_init only fills runtime/library when absent.
  on_init = function(client)
    if client.workspace_folders then
      local path = client.workspace_folders[1].name
      if vim.uv.fs_stat(path .. '/.luarc.json') or vim.uv.fs_stat(path .. '/.luarc.jsonc') then
        return
      end
    end
    client.config.settings.Lua = vim.tbl_deep_extend('force', client.config.settings.Lua --[[@as table]], {
      runtime = { version = 'LuaJIT' },
      -- Pull in Neovim's API + plugin runtime so `vim`, vim.api, etc. resolve.
      workspace = {
        checkThirdParty = false,
        library = vim.api.nvim_get_runtime_file('', true),
      },
    })
  end,
  settings = {
    Lua = {
      diagnostics = {
        globals = { 'vim', 'bit' },
      },
      hint = { enable = true },
      telemetry = { enable = false },
    },
  },
})
vim.lsp.enable('lua_ls')

-- C / C++.
vim.lsp.config('clangd', {
  cmd = {
    'clangd',
    '--background-index',
    '--clang-tidy',
    '--header-insertion=iwyu',
    '--completion-style=detailed',
    '--function-arg-placeholders',
    '--fallback-style=llvm',
  },
})
vim.lsp.enable('clangd')

vim.lsp.codelens.enable(true)

-- Highlight separators in hover/float windows.
vim.api.nvim_create_autocmd('FileType', {
  pattern = 'markdown',
  callback = function()
    if vim.api.nvim_win_get_config(0).relative ~= '' then
      vim.fn.matchadd('FloatBorder', '^─\\+$')
      vim.fn.matchadd('Comment', '\\v(\\w+::)+')
    end
  end,
})

vim.diagnostic.config({
  virtual_text = true,
  signs = true,
  underline = true,
  update_in_insert = true,
  float = { border = 'rounded', source = true },
})

-- Pull diagnostics refresh only on didOpen/didChange, so an edit in one file leaves every other
-- buffer stale (rust-analyzer sets interFileDependencies). Re-pull on entry to keep them honest.
local pull_broken = false

local function warn_pull_broken(reason)
  pull_broken = true
  vim.schedule(function()
    vim.notify(
      ('BufEnter diagnostic pull is dead (%s).\nDiagnostics go stale again - use <leader>rb, and fix lua/plugins/lsp.lua.')
      :format(reason),
      vim.log.levels.ERROR
    )
  end)
end

-- Since 0.13 the pull lives in the private Diagnostics capability (0.12 had
-- vim.lsp.diagnostic._refresh). A nvim upgrade may rename or reshape it.
local function pull_diagnostics(buf)
  local ok, capability = pcall(require, 'vim.lsp._capability')
  local diagnostics = ok and type(capability.all) == 'table' and capability.all.diagnostics
  if not (diagnostics and type(diagnostics.active) == 'table' and type(diagnostics.refresh) == 'function') then
    return warn_pull_broken('vim.lsp._capability.all.diagnostics is gone')
  end
  local provider = diagnostics.active[buf]
  if not provider then return end
  if type(provider.client_state) ~= 'table' then
    return warn_pull_broken('diagnostics provider has no client_state')
  end
  for client_id, state in pairs(provider.client_state) do
    if state.pull_kind == 'document' then provider:refresh(client_id) end
  end
end

vim.api.nvim_create_autocmd('BufEnter', {
  callback = function(args)
    if pull_broken then return end
    if #vim.lsp.get_clients({ bufnr = args.buf, method = 'textDocument/diagnostic' }) == 0 then return end
    local ok, err = pcall(pull_diagnostics, args.buf)
    if not ok then warn_pull_broken(tostring(err)) end
  end,
})
