-- What the game remembers between runs, as JSON files in the data folder:
--   progress.json   stars, best keys and history per challenge
--   generated.json  the challenges Claude made

local M = {}

local dir
local progress, generated

local function read(name, default)
  local f = io.open(dir .. '/' .. name, 'r')
  if not f then return default end
  local text = f:read('*a')
  f:close()
  local ok, value = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  return ok and type(value) == 'table' and value or default
end

local function write(name, value)
  local ok, text = pcall(vim.json.encode, value, { indent = '  ' })
  if not ok then text = vim.json.encode(value) end
  local tmp = dir .. '/' .. name .. '.tmp'
  local f = assert(io.open(tmp, 'w'))
  f:write(text, '\n')
  f:close()
  assert(vim.uv.fs_rename(tmp, dir .. '/' .. name))
end

function M.setup(path)
  dir = path
  vim.fn.mkdir(dir, 'p')
  progress = read('progress.json', {})
  progress.challenges = progress.challenges or {}
  generated = read('generated.json', {})
  -- an empty JSON object decodes to a table without list items: fine either way
  if not vim.islist(generated) then generated = {} end
end

function M.dir()
  return dir
end

-- The record for one challenge. Created empty the first time.
function M.record(id)
  local rec = progress.challenges[id]
  if not rec then
    rec = { solves = 0 }
    progress.challenges[id] = rec
  end
  return rec
end

function M.peek(id)
  return progress.challenges[id]
end

function M.current()
  return progress.current
end

function M.set_current(id)
  progress.current = id
  write('progress.json', progress)
end

-- Saves one solve. `line` is the keys typed, joined. Returns the record.
function M.solved(id, count, line, stars, ms)
  local rec = M.record(id)
  rec.solves = rec.solves + 1
  rec.stars = math.max(rec.stars or 0, stars)
  if not rec.best or count < rec.best then
    rec.best = count
    rec.best_keys = line
  end
  rec.history = rec.history or {}
  table.insert(rec.history, { at = os.date('!%Y-%m-%dT%H:%M:%SZ'), count = count, keys = line, ms = ms })
  while #rec.history > 20 do
    table.remove(rec.history, 1)
  end
  write('progress.json', progress)
  return rec
end

-- The player beat par: their line is the new par for this challenge.
function M.set_par(id, count, line)
  local rec = M.record(id)
  rec.par = count
  rec.par_keys = line
  write('progress.json', progress)
end

function M.generated()
  return generated
end

function M.add_generated(ch)
  table.insert(generated, ch)
  write('generated.json', generated)
end

return M
