-- nvim-game: challenges inside real Neovim, with Claude as co-editor.
-- Started by bin/nvim-game through game.lua. See README.md.

local M = {}

-- opts: { root = repo folder, data = where progress is saved }
function M.start(opts)
  opts = opts or {}
  if vim.fn.has('nvim-0.12') ~= 1 then
    vim.api.nvim_echo({ { 'nvim-game needs Neovim 0.12 or later.', 'ErrorMsg' } }, true, {})
    return
  end
  local root = opts.root or vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h')

  local env = require('nvim-game.env')
  local store = require('nvim-game.store')
  local ui = require('nvim-game.ui')
  local engine = require('nvim-game.engine')

  env.editor()
  store.setup(opts.data or vim.env.NVIM_GAME_DATA or (root .. '/data'))
  ui.setup()

  -- game keys: <Space> and a letter, in Normal mode. They never count as keys.
  for _, k in ipairs(engine.game_keys) do
    vim.keymap.set('n', '<Space>' .. k[1], function() engine.command(k[2]) end, { desc = 'nvim-game: ' .. k[2] })
  end
  vim.api.nvim_create_user_command('Game', function(a)
    local name, rest = a.args:match('^(%S*)%s*(.*)$')
    engine.command(name, rest, true)
  end, {
    nargs = '*',
    complete = function() return vim.tbl_map(function(k) return k[2] end, engine.game_keys) end,
    desc = 'nvim-game: hint, watch, ask, again, next, prev, map, new, quit',
  })
  vim.api.nvim_create_user_command('Challenge', function(a)
    engine.command('new', a.args, true)
  end, { nargs = '*', desc = 'nvim-game: a new challenge from Claude: [easier|harder] [theme]' })

  -- bin/nvim-game made a private folder for the socket and handed it over. On the way out
  -- the socket goes, then the folder; rmdir only takes an empty folder, so nothing else can
  -- be lost here.
  local run_dir, sock = vim.env.NVIM_GAME_RUN_DIR, vim.env.NVIM_GAME_SOCKET
  if run_dir and run_dir ~= '' then
    vim.api.nvim_create_autocmd('VimLeave', {
      callback = function()
        if sock and sock ~= '' then
          pcall(vim.fn.serverstop, sock)
          pcall(vim.uv.fs_unlink, sock)
        end
        pcall(vim.uv.fs_rmdir, run_dir)
      end,
    })
  end

  -- :q in one of the game's own windows leaves the game, not only that window. Other windows
  -- (help, the command-line window) close as usual. The quit is asked for once, and never
  -- while Neovim is already leaving: QuitPre also fires for :qa, <Space>q and the :qa! asked
  -- for here, and a quit started from inside a quit loops instead of ending.
  local leaving = false
  vim.api.nvim_create_autocmd('QuitPre', {
    callback = function()
      if not ui.is_game_window(vim.api.nvim_get_current_win()) then return end
      -- nothing here is a file, so nothing can be unsaved
      if ui.buf.work and vim.api.nvim_buf_is_valid(ui.buf.work) then vim.bo[ui.buf.work].modified = false end
      if leaving or vim.v.exiting ~= vim.NIL then return end
      leaving = true
      vim.schedule(function()
        if vim.v.exiting == vim.NIL then pcall(vim.cmd, 'qa!') end
        leaving = false
      end)
    end,
  })

  engine.start()
end

-- For a second client on the socket, e.g.
--   nvim --server "$NVIM_GAME_SOCKET" --remote-expr 'luaeval("require([[nvim-game]]).state_json()")'
function M.state()
  return require('nvim-game.engine').state()
end

function M.state_json()
  return vim.json.encode(M.state())
end

function M.offer(challenge)
  return require('nvim-game.engine').offer(challenge)
end

function M.say(text, at)
  return require('nvim-game.engine').say(text, at)
end

return M
