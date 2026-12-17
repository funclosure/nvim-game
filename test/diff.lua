-- What the game marks in the buffer: the text that has to go, and where text is missing.
-- Checks the comparison on every built-in challenge and on half-finished edits.
--   nvim --clean --headless -l test/diff.lua

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)
local diff = require('nvim-game.diff')
local levels = require('nvim-game.levels')

local passed, failed = 0, 0
local function eq(got, want, name)
  if vim.deep_equal(got, want) then
    passed = passed + 1
    print('ok   ' .. name)
  else
    failed = failed + 1
    print('FAIL ' .. name)
    print('       got  ' .. vim.inspect(got, { newline = ' ', indent = '' }))
    print('       want ' .. vim.inspect(want, { newline = ' ', indent = '' }))
  end
end

-- What is marked, as text: { remove = { 'by ' }, carets = { '1:6' }, lines = { 2 },
-- add = { 'Neo' }, new_lines = { 2 }, gaps = { 'after 1: 1' } }
local function marks(work, target)
  local d = diff.compare(work, target)
  local out = { todo = d.todo }
  local function push(key, value)
    out[key] = out[key] or {}
    table.insert(out[key], value)
  end
  for _, m in ipairs(d.work) do
    if m.whole then
      push('lines', m.line)
    else
      for _, r in ipairs(m.remove) do
        push('remove', work[m.line]:sub(r[1] + 1, r[2]))
        push('remove_at', m.line .. ':' .. r[1])
      end
      for _, c in ipairs(m.carets) do
        push('carets', m.line .. ':' .. c)
      end
    end
  end
  for _, m in ipairs(d.target) do
    if m.whole then
      push('new_lines', m.line)
    else
      for _, r in ipairs(m.add) do
        push('add', target[m.line]:sub(r[1] + 1, r[2]))
      end
    end
  end
  for _, g in ipairs(d.gaps) do
    push('gaps', ('after %d: %d'):format(g.after, g.count))
  end
  return out
end

local by_id = {}
for _, ch in ipairs(levels.list) do
  by_id[ch.id] = ch
end
local function level(id)
  return marks(by_id[id].start, by_id[id].target)
end

print('the built-in challenges, at their start')
eq(level('one-letter-too-many'), { todo = 1, remove = { 'l' }, remove_at = { '1:2' } },
  'one letter too many: the first l the cursor reaches')
eq(level('up-and-down'), { todo = 2, remove = { 'p', 'r' }, remove_at = { '2:0', '4:1' } },
  'up and down: one letter on each of the two lines')
eq(level('insert'), { todo = 1, carets = { '1:6' }, add = { 'Neo' } },
  'insert: a mark where Neo goes, and Neo marked in the target')
eq(level('word-by-word'), { todo = 1, remove = { 'by ' }, remove_at = { '1:10' } },
  'word by word: the first "by " that starts on a word')
eq(level('both-ends'), { todo = 1, carets = { '1:0', '1:17' }, add = { '- ', '.' } },
  'both ends: a mark at each end of the line')
eq(level('whole-lines'), { todo = 2, lines = { 1, 4 } },
  'whole lines: the first of each pair of repeated lines')
eq(level('a-new-line'), { todo = 1, new_lines = { 2 }, gaps = { 'after 1: 1' } },
  'a new line: a gap below line 1')
eq(level('change-a-word'), { todo = 1, remove = { 'green' }, remove_at = { '1:11' }, add = { 'blue' } },
  'change a word: the whole word, not single letters')
eq(level('cut-a-word'), { todo = 1, remove = { 'old ' }, remove_at = { '1:13' } },
  'cut a word: the word and the space after it')
eq(level('inside-quotes'), { todo = 1, remove = { 'untitled draft' }, remove_at = { '1:13' }, add = { 'Inbox' } },
  'inside the quotes: what is between the quotes')
eq(level('up-to'), { todo = 1, remove = { 'to: bob, ' }, remove_at = { '1:14' } },
  'up to: from "to" up to the next argument')
