-- What you see: Claude's pane on the left with the chat box under it, and beside it
-- the buffer you edit with the target below. Also the marks in your buffer, Claude's
-- cursor while it writes or plays, hint labels, and the map.
-- This module only draws; the rules are in engine.lua.

local api = vim.api
local uv = vim.uv
local diff = require('nvim-game.diff')

local M = { win = {}, buf = {} }

local ns = api.nvim_create_namespace('nvim-game')
local ns_claude = api.nvim_create_namespace('nvim-game-claude')
local ns_diff = api.nvim_create_namespace('nvim-game-diff')

-- Delays are multiplied by this. Tests set it to 0.
M.speed = tonumber(vim.env.GAME_SPEED or '') or 1

local function highlights()
  local function hl(name, opts)
    opts.default = true
    api.nvim_set_hl(0, name, opts)
  end
  hl('NvimGameTitle', { link = 'Title' })
  hl('NvimGameClaude', { link = 'DiagnosticInfo' })
  hl('NvimGameYou', { link = 'DiagnosticHint' })
  hl('NvimGameKey', { link = 'String' })
  hl('NvimGameDim', { link = 'Comment' })
  hl('NvimGameStar', { link = 'DiagnosticWarn' })
  hl('NvimGameDone', { link = 'Comment' })
  hl('NvimGameDiffer', { link = 'DiagnosticWarn' })
  -- in your buffer: text that has to go, and the mark where text is missing
  hl('NvimGameRemove', { fg = 'NvimLightGrey1', bg = 'NvimDarkRed', ctermfg = 0, ctermbg = 9 })
  hl('NvimGameAdd', { link = 'Added' })
  -- in the target: text your buffer does not have yet
  hl('NvimGameMissing', { link = 'DiffAdd' })
  hl('NvimGameCursor', { reverse = true })
end

local function valid(win)
  return win and api.nvim_win_is_valid(win)
end

local function wo(win, opts)
  for name, value in pairs(opts) do
    api.nvim_set_option_value(name, value, { win = win, scope = 'local' })
  end
end

local function scratch()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'hide'
  vim.bo[buf].modifiable = false
  return buf
end

local function write(buf, lines)
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

local function esc(text)
  return (text:gsub('%%', '%%%%'))
end

local WORK = { number = true, relativenumber = false, wrap = true, signcolumn = 'no', cursorline = false, list = false }

-- How many screen rows the lines take in a window, with long lines wrapped.
local function rows_in(win, lines)
  local width = math.max(1, api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff)
  local n = 0
  for _, line in ipairs(lines) do
    n = n + math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / width))
  end
  return n
end

-- Sizes the windows for the current terminal. The work buffer gets room for its
-- text and up to three rows more, so the target sits right below it. When the terminal
-- is short, the spare rows go first, so the whole target stays in view.
function M.layout()
  if not (valid(M.win.work) and valid(M.win.pane) and valid(M.win.target)) then return end
  local cols, rows = vim.o.columns, vim.o.lines
  if vim.o.cmdheight ~= 1 then vim.o.cmdheight = 1 end
  api.nvim_win_set_width(M.win.pane, math.max(30, math.min(48, math.floor(cols * 0.36))))
  if valid(M.win.chat) then api.nvim_win_set_height(M.win.chat, M.chat_rows()) end
  -- rows beside the pane: all but the status line, the command line and the separator.
  -- Each window's height includes its title line.
  local room = rows - vim.o.cmdheight - 2
  local start, target = M.sizes and M.sizes[1] or {}, M.sizes and M.sizes[2] or {}
  local need_target = rows_in(M.win.target, target) + 1
  local need_work = math.max(rows_in(M.win.work, start), need_target - 1) + 1
  local work = need_work + math.max(0, math.min(3, room - need_work - need_target))
  if work + need_target > room then work = math.min(need_work, math.ceil(room / 2)) end
  work = math.max(2, math.min(work, room - 2))
  api.nvim_win_set_height(M.win.target, math.max(2, room - work))
  api.nvim_win_set_height(M.win.work, work)
end

