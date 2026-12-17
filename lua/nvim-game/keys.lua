-- Vim key notation helpers, and one-line explanations of the commands the game knows.
-- A challenge's `teaches` list uses the ids of M.explain.

local M = {}

-- "ci\"Inbox<Esc>" -> raw keycodes, as if typed.
function M.raw(notation)
  return vim.api.nvim_replace_termcodes(notation, true, true, true)
end

-- Raw keycodes -> single keys in Neovim's own notation: { "c", "i", "\"", "<Esc>" }.
-- keytrans() writes every special key as <...> and a literal "<" as <lt>, so any "<" starts one key.
function M.tokens(raw)
  local s = vim.fn.keytrans(raw)
  local out, i = {}, 1
  while i <= #s do
    local key = s:match('^<[^<>]+>', i) or s:match('^[\1-\127\194-\244][\128-\191]*', i) or s:sub(i, i)
    out[#out + 1] = key
    i = i + #key
  end
  return out
end

function M.split(notation)
  return M.tokens(M.raw(notation))
end

function M.count(notation)
  return #M.split(notation)
end

-- One line per command. Shown in Claude's pane when a command is new to the player.
M.explain = {
  -- moving
  h = 'moves one character left',
  l = 'moves one character right',
  j = 'moves one line down',
  k = 'moves one line up',
  w = 'jumps to the start of the next word',
  b = 'jumps back to the start of the word',
  e = 'jumps to the end of the word',
  W = 'like `w`, but only spaces separate words',
  B = 'like `b`, but only spaces separate words',
  E = 'like `e`, but only spaces separate words',
  ['0'] = 'jumps to the start of the line',
  ['^'] = 'jumps to the first character of the line that is not a space',
  ['$'] = 'jumps to the end of the line',
  ['+'] = 'jumps to the start of the next line',
  ['-'] = 'jumps to the start of the line above',
  gg = 'jumps to the first line',
  G = 'jumps to the last line; `3G` jumps to line 3',
  ['{'] = 'jumps back to the blank line before this paragraph',
  ['}'] = 'jumps to the blank line after this paragraph',
  ['%'] = 'jumps to the matching bracket',
  f = 'with a character, jumps to it on this line: `f,` lands on the next comma',
  F = 'like `f`, but looks to the left',
  t = 'with a character, stops just before it: `dt,` deletes up to the comma',
  T = 'like `t`, but looks to the left',
  [';'] = 'repeats the last `f`, `t`, `F` or `T`',
  [','] = 'repeats the last `f`, `t`, `F` or `T` the other way',
  ['/'] = 'searches forward: `/word` then `<CR>`',
  ['?'] = 'searches backward',
  n = 'jumps to the next search match',
  N = 'jumps to the previous search match',
  ['*'] = 'searches for the word under the cursor',
  ['#'] = 'searches backward for the word under the cursor',
  count = 'a number before a command repeats it: `3w` moves three words, `2dd` deletes two lines',

  -- inserting
  i = 'starts Insert mode before the cursor; what you type now is text',
  a = 'starts Insert mode after the cursor',
  I = 'starts Insert mode at the start of the line',
  A = 'starts Insert mode at the end of the line',
  o = 'opens a new line below and starts Insert mode',
  O = 'opens a new line above and starts Insert mode',
  ['<Esc>'] = 'leaves Insert mode and returns to Normal mode',

  -- changing
  x = 'deletes the character under the cursor',
  X = 'deletes the character before the cursor',
  r = 'replaces the character under the cursor with the next one you type',
  R = 'starts Replace mode: what you type overwrites the text',
  d = 'deletes what the next motion covers: `dw` deletes to the next word',
  dd = 'deletes the whole line',
  D = 'deletes from the cursor to the end of the line',
  c = 'deletes what the next motion covers and starts Insert mode: `cw` changes a word',
  cc = 'clears the whole line and starts Insert mode',
  C = 'changes from the cursor to the end of the line',
  s = 'deletes the character under the cursor and starts Insert mode',
  J = 'joins the next line onto this one',
  ['~'] = 'switches the case of the character under the cursor',
  gu = 'makes what the next motion covers lower case: `guw`',
  gU = 'makes what the next motion covers upper case: `gUw`',
  ['>'] = 'indents: `>>` indents the line',
  ['<lt>'] = 'removes indent: `<<` on the line',
  ['<C-a>'] = 'adds one to the number under or after the cursor',
  ['<C-x>'] = 'subtracts one from the number under or after the cursor',
  u = 'undoes your last change',
  ['<C-r>'] = 'redoes what you just undid',
  ['.'] = 'repeats your last change',

  -- copying and pasting
  y = 'copies what the next motion covers: `yw` copies a word',
  yy = 'copies the whole line',
  p = 'puts the last deleted or copied text after the cursor, or below the line',
  P = 'puts the last deleted or copied text before the cursor, or above the line',
  ['"'] = 'names a register for the next delete, copy or put: `"ayy` copies the line into `a`',

  -- text objects
  iw = 'the word under the cursor. After an operator: `ciw` changes it, `diw` deletes it',
  aw = 'the word under the cursor and the space next to it: `daw`',
  ['i"'] = 'the text inside the quotes. After an operator: `ci"` changes it, `di"` deletes it',
  ['a"'] = 'the quotes and the text inside them: `da"`',
  ["i'"] = "the text inside single quotes: `ci'`",
  ['i('] = 'the text inside the round brackets: `ci(`',
  ['a('] = 'the round brackets and the text inside them: `da(`',
  ['i['] = 'the text inside the square brackets: `ci[`',
  ['i{'] = 'the text inside the curly brackets: `ci{`',
  ['a{'] = 'the curly brackets and the text inside them: `da{`',
  it = 'the text inside an HTML or XML tag: `cit`',
  ip = 'the paragraph under the cursor: `dip`',
  ap = 'the paragraph under the cursor and the blank line after it: `dap`',

  -- selecting
  v = 'starts selecting characters; a motion grows the selection, an operator acts on it',
  V = 'starts selecting whole lines',
  ['<C-v>'] = 'starts selecting a column. Then `I` types on every selected line at once, when you press `<Esc>`',
  gv = 'selects the last selection again',

  -- macros
  q = 'records your keys: `qq` starts recording into `q`, `q` stops',
  ['@'] = 'replays a recording: `@q` once, `3@q` three times',

  -- command line
  [':s'] = 'replaces text: `:%s/old/new/` on every line, with `g` at the end for every match on a line',
  [':g'] = 'runs a command on every line that matches: `:g/TODO/d` deletes them',
  [':d'] = 'deletes lines: `:2,4d`',
  [':m'] = 'moves lines: `:m 0` moves the line to the top',
  [':t'] = 'copies lines: `:t.` duplicates the line',
  [':norm'] = 'types Normal-mode keys on each line of a range: `:%norm A;`',
  [':sort'] = 'sorts lines: `:sort`',
}

-- The ids, sorted, for the prompt that asks Claude for a new challenge.
function M.ids()
  local ids = vim.tbl_keys(M.explain)
  table.sort(ids)
  return ids
end

return M
