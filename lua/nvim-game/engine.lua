-- The referee: which challenge is loaded, every key the player types, whether the
-- buffer matches the target, stars and par. Also when Claude is asked for a hint, a
-- review, an answer or a new challenge.

local api = vim.api
local uv = vim.uv

local claude = require('nvim-game.claude')
local env = require('nvim-game.env')
local keys = require('nvim-game.keys')
local levels = require('nvim-game.levels')
local replay = require('nvim-game.replay')
local store = require('nvim-game.store')
local ui = require('nvim-game.ui')

local M = {}

-- phase: typing (Claude writes the challenge), play, solved, watch (Claude plays a
-- solution), menu (the map is open), input (the player types a question).
local S = {
  list = {},      -- built-in challenges, then the ones Claude made
  index = 0,
  ch = nil,
  phase = 'idle',
  keys = {},      -- the keys typed in this attempt
  messages = {},  -- Claude's pane, oldest first: { who = 'claude' | 'you' | 'game', tag, text }
  new_keys = {},
  hints = 0,
  busy = {},      -- Claude calls in flight
  waiting = {},   -- questions typed while Claude was still answering the one before
  attempt = 0,    -- goes up on every load, retry and watch
  visit = 0,      -- goes up when another challenge is loaded
}
M.S = S

local LEADER = '<Space>'
M.game_keys = {
  { 'h', 'hint' }, { 'w', 'watch' }, { 'a', 'ask' }, { 'r', 'again' },
  { 'n', 'next' }, { 'p', 'prev' }, { 'm', 'map' }, { 'c', 'new' }, { 'q', 'quit' },
}
local is_game_key = {}
for _, k in ipairs(M.game_keys) do
  is_game_key[LEADER .. k[1]] = true
end

local SHOWN_AS = { count = '3' }

local function stars_for(count, par)
  return count <= par and 3 or (count <= 2 * par and 2 or 1)
end

local function stars_text(n)
  return ('★'):rep(n) .. ('☆'):rep(3 - n)
end

local function code(text)
  return text:find('`', 1, true) and text or ('`' .. text .. '`')
end

local function say(who, text, tag)
  table.insert(S.messages, { who = who, text = text, tag = tag })
end