-- Creates the pane, the target and the chat box if one is missing (first run, or
-- closed by hand). They are made together, in a fixed order, so the layout is always
-- the same: the pane above the chat box on the left, next to where your text starts,
-- and your buffer above the target on the right.
local function windows()
  if not valid(M.win.work) then
    M.win.work = api.nvim_get_current_win()
  end
  if not (valid(M.win.pane) and valid(M.win.target) and valid(M.win.chat)) then
    -- the cursor may have landed in the chat box (and Insert mode) when its neighbour
    -- was closed: put it back in your buffer, in Normal mode, where it was
    local typing = M.in_chat() and api.nvim_get_mode().mode:sub(1, 1) == 'i'
    local at = api.nvim_win_get_cursor(M.win.work)
    vim.schedule(function()
      if not valid(M.win.work) or valid(M.map_win) then return end
      if api.nvim_get_current_win() ~= M.win.work then api.nvim_set_current_win(M.win.work) end
      if typing then
        vim.cmd('stopinsert')
        vim.schedule(function()
          if valid(M.win.work) then pcall(api.nvim_win_set_cursor, M.win.work, at) end
        end)
      end
    end)
    for _, name in ipairs({ 'chat', 'target', 'pane' }) do
      if valid(M.win[name]) then pcall(api.nvim_win_close, M.win[name], true) end
    end
    M.win.pane = api.nvim_open_win(M.buf.pane, false, { split = 'left', win = M.win.work, width = 40 })
    wo(M.win.pane, {
      number = false, relativenumber = false, wrap = true, linebreak = true, breakindent = true,
      signcolumn = 'no', cursorline = false, winfixwidth = true, conceallevel = 2, concealcursor = 'nvic',
      fillchars = 'eob: ', list = false, winbar = '%#NvimGameClaude# Claude%*',
    })
    M.win.target = api.nvim_open_win(M.buf.target, false, { split = 'below', win = M.win.work, height = 4 })
    wo(M.win.target, {
      number = true, relativenumber = false, wrap = true, signcolumn = 'no', cursorline = false,
      winfixheight = true, fillchars = 'eob: ', list = false, winbar = ' target',
    })
    M.win.chat = api.nvim_open_win(M.buf.chat, false, { split = 'below', win = M.win.pane, height = 2 })
    wo(M.win.chat, {
      number = false, relativenumber = false, wrap = true, linebreak = true, breakindent = false,
      signcolumn = 'no', cursorline = false, winfixheight = true, conceallevel = 0, fillchars = 'eob: ',
      list = false, winbar = '',
      statuscolumn = '%#NvimGameClaude#%{v:virtnum == 0 && v:lnum == 1 ? "› " : "  "}',
    })
  end
  wo(M.win.work, WORK)
  M.layout()
end

-- The chat box: a small window under Claude's pane where you type a question to
-- Claude. It is only ever used in Insert mode: Enter sends, Esc goes back to your
-- buffer. While it is empty it says how to use it.
local function chat_note()
  local buf = M.buf.chat
  if not (buf and api.nvim_buf_is_valid(buf)) then return end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  -- (only with the pane above it: alone in its column, the box cannot change height
  -- without taking the rows from the whole screen)
  if valid(M.win.chat) and valid(M.win.pane) and api.nvim_win_get_height(M.win.chat) ~= M.chat_rows() then
    api.nvim_win_set_height(M.win.chat, M.chat_rows())
    api.nvim_win_call(M.win.chat, function() vim.fn.winrestview({ topline = 1 }) end)
  end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  if #lines > 1 or lines[1] ~= '' then return end
  local note = M.in_chat() and { { 'Enter sends, Esc goes back', 'NvimGameDim' } }
    or (M.chat_off and { { 'Claude is not available here', 'NvimGameDim' } })
    or { { 'Ask Claude  ', 'NvimGameDim' }, { '<Space>a', 'NvimGameKey' } }
  api.nvim_buf_set_extmark(buf, ns, 0, 0, { virt_text = note, virt_text_pos = 'overlay' })
end

-- How tall the chat box is: two rows (one on a short terminal), and up to five while
-- a longer question is being typed.
function M.chat_rows()
  local base = vim.o.lines >= 20 and 2 or 1
  if not valid(M.win.chat) then return base end
  return math.max(base, math.min(5, api.nvim_win_text_height(M.win.chat, {}).all))
end

-- True while you are typing in the chat box.
function M.in_chat()
  return valid(M.win.chat) and api.nvim_get_current_win() == M.win.chat
end