eq(level('same-again'), { todo = 3, carets = { '1:' .. #by_id['same-again'].start[1], '2:' .. #by_id['same-again'].start[2], '3:' .. #by_id['same-again'].start[3] }, add = { ';', ';', ';' } },
  'same again: a mark at the end of each line')
eq(level('move-a-paragraph'), { todo = 6, lines = { 1, 2, 3 }, new_lines = { 4, 5, 6 }, gaps = { 'after 6: 3' } },
  'move a paragraph: the paragraph, and where it goes')
eq(level('column-of-dashes'), { todo = 3, carets = { '1:0', '2:0', '3:0' }, add = { '- ', '- ', '- ' } },
  'column of dashes: a mark at the start of each line')
do
  local m = level('rename-everywhere')
  eq({ m.todo, m.remove, m.add }, { 3, { 'tmp', 'tmp', 'tmp' }, { 'total', 'total', 'total' } },
    'rename everywhere: each tmp')
  m = level('record-once')
  eq({ m.todo, m.remove, m.add, #m.carets }, { 4, { 'let', 'let', 'let', 'let' }, { 'const', ';', 'const', ';', 'const', ';', 'const', ';' }, 4 },
    'record once: each let, and a mark at the end of each line')
end

print('\nevery built-in: nothing is marked once the buffer equals the target')
local clean = true
for _, ch in ipairs(levels.list) do
  local d = diff.compare(ch.target, ch.target)
  if d.todo ~= 0 or #d.work + #d.target + #d.gaps ~= 0 then clean = false end
  -- and every mark at the start points inside the text
  d = diff.compare(ch.start, ch.target)
  for _, m in ipairs(d.work) do
    local len = #ch.start[m.line]
    for _, r in ipairs(m.remove or {}) do
      if r[1] < 0 or r[2] > len or r[1] >= r[2] then clean = false end
    end
    for _, c in ipairs(m.carets or {}) do
      if c < 0 or c > len then clean = false end
    end
  end
end
eq(clean, true, 'no marks at the target, and all marks inside the text')

print('\nhalf-finished edits')
eq(marks({ 'I use Nvim every day.' }, { 'I use Neovim every day.' }), { todo = 1, carets = { '1:7' }, add = { 'eo' } },
  'a word half typed: a mark after what is typed, nothing to take out')
eq(marks({ 'The sky is  today.' }, { 'The sky is blue today.' }), { todo = 1, carets = { '1:11' }, add = { 'blue' } },
  'after cw: a mark between the two spaces')
eq(marks({ 'The sky is b today.' }, { 'The sky is blue today.' }), { todo = 1, carets = { '1:12' }, add = { 'lue' } },
  'the first letter typed: the mark moves on')
eq(marks({ 'port: 8081' }, { 'port: 8080' }), { todo = 1, remove = { '1' }, remove_at = { '1:9' }, add = { '0' } },
  'one wrong digit in a number: that digit')
eq(marks({ '1. Wake up', '2.', '3. Write code' }, { '1. Wake up', '2. Coffee', '3. Write code' }), { todo = 1, carets = { '2:2' }, add = { ' Coffee' } },
  'a new line half typed: a mark at its end')
eq(marks({ 'a', 'b' }, { 'x', 'a', 'b' }), { todo = 1, new_lines = { 1 }, gaps = { 'after 0: 1' } },
  'a line missing at the top')
eq(marks({ 'a', 'b' }, { 'a', 'b', 'c', 'd' }), { todo = 2, new_lines = { 3, 4 }, gaps = { 'after 2: 2' } },
  'lines missing at the end')
eq(marks({ 'junk', 'let b = 2' }, { 'let b = 3' }), { todo = 2, lines = { 1 }, remove = { '2' }, remove_at = { '2:8' }, add = { '3' } },
  'two lines for one: the line that is most alike is kept')
eq(marks({ '' }, { 'hello' }), { todo = 1, carets = { '1:0' }, add = { 'hello' } },
  'an empty buffer')
eq(marks({ 'hello' }, { '' }), { todo = 1, remove = { 'hello' }, remove_at = { '1:0' } },
  'an empty target line')
eq(marks({ 'a', '', 'b', '', 'c' }, { 'a', '', 'c' }), { todo = 2, lines = { 3, 4 } },
  'a paragraph to delete: it starts on the text, not on the blank line')
eq(marks({ 'naïve café' }, { 'naïve cafe' }), { todo = 1, remove = { 'é' }, remove_at = { '1:10' }, add = { 'e' } },
  'text that is not ASCII: the whole character is marked')
eq(marks({ 'café' }, { 'cafè' }), { todo = 1, remove = { 'é' }, remove_at = { '1:3' }, add = { 'è' } },
  'two characters that share a first byte: no mark cuts a character in two')

print(('\n%d passed, %d failed'):format(passed, failed))
vim.cmd(failed == 0 and 'qa!' or 'cq')
