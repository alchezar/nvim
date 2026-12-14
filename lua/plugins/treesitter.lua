-- After first launch: `:TSInstall rust toml lua typescript tsx javascript json python`.

-- Preload injection-only parsers (no buffer has their ft, so FileType never fires).
-- Without this, opening a non-rust file first means sqlx::query! injections
-- silently fall back to @string.rust on the initial highlight pass.
for _, lang in ipairs({ 'sql', 'lua' }) do
  pcall(vim.treesitter.language.add, lang)
end

-- queries/rust/injections.scm calls #sql-like?, and a query with an unknown
-- predicate errors on every match, so it is registered before any buffer.
require('custom.sql_detect')

vim.api.nvim_create_autocmd('FileType', {
  callback = function(args)
    pcall(vim.treesitter.start, args.buf)
  end,
})

-- Captures under the cursor without a walk over the whole row (before 0.13).
require('config.utils').limit_captures_at_pos()

-- SQL parser misses `FOR UPDATE`/`FOR SHARE` inside sqlx::query!(); force-highlight via matchadd.
vim.api.nvim_create_autocmd('BufWinEnter', {
  pattern = '*.rs',
  callback = function()
    if vim.w.sqlx_for_match then return end
    vim.w.sqlx_for_match = vim.fn.matchadd('@keyword.sql',
      [[\v(\/\/.*)@<!<FOR\s+(NO\s+KEY\s+UPDATE|KEY\s+SHARE|UPDATE|SHARE)>]])
    -- `SELECT ... WHERE` without FROM (valid in Postgres) errors the sql grammar,
    -- so WHERE captures as @variable (white). \C keeps Rust's lowercase `where` intact.
    vim.fn.matchadd('@keyword.sql', [[\v\C(\/\/.*)@<!<WHERE>]])
    -- `$` sigil: metavariable nodes are atomic, so treesitter paints the whole
    -- `$name` one color (orange). Force just the `$` to teal so it matches the
    -- `$(...)` repetition sigil. Lookahead keeps `$` in strings/prices untouched.
    vim.fn.matchadd('@function.macro.rust', [==[\$\ze[A-Za-z_(]]==], 200)
  end,
})
