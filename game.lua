-- The only config the game's Neovim loads: `nvim --clean -u game.lua` (see bin/nvim-game).
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h')
vim.opt.rtp:prepend(root)
require('nvim-game').start({ root = root })
