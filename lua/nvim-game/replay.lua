-- Replays a key sequence in a separate headless Neovim and reports what it did.
-- Keys written by Claude only ever run here, under macOS sandbox-exec: no network,
-- no child processes, no writes outside a temp directory, no reads of the home folder.
-- The player's Neovim receives the result as text.

local uv = vim.uv

local M = {}

local SANDBOX = '/usr/bin/sandbox-exec'
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h')

M.limit_ms = 2000

function M.sandboxed()
  return vim.fn.executable(SANDBOX) == 1
end

local function real(path)
  return uv.fs_realpath(path) or path
end

local function profile(tmp)
  local lines = {
    '(version 1)',
    '(allow default)',
    '(deny network*)',
    '(deny process-fork)',
    '(deny file-write*)',
    ('(allow file-write* (subpath %q) (literal "/dev/null"))'):format(tmp),
    '(deny file-read* (subpath "/Users"))',
  }
  local home = vim.env.HOME and real(vim.env.HOME)
  if home and home ~= '/' then lines[#lines + 1] = ('(deny file-read* (subpath %q))'):format(home) end
  -- What the replay needs even when it lives under the home folder: this plugin's Lua
  -- and Neovim itself.
  local nvim = real(vim.v.progpath)
  for _, path in ipairs({ real(root) .. '/lua', real(vim.env.VIMRUNTIME), vim.fn.fnamemodify(nvim, ':h:h') }) do
    lines[#lines + 1] = ('(allow file-read* (subpath %q))'):format(path)
  end
  return lines
end

local ENDED = {
  i = 'the keys end in Insert mode (they need a final <Esc>)',
  R = 'the keys end in Replace mode (they need a final <Esc>)',
  c = 'the keys end on the command line (they need a final <CR>)',
  v = 'the keys end in Visual mode',
  V = 'the keys end in Visual mode',
  ['\22'] = 'the keys end in Visual mode',
  n = 'the keys end in the middle of a command',
}

local function parse(res, nonce, timed_out)
  if timed_out then return { ok = false, reason = ('the keys ran for more than %d seconds'):format(M.limit_ms / 1000) } end
  local line = ((res.stdout or '')):match('\n@@' .. nonce .. ' ([^\n]*)')
  local decoded, out = pcall(vim.json.decode, line or '', { luanil = { object = true, array = true } })
  if not line or not decoded or type(out) ~= 'table' then
    return { ok = false, reason = 'the keys quit or crashed Neovim' }
  end
  local frames = out.frames or {}
  local last = out.final or frames[#frames] or {}
  local r = {
    ok = false,
    keys = out.keys or {},
    count = #(out.keys or {}),
    frames = frames,
    lines = last.lines or {},
    cursor = last.cursor,
  }
  if not out.ok then
    r.reason = 'the keys caused an error: ' .. tostring(out.err)
  elseif out.too_big then
    r.reason = 'the buffer grew too large'
  elseif not out.final then
    local mode = (last.mode or 'n')
    r.reason = ENDED[mode] or ENDED[mode:sub(1, 1)] or 'the keys end in the middle of a command'
  elseif out.recording then
    r.reason = 'the keys end while a macro is still recording'
  elseif not out.same_buffer or out.windows ~= 1 then
    r.reason = 'the keys open another window or buffer'
  elseif out.errmsg and out.errmsg ~= '' then
    r.reason = 'the keys caused an error: ' .. out.errmsg
  else
    r.ok = true
    -- the last frame is the final state
    r.frames[r.count] = out.final
  end
  return r
end

-- spec: { start, cursor, filetype, keys }. opts.trusted: the keys were written for the
-- game (the built-in challenges), so they may run without a sandbox where there is none.
-- cb(result): { ok, reason, keys, count, frames, lines, cursor }.
function M.run(spec, opts, cb)
  opts = opts or {}
  local sandboxed = M.sandboxed()
  if not sandboxed and not opts.trusted then
    return vim.schedule(function()
      cb({ ok = false, reason = 'this system has no sandbox-exec, so keys from Claude are not run' })
    end)
  end

  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, 'p')
  tmp = real(tmp)
  local nonce = vim.fn.sha256(tostring(uv.hrtime()) .. tostring(math.random())):sub(1, 16)
  vim.fn.writefile({
    vim.json.encode({
      root = real(root),
      nonce = nonce,
      start = spec.start,
      cursor = spec.cursor or { 1, 0 },
      filetype = spec.filetype or 'text',
      keys = spec.keys,
    }),
  }, tmp .. '/spec.json')

  local cmd = { vim.v.progpath, '--clean', '--headless', '-l', real(root) .. '/lua/nvim-game/child.lua', tmp .. '/spec.json' }
  if sandboxed then
    vim.fn.writefile(profile(tmp), tmp .. '/profile.sb')
    cmd = vim.list_extend({ SANDBOX, '-f', tmp .. '/profile.sb' }, cmd)
  end

  local done, timed_out = false, false
  local started, proc = pcall(vim.system, cmd, {
    text = true,
    cwd = tmp,
    clear_env = true,
    env = {
      PATH = '/usr/bin:/bin',
      HOME = tmp,
      TMPDIR = tmp,
      XDG_CONFIG_HOME = tmp,
      XDG_DATA_HOME = tmp,
      XDG_STATE_HOME = tmp,
      XDG_CACHE_HOME = tmp,
      LANG = 'en_US.UTF-8',
      TERM = 'dumb',
    },
  }, vim.schedule_wrap(function(res)
    done = true
    vim.fn.delete(tmp, 'rf')
    cb(parse(res, nonce, timed_out))
  end))
  if not started then
    vim.fn.delete(tmp, 'rf')
    return vim.schedule(function()
      cb({ ok = false, reason = 'could not start Neovim for the replay: ' .. tostring(proc) })
    end)
  end
  vim.defer_fn(function()
    if not done then
      timed_out = true
      proc:kill(9)
    end
  end, M.limit_ms)
end

-- Replays `keys` on the challenge's start text and says whether they reach its target.
-- cb(result): the fields of M.run, plus `reached`.
function M.check(ch, keys, opts, cb)
  M.run({ start = ch.start, cursor = ch.cursor, filetype = ch.filetype, keys = keys }, opts, function(r)
    r.reached = r.ok and vim.deep_equal(r.lines, ch.target)
    if r.ok and not r.reached then r.reason = 'the keys do not produce the target' end
    cb(r)
  end)
end

return M