-- The commands of every solved challenge, in the order they were met.
local function met()
  local seen, list = {}, {}
  for _, ch in ipairs(S.list) do
    local rec = store.peek(ch.id)
    if rec and (rec.solves or 0) > 0 then
      for _, id in ipairs(ch.teaches or {}) do
        if not seen[id] then
          seen[id] = true
          list[#list + 1] = id
        end
      end
    end
  end
  return list, seen
end

local function new_keys(ch)
  local _, seen = met()
  local out = {}
  for _, id in ipairs(ch.teaches or {}) do
    if not seen[id] and keys.explain[id] then
      out[#out + 1] = { key = SHOWN_AS[id] or id, text = keys.explain[id] }
    end
  end
  return out
end

local function work_lines()
  return api.nvim_buf_get_lines(ui.buf.work, 0, -1, false)
end

-- What Claude is told about the game right now.
local function context()
  local list = met()
  return {
    ch = S.ch,
    par = S.par,
    par_keys = S.par_keys,
    lines = work_lines(),
    cursor = api.nvim_win_get_cursor(ui.win.work),
    mode = api.nvim_get_mode().mode,
    keys = vim.deepcopy(S.keys),
    met = list,
    solved = S.phase == 'solved',
  }
end

-- The game keys at the bottom of Claude's pane. The list wraps between entries: the
-- space inside an entry is a no-break space.
local function footer(entries)
  local out = {}
  for _, e in ipairs(entries) do
    out[#out + 1] = e[1] .. '\194\160' .. e[2]
  end
  return '`' .. LEADER .. '` then a key:\n' .. table.concat(out, '   ')
end
local FOOTER = {
  play = footer({ { 'h', 'hint' }, { 'w', 'watch' }, { 'a', 'ask' }, { 'r', 'again' }, { 'n', 'next' }, { 'm', 'map' } }),
  solved = footer({ { 'n', 'next' }, { 'r', 'again' }, { 'w', 'watch' }, { 'a', 'ask' }, { 'm', 'map' }, { 'q', 'quit' } }),
}

function M.render()
  if not S.ch then return end
  local thinking
  if S.acting then
    thinking = 'Claude is typing in your buffer'
  elseif S.busy.design then
    thinking = 'Claude is making a new challenge'
  elseif S.busy.hint then
    thinking = 'Claude is thinking about a hint'
  elseif S.busy.review then
    thinking = 'Claude is reading your keys'
  elseif S.busy.chat then
    thinking = 'Claude is thinking'
  end
  ui.title(('%d/%d  %s'):format(S.index, #S.list, S.ch.title), S.ch.kind)
  ui.render_pane({
    goal = S.ch.goal,
    new_keys = S.new_keys,
    messages = S.messages,
    thinking = thinking,
    solved = S.result ~= nil,
    footer = FOOTER[S.result and 'solved' or 'play'],
  })
  vim.cmd.redrawstatus()
end

local function clock()
  if not S.started then return '' end
  local s = math.floor((uv.hrtime() - S.started) / 1e9)
  return ('%d:%02d'):format(math.floor(s / 60), s % 60)
end

-- The line at the bottom of the screen.
function M.statusline()
  local function esc(text)
    return (text:gsub('%%', '%%%%'))
  end
  if not S.ch then return ' nvim-game' end
  if S.phase == 'typing' then return ' Claude is writing the challenge. Any key skips.' end
  if S.phase == 'watch' and S.acting then return ' Claude is typing in your buffer. Any key skips to the result.' end
  if S.phase == 'watch' then return ' Claude is showing a way. Any key stops it.' end
  local par = ('par %d%s'):format(S.par, S.par_owner == 'you' and ' (yours)' or '')
  if S.result and S.result.assisted then
    return (' solved with Claude   %s   not scored%%=<Space>r again, on your own   <Space>n next '):format(par)
  end
  if S.result then
    return (' solved in %d keys   %s   %%#NvimGameStar#%s%%*%%=<Space>n next   <Space>r again '):format(
      S.result.count, par, stars_text(S.result.stars))
  end
  local last = {}
  for i = math.max(1, #S.keys - 11), #S.keys do
    last[#last + 1] = S.keys[i]
  end
  return (' keys %d   %s   %%#NvimGameStar#★★★%%* up to %d   %%#NvimGameStar#★★%%* up to %d%%=%s   last: %s '):format(
    #S.keys, par, S.par, 2 * S.par, clock(), esc(table.concat(last, ' ')))
end

-- Loads challenge number `index`. opts.keep: the same challenge again (retry), so
-- Claude's pane stays. opts.instant: no typing animation.
function M.load(index, opts)
  opts = opts or {}
  local ch = S.list[index]
  if not ch then return end
  S.attempt = S.attempt + 1
  local attempt = S.attempt
  if ui.skip then ui.skip() end
  S.index, S.ch = index, ch
  local rec = store.peek(ch.id)
  S.par = rec and rec.par or ch.par
  S.par_keys = rec and rec.par_keys or ch.keys
  S.par_owner = rec and rec.par and 'you' or 'claude'
  S.keys, S.started, S.nudged, S.result = {}, nil, false, nil
  S.assisted, S.acting = false, nil
  if not opts.keep then
    S.visit = S.visit + 1
    S.messages, S.hints, S.shorter = {}, 0, nil
    S.busy = { design = S.busy.design }
    S.waiting = {}
    S.new_keys = new_keys(ch)
    store.set_current(ch.id)
  end
  S.phase = 'typing'
  -- a challenge can arrive while you are typing (from a second client): back to Normal mode
  if api.nvim_get_mode().mode:find('^[iR]') then vim.cmd('stopinsert') end
  env.clear_registers()
  ui.clear_labels()
  local buf = ui.open_work(ch.id)
  api.nvim_buf_set_lines(buf, 0, -1, false, ch.start)
  env.buffer(buf, ch.filetype)
  ui.set_target(ch.target, ch.filetype, ch.start)
  ui.refresh_target(ch.start, ch.target, true)
  M.render()
  local function ready()
    if attempt ~= S.attempt or not api.nvim_buf_is_valid(buf) then return end
    env.set_text(buf, ch.start)
    api.nvim_set_current_win(ui.win.work)
    pcall(api.nvim_win_set_cursor, ui.win.work, ch.cursor)
    S.phase = 'play'
    S.last_change = uv.now()
    ui.refresh_target(ch.start, ch.target)
    M.render()
  end
  if opts.instant or vim.env.GAME_ANIMATE == '0' then
    ready()
  else
    ui.type_in(ch.start, ready)
  end
end

-- After a solve above par: Claude reads the keys and gives tips. A shorter line it
-- claims is replayed first and shown only if it works.
local function review(count)
  if not claude.available() then return end
  local visit = S.visit
  S.busy.review = true
  claude.review(context(), function(res, err)
    if visit ~= S.visit then return end
    S.busy.review = nil
    if not res then
      say('game', err)
      return M.render()
    end
    local text = '- ' .. table.concat(res.tips, '\n- ')
    if not res.keys then
      say('claude', text, 'review')
      return M.render()
    end
    replay.check(S.ch, res.keys, {}, function(r)
      if visit ~= S.visit then return end
      if r.reached and r.count < count then
        S.shorter = { keys = res.keys, count = r.count }
        text = text .. ('\nChecked: %s does it in %d keys. `<Space>w` plays it.'):format(code(res.keys), r.count)
      else
        text = text .. '\n(Claude also named a shorter line, but it did not check out in a real Neovim, so it is not shown.)'
      end
      say('claude', text, 'review')
      M.render()
    end)
  end)
end

local function solved()
  local count, line = #S.keys, table.concat(S.keys)
  local ms = S.started and math.floor((uv.hrtime() - S.started) / 1e6) or 0
  local par = S.par
  if S.assisted then
    -- Claude typed part of it: solved, but not scored and not saved
    S.phase = 'solved'
    S.result = { count = count, stars = 0, ms = ms, assisted = true }
    ui.clear_labels()
    say('game', ('Solved together with Claude, so it is not scored. `<Space>r` starts it again for you to do on your own.\nPar line: %s'):format(code(S.par_keys)))
    return M.render()
  end
  local stars = stars_for(count, par)
  S.phase = 'solved'
  S.result = { count = count, stars = stars, ms = ms }
  store.solved(S.ch.id, count, line, stars, ms)
  ui.clear_labels()
  local took = ('Solved in %d keys, %.0f s.'):format(count, ms / 1000)
  if count < par then
    store.set_par(S.ch.id, count, line)
    S.par, S.par_keys, S.par_owner = count, line, 'you'
    say('game', ('%s Under par (%d). %s\nYour line is the new par: %s'):format(took, par, stars_text(stars), code(line)))
  elseif count == par then
    say('game', ('%s That is par. %s\nPar line: %s'):format(took, stars_text(stars), code(S.par_keys)))
  else
    say('game', ('%s Par is %d. %s\nPar line: %s'):format(took, par, stars_text(stars), code(S.par_keys)))
    review(count)
  end
  M.render()
end

-- Runs after every change to the work buffer and every return to Normal mode.
local function check(changed)
  if S.phase ~= 'play' or not api.nvim_buf_is_valid(ui.buf.work) then return end
  local lines = work_lines()
  if changed then S.last_change = uv.now() end
  ui.refresh_target(lines, S.ch.target)
  if not vim.deep_equal(lines, S.ch.target) then return end
  local mode = api.nvim_get_mode()
  if mode.mode ~= 'n' or mode.blocking then return end
  if vim.fn.reg_recording() ~= '' or vim.fn.reg_executing() ~= '' then return end
  solved()
end

-- Every key the player types goes through here.
local function on_key(_, typed)
  if not typed or typed == '' then return end
  -- what you type to Claude in the chat box is not part of the challenge
  if ui.in_chat() then return end
  if S.phase == 'typing' or S.phase == 'watch' then
    -- any key ends Claude's turn, and is not passed on
    if ui.skip then vim.schedule(ui.skip) end
    return ''
  end
  if S.phase ~= 'play' then return end
  local tokens = keys.tokens(typed)
  if is_game_key[table.concat(tokens)] then return end
  for _, key in ipairs(tokens) do
    S.keys[#S.keys + 1] = key
  end
  if not S.started then S.started = uv.hrtime() end
  vim.schedule(vim.cmd.redrawstatus)
end

-- A note on the command line, in the longest wording that fits there. One that does not
-- fit stops Neovim at a "Press ENTER" prompt, which takes the next key and holds up
-- everything else until it is answered; on a narrow terminal the note is left out instead.
local function note(wordings, hl, history)
  for _, text in ipairs(wordings) do
    if vim.fn.strdisplaywidth(text) <= vim.v.echospace then
      return api.nvim_echo({ { text, hl } }, history or false, {})
    end
  end
end

-- A game command typed on the command line (`:Game hint`) should not cost keys:
-- forget the keys from the last `:` on.
local function uncount_cmdline()
  if S.phase ~= 'play' then return end
  for i = #S.keys, 1, -1 do
    if S.keys[i] == ':' then
      for _ = i, #S.keys do
        table.remove(S.keys)
      end
      return
    end
  end
end

function M.hint()
  if S.phase == 'solved' then
    say('game', 'Already solved. `<Space>r` to try again, `<Space>n` for the next one.')
    return M.render()
  end
  if S.phase ~= 'play' or S.busy.hint then return end
  local number = S.hints + 1
  local function show(text, at)
    S.hints = number
    say('claude', text, 'hint ' .. number)
    if at then
      ui.label(at, text)
    else
      ui.clear_labels()
    end
    M.render()
  end
  if number == 1 and S.ch.hint then
    -- the first hint is written with the challenge; its place is only right while the text is untouched
    return show(S.ch.hint, S.ch.hint_at and vim.deep_equal(work_lines(), S.ch.start) and S.ch.hint_at or nil)
  end
  if not claude.available() then
    say('game', 'No more hints without Claude. `<Space>w` plays a solution.')
    return M.render()
  end
  local earlier = {}
  for _, m in ipairs(S.messages) do
    if m.tag and m.tag:find('^hint') then earlier[#earlier + 1] = m.text end
  end
  local visit, buf = S.visit, ui.buf.work
  local tick = api.nvim_buf_get_changedtick(buf)
  S.busy.hint = true
  M.render()
  claude.hint(context(), number, earlier, function(res, err)
    if visit ~= S.visit then return end
    S.busy.hint = nil
    if not res then
      say('game', err)
      return M.render()
    end
    local same = S.phase == 'play' and api.nvim_buf_is_valid(buf) and api.nvim_buf_get_changedtick(buf) == tick
    show(res.hint, same and res.at or nil)
  end)
end

function M.again()
  if not S.ch or S.phase == 'menu' or S.phase == 'input' then return end
  M.load(S.index, { keep = true, instant = true })
end

-- Claude plays a checked solution in the work buffer, then it is the player's turn.
function M.watch()
  if (S.phase ~= 'play' and S.phase ~= 'solved') or S.busy.watch then return end
  local line = S.shorter and S.shorter.keys or S.par_keys
  local attempt = S.attempt
  S.busy.watch = true
  replay.check(S.ch, line, { trusted = S.ch.builtin and line == S.ch.keys }, function(r)
    S.busy.watch = nil
    if attempt ~= S.attempt then return end
    if not r.reached then
      say('game', 'Could not replay the solution: ' .. (r.reason or 'unknown reason') .. '.')
      return M.render()
    end
    S.attempt = S.attempt + 1
    local mine = S.attempt
    S.phase = 'watch'
    ui.clear_labels()
    env.set_text(ui.buf.work, S.ch.start)
    ui.refresh_target(S.ch.start, S.ch.target)
    M.render()
    ui.play(r.frames, r.keys, function()
      if mine ~= S.attempt then return end
      say('game', ('Claude played %s (%d keys). Your turn.'):format(code(table.concat(r.keys)), r.count))
      M.load(S.index, { keep = true, instant = true })
    end)
  end)
end

local function kind_stats()
  local by = {}
  for _, kind in ipairs(claude.kinds) do
    by[kind] = { solved = 0, stars = 0 }
  end
  for _, ch in ipairs(S.list) do
    local rec = store.peek(ch.id)
    if rec and (rec.solves or 0) > 0 and by[ch.kind] then
      by[ch.kind].solved = by[ch.kind].solved + 1
      by[ch.kind].stars = by[ch.kind].stars + (rec.stars or 0)
    end
  end
  local out = {}
  for _, kind in ipairs(claude.kinds) do
    out[#out + 1] = ('%s %d solved, %d of %d stars'):format(kind, by[kind].solved, by[kind].stars, by[kind].solved * 3)
  end
  return table.concat(out, '; ')
end

-- Long runs of one key in the player's recent solutions, e.g. "l x6, x x4".
local function leaning()
  local runs = {}
  for _, ch in ipairs(S.list) do
    local rec = store.peek(ch.id)
    local last = rec and rec.history and rec.history[#rec.history]
    if last and last.keys then
      local prev, n = nil, 0
      for _, key in ipairs(keys.split(last.keys)) do
        if key == prev then
          n = n + 1
        else
          prev, n = key, 1
        end
        if n >= 3 then runs[key] = math.max(runs[key] or 0, n) end
      end
    end
  end
  local out = {}
  for key, n in pairs(runs) do
    out[#out + 1] = { key, n }
  end
  table.sort(out, function(a, b) return a[2] > b[2] end)
  local text = {}
  for i = 1, math.min(5, #out) do
    text[i] = ('%s typed %d times in a row'):format(out[i][1], out[i][2])
  end
  return table.concat(text, ', ')
end

-- Asks Claude for a new challenge. opts: { step = 'easier' | 'harder', theme = '...' }
function M.new(opts)
  opts = opts or {}
  if S.busy.design then return end
  if not claude.available() then
    say('game', 'New challenges come from Claude, and the `claude` CLI is not available here.')
    return M.render()
  end
  S.busy.design = true
  M.render()
  claude.design({ list = S.list, met = met(), stats = kind_stats(), lean = leaning(), step = opts.step, theme = opts.theme }, function(ch, err)
    S.busy.design = nil
    if not ch then
      say('game', err)
      return M.render()
    end
    store.add_generated(ch)
    table.insert(S.list, ch)
    M.load(#S.list)
  end)
end

function M.next()
  if S.phase == 'menu' or S.phase == 'input' then return end
  if S.index < #S.list then return M.load(S.index + 1) end
  M.new()
end

function M.prev()
  if S.phase == 'menu' or S.phase == 'input' then return end
  if S.index > 1 then M.load(S.index - 1) end
end

-- A question for Claude. Without one, asks for it on the command line.
-- Claude as co-editor: what it does in your buffer when you ask it to in the chat.
-- res.action is { type = 'reset' }, { type = 'undo', times } or { type = 'edit', keys }.
-- seen is the buffer as Claude was shown it. answer(who, text) ends the chat turn.
-- Claude's keys never run here: they run on a copy of your buffer in the sandboxed
-- Neovim, and what comes back is written into your buffer as text, step by step.
local function act(res, seen, answer)
  local action, visit = res.action, S.visit
  if action.type == 'reset' then
    answer('claude', res.text)
    return M.again()
  end
  if S.phase ~= 'play' then
    return answer('claude', res.text .. '\n(Nothing was changed: this challenge is already solved. `<Space>r` starts it again.)')
  end
  -- still the buffer Claude was shown, and you are not in the middle of typing?
  local function untouched()
    return S.attempt == seen.attempt and S.phase == 'play' and vim.deep_equal(work_lines(), seen.lines)
      and api.nvim_get_current_win() == ui.win.work and api.nvim_get_mode().mode == 'n'
  end
  local moved_on = 'Claude left your buffer alone, because you changed it or were typing while Claude was answering.'
  if action.type == 'undo' then
    if not untouched() then return answer('claude', res.text .. '\n(' .. moved_on .. ')') end
    api.nvim_buf_call(ui.buf.work, function()
      for _ = 1, action.times do
        vim.cmd('silent! undo')
      end
    end)
    if not vim.deep_equal(work_lines(), seen.lines) then S.assisted = true end
    S.last_change = uv.now()
    answer('claude', res.text)
    return check(true)
  end
  local shown = code(action.keys)
  replay.check({ start = seen.lines, cursor = seen.cursor, filetype = S.ch.filetype, target = S.ch.target }, action.keys, {}, function(r)
    if visit ~= S.visit then return end
    if not r.ok then
      return answer('claude', res.text .. ('\n(Your buffer is unchanged: Claude tried %s on a copy of it first, and %s.)'):format(shown, r.reason or 'it failed'))
    end
    if not untouched() then
      return answer('claude', res.text .. ('\n(%s Its keys were %s.)'):format(moved_on, shown))
    end
    local attempt = S.attempt
    S.phase, S.acting = 'watch', true
    ui.clear_labels()
    M.render()
    ui.play(r.frames, r.keys, function()
      S.acting = nil
      if visit ~= S.visit then return end
      if attempt ~= S.attempt or not api.nvim_buf_is_valid(ui.buf.work) then return answer('claude', res.text) end
      -- the result stays in your buffer, also when a key cut the typing short
      if not vim.deep_equal(work_lines(), r.lines) then ui.write_work(r.lines, true) end
      pcall(api.nvim_win_set_cursor, ui.win.work, r.cursor or seen.cursor)
      S.phase, S.assisted, S.last_change = 'play', true, uv.now()
      answer('claude', res.text .. ('\nClaude typed %s in your buffer. `u` undoes it.'):format(shown))
      check(true)
    end, { typing = true })
  end)
end

-- A question to Claude. With no question, the cursor goes to the chat box.
function M.ask(question)
  if not S.ch or (S.phase ~= 'play' and S.phase ~= 'solved') then return end
  if not claude.available() then
    say('game', 'Claude is not available here: the `claude` CLI is missing or the coach is switched off.')
    return M.render()
  end
  if not question or vim.trim(question) == '' then return ui.focus_chat() end
  if S.busy.chat then
    -- one at a time: this one is sent when the answer before it is in
    S.waiting[#S.waiting + 1] = question
    return
  end
  local history = {}
  for _, m in ipairs(S.messages) do
    if m.who ~= 'game' then history[#history + 1] = m end
  end
  local visit = S.visit
  local ctx = context()
  -- the buffer as Claude is shown it: an edit is only made if it is still like this
  local seen = { lines = ctx.lines, cursor = ctx.cursor, attempt = S.attempt }
  say('you', question)
  S.busy.chat = true
  M.render()
  local function answer(who, text)
    S.busy.chat = nil
    say(who, text)
    M.render()
    local nxt = table.remove(S.waiting, 1)
    if nxt then M.ask(nxt) end
  end
  claude.chat(ctx, history, question, function(res, err)
    if visit ~= S.visit then return end
    if not res then return answer('game', err) end
    if res.action then return act(res, seen, answer) end
    if not res.keys then return answer('claude', res.text) end
    replay.check(S.ch, res.keys, {}, function(r)
      if visit ~= S.visit then return end
      if r.reached then
        answer('claude', res.text .. ('\nChecked: %s solves it in %d keys.'):format(code(res.keys), r.count))
      else
        answer('claude', res.text .. ('\nNot checked out: in a real Neovim, %s did not solve it (%s).'):format(code(res.keys), r.reason or 'unknown reason'))
      end
    end)
  end)
end

function M.map()
  if S.phase ~= 'play' and S.phase ~= 'solved' then return end
  local rows = {}
  for i, ch in ipairs(S.list) do
    local rec = store.peek(ch.id)
    local done = rec and (rec.solves or 0) > 0
    rows[i] = (' %2d  %s  %-22s %-10s %s '):format(
      i, done and stars_text(rec.stars or 1) or '···', ch.title, ch.kind,
      done and ('best %d, par %d'):format(rec.best, rec.par or ch.par) or ('par %d'):format(ch.par))
  end
  local phase = S.phase
  S.phase = 'menu'
  ui.open_map(rows, S.index, function(index)
    if S.phase == 'menu' then S.phase = phase end
    if index and index ~= S.index then M.load(index) end
  end)
end

-- Puts the windows back after one was closed by hand (<C-w>c, :only).
function M.repair()
  if not S.ch or ui.repair() == false then return end
  if not api.nvim_buf_is_valid(ui.buf.work) then return M.load(S.index, { keep = true, instant = true }) end
  ui.refresh_target(work_lines(), S.ch.target)
  M.render()
end

-- For a second client on the socket (see README): the game as data.
function M.state()
  local ok, lines = pcall(work_lines)
  return {
    phase = S.phase,
    index = S.index,
    total = #S.list,
    id = S.ch and S.ch.id,
    title = S.ch and S.ch.title,
    par = S.par,
    par_owner = S.par_owner,
    count = #S.keys,
    keys = S.keys,
    hints = S.hints,
    result = S.result,
    messages = S.messages,
    busy = vim.tbl_keys(S.busy),
    work = ok and lines or {},
    target = S.ch and S.ch.target,
    cursor = api.nvim_win_get_cursor(ui.win.work),
    mode = api.nvim_get_mode().mode,
    label = ui.label_at,
    pane = ui.pane,
    todo = ui.todo,
    marks = ui.marks,
    chat = ui.chat_state(),
    met = (met()),
  }
end

-- A second client offers a challenge. It goes through the same checks as one from
-- Claude: shape, then a replay of its keys in the sandbox.
function M.offer(challenge)
  S.busy.design = true
  M.render()
  claude.verify(challenge, function(ch, why)
    S.busy.design = nil
    if not ch then
      say('game', 'A challenge was offered but did not pass the checks: ' .. vim.split(why, '\n')[1] .. '.')
      return M.render()
    end
    ch.id = 'g-' .. vim.fn.sha256(tostring(uv.hrtime()) .. ch.title):sub(1, 8)
    ch.generated = true
    ch.created = os.date('!%Y-%m-%dT%H:%M:%SZ')
    store.add_generated(ch)
    table.insert(S.list, ch)
    M.load(#S.list)
  end)
  return 'checking'
end

-- A second client says something in Claude's pane, optionally pointing at a place.
function M.say(text, at)
  if type(text) ~= 'string' or not S.ch then return false end
  say('claude', text:sub(1, 600))
  if type(at) == 'table' and S.phase == 'play' then
    local lines = work_lines()
    local line, col = tonumber(at[1]), tonumber(at[2])
    if line and col and lines[line] and col >= 0 and col <= #lines[line] then ui.label({ line, col }, text) end
  end
  M.render()
  return true
end

-- from_cmdline: typed as `:Game ...`, so the keys of that command line are forgotten.
function M.command(name, arg, from_cmdline)
  if from_cmdline then uncount_cmdline() end
  local step = arg and arg:match('^(easier)%s*') or arg and arg:match('^(harder)%s*')
  local theme = arg and vim.trim((arg:gsub('^easier%s*', ''):gsub('^harder%s*', ''))) or ''
  local run = {
    hint = M.hint,
    watch = M.watch,
    again = M.again,
    next = M.next,
    prev = M.prev,
    map = M.map,
    ask = function() M.ask(arg) end,
    new = function() M.new({ step = step, theme = theme }) end,
    quit = function() vim.cmd('qa!') end,
  }
  if run[name] then
    run[name]()
  else
    note({ 'Game: hint, watch, ask, again, next, prev, map, new, quit', 'Game: hint watch ask again next prev map new quit', 'No such :Game command' }, 'WarningMsg')
  end
end

function M.start()
  vim.list_extend(S.list, levels.list)
  for _, saved in ipairs(store.generated()) do
    local ch = claude.validate(saved)
    if ch and type(saved.id) == 'string' then
      ch.id, ch.generated = saved.id, true
      table.insert(S.list, ch)
    end
  end

  local group = api.nvim_create_augroup('nvim-game', { clear = true })
  -- Neovim ends its startup in the first window on the screen, and that is Claude's pane.
  -- The cursor has to be in your buffer before the first key is read: a :w or :q typed
  -- at once would otherwise be for the pane.
  api.nvim_create_autocmd('VimEnter', {
    group = group,
    once = true,
    callback = function()
      if ui.win.work and api.nvim_win_is_valid(ui.win.work) and not ui.in_chat() then
        api.nvim_set_current_win(ui.win.work)
      end
    end,
  })
  api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'TextChangedP' }, {
    group = group,
    callback = function(args)
      if args.buf ~= ui.buf.work then return end
      -- there is no file behind the buffer, so it never counts as unsaved
      vim.bo[args.buf].modified = false
      vim.schedule(function() check(true) end)
    end,
  })
  -- :w, :wq, :x and ZZ in your buffer. There is nothing to write, so :w says so and
  -- costs no keys; :wq goes on to quit, as it would in any Neovim.
  api.nvim_create_autocmd('BufWriteCmd', {
    group = group,
    pattern = 'nvim-game:*',
    callback = function(args)
      vim.bo[args.buf].modified = false
      uncount_cmdline()
      note({
        'Nothing to write: the game saves your progress by itself. :q leaves the game.',
        'Nothing to write: the game saves by itself. :q leaves.',
        'Nothing to write. :q leaves.',
      }, nil, true)
    end,
  })
  api.nvim_create_autocmd({ 'ModeChanged', 'RecordingLeave' }, {
    group = group,
    callback = function()
      vim.schedule(function() check(false) end)
    end,
  })
  api.nvim_create_autocmd({ 'WinClosed', 'VimResized' }, {
    group = group,
    callback = function()
      vim.schedule(M.repair)
    end,
  })
  ui.on_ask = M.ask
  ui.chat_off = not claude.available()
  vim.on_key(function(key, typed)
    local ok, result = pcall(on_key, key, typed)
    if ok then return result end
  end, api.nvim_create_namespace('nvim-game-keys'))

  -- once a second: the clock, and one offer of help when the player seems stuck
  local timer = uv.new_timer()
  timer:start(1000, 1000, vim.schedule_wrap(function()
    if S.phase ~= 'play' then return end
    if not S.nudged and (#S.keys > 3 * S.par or uv.now() - S.last_change > 60000) then
      S.nudged = true
      say('game', 'Stuck? `<Space>h` gives a hint. `<Space>w` plays a solution.')
      M.render()
    elseif S.started then
      vim.cmd.redrawstatus()
    end
  end))

  -- start where the player left off, else at the first challenge not solved yet
  local index
  for i, ch in ipairs(S.list) do
    if ch.id == store.current() then index = i end
  end
  if not index then
    for i, ch in ipairs(S.list) do
      local rec = store.peek(ch.id)
      if not rec or (rec.solves or 0) == 0 then
        index = i
        break
      end
    end
  end
  M.load(index or 1)
end

return M