-- Puts the cursor in the chat box, ready to type.
function M.focus_chat()
  windows()
  api.nvim_set_current_win(M.win.chat)
  vim.cmd('startinsert!')
  chat_note()
end

-- What is typed in the chat box, for tests and a second client.
function M.chat_state()
  local buf = M.buf.chat
  return {
    focused = M.in_chat(),
    text = buf and api.nvim_buf_is_valid(buf) and table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), ' ') or '',
  }
end

local function chat_buffer()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'hide'
  local pending
  -- Enter: take the question and leave Insert mode. The question is sent once the
  -- cursor is back in your buffer.
  vim.keymap.set('i', '<CR>', function()
    local text = vim.trim(table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), ' '))
    if text ~= '' then
      pending = text
      api.nvim_buf_set_lines(buf, 0, -1, false, { '' })
    end
    vim.cmd('stopinsert')
  end, { buffer = buf, desc = 'nvim-game: send the question to Claude' })
  -- Leaving Insert mode (Esc, or Enter above) goes back to your buffer. The switch
  -- waits until Insert mode has ended, so your cursor there stays where it was.
  api.nvim_create_autocmd('InsertLeave', {
    buffer = buf,
    callback = function()
      vim.schedule(function()
        if M.in_chat() and valid(M.win.work) then api.nvim_set_current_win(M.win.work) end
        chat_note()
        local question = pending
        pending = nil
        if question and M.on_ask then M.on_ask(question) end
      end)
    end,
  })
  api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, { buffer = buf, callback = chat_note })
  -- Entering the box in any other way (<C-w>w) also starts typing. Not when the cursor
  -- only landed here because a neighbour was closed: then the layout is about to be
  -- rebuilt and the cursor goes back to your buffer.
  api.nvim_create_autocmd({ 'WinEnter', 'WinLeave' }, {
    callback = function()
      vim.schedule(function()
        local whole = valid(M.win.work) and valid(M.win.pane) and valid(M.win.target)
        if whole and M.in_chat() and api.nvim_get_mode().mode == 'n' then vim.cmd('startinsert!') end
        chat_note()
      end)
    end,
  })
  return buf
end

function M.setup()
  highlights()
  vim.o.laststatus = 3
  vim.o.showtabline = 0
  vim.o.ruler = false
  vim.o.showcmd = true
  vim.o.showmode = true
  vim.o.equalalways = false
  vim.o.shortmess = vim.o.shortmess .. 'I'
  vim.o.statusline = "%{%v:lua.require'nvim-game.engine'.statusline()%}"
  M.win.work = api.nvim_get_current_win()
  M.buf.pane = scratch()
  M.buf.target = scratch()
  M.buf.chat = chat_buffer()
  windows()
  chat_note()
  api.nvim_create_autocmd('ColorScheme', { callback = highlights })
end

-- True for the windows of the game.
function M.is_game_window(win)
  return win == M.win.work or win == M.win.pane or win == M.win.target or win == M.win.chat
end

-- After a window was closed by hand: makes sure the work window exists and shows the
-- work buffer, and recreates the others. Returns false while the map is open.
function M.repair()
  if valid(M.map_win) then return false end
  if not valid(M.win.work) then
    M.win.work = api.nvim_get_current_win()
    if M.win.work == M.win.pane then M.win.pane = nil end
    if M.win.work == M.win.target then M.win.target = nil end
    if M.win.work == M.win.chat then M.win.chat = nil end
    wo(M.win.work, { winfixwidth = false, winfixheight = false, conceallevel = 0, fillchars = '', linebreak = false, breakindent = false, statuscolumn = '' })
    if M.buf.work and api.nvim_buf_is_valid(M.buf.work) then api.nvim_win_set_buf(M.win.work, M.buf.work) end
    if M.titles then M.title(M.titles[1], M.titles[2]) end
  end
  windows()
end

