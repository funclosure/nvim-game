-- Test helper: starts the real game in a headless Neovim and plays it from outside,
-- over its socket, the way a second client would.

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')

local H = { root = root, failed = 0, passed = 0 }

function H.ok(cond, name, detail)
  if cond then
    H.passed = H.passed + 1
  else
    H.failed = H.failed + 1
  end
  print(('%s %s%s'):format(cond and 'ok  ' or 'FAIL', name, (not cond and detail) and ('\n       ' .. tostring(detail)) or ''))
  return cond
end

function H.eq(got, want, name)
  return H.ok(vim.deep_equal(got, want), name, ('got %s, want %s'):format(vim.inspect(got), vim.inspect(want)))
end

function H.has(text, part, name)
  return H.ok(type(text) == 'string' and text:find(part, 1, true) ~= nil, name, ('%q is not in %s'):format(part, vim.inspect(text)))
end

function H.section(name)
  print('\n' .. name)
end

local Game = {}
Game.__index = Game

-- opts.dir: reuse a folder from an earlier run (same progress). opts.env: extra environment.
function H.start(opts)
  opts = opts or {}
  local dir = opts.dir or vim.fn.tempname()
  vim.fn.mkdir(dir .. '/fake/replies', 'p')
  local sock = dir .. '/nvim.sock'
  vim.fn.delete(sock)
  local env = vim.tbl_extend('force', {
    NVIM_GAME_DATA = dir .. '/data',
    GAME_SPEED = '0',
    GAME_CLAUDE_CMD = root .. '/test/fake-claude',
    FAKE_CLAUDE_DIR = dir .. '/fake',
  }, opts.env or {})
  local self = setmetatable({ dir = dir, exited = false }, Game)
  -- --embed ties the game to this test: its standard input is our channel, and when that
  -- closes (the test is killed, say) the game ends too instead of running on with no owner.
  -- The tests still play over the socket, as a second program would.
  self.job = vim.fn.jobstart({ vim.v.progpath, '--clean', '--embed', '--headless', '--listen', sock, '-u', root .. '/game.lua' }, {
    env = env,
    rpc = true,
    on_exit = function() self.exited = true end,
  })
  assert(vim.wait(5000, function() return vim.uv.fs_stat(sock) ~= nil end, 20), 'the game did not open its socket')
  self.chan = vim.fn.sockconnect('pipe', sock, { rpc = true })
  self:wait(function(s) return s.phase == 'play' end, 'the first challenge to be ready')
  return self
end

function Game:lua(code, ...)
  return vim.rpcrequest(self.chan, 'nvim_exec_lua', code, { ... })
end

function Game:state()
  return self:lua('return require("nvim-game").state()')
end

-- Waits until cond(state) holds. Returns the state.
function Game:wait(cond, what, ms)
  local state
  local ok = vim.wait(ms or 5000, function()
    state = self:state()
    return cond(state)
  end, 20)
  if not ok then
    H.ok(false, 'waiting for ' .. (what or 'a condition'), vim.inspect({ phase = state.phase, count = state.count, work = state.work, messages = state.messages, busy = state.busy }))
  end
  return state
end

-- Types keys as the player would, then waits for Neovim to have taken them.
function Game:type(keys)
  vim.rpcrequest(self.chan, 'nvim_input', keys)
  vim.wait(60)
  return self:state()
end

-- Types keys without reading the state afterwards (for keys that end the game).
function Game:send(keys)
  vim.rpcnotify(self.chan, 'nvim_input', keys)
end

-- The next reply the fake claude gives.
function Game:reply(value)
  self.replies = (self.replies or 0) + 1
  local text = type(value) == 'string' and value or vim.json.encode(value)
  vim.fn.writefile({ text }, ('%s/fake/replies/%04d'):format(self.dir, self.replies))
end

-- What the game sent to claude, call by call (arguments and stdin).
function Game:calls()
  local out = {}
  if not vim.uv.fs_stat(self.dir .. '/fake/calls') then return out end
  local names = vim.fn.readdir(self.dir .. '/fake/calls')
  table.sort(names, function(a, b) return tonumber(a) < tonumber(b) end)
  for _, name in ipairs(names) do
    out[#out + 1] = table.concat(vim.fn.readfile(self.dir .. '/fake/calls/' .. name), '\n')
  end
  return out
end

function Game:last_message()
  local s = self:state()
  return s.messages[#s.messages] or {}
end

function Game:json(name)
  local path = self.dir .. '/data/' .. name
  if not vim.uv.fs_stat(path) then return nil end
  return vim.json.decode(table.concat(vim.fn.readfile(path), '\n'))
end

function Game:stop()
  if not self.exited then
    pcall(vim.fn.chanclose, self.chan)
    vim.fn.jobstop(self.job)
    vim.wait(2000, function() return self.exited end, 20)
  end
end

-- The game as a player starts it: bin/nvim-game in a real terminal (a pty), with a screen.
-- The games above have no screen, so they cannot show what only a screen does, such as
-- Neovim stopping at a "Press ENTER" prompt on the way out.
local Term = {}
Term.__index = Term

function H.terminal(opts)
  opts = opts or {}
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local self = setmetatable({ dir = dir, exited = false, out = {} }, Term)
  self.job = vim.fn.jobstart({ root .. '/bin/nvim-game' }, {
    pty = true,
    width = opts.width or 100,
    height = opts.height or 30,
    env = vim.tbl_extend('force', { TERM = 'xterm-256color', NVIM_GAME_DATA = dir .. '/data', GAME_SPEED = '0', GAME_COACH = 'off' }, opts.env or {}),
    on_stdout = function(job, data)
      local text = table.concat(data, '\n')
      self.out[#self.out + 1] = text
      -- answer as a terminal would when Neovim asks if anyone is there (device status and
      -- device attributes); with no answer it complains in a long message a second later
      if text:find('\27[5n', 1, true) then pcall(vim.fn.chansend, job, '\27[0n') end
      if text:find('\27[c', 1, true) then pcall(vim.fn.chansend, job, '\27[?1;2c') end
    end,
    on_exit = function() self.exited = true end,
  })
  -- the launcher becomes the Neovim that draws the screen; the game itself is its child
  self.pid = vim.fn.jobpid(self.job)
  assert(vim.wait(5000, function()
    self.sock = vim.fn.system({ 'ps', '-o', 'command=', '-p', tostring(self.pid) }):match('%-%-listen (%S+)')
    self.game = vim.api.nvim_get_proc_children(self.pid)[1]
    return self.sock ~= nil and self.game ~= nil and self:screen():find('par %d') ~= nil
  end, 20), 'the game did not come up in its terminal')
  self.run_dir = vim.fs.dirname(self.sock)
  return self
end

-- Everything the game has written to its terminal so far, escape codes and all.
function Term:screen()
  return table.concat(self.out)
end

function Term:type(keys)
  vim.fn.chansend(self.job, keys)
end

-- True when the terminal's program has ended, the game behind it too, and its folder is gone.
function Term:gone(ms)
  return vim.wait(ms or 3000, function()
    return self.exited and vim.uv.kill(self.game, 0) ~= 0 and vim.uv.fs_stat(self.run_dir) == nil
  end, 20)
end

function Term:stop()
  if not self.exited then vim.fn.jobstop(self.job) end
  vim.wait(2000, function() return self.exited end, 20)
  if vim.uv.kill(self.game, 0) == 0 then vim.uv.kill(self.game, 'sigkill') end
end

function H.finish()
  print(('\n%d passed, %d failed'):format(H.passed, H.failed))
  vim.cmd(H.failed == 0 and 'qa!' or 'cq')
end

return H
