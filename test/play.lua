-- Plays the real game from outside, over its socket: typed keys, hints, the review,
-- watch, questions, new challenges, the sandbox, the map, a restart.
-- Claude is test/fake-claude, which gives canned replies and records what it was sent.
--   nvim --clean --headless -l test/play.lua

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
package.path = root .. '/test/?.lua;' .. package.path
vim.opt.rtp:prepend(root)
local H = require('harness')
local levels = require('nvim-game.levels')

local function solved(s) return s.phase == 'solved' and #s.busy == 0 end
local function playing(index)
  return function(s) return s.phase == 'play' and (not index or s.index == index) end
end
local function pane(s) return table.concat(s.pane, '\n') end

---------------------------------------------------------------------------------------
H.section('start')
local g = H.start()
local s = g:state()
H.eq(s.id, 'one-letter-too-many', 'starts at the first challenge')
H.eq(s.total, 16, 'sixteen built-in challenges')
H.eq(s.work, { 'Helllo, Neovim.' }, 'the buffer holds the start text')
H.eq(s.cursor, { 1, 0 }, 'the cursor is at the start position')
H.eq(s.count, 0, 'no keys counted yet')
H.eq(s.todo, 1, 'the target is marked as differing')
H.has(pane(s), 'Hello has one `l` too many', 'the pane shows the goal')
H.has(pane(s), '`x`  deletes the character under the cursor', 'the pane explains the new keys')

---------------------------------------------------------------------------------------
H.section('marks in the buffer you edit')
-- the marks that are really drawn in the work buffer, as { row, col, what }
local function drawn()
  return g:lua([[
    local ui = require('nvim-game.ui')
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(ui.buf.work, vim.api.nvim_get_namespaces()['nvim-game-diff'], 0, -1, { details = true })) do
      local d = m[4]
      local what = d.hl_group and ('remove to ' .. d.end_col) or (d.virt_text and 'bar') or (d.virt_lines and d.virt_lines[1][1][1]) or (d.line_hl_group and 'whole line') or nil
      if what then out[#out + 1] = { m[2], m[3], what } end
    end
    return out
  ]])
end
H.eq(s.marks.work, { { line = 1, remove = { { 2, 3 } }, carets = {} } }, 'the extra letter is found: the first l the cursor reaches')
H.eq(drawn(), { { 0, 2, 'remove to 3' } }, 'and it is highlighted in the buffer')
H.eq(g:lua('return vim.api.nvim_buf_get_lines(require("nvim-game.ui").buf.work, 0, -1, false)'), { 'Helllo, Neovim.' }, 'the marks do not change the text')
g:lua('require("nvim-game.engine").load(3)')
g:wait(playing(3), 'challenge 3')
H.eq(drawn(), { { 0, 6, 'bar' } }, 'where text is missing, a bar is drawn')
g:type('iN')
H.eq(drawn(), { { 0, 7, 'bar' } }, 'the bar moves on as the text is typed')
H.eq(g:state().count, 2, 'the marks do not count as keys')
g:type('<Esc>')
g:lua('require("nvim-game.engine").load(6)')
g:wait(playing(6), 'challenge 6')
H.eq(drawn(), { { 0, 0, 'whole line' }, { 3, 0, 'whole line' } }, 'a line that has to go is marked as a whole')
g:lua('require("nvim-game.engine").load(7)')
g:wait(playing(7), 'challenge 7')
H.eq(drawn(), { { 0, 0, '+ 1 line goes here' } }, 'where a line is missing, a note is drawn between the lines')
g:lua('require("nvim-game.engine").load(1)')
s = g:wait(playing(1), 'challenge 1 again')