-- Writes lines into your buffer. join: as part of the change before it, so that one
-- `u` undoes them together.
-- Only the lines that differ are written, so an undo puts the cursor at the change.
function M.write_work(lines, join)
  local buf = M.buf.work
  local now = api.nvim_buf_get_lines(buf, 0, -1, false)
  local top, bottom = 0, 0
  while top < math.min(#now, #lines) and now[top + 1] == lines[top + 1] do
    top = top + 1
  end
  while bottom < math.min(#now, #lines) - top and now[#now - bottom] == lines[#lines - bottom] do
    bottom = bottom + 1
  end
  if top == #now and top == #lines then return end
  api.nvim_buf_call(buf, function()
    if join then pcall(vim.cmd, 'undojoin') end
    api.nvim_buf_set_lines(buf, top, #now - bottom, false, vim.list_slice(lines, top + 1, #lines - bottom))
  end)
end

-- A fresh buffer for a challenge, shown in the work window. The old one is wiped.
-- name: for the buffer's name, which you see in :ls only.
function M.open_work(name)
  windows()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  if M.buf.work and api.nvim_buf_is_valid(M.buf.work) then vim.bo[M.buf.work].modified = false end
  api.nvim_win_set_buf(M.win.work, buf)
  -- The buffer is not a file, but :w and :wq must not fail with an error: with
  -- 'acwrite' and a name, a write is handed to the game (BufWriteCmd in engine.lua).
  vim.bo[buf].buftype = 'acwrite'
  M.opened = (M.opened or 0) + 1
  if not pcall(api.nvim_buf_set_name, buf, 'nvim-game:' .. (name or 'challenge')) then
    pcall(api.nvim_buf_set_name, buf, ('nvim-game:%s-%d'):format(name or 'challenge', M.opened))
  end
  wo(M.win.work, WORK)
  M.buf.work = buf
  return buf
end

function M.work_lines()
  return api.nvim_buf_get_lines(M.buf.work, 0, -1, false)
end

local function bar(left, right)
  if not valid(M.win.work) then return end
  local text = '%#NvimGameTitle# ' .. esc(left) .. ' %*'
  if right and right ~= '' then text = text .. '%=%#NvimGameClaude#' .. esc(right) .. ' %*' end
  wo(M.win.work, { winbar = text })
end

-- The title line above the work buffer. `right` is shown at the right edge.
function M.title(left, right)
  M.titles = { left, right }
  bar(left, right)
end

-- start: the lines the challenge starts with, for the layout.
function M.set_target(lines, filetype, start)
  write(M.buf.target, lines)
  vim.bo[M.buf.target].filetype = filetype
  M.sizes = { start or {}, lines }
  M.layout()
end

-- Marks your buffer with what `d` (from diff.compare) found: text that has to go, a
-- thin bar where text is missing, and a line of its own where whole lines are missing.
-- The marks are drawn on top of the text; the text itself is not touched.
local function mark_work(work, d)
  local buf = M.buf.work
  if not (buf and api.nvim_buf_is_valid(buf)) then return end
  api.nvim_buf_clear_namespace(buf, ns_diff, 0, -1)
  -- only when the buffer holds exactly these lines
  if not d or not vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), work) then return end
  local function mark(row, col, opts)
    opts.strict = false
    pcall(api.nvim_buf_set_extmark, buf, ns_diff, row, col, opts)
  end
  for _, m in ipairs(d.work) do
    local row = m.line - 1
    if m.whole then
      mark(row, 0, { line_hl_group = 'NvimGameRemove', number_hl_group = 'NvimGameDiffer' })
    else
      mark(row, 0, { number_hl_group = 'NvimGameDiffer' })
      for _, r in ipairs(m.remove) do
        mark(row, r[1], { end_col = r[2], hl_group = 'NvimGameRemove', priority = 200 })
      end
      for _, col in ipairs(m.carets) do
        mark(row, col, { virt_text = { { '▏', 'NvimGameAdd' } }, virt_text_pos = 'inline', right_gravity = false })
      end
    end
  end
  local above = 0
  for _, g in ipairs(d.gaps) do
    local note = { { ('+ %d line%s here'):format(g.count, g.count == 1 and ' goes' or 's go'), 'NvimGameAdd' } }
    if g.after == 0 then
      above = above + 1
      mark(0, 0, { virt_lines = { note }, virt_lines_above = true })
    else
      mark(g.after - 1, 0, { virt_lines = { note } })
    end
  end
  -- a line drawn above the first line is hidden until the window is told to show it
  if above > 0 and valid(M.win.work) and api.nvim_win_get_buf(M.win.work) == buf then
    api.nvim_win_call(M.win.work, function()
      if vim.fn.line('w0') == 1 then vim.fn.winrestview({ topfill = above }) end
    end)
  end
end

-- Compares your buffer with the target and marks both. In the target, lines already
-- right are dimmed and text your buffer lacks is highlighted. In your buffer, text
-- that has to go is highlighted and a bar shows where text is missing.
-- quiet: leave your buffer unmarked (while Claude is still writing the challenge).
function M.refresh_target(work, target, quiet)
  local buf = M.buf.target
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local d = diff.compare(work, target)
  local by_line = {}
  for _, m in ipairs(d.target) do
    by_line[m.line] = m
  end
  for i, line in ipairs(target) do
    local m = by_line[i]
    if not m then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = #line, hl_group = 'NvimGameDone', number_hl_group = 'NvimGameDone', priority = 200 })
    elseif m.whole then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = #line, hl_group = 'NvimGameMissing', number_hl_group = 'NvimGameDiffer', priority = 200 })
    else
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { number_hl_group = 'NvimGameDiffer' })
      for _, r in ipairs(m.add) do
        api.nvim_buf_set_extmark(buf, ns, i - 1, r[1], { end_col = r[2], hl_group = 'NvimGameMissing', priority = 200 })
      end
    end
  end
  if valid(M.win.target) then
    local todo = d.todo
    local note = todo == 0 and '%#NvimGameDone#  matches%*' or ('%%#NvimGameDiffer#  %d line%s to go%%*'):format(todo, todo == 1 and '' or 's')
    -- what the marks in your buffer mean
    local key = (todo == 0 or quiet) and '' or '%<%=%#NvimGameRemove# has to go %*  %#NvimGameAdd#▏%*missing here '
    wo(M.win.target, { winbar = ' target' .. note .. key })
  end
  M.todo = d.todo
  M.marks = quiet and nil or d
  mark_work(work, M.marks)
