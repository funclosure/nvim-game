-- Runs inside the separate, sandboxed Neovim (see replay.lua), never in the player's.
-- Replays a key sequence on a start text and reports the buffer, cursor and mode
-- after every key.
--   nvim --clean --headless -l child.lua <spec.json>

local spec = vim.json.decode(table.concat(vim.fn.readfile(arg[1]), '\n'))
-- Plain package.path, not 'runtimepath': the sandbox lets this process read the
-- plugin's lua/ folder but not the folder above it, which a runtimepath search lists.
package.path = spec.root .. '/lua/?.lua;' .. package.path
local env = require('nvim-game.env')
local keys = require('nvim-game.keys')

local SENTINEL = '<F36>'
local MAX_LINES, MAX_COLS = 60, 400

env.editor()
local buf = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(buf, 0, -1, false, spec.start)
env.buffer(buf, spec.filetype)
env.set_text(buf, spec.start)
vim.api.nvim_win_set_cursor(0, spec.cursor)

local typed, frames, too_big, final = {}, {}, false, nil

local function snapshot()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, MAX_LINES + 1, false)
  if #lines > MAX_LINES then
    too_big = true
    lines[#lines] = nil
  end
  for i, line in ipairs(lines) do
    if #line > MAX_COLS then
      too_big = true
      lines[i] = line:sub(1, MAX_COLS)
    end
  end
  return { lines = lines, cursor = vim.api.nvim_win_get_cursor(0), mode = vim.api.nvim_get_mode().mode }
end

-- The sentinel is typed after the keys. It is mapped in Normal mode only, so it fires
-- only if the keys left Neovim ready for a new command: not in Insert or Visual mode,
-- not on the command line, not halfway through a command.
vim.keymap.set('n', SENTINEL, function()
  final = snapshot()
end)

-- Called before each key is processed, so the state seen here is the state after the
-- previous key.
vim.on_key(function(_, t)
  if not t or t == '' then return end
  for _, key in ipairs(keys.tokens(t)) do
    if #typed > 0 and not frames[#typed] then frames[#typed] = snapshot() end
    if key ~= SENTINEL then typed[#typed + 1] = key end
  end
end)

vim.v.errmsg = ''
local ok, err = pcall(vim.api.nvim_feedkeys, keys.raw(spec.keys) .. keys.raw(SENTINEL), 'tx', false)

local out = {
  ok = ok,
  err = not ok and tostring(err) or nil,
  keys = typed,
  frames = frames,
  final = final,
  errmsg = vim.v.errmsg,
  too_big = too_big,
  recording = vim.fn.reg_recording() ~= '',
  same_buffer = vim.api.nvim_get_current_buf() == buf,
  windows = #vim.api.nvim_list_wins(),
}
io.stdout:write('\n@@' .. spec.nonce .. ' ' .. vim.json.encode(out) .. '\n')
io.stdout:flush()
vim.cmd('qa!')
