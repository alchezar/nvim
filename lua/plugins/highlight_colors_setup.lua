-- Render color literals as a colored background swatch.
require('nvim-highlight-colors').setup({
  render = 'background',
  -- It copies the whole line for every color it finds, so a big file hangs.
  exclude_buffer = require('config.utils').is_big_buffer,
})