end

-- Highlights `code` spans and hides their backticks.
local function mark_code(buf, row, line)
  local from = 1
  while true do
    local a, b = line:find('`[^`]+`', from)
    if not a then break end
    api.nvim_buf_set_extmark(buf, ns, row, a - 1, { end_col = a, conceal = '' })
    api.nvim_buf_set_extmark(buf, ns, row, a, { end_col = b - 1, hl_group = 'NvimGameKey' })
    api.nvim_buf_set_extmark(buf, ns, row, b - 1, { end_col = b, conceal = '' })
    from = b + 1
  end
end

-- show: { first = index of the first message shown, keys = show the new-keys card }
local function pane_lines(model, show)
  local lines, marks = {}, {}
  local function add(text, hl)
    for _, line in ipairs(vim.split(text, '\n', { plain = true })) do
      lines[#lines + 1] = line
      if hl then marks[#marks + 1] = { #lines - 1, hl } end
    end
  end
  add('')
  add(model.goal)
  if show.keys and #model.new_keys > 0 then
    add('')
    add('New keys', 'NvimGameDim')
    for _, k in ipairs(model.new_keys) do
      add(('`%s`  %s'):format(k.key, k.text))
    end
  end
  if show.first > 1 then
    add('')
    add('(earlier messages are hidden)', 'NvimGameDim')
  end
  for i = show.first, #model.messages do
    local m = model.messages[i]
    add('')
    if m.who == 'claude' then
      add('Claude' .. (m.tag and ('  ' .. m.tag) or ''), 'NvimGameClaude')
    elseif m.who == 'you' then
      add('You', 'NvimGameYou')
    end
    add(m.text, m.who == 'game' and 'NvimGameDim' or nil)
  end
  if model.thinking then
    add('')
    add(model.thinking .. ' …', 'NvimGameClaude')
  end
  add('')
  add(model.footer, 'NvimGameDim')
  return lines, marks
end

-- model: { goal, new_keys = { { key, text } }, messages = { { who, tag, text } }, thinking, footer, solved }
-- When the pane is too short for everything, things are left out in this order: the
-- new-keys card once the challenge is solved, then the oldest messages, then the card.
-- So the goal and the newest message stay in view.
function M.render_pane(model)
  windows()
  local buf = M.buf.pane
  local show = { first = 1, keys = true }
  while true do
    local lines, marks = pane_lines(model, show)
    write(buf, lines)
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for _, mark in ipairs(marks) do
      api.nvim_buf_set_extmark(buf, ns, mark[1], 0, { end_col = #lines[mark[1] + 1], hl_group = mark[2] })
    end
    for row, line in ipairs(lines) do
      mark_code(buf, row - 1, line)
    end
    M.pane = lines
    local fits = api.nvim_win_text_height(M.win.pane, {}).all <= api.nvim_win_get_height(M.win.pane) - 1
    if fits then
      api.nvim_win_set_cursor(M.win.pane, { 1, 0 })
      break
    elseif model.solved and show.keys then
      show.keys = false
    elseif show.first < #model.messages then
      show.first = show.first + 1
    elseif show.keys then
      show.keys = false
    else
      -- still too long: show the end
      api.nvim_win_set_cursor(M.win.pane, { #lines, 0 })
      break
    end
  end
end

function M.clear_labels()
  if M.buf.work and api.nvim_buf_is_valid(M.buf.work) then
    api.nvim_buf_clear_namespace(M.buf.work, ns_claude, 0, -1)
  end
  M.label_at = nil
end

-- A hint pinned under the text it is about: "▲ Claude: ...". at = { line, column }.
function M.label(at, text)
  M.clear_labels()
  local buf = M.buf.work
  local line = api.nvim_buf_get_lines(buf, at[1] - 1, at[1], false)[1]
  if not line then return end
  local col = math.min(at[2], #line)
  local pad = vim.fn.strdisplaywidth(line:sub(1, col))
  -- a bar that marks missing text takes a cell and shifts what follows
  for _, m in ipairs(M.marks and M.marks.work or {}) do
    for _, caret in ipairs(m.line == at[1] and m.carets or {}) do
      if caret <= col then pad = pad + 1 end
    end
  end
  local info = vim.fn.getwininfo(M.win.work)[1]
  local room = info.width - info.textoff - pad - 11
  local short = text:gsub('`', '')
  if room < 12 then
    short = ''
  elseif vim.fn.strdisplaywidth(short) > room then
    short = vim.fn.strcharpart(short, 0, room - 1) .. '…'
  end
  api.nvim_buf_set_extmark(buf, ns_claude, at[1] - 1, col, {
    virt_lines = { { { (' '):rep(pad), '' }, { short == '' and '▲ Claude' or ('▲ Claude: ' .. short), 'NvimGameClaude' } } },
  })
  M.label_at = { at[1], col }
end

-- Claude's cursor: a block at { line, col } and a name tag at the end of that line.
local function claude_cursor(line, col, note)
  local buf = M.buf.work
  api.nvim_buf_clear_namespace(buf, ns_claude, 0, -1)
  local text = api.nvim_buf_get_lines(buf, line - 1, line, false)[1]
  if not text then return end
  local tag = { '  ◂ Claude' .. (note or ''), 'NvimGameClaude' }
  if col < #text then
    local width = #vim.fn.strcharpart(text:sub(col + 1), 0, 1)
    api.nvim_buf_set_extmark(buf, ns_claude, line - 1, col, { end_col = col + width, hl_group = 'NvimGameCursor', priority = 300 })
    api.nvim_buf_set_extmark(buf, ns_claude, line - 1, 0, { virt_text = { tag }, virt_text_pos = 'eol' })
  else
    api.nvim_buf_set_extmark(buf, ns_claude, line - 1, 0, { virt_text = { { ' ', 'NvimGameCursor' }, tag }, virt_text_pos = 'eol' })
  end
  if valid(M.win.work) then
    pcall(api.nvim_win_set_cursor, M.win.work, { line, math.min(col, math.max(#text - 1, 0)) })
  end
end

local function after(ms, fn)
  local timer = uv.new_timer()
  timer:start(math.floor(ms * M.speed), 0, vim.schedule_wrap(function()
    timer:close()
    fn()
  end))
end

-- Claude types `lines` into the work buffer. on_done() when finished. M.skip() ends it at once.
function M.type_in(lines, on_done)
  local buf = M.buf.work
  local total = 0
  for _, line in ipairs(lines) do
    total = total + #line + 1
  end
  local step, shown, finished = math.max(1, math.ceil(total / 40)), 0, false
  local function finish()
    if finished then return end
    finished = true
    M.skip = nil
    if api.nvim_buf_is_valid(buf) then
      api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      api.nvim_buf_clear_namespace(buf, ns_claude, 0, -1)
    end
    on_done()
  end
  M.skip = finish
  local function tick()
    if finished then return end
    if not api.nvim_buf_is_valid(buf) then return finish() end
    shown = shown + step
    if shown >= total then return finish() end
    local part, left = {}, shown
    for _, line in ipairs(lines) do
      part[#part + 1] = line:sub(1, left)
      left = left - #line - 1
      if left < 0 then break end
    end
    api.nvim_buf_set_lines(buf, 0, -1, false, part)
    claude_cursor(#part, #part[#part], ' is writing')
    after(16, tick)
  end
  if M.speed == 0 then return finish() end
  api.nvim_buf_clear_namespace(buf, ns_diff, 0, -1)
  api.nvim_buf_set_lines(buf, 0, -1, false, { '' })
  after(120, tick)
end

local MODES = { i = ' -- INSERT --', R = ' -- REPLACE --', v = ' -- VISUAL --', V = ' -- VISUAL LINE --', ['\22'] = ' -- VISUAL BLOCK --', c = ' on the command line' }

-- Plays a replay in the work buffer. frames[i] is the state after key i, recorded in
-- the sandboxed Neovim: these are text frames, no keys run here. on_done() at the end.
-- opts.typing: Claude is editing your buffer for real (not showing a way): the title
-- says so, and the frames are joined into one undo step.
function M.play(frames, tokens, on_done, opts)
  opts = opts or {}
  local buf = M.buf.work
  local i, finished, changed = 0, false, false
  local title = M.titles
  local function finish()
    if finished then return end
    finished = true
    M.skip = nil
    if api.nvim_buf_is_valid(buf) then api.nvim_buf_clear_namespace(buf, ns_claude, 0, -1) end
    if title then bar(title[1], title[2]) end
    on_done()
  end
  M.skip = finish
  local function step()
    if finished then return end
    if not api.nvim_buf_is_valid(buf) then return finish() end
    i = i + 1
    local frame = frames[i]
    if not frame then return finish() end
    if not vim.deep_equal(api.nvim_buf_get_lines(buf, 0, -1, false), frame.lines) then
      M.write_work(frame.lines, opts.typing and changed)
      changed = true
      if M.sizes then M.refresh_target(frame.lines, M.sizes[2]) end
    end
    local mode = frame.mode or 'n'
    claude_cursor(frame.cursor[1], frame.cursor[2], MODES[mode] or MODES[mode:sub(1, 1)] or '')
    if title then bar(title[1], (opts.typing and 'Claude types: ' or 'Claude plays: ') .. table.concat(tokens, '', 1, i)) end
    local typing = mode:sub(1, 1) == 'i' or mode:sub(1, 1) == 'c' or mode:sub(1, 1) == 'R'
    after(i == #frames and 1500 or (typing and 140 or 450), step)
  end
  if M.speed == 0 then return finish() end
  after(500, step)
end

-- The list of challenges, in a floating window. on_close(index or nil).
function M.open_map(rows, current, on_close)
  local buf = scratch()
  local width = 0
  for _, row in ipairs(rows) do
    width = math.max(width, vim.fn.strdisplaywidth(row))
  end
  width = math.min(width + 2, vim.o.columns - 4)
  local height = math.min(#rows, vim.o.lines - 6)
  write(buf, rows)
  local win = api.nvim_open_win(buf, true, {
    relative = 'editor', style = 'minimal', border = 'rounded',
    width = width, height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    title = ' Challenges ', title_pos = 'center',
    footer = ' j k move   Enter open   q close ', footer_pos = 'center',
  })
  wo(win, { cursorline = true, wrap = false })
  api.nvim_win_set_cursor(win, { math.max(1, math.min(current, #rows)), 0 })
  local closed = false
  local function close(index)
    if closed then return end
    closed = true
    if api.nvim_win_is_valid(win) then api.nvim_win_close(win, true) end
    if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
    on_close(index)
  end
  local function map(lhs, fn)
    vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true })
  end
  map('<CR>', function() close(api.nvim_win_get_cursor(win)[1]) end)
  map('q', function() close() end)
  map('<Esc>', function() close() end)
  api.nvim_create_autocmd('WinLeave', { buffer = buf, once = true, callback = function() vim.schedule(close) end })
  M.map_win = win
end

return M
