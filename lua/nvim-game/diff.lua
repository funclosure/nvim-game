-- What differs between the buffer and the target, finely enough to point at it:
-- the text in the buffer that has to go, and the places where text is missing.
-- No drawing here; ui.lua draws what this finds.

local M = {}

local xdiff = vim.text and vim.text.diff or vim.diff

-- The differences between two lists of strings, as { a, na, b, nb }: `na` items of A
-- from index `a` become `nb` items of B from index `b`. When a count is 0, its index
-- is the item before which the other side's items go.
local function hunks(A, B)
  local function text(list)
    if #list == 0 then return '' end
    local safe = {}
    for i, item in ipairs(list) do
      safe[i] = item:gsub('\n', '\0')
    end
    return table.concat(safe, '\n') .. '\n'
  end
  local out = {}
  for _, h in ipairs(xdiff(text(A), text(B), { result_type = 'indices' })) do
    out[#out + 1] = { a = h[2] == 0 and h[1] + 1 or h[1], na = h[2], b = h[4] == 0 and h[3] + 1 or h[3], nb = h[4] }
  end
  return out
end

-- A hunk that only removes a run, or only adds one, can often sit in several places:
-- "by by word" can lose either "by ". This moves each such hunk to the first place
-- where it starts on a word (for lines: on a paragraph), or else to the first place,
-- because that is where the cursor gets to first.
local function settle(list, A, B, blank)
  for n, h in ipairs(list) do
    local X, x, nx, other
    if h.nb == 0 then
      X, x, nx, other = A, 'a', h.na, 'b'
    elseif h.na == 0 then
      X, x, nx, other = B, 'b', h.nb, 'a'
    end
    if X then
      local before, after = list[n - 1], list[n + 1]
      local lo = before and (before[x] + before['n' .. x]) or 1
      local hi = after and (after[x] - 1) or #X
      local s = h[x]
      while s > lo and X[s - 1] == X[s + nx - 1] do
        s = s - 1
      end
      local first, best = s, nil
      while true do
        if not blank(X[s]) and (s == 1 or blank(X[s - 1])) then
          best = s
          break
        end
        if s + nx <= hi and X[s] == X[s + nx] then
          s = s + 1
        else
          break
        end
      end
      best = best or first
      h[other] = h[other] + (best - h[x])
      h[x] = best
    end
  end
  return list
end

-- A line as words, single spaces and single punctuation characters, with the byte
-- column where each starts.
local function tokens(line)
  local out, cols, pos = {}, {}, 1
  while pos <= #line do
    local a, b = line:find('^[%w_\128-\255]+', pos)
    if not a then a, b = pos, pos end
    out[#out + 1] = line:sub(a, b)
    cols[#out] = a - 1
    pos = b + 1
  end
  cols[#out + 1] = #line
  return out, cols
end

-- True for a byte in the middle of a UTF-8 character.
local function inside(byte)
  return byte ~= nil and byte >= 128 and byte < 192
end

-- How many bytes two strings share at their start and at their end, without cutting
-- a UTF-8 character in two.
local function ends(a, b)
  local p, s, limit = 0, 0, math.min(#a, #b)
  while p < limit and a:byte(p + 1) == b:byte(p + 1) do
    p = p + 1
  end
  while p > 0 and (inside(a:byte(p + 1)) or inside(b:byte(p + 1))) do
    p = p - 1
  end
  while s < limit - p and a:byte(#a - s) == b:byte(#b - s) do
    s = s + 1
  end
  while s > 0 and inside(a:byte(#a - s + 1)) do
    s = s - 1
  end
  return p, s
end

local function is_space(token)
  return token:find('^%s$') ~= nil
end

local function is_blank(line)
  return line:find('^%s*$') ~= nil
end

-- One buffer line against the target line it should become.
-- Returns what has to go ({ from, to } byte columns, `to` exclusive), where text is
-- missing (byte columns), and what the target has that the buffer lacks.
local function within(w, t)
  local remove, carets, add = {}, {}, {}
  local tw, cw = tokens(w)
  local tt, ct = tokens(t)
  for _, h in ipairs(settle(hunks(tw, tt), tw, tt, is_space)) do
    local from, to = cw[h.a], cw[h.a + h.na]
    local tfrom, tto = ct[h.b], ct[h.b + h.nb]
    if h.na == 1 and h.nb == 1 then
      -- one word for another: when they are close ("Helllo" and "Hello", or a word
      -- half typed), point at the letters, not at the whole word
      local a, b = tw[h.a], tt[h.b]
      local p, s = ends(a, b)
      local short, long = math.min(#a, #b), math.max(#a, #b)
      if p + s == short or (p + s) * 2 >= long then
        if p + s == short then
          -- only letters to add or to take out: the first place they can be
          local longer = #a > #b and a or b
          while p > 0 and longer:byte(p) < 128 and longer:byte(p) == longer:byte(#longer - s) do
            p, s = p - 1, s + 1
          end
        end
        from, to, tfrom, tto = from + p, to - s, tfrom + p, tto - s
      end
    end
    if to > from then
      remove[#remove + 1] = { from, to }
    else
      carets[#carets + 1] = from
    end
    if tto > tfrom then add[#add + 1] = { tfrom, tto } end
  end
  return remove, carets, add
end

-- Which lines of the longer side pair up with the lines of the shorter side: the run
-- that is most alike. Returns how many lines of the longer side come before it.
local function offset(long, at, n_long, short, bt, n_short)
  local best, best_score = 0, -1
  for off = 0, n_long - n_short do
    local score = 0
    for j = 0, n_short - 1 do
      local p, s = ends(long[at + off + j], short[bt + j])
      score = score + p + s
    end
    if score > best_score then best, best_score = off, score end
  end
  return best
end

-- work, target: lists of lines. Returns
--   todo    how many lines still differ
--   work    { { line, whole = true } or { line, remove = { { from, to } }, carets = { col } } }
--           text in the buffer that has to go, and where text is missing
--   target  { { line, whole = true } or { line, add = { { from, to } } } }
--           text of the target that the buffer does not have yet
--   gaps    { { after = line (0 for the top), count } }: whole lines missing from the buffer
-- Lines count from 1, columns are byte columns from 0.
function M.compare(work, target)
  local out = { todo = 0, work = {}, target = {}, gaps = {} }
  for _, h in ipairs(settle(hunks(work, target), work, target, is_blank)) do
    out.todo = out.todo + math.max(h.na, h.nb)
    local paired = math.min(h.na, h.nb)
    local skip_a, skip_b = 0, 0
    if paired > 0 and h.na > h.nb then
      skip_a = offset(work, h.a, h.na, target, h.b, h.nb)
    elseif paired > 0 and h.nb > h.na then
      skip_b = offset(target, h.b, h.nb, work, h.a, h.na)
    end
    for j = 0, h.na - 1 do
      local i = h.a + j
      if j >= skip_a and j < skip_a + paired then
        local k = h.b + skip_b + (j - skip_a)
        local remove, carets, add = within(work[i], target[k])
        out.work[#out.work + 1] = { line = i, remove = remove, carets = carets }
        out.target[#out.target + 1] = { line = k, add = add }
      else
        out.work[#out.work + 1] = { line = i, whole = true }
      end
    end
    for j = 0, h.nb - 1 do
      if j < skip_b or j >= skip_b + paired then
        out.target[#out.target + 1] = { line = h.b + j, whole = true }
      end
    end
    if h.nb > h.na then
      local tail = h.nb - h.na - skip_b
      if skip_b > 0 then out.gaps[#out.gaps + 1] = { after = h.a - 1, count = skip_b } end
      if tail > 0 then out.gaps[#out.gaps + 1] = { after = h.a + h.na - 1, count = tail } end
    end
  end
  table.sort(out.target, function(x, y) return x.line < y.line end)
  return out
end

return M
