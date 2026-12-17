-- Editor settings shared by the game and by the sandboxed Neovim that replays keys.
-- Both call these, so the same keys do the same thing in both.

local M = {}

M.filetypes = {
  text = true, markdown = true, swift = true, typescript = true, javascript = true, lua = true,
  json = true, python = true, go = true, html = true, css = true, sh = true, yaml = true,
}

function M.filetype(ft)
  return M.filetypes[ft] and ft or 'text'
end

function M.editor()
  vim.o.swapfile = false
  vim.o.mouse = ''
  vim.o.clipboard = ''
  vim.o.timeout = true
  vim.o.timeoutlen = 1000
  vim.cmd('filetype plugin indent on')
end

-- Call after the buffer has its text. The filetype plugin runs first; the options
-- after it are the same for every filetype.
function M.buffer(buf, ft)
  vim.bo[buf].filetype = M.filetype(ft)
  vim.bo[buf].expandtab = true
  vim.bo[buf].shiftwidth = 4
  vim.bo[buf].softtabstop = 4
  vim.bo[buf].textwidth = 0
  vim.bo[buf].formatoptions = 'qj'
end

-- Replaces the buffer text and forgets the undo history, so `u` cannot go back past it.
function M.set_text(buf, lines)
  local ul = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = ul
end

-- Registers and the last search carry over between challenges in one Neovim; the
-- replay starts fresh, so the game clears them when a challenge loads.
function M.clear_registers()
  for _, r in ipairs(vim.split('abcdefghijklmnopqrstuvwxyz0123456789"-/', '')) do
    pcall(vim.fn.setreg, r, '')
  end
  vim.cmd('nohlsearch')
end

return M