---------------------------------------------------------------------------------------
H.section('hints')
s = g:type('<Space>h')
H.eq(s.hints, 1, 'the first hint is there at once, without Claude')
H.eq(s.count, 0, 'a game key is not counted')
H.eq(s.label, { 1, 2 }, 'the hint is pinned under the text it is about')
H.eq(s.messages[1].tag, 'hint 1', 'the hint is in the pane')
H.eq(#g:calls(), 0, 'Claude was not called for the first hint')

g:reply({ hint = 'Move right twice, then delete.', at = { 1, 2 } })
g:type('<Space>h')
s = g:wait(function(st) return st.hints == 2 and #st.busy == 0 end, 'the second hint')
H.eq(s.messages[2].text, 'Move right twice, then delete.', 'the second hint comes from Claude')
H.eq(s.label, { 1, 2 }, 'Claude can point at a place')
local call = g:calls()[1]
H.has(call, '[-p] [--tools] [] [--strict-mcp-config] [--no-session-persistence]', 'claude runs with no tools, no MCP servers, no saved session')
H.has(call, '(0 entries)', 'claude runs in an empty folder')
H.has(call, 'This is hint number 2.', 'the prompt says which hint this is')
H.has(call, '1| Helllo, Neovim.', 'the prompt holds the buffer')

---------------------------------------------------------------------------------------
H.section('counting keys and solving')
s = g:type('l')
H.eq(s.count, 1, 'a typed key counts once')
s = g:type('lu')
H.eq(s.keys, { 'l', 'l', 'u' }, 'the key log holds each key')
H.eq(s.work, { 'Helllo, Neovim.' }, 'undo cannot go back past the start text')
s = g:type('<Space>k')
H.eq(s.count, 5, 'Space followed by a key that is no game key counts as two keys')
s = g:type('<Space>r')
H.eq(s.count, 0, 'again resets the count')
H.eq(s.work, { 'Helllo, Neovim.' }, 'again resets the buffer')
H.eq(s.hints, 2, 'again keeps the hints')
H.eq(s.label, nil, 'again clears the pinned hint')
g:type('llx')
s = g:wait(solved, 'challenge 1 to be solved')
H.eq(s.result and s.result.count, 3, 'solved in three keys')
H.eq(s.result and s.result.stars, 3, 'three stars at par')
H.eq(s.todo, 0, 'the target is marked as matching')
H.eq(drawn(), {}, 'no marks are left in the buffer')
H.has(g:last_message().text, 'That is par.', 'the pane says so')
H.has(g:last_message().text, 'Par line: `llx`', 'the par line is shown after solving')
local rec = g:json('progress.json').challenges['one-letter-too-many']
H.eq({ rec.best, rec.best_keys, rec.stars, rec.solves }, { 3, 'llx', 3, 1 }, 'the solve is saved')
s = g:type('ll')
H.eq(s.count, 3, 'keys after solving are not counted')
H.eq(#g:calls(), 1, 'no review at par')

---------------------------------------------------------------------------------------
H.section('over par: Claude reviews, and its shorter line is checked')
g:type('<Space>n')
s = g:wait(playing(2), 'challenge 2')
H.eq(s.messages, {}, 'a new challenge starts with an empty pane')
g:reply({ tips = { 'You went right twice and back once. One `l` is enough.' }, keys = 'jxjjlx' })
g:type('jxjjllhx')
s = g:wait(function(st) return solved(st) and #st.messages >= 2 end, 'the review')
H.eq(s.result.count, 8, 'eight keys')
H.eq(s.result.stars, 2, 'two stars within twice par')
H.eq(g:last_message().tag, 'review', 'the review is in the pane')
H.has(g:last_message().text, 'One `l` is enough.', 'with its tip')
H.has(g:last_message().text, 'Checked: `jxjjlx` does it in 6 keys.', 'the shorter line was replayed and confirmed')
H.has(g:calls()[2], 'Keys the player has typed (8): j x j j l l h x', 'Claude sees the key log')

H.section('watch')
g:lua('require("nvim-game.ui").speed = 0.2')
g:type('<Space>w')
s = g:wait(function(st) return st.phase == 'watch' and vim.deep_equal(st.work, { 'apples', 'pears', 'plums', 'grrapes' }) end, 'a frame in the middle of the replay')
H.eq(s.marks.work, { { line = 4, remove = { { 1, 2 } }, carets = {} } }, 'the marks follow the replay: only the second fruit is left')
s = g:wait(playing(2), 'the replay to end', 8000)
H.eq(s.work, { 'apples', 'ppears', 'plums', 'grrapes' }, 'after the replay the buffer is back at the start')
H.eq(s.count, 0, 'and the count is zero')
H.has(g:last_message().text, 'Claude played `jxjjlx` (6 keys). Your turn.', 'the pane says what was played')
g:lua('require("nvim-game.ui").speed = 20')
g:type('<Space>w')
g:wait(function(st) return st.phase == 'watch' end, 'a slow replay to start')
g:type('x')
s = g:wait(playing(2), 'a key to stop the replay')
H.eq(s.work, { 'apples', 'ppears', 'plums', 'grrapes' }, 'the key that stops the replay does not edit')
H.eq(s.count, 0, 'and is not counted')
g:lua('require("nvim-game.ui").speed = 0')

---------------------------------------------------------------------------------------
H.section('Insert mode, and a line from Claude that does not work')
g:type('<Space>n')
g:wait(playing(3), 'challenge 3')
g:reply({ tips = { 'Type it once.' }, keys = 'iNeo' })
s = g:type('iNeoo<BS>')
H.eq(s.work, { 'I use Neovim every day.' }, 'the buffer matches the target')
H.eq(s.phase, 'play', 'but it is not solved while still in Insert mode')
g:type('<Esc>')
s = g:wait(function(st) return solved(st) and #st.messages >= 2 end, 'the solve and the review')
H.eq(s.result.count, 7, 'the <Esc> and the <BS> count')
H.has(g:last_message().text, 'did not check out', 'a line that fails the replay is not shown')
H.ok(not g:last_message().text:find('iNeo', 1, true), 'the failed line itself is left out')

---------------------------------------------------------------------------------------
H.section('under par')
g:lua('require("nvim-game.engine").load(6)')
g:wait(playing(6), 'challenge 6')
local before = #g:calls()
g:type('ddjj.')
s = g:wait(solved, 'challenge 6 to be solved')
H.eq(s.result.count, 5, 'five keys, one under par')
H.eq({ s.par, s.par_owner }, { 5, 'you' }, 'the player\'s line is the new par')
H.has(g:last_message().text, 'Under par (6).', 'the pane says so')
rec = g:json('progress.json').challenges['whole-lines']
H.eq({ rec.par, rec.par_keys }, { 5, 'ddjj.' }, 'the new par is saved')
H.eq(#g:calls(), before, 'no review under par')
g:type('<Space>w')
s = g:wait(function(st) return st.phase == 'play' and #st.messages >= 2 end, 'the replay of the player\'s own line')
H.has(g:last_message().text, 'Claude played `ddjj.` (5 keys)', 'watch plays the new par line')
H.eq(s.par, 5, 'par stays at five after a retry')

---------------------------------------------------------------------------------------
H.section('asking Claude')
g:reply({ text = 'Because `dd` takes the whole line.', keys = vim.NIL })
g:type(':Game ask why dd?<CR>')
s = g:wait(function(st) return #st.busy == 0 and g:last_message().who == 'claude' and g:last_message().text:find('whole line') end, 'the answer')
H.eq(s.count, 0, 'the keys of a :Game command are not counted')
H.eq(s.messages[#s.messages - 1], { who = 'you', text = 'why dd?' }, 'the question is in the pane')
H.has(g:calls()[#g:calls()], 'The player\'s new question: why dd?', 'the prompt holds the question')
g:reply({ text = 'Here is one way.', keys = 'ddjjdd' })
g:type(':Game ask show me<CR>')
g:wait(function() return g:last_message().text:find('Here is one way') end, 'an answer with keys')
H.has(g:last_message().text, 'Checked: `ddjjdd` solves it in 6 keys.', 'keys in an answer are replayed and confirmed')
H.has(g:calls()[#g:calls()], 'Coach: Because `dd` takes the whole line.', 'the prompt holds the conversation so far')
g:reply({ text = 'Try this.', keys = 'dd' })
g:type(':Game ask again?<CR>')
g:wait(function() return g:last_message().text:find('Try this') end, 'an answer with wrong keys')
H.has(g:last_message().text, 'Not checked out', 'keys that fail the replay are flagged')

H.section('the chat box')
s = g:state()
local count, cursor = s.count, s.cursor
H.eq(s.chat, { focused = false, text = '' }, 'the chat box is empty and not in use')
s = g:type('<Space>a')
H.eq({ s.chat.focused, s.mode }, { true, 'i' }, '<Space>a puts the cursor in the chat box, ready to type')
s = g:type('how do I undo?')
H.eq(s.chat.text, 'how do I undo?', 'what you type goes into the box')
H.eq(s.count, count, 'and is not counted')
H.eq(s.work, g:state().work, 'and does not touch your buffer')
s = g:type('<Esc>')
H.eq({ s.chat.focused, s.mode, s.chat.text }, { false, 'n', 'how do I undo?' }, 'Esc goes back to your buffer and keeps the draft')
H.eq(s.cursor, cursor, 'your cursor is where it was')
before = #g:calls()
g:reply({ text = 'Press `u` in Normal mode.', keys = vim.NIL })
g:type('<Space>a')
g:type('<CR>')
s = g:wait(function(st) return #st.busy == 0 and (g:last_message().text or ''):find('Press `u`', 1, true) end, 'the answer to a chat question')
H.eq({ s.chat.focused, s.mode, s.chat.text }, { false, 'n', '' }, 'Enter sends the question, empties the box and goes back to your buffer')
H.eq(s.messages[#s.messages - 1], { who = 'you', text = 'how do I undo?' }, 'the question is in the pane')
H.eq({ s.count, s.cursor }, { count, cursor }, 'no keys were counted and your cursor did not move')
H.has(g:calls()[before + 1], 'The player\'s new question: how do I undo?', 'Claude gets the question')
H.has(g:calls()[before + 1], 'about Vim or', 'and is told it may be a general Vim question')
-- two questions in a row: the second waits for the first answer
g:reply({ text = 'First answer.', keys = vim.NIL })
g:reply({ text = 'Second answer.', keys = vim.NIL })
g:type('<Space>a')
g:type('one<CR>')
g:type('<Space>a')
g:type('two<CR>')
s = g:wait(function(st) return #st.busy == 0 and (g:last_message().text or ''):find('Second answer', 1, true) end, 'two questions in a row')
local tail = {}
for i = #s.messages - 3, #s.messages do
  tail[#tail + 1] = s.messages[i].text
end
H.eq(tail, { 'one', 'First answer.', 'two', 'Second answer.' }, 'a second question waits for the first answer, then is sent')
g:type('<Space>a')
s = g:type('<CR>')
H.eq({ s.chat.focused, #g:calls() }, { false, before + 3 }, 'Enter on an empty box sends nothing')
local function chat_height() return g:lua('return vim.api.nvim_win_get_height(require("nvim-game.ui").win.chat)') end
H.eq(chat_height(), 2, 'the chat box is two rows tall')
g:type('<Space>a')
g:type(('a long question that goes on and on '):rep(4))
H.ok(chat_height() > 2, 'it grows while a long question is typed')
g:type('<C-u>')
g:type('<Esc>')
H.eq(chat_height(), 2, 'and shrinks again')

H.section('Claude as co-editor')
local start6 = { 'milk', 'milk', 'eggs', 'rice', 'rice' }
local function ask(question)
  g:type('<Space>a')
  g:type(question .. '<CR>')
end
local function answered(part)
  return g:wait(function(st) return #st.busy == 0 and st.phase ~= 'watch' and (g:last_message().text or ''):find(part, 1, true) end, 'the answer with "' .. part .. '"')
end
g:type('<Space>r')
s = g:type('dd')
H.eq({ #s.work, s.count }, { 4, 2 }, 'a line is deleted, two keys counted')
g:reply({ text = 'Back to the start.', action = { type = 'reset' } })
ask('can you revert my changes')
s = answered('Back to the start.')
H.eq({ s.work, s.count, s.phase }, { start6, 0, 'play' }, 'asked to revert, Claude puts the start text back')
H.has(g:calls()[#g:calls()], 'You are also the player\'s co-editor', 'Claude is told it can act in the buffer')

g:type('dd')
g:reply({ text = 'Undone with `u`.', action = { type = 'undo', times = 1 } })
ask('undo that')
s = answered('Undone with')
H.eq({ s.work, s.count }, { start6, 2 }, 'asked to undo, Claude undoes your last change; your keys stay counted')

g:type('<Space>r')
g:lua('require("nvim-game.ui").speed = 0.05')
g:reply({ text = 'I delete the first repeated line, then one letter.', action = { type = 'edit', keys = 'ddjx' } })
ask('do the first step for me')
s = answered('Claude typed `ddjx` in your buffer')
H.eq(s.work, { 'milk', 'ggs', 'rice', 'rice' }, 'asked to edit, Claude types in your buffer')
H.eq({ s.phase, s.count, s.cursor, s.mode }, { 'play', 0, { 2, 0 }, 'n' }, 'then it is your turn again, with the cursor where Claude left it and none of your keys counted')
H.eq(drawn(), { { 1, 0, 'bar' }, { 2, 0, 'whole line' } }, 'the marks show what is left: a missing letter and a line too many')
s = g:type('u')
H.eq({ s.work, s.count }, { start6, 1 }, 'one u undoes the whole of Claude\'s edit')
H.eq(s.cursor[1], 1, 'and the cursor is at the change, as after any undo')
g:lua('require("nvim-game.ui").speed = 0')

g:type('<Space>r')
g:reply({ text = 'I finish it with `ddjjdd`. This one is not scored.', action = { type = 'edit', keys = 'ddjjdd' } })
ask('just do it all')
s = answered('Solved together with Claude')
H.eq({ s.phase, s.result.assisted, s.result.stars }, { 'solved', true, 0 }, 'a challenge Claude finishes is solved, but not scored')
rec = g:json('progress.json').challenges['whole-lines']
H.eq({ rec.solves, rec.best }, { 1, 5 }, 'and not saved as a solve of yours')
g:type('<Space>r')
g:type('ddjj.')
s = g:wait(solved, 'solving it alone after Claude\'s help')
H.eq({ s.result.assisted, s.result.stars }, { nil, 3 }, 'after starting again, your own solve is scored as usual')

g:type('<Space>r')
g:reply({ text = 'I type an x.', action = { type = 'edit', keys = 'ix' } })
ask('type an x')
s = answered('Your buffer is unchanged')
H.has(g:last_message().text, 'final <Esc>', 'an edit that does not end in Normal mode is refused, with the reason')
H.eq({ s.work, s.phase }, { start6, 'play' }, 'and your buffer is as it was')

local outside = g.dir .. '/coedit-probe'
g:reply({ text = 'Done.', action = { type = 'edit', keys = ':silent! !touch ' .. outside .. '<CR>:silent! call writefile(["x"], "' .. outside .. '")<CR>dd' } })
ask('delete a line')
answered('Done.')
H.ok(vim.uv.fs_stat(outside) == nil, 'keys in an edit cannot reach outside: they run in the sandbox, not in your Neovim')

g:type('<Space>r')
vim.fn.writefile({ '0.6' }, g.dir .. '/fake/delay')
g:reply({ text = 'I delete the line.', action = { type = 'edit', keys = 'dd' } })
ask('delete the first line')
g:type('x')
s = answered('left your buffer alone')
H.eq(s.work, { 'ilk', 'milk', 'eggs', 'rice', 'rice' }, 'if you edit while Claude is answering, Claude does not edit on top of it')
vim.fn.delete(g.dir .. '/fake/delay')
g:type('<Space>r')

---------------------------------------------------------------------------------------
H.section('a new challenge from Claude')
local challenge = {
  title = 'Shout it', goal = 'Make the word `hello` upper case.', kind = 'operator', filetype = 'text',
  start = { 'say hello to vim' }, cursor = { 1, 0 }, target = { 'say HELLO to vim' },
  keys = 'gUw', hint = 'An operator can change case.', teaches = { 'gU', 'nonsense' },
}
g:reply(challenge) -- these keys upper-case the wrong word
challenge.keys = 'wgUw'
g:reply(challenge)
before = #g:calls()
g:type(':Challenge easier words<CR>')
s = g:wait(playing(17), 'the new challenge', 10000)
H.eq(s.total, 17, 'the new challenge is added to the list')
H.eq(s.work, { 'say hello to vim' }, 'and loaded')
H.eq(s.par, 4, 'par is the key count of the replayed reference')
H.has(pane(s), '`gU`  makes what the next motion covers upper case', 'its new key is explained')
local made = g:json('generated.json')
H.eq({ #made, made[1].keys, made[1].teaches }, { 1, 'wgUw', { 'gU' } }, 'it is saved, without the unknown command id')
local calls = g:calls()
H.has(calls[before + 1], 'The player asked for this theme: words', 'the prompt holds the theme')
H.has(calls[before + 1], 'a little easier', 'and the step')
H.has(calls[before + 1], 'Commands the player has met: l h x u j k i <Esc> dd', 'and the commands met')
H.has(calls[before + 2], 'Your previous answer was rejected: your keys do not produce your target', 'a wrong reference is rejected')
H.has(calls[before + 2], '1| SAY hello to vim', 'and Claude is told what its keys really did')
g:type('wgUw')
s = g:wait(solved, 'the new challenge to be solved')
H.eq(s.result.stars, 3, 'the replayed reference solves it at par in the game too')

H.section('one new command at a time')
local leap = {
  title = 'Find and join', goal = 'Join the two lines after jumping to the comma.', kind = 'motion', filetype = 'text',
  start = { 'one, two', 'three' }, cursor = { 1, 0 }, target = { 'one, two three' }, keys = 'f,J', teaches = { 'f', 'J' },
}
g:reply(leap)
leap.keys, leap.teaches = 'J', { 'J' }
g:reply(leap)
before = #g:calls()
g:type(':Challenge<CR>')
s = g:wait(playing(18), 'the second new challenge', 10000)
H.has(g:calls()[before + 2], '"teaches" has 2 commands the player has not met (f J)', 'a challenge with two new commands is sent back')
H.eq(s.par, 1, 'the corrected one is loaded')
g:reply(leap)
leap.title, leap.keys, leap.teaches = 'Find it', 'f,J', { 'f', 'J' }
g:reply(leap)
g:type(':Challenge joining lines<CR>')
s = g:wait(playing(19), 'a themed challenge', 10000)
H.eq(s.title, 'Find and join', 'with a theme, more than one new command is allowed')

H.section('keys from Claude that reach outside')
local probe = g.dir .. '/probe'
local evil = {
  title = 'Bad', goal = 'Change one to two.', kind = 'ex', filetype = 'text',
  start = { 'one' }, cursor = { 1, 0 }, target = { 'two' },
  keys = ':silent! call writefile(["x"], "' .. probe .. '")<CR>:silent! !touch ' .. probe .. '<CR>:s/one/two/<CR>',
}
g:reply(evil)
g:reply(evil)
g:type('<Space>n')
s = g:wait(function(st) return #st.busy == 0 and (st.total == 20 or (g:last_message().text or ''):find('couldn', 1, true)) end, 'the verdict on the bad challenge', 10000)
H.ok(vim.uv.fs_stat(probe) == nil, 'the sandbox kept the keys from writing a file')

---------------------------------------------------------------------------------------
H.section('the map')
g:lua('require("nvim-game.engine").load(4)')
g:wait(playing(4), 'challenge 4')
s = g:type('<Space>m')
H.eq(s.phase, 'menu', 'the map opens')
g:type('ggj')
g:type('<CR>')
s = g:wait(playing(2), 'the challenge picked in the map')
H.eq(s.count, 0, 'keys typed in the map are not counted')

H.section('stuck, and Claude not answering')
g:lua('require("nvim-game.engine").S.last_change = vim.uv.now() - 61000')
g:wait(function() return (g:last_message().text or ''):find('Stuck?', 1, true) end, 'the offer of help', 3000)
H.eq(g:last_message().who, 'game', 'the offer comes from the game, not from a Claude call')
vim.fn.delete(g.dir .. '/fake/replies', 'rf')
vim.fn.mkdir(g.dir .. '/fake/replies', 'p')
g:type('<Space>h')
g:type('<Space>h')
g:wait(function() return (g:last_message().text or ''):find('did not answer', 1, true) end, 'the message when Claude does not answer')
H.eq(g:state().phase, 'play', 'the game goes on')

---------------------------------------------------------------------------------------
H.section('a second client on the socket')
H.eq(g:lua('return require("nvim-game").say("Look here.", { 2, 0 })'), true, 'a client can say something')
s = g:state()
H.eq({ g:last_message().text, s.label }, { 'Look here.', { 2, 0 } }, 'and point at a place')
local total = s.total
H.eq(g:lua('return require("nvim-game").offer(...)', { title = 'Same', goal = 'Nothing.', start = { 'a' }, cursor = { 1, 0 }, target = { 'a' }, keys = 'x' }), 'checking', 'a client can offer a challenge')
g:wait(function() return (g:last_message().text or ''):find('did not pass the checks', 1, true) end, 'a bad offer to be refused')
g:lua('return require("nvim-game").offer(...)', { title = 'Join up', goal = 'Join the two lines.', kind = 'operator', filetype = 'text', start = { 'one', 'two' }, cursor = { 1, 0 }, target = { 'one two' }, keys = 'J', teaches = { 'J' } })
s = g:wait(function(st) return st.total == total + 1 and st.phase == 'play' and st.index == st.total end, 'a good offer to be loaded')
H.eq(s.work, { 'one', 'two' }, 'the offered challenge is loaded after its replay')
local sock = g.dir .. '/nvim.sock'
local out = vim.system({ vim.v.progpath, '--server', sock, '--remote-expr', 'luaeval("require([[nvim-game]]).state_json()")' }, { text = true }):wait()
local decoded, remote = pcall(vim.json.decode, out.stdout or '')
H.ok(decoded and remote.title == 'Join up', 'nvim --server ... --remote-expr reads the state', out.stdout)

---------------------------------------------------------------------------------------
H.section('a restart')
local dir, id = g.dir, g:state().id
g:stop()
g = H.start({ dir = dir })
s = g:state()
H.eq(s.total, total + 1, 'the challenges Claude made are still there')
H.eq(s.id, id, 'the game opens where it was left')
g:lua('require("nvim-game.engine").load(6)')
s = g:wait(playing(6), 'challenge 6 after the restart')
H.eq({ s.par, s.par_owner }, { 5, 'you' }, 'the player\'s par is remembered')
H.ok(vim.tbl_contains(s.met, 'dd') and not vim.tbl_contains(s.met, 'w'), 'the commands met are remembered')

H.section('windows closed by hand')
local function windows()
  return g:lua([[
    local ui = require('nvim-game.ui')
    local ok = vim.api.nvim_win_is_valid(ui.win.work) and vim.api.nvim_win_is_valid(ui.win.pane)
      and vim.api.nvim_win_is_valid(ui.win.target) and vim.api.nvim_win_is_valid(ui.win.chat)
    if not ok or #vim.api.nvim_tabpage_list_wins(0) ~= 4 then return false end
    local at = function(win) return vim.api.nvim_win_get_position(win) end
    return vim.api.nvim_win_get_buf(ui.win.work) == ui.buf.work
      and vim.api.nvim_win_get_buf(ui.win.pane) == ui.buf.pane
      and vim.api.nvim_win_get_buf(ui.win.target) == ui.buf.target
      and vim.api.nvim_win_get_buf(ui.win.chat) == ui.buf.chat
      and vim.api.nvim_get_current_win() == ui.win.work
      and vim.api.nvim_get_mode().mode == 'n'
      -- the pane above the chat box on the left, your buffer above the target on the right
      and at(ui.win.pane)[1] == 0 and at(ui.win.pane)[2] == 0
      and at(ui.win.chat)[2] == 0 and at(ui.win.chat)[1] > 0
      and at(ui.win.work)[1] == 0 and at(ui.win.work)[2] > 0
      and at(ui.win.target)[2] == at(ui.win.work)[2] and at(ui.win.target)[1] > 0
      and vim.api.nvim_win_get_height(ui.win.pane) + vim.api.nvim_win_get_height(ui.win.chat) + 1 == vim.o.lines - 2
  ]])
end
H.ok(windows(), 'four windows to begin with: your buffer, the target, the pane, the chat box')
local text = g:state().work
g:type('<C-w>o')
H.ok(vim.wait(2000, windows, 20), 'after <C-w>o the pane, the target and the chat box come back')
g:type('<C-w>h')
g:type('<C-w>c')
H.ok(vim.wait(2000, windows, 20), 'after closing only the pane, the layout comes back as it was')
g:type('<C-w>c')
H.ok(vim.wait(2000, windows, 20), 'after <C-w>c on the work window the layout comes back')
H.eq(g:state().work, text, 'the work buffer still holds its text')
g:type('<C-w>h')
g:type('<C-w>j')
s = g:type('hello')
H.eq({ s.chat.focused, s.mode, s.chat.text }, { true, 'i', 'hello' }, 'moving into the chat box with window keys also starts typing there')
g:type('<C-u>')
s = g:type('<Esc>')
H.eq({ s.chat.focused, s.mode, s.work }, { false, 'n', text }, 'and Esc goes back to your buffer')
g:type(':help<CR>')
g:type(':q<CR>')
H.ok(not g.exited and vim.wait(2000, windows, 20), ':q in a help window closes only that window')

H.section('text from Claude is shown safely')
g:lua('require("nvim-game.engine").load(2)')
g:wait(playing(2), 'challenge 2 again')
g:reply({ hint = 'Line\ttwo \27[31mred\r\nnext', at = { 99, 0 } })
g:type('<Space>h')
g:type('<Space>h')
s = g:wait(function(st) return st.hints == 2 and #st.busy == 0 end, 'a hint with control characters')
H.eq(g:last_message().text, 'Line two  [31mred next', 'control characters are replaced by spaces')
H.eq(s.label, nil, 'a place outside the buffer is ignored')

H.section('quitting')
g:send(':q<CR>')
H.ok(vim.wait(3000, function() return g.exited end, 20), ':q leaves the game')

---------------------------------------------------------------------------------------
H.section('without Claude')
g = H.start({ env = { GAME_COACH = 'off' } })
g:type('<Space>h')
g:type('<Space>h')
H.has(g:last_message().text, 'No more hints without Claude', 'only the built-in hint')
g:lua('require("nvim-game.engine").load(16)')
g:wait(playing(16), 'the last built-in challenge')
g:type('<Space>n')
H.has(g:last_message().text, 'New challenges come from Claude', 'no new challenges')
s = g:type('<Space>a')
H.has(g:last_message().text, 'Claude is not available', 'no questions')
H.eq(s.chat.focused, false, 'and the chat box is not opened')

H.section('every built-in challenge, typed into the game')
for i, ch in ipairs(levels.list) do
  g:lua('require("nvim-game.engine").load(...)', i)
  g:wait(playing(i), 'challenge ' .. i)
  g:type(ch.keys)
  s = g:wait(solved, ch.id .. ' to be solved')
  H.ok(s.result and s.result.count == ch.par and s.result.stars == 3, ('%2d %-20s par %d'):format(i, ch.id, ch.par),
    vim.inspect({ result = s.result, keys = s.keys, work = s.work }))
end

H.section('writing and quitting, as in any Neovim')
g:lua('require("nvim-game.engine").load(1)')
g:wait(playing(1), 'challenge 1')
g:type('l')
g:lua('vim.v.errmsg = ""')
s = g:type(':w<CR>')
H.eq(g:lua('return vim.v.errmsg'), '', ':w gives no error')
H.has(g:lua('return vim.fn.execute("messages")'), 'Nothing to write', 'it says there is nothing to write')
H.eq({ s.phase, s.work, s.count }, { 'play', { 'Helllo, Neovim.' }, 1 }, 'the game goes on, and :w costs no keys')
H.eq(vim.fn.glob(g.dir .. '/data/nvim-game*') .. vim.fn.glob(root .. '/nvim-game:*'), '', 'no file is written')
g:type('lx')
s = g:wait(solved, 'the challenge to be solved after :w')
H.eq(s.result.count, 3, 'and the solve counts three keys')
g:send(':wq<CR>')
H.ok(vim.wait(3000, function() return g.exited end, 20), ':wq leaves the game')
g = H.start({ env = { GAME_COACH = 'off' } })
g:type('x')
g:send('ZZ')
H.ok(vim.wait(3000, function() return g.exited end, 20), 'ZZ leaves the game')
g = H.start({ env = { GAME_COACH = 'off' } })
g:type('x')
g:send(':x<CR>')
H.ok(vim.wait(3000, function() return g.exited end, 20), ':x leaves the game')

H.section('in a real terminal: every way out ends the whole game')
for _, way in ipairs({
  { ':q<CR>', ':q\r' }, { ':qa<CR>', ':qa\r' }, { ':qa!<CR>', ':qa!\r' }, { '<Space>q', ' q' },
  { 'ZZ', 'ZZ' }, { ':wq<CR>', ':wq\r' }, { ':x<CR>', ':x\r' }, { ':q<CR> after an edit', 'x:q\r' },
}) do
  local t = H.terminal()
  t:type(way[2])
  local gone = t:gone()
  H.ok(gone and not t:screen():find('Press ENTER', 1, true), way[1] .. ' ends it at once, with no prompt to press Enter at',
    vim.inspect({ exited = t.exited, game_running = vim.uv.kill(t.game, 0) == 0, folder_left = vim.uv.fs_stat(t.run_dir) ~= nil,
      prompt = t:screen():find('Press ENTER', 1, true) ~= nil }))
  t:stop()
end

H.section('in a real terminal: a note on the command line never stops the game')
for _, size in ipairs({ { 136, 31 }, { 80, 20 }, { 60, 18 }, { 44, 14 } }) do
  local t = H.terminal({ width = size[1], height = size[2] })
  t:type('x:w\r')
  vim.wait(400)
  t:type(':Game nope\r')
  vim.wait(400)
  local said = t:screen():find('Nothing to write', 1, true) ~= nil
  -- at a "Press ENTER" prompt this :q would only answer the prompt, and the game would go on
  t:type(':q\r')
  H.ok(said and t:gone() and not t:screen():find('Press ENTER', 1, true),
    ('%dx%d: :w says there is nothing to write, in words that fit, and the next command is taken'):format(size[1], size[2]),
    vim.inspect({ said = said, exited = t.exited, prompt = t:screen():find('Press ENTER', 1, true) ~= nil }))
  t:stop()
end

H.section('in a real terminal: taking the terminal away ends the game too')
local t = H.terminal()
H.ok(vim.uv.fs_stat(t.sock) ~= nil, 'while it runs, its socket is in a folder of its own')
vim.fn.chanclose(t.job)
H.ok(t:gone(), 'the terminal closes: no game is left running, and its folder is gone')
t:stop()
for _, signal in ipairs({ 'sigterm', 'sighup' }) do
  t = H.terminal()
  vim.uv.kill(t.pid, signal)
  H.ok(t:gone(), signal .. ' to the launcher: no game is left running, and its folder is gone')
  t:stop()
end

H.finish()
