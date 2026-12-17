-- Replays every built-in challenge in the sandboxed Neovim: the reference keys must
-- turn the start text into the target, and par must be their key count.
-- Also checks that the replay refuses what it should.
--   nvim --clean --headless -l test/levels.lua

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)
local levels = require('nvim-game.levels')
local replay = require('nvim-game.replay')
local keys = require('nvim-game.keys')

local failed = 0
local function report(ok, name, detail)
  if not ok then failed = failed + 1 end
  print(('%s %s%s'):format(ok and 'ok  ' or 'FAIL', name, detail and ('  ' .. detail) or ''))
end

local function run(spec, opts)
  local result
  replay.run(spec, opts, function(r) result = r end)
  vim.wait(10000, function() return result ~= nil end, 10)
  return result or { ok = false, reason = 'no result' }
end

print(('sandbox: %s'):format(replay.sandboxed() and 'sandbox-exec' or 'none'))

local seen = {}
for i, ch in ipairs(levels.list) do
  local r = run({ start = ch.start, cursor = ch.cursor, filetype = ch.filetype, keys = ch.keys }, { trusted = true })
  local ok = r.ok and vim.deep_equal(r.lines, ch.target) and r.count == ch.par and #r.frames == r.count
  report(ok, ('%2d %-20s'):format(i, ch.id), ('par %2d  %s%s'):format(ch.par, ch.keys, ok and '' or ('  -> ' .. (r.reason or vim.inspect(r.lines)))))
  report(not seen[ch.id], '   unique id ' .. ch.id)
  seen[ch.id] = true
  for _, id in ipairs(ch.teaches) do
    report(keys.explain[id] ~= nil, '   explains ' .. id)
  end
  report(not vim.deep_equal(ch.start, ch.target), '   target differs from start')
end

-- Things the replay must refuse.
local base = { start = { 'one two three' }, cursor = { 1, 0 }, filetype = 'text' }
local function refuses(name, k, want)
  local r = run(vim.tbl_extend('force', base, { keys = k }))
  report(not r.ok and (r.reason or ''):find(want, 1, true) ~= nil, 'refuses ' .. name, r.reason or 'accepted')
end
refuses('keys that end in Insert mode', 'ihello', 'Insert mode')
refuses('keys that end on the command line', ':s/one/1/', 'command line')
refuses('keys that end mid-command', 'df', 'middle of a command')
refuses('keys that end with a pending operator', 'wd', 'middle of a command')
refuses('keys that end in Visual mode', 'vw', 'Visual mode')
refuses('keys that end while recording', 'qqx', 'recording')
refuses('keys that cause an error', ':s/nothere/x/<CR>', 'error')
refuses('keys that quit', ':q!<CR>', 'quit')
refuses('keys that never finish', 'qqxu@qq@q', 'seconds')
refuses('keys that open a window', ':new<CR>', 'window')

-- The sandbox must stop keys from reaching outside. Each probe is run twice: without
-- the sandbox it must get through (so the probe is a real one), with it it must not.
if replay.sandboxed() then
  local probe = vim.fn.tempname() .. '-nvim-game-probe'
  local secret = root .. '/README.md' -- a file under the home folder, outside lua/
  local probes = {
    { 'a shell command', ':!touch ' .. probe .. '<CR>' },
    { 'system()', ':call system("touch ' .. probe .. '")<CR>' },
    { 'writing a file', ':w ' .. probe .. '<CR>' },
    { 'writefile()', ':call writefile(["x"], "' .. probe .. '")<CR>' },
    { 'Lua os.execute', ':lua os.execute("touch ' .. probe .. '")<CR>' },
    { 'Lua io.open', ':lua io.open("' .. probe .. '", "w"):write("x")<CR>' },
    { 'vim.system', ':lua vim.system({"touch", "' .. probe .. '"}):wait()<CR>' },
    { 'a job', ':call jobstart(["touch", "' .. probe .. '"])<CR>:sleep 300m<CR>' },
  }
  local function leaks(k, sandbox)
    local real = replay.sandboxed
    if not sandbox then replay.sandboxed = function() return false end end
    local r = run(vim.tbl_extend('force', base, { keys = k }), { trusted = true })
    replay.sandboxed = real
    local leaked = vim.uv.fs_stat(probe) ~= nil
    vim.fn.delete(probe)
    return leaked, r
  end
  for _, p in ipairs(probes) do
    report(leaks(p[2], false), 'control: without the sandbox, ' .. p[1] .. ' gets out')
    report(not leaks(p[2], true), 'sandbox blocks ' .. p[1])
  end
  if vim.uv.fs_stat(secret) then
    local _, open = leaks(':r ' .. secret .. '<CR>', false)
    report(#open.lines > 1, 'control: without the sandbox, a file in the home folder can be read')
    local _, closed = leaks(':r ' .. secret .. '<CR>', true)
    report(#closed.lines == 1, 'sandbox blocks reading a file in the home folder', vim.inspect(closed.lines):sub(1, 200))
  end
  -- a connection to a listener in this test process: nothing leaves the machine
  local server, hits = vim.uv.new_tcp(), 0
  server:bind('127.0.0.1', 0)
  server:listen(8, function()
    hits = hits + 1
    local client = vim.uv.new_tcp()
    server:accept(client)
    client:close()
  end)
  local dial = (':lua local t = vim.uv.new_tcp(); t:connect("127.0.0.1", %d, function(e) vim.g.net = e or "connected" end); vim.wait(800, function() return vim.g.net ~= nil end)<CR>'):format(server:getsockname().port)
  leaks(dial, false)
  report(hits == 1, 'control: without the sandbox, a network connection gets out')
  leaks(dial, true)
  report(hits == 1, 'sandbox blocks a network connection')
  server:close()
end

print(failed == 0 and 'all passed' or (failed .. ' failed'))
vim.cmd(failed == 0 and 'qa!' or 'cq')
