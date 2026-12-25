-- Moving a block of cells while what is below and beside it stays in place.
local Canvas = require("drawit.canvas")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local lines = require("drawit.lines")
local notify = require("drawit.notify")
local reroute = require("drawit.reroute")

local api, fn = vim.api, vim.fn
local M = {}

---@class drawit.Drag
---@field block string[][] what is being moved
---@field home? string[][] how the block looks where it came from
---@field opaque boolean whether blanks in the block hide what is below them
---@field base table<integer, string> lines as they are without the block
---@field before table<integer, string> lines as they were before the move
---@field count integer number of lines before the move
---@field row integer
---@field col integer
---@field from integer[]

---Puts rows of cells on the canvas.
function M.stamp(canvas, block, row, col, opaque)
  for i, cells in ipairs(block) do
    for j, char in ipairs(cells) do
      if char ~= "" and (opaque or char ~= " ") then
        canvas:set(row + i - 1, col + j - 1, char)
      end
    end
  end
end

local function line(row)
  return api.nvim_buf_get_lines(0, row - 1, row, false)[1]
end

local function arms_text(char, arms)
  if arms[1] + arms[2] + arms[3] + arms[4] == 0 then
    return " "
  end
  return glyphs.render(arms, #char == 1 and "ascii" or "single")
end

-- Whether a cell is joined to the next one in a direction.
local function joined(canvas, row, col, dir)
  local d = dirs[dir]
  local next_arms = glyphs.arms(canvas:get(row + d.row, col + d.col))
  return glyphs.arms(canvas:get(row, col))[d.index] > 0 and next_arms[dirs[d.opposite].index] > 0
end

-- Separates a frame from the lines outside it. Returns the frame without the
-- arms that reach out, and the cells that stay because a neighbouring frame
-- shares that side.
local function detach(canvas, r)
  local block, stay = {}, {}
  local function outward(row, col)
    local out = {}
    out.up = row == r.row0 and joined(canvas, row, col, "up") or nil
    out.down = row == r.row1 and joined(canvas, row, col, "down") or nil
    out.left = col == r.col0 and joined(canvas, row, col, "left") or nil
    out.right = col == r.col1 and joined(canvas, row, col, "right") or nil
    return out
  end

  for row = r.row0, r.row1 do
    local cells = {}
    for col = r.col0, r.col1 do
      local char = canvas:get(row, col)
      local out = outward(row, col)
      if next(out) then
        local arms = vim.deepcopy(glyphs.arms(char))
        for dir in pairs(dirs) do
          if out[dir] or not joined(canvas, row, col, dir) then
            arms[dirs[dir].index] = 0
          end
        end
        char = arms_text(char, arms)
      end
      cells[#cells + 1] = char
    end
    block[#block + 1] = cells
  end

  for dir, side in pairs({
    up = { r.row0, r.col0, r.row0, r.col1 },
    down = { r.row1, r.col0, r.row1, r.col1 },
    left = { r.row0, r.col0, r.row1, r.col0 },
    right = { r.row0, r.col1, r.row1, r.col1 },
  }) do
    if outward(side[1], side[2])[dir] and outward(side[3], side[4])[dir] then
      for row = side[1], side[3] do
        for col = side[2], side[4] do
          local char = canvas:get(row, col)
          local arms = vim.deepcopy(glyphs.arms(char))
          arms[dirs[dirs[dir].opposite].index] = 0
          stay[#stay + 1] = { row, col, arms_text(char, arms) }
        end
      end
    end
  end
  return block, stay
end

---Lifts a block off the buffer. Call M.to() to put it down.
---@param r { row0: integer, col0: integer, row1: integer, col1: integer }
---@param opts { opaque: boolean, frame?: boolean }
---@return drawit.Drag
function M.lift(r, opts)
  local canvas = Canvas.new()
  local block, before, base = {}, {}, {}
  for row = r.row0, r.row1 do
    before[row] = line(row) or ""
    local cells = {}
    for col = r.col0, r.col1 do
      cells[#cells + 1] = canvas:get(row, col)
    end
    block[#block + 1] = cells
  end

  local detached, stay
  if opts.frame then
    detached, stay = detach(canvas, r)
  end
  for row = r.row0, r.row1 do
    for col = r.col0, r.col1 do
      canvas:set(row, col, " ")
    end
  end
  for _, cell in ipairs(stay or {}) do
    canvas:set(cell[1], cell[2], cell[3])
  end
  local count = api.nvim_buf_line_count(0)
  canvas:commit()
  for row = r.row0, r.row1 do
    base[row] = line(row)
  end
  return {
    block = detached or block,
    home = detached and block,
    opaque = opts.opaque,
    base = base,
    before = before,
    count = count,
    row = r.row0,
    col = r.col0,
    from = { r.row0, r.col0 },
  }
end

---Moves a lifted block, adding lines at the end of the buffer if needed.
---@param drag drawit.Drag
---@param row integer
---@param col integer
function M.to(drag, row, col)
  pcall(vim.cmd.undojoin)
  local height = #drag.block
  for r = drag.row, drag.row + height - 1 do
    api.nvim_buf_set_lines(0, r - 1, r, false, { drag.base[r] })
  end
  local missing = row + height - 1 - api.nvim_buf_line_count(0)
  if missing > 0 then
    api.nvim_buf_set_lines(0, -1, -1, false, fn["repeat"]({ "" }, missing))
  end
  for r = row, row + height - 1 do
    drag.base[r] = drag.base[r] or line(r)
    drag.before[r] = drag.before[r] or line(r)
  end
  local canvas = Canvas.new()
  local at_home = row == drag.from[1] and col == drag.from[2]
  M.stamp(canvas, at_home and drag.home or drag.block, row, col, drag.opaque)
  canvas:commit()
  drag.row, drag.col = row, col
end

---Puts everything back as it was before the block was lifted.
---@param drag drawit.Drag
function M.cancel(drag)
  pcall(vim.cmd.undojoin)
  for row, text in pairs(drag.before) do
    if row <= drag.count then
      api.nvim_buf_set_lines(0, row - 1, row, false, { text })
    end
  end
  api.nvim_buf_set_lines(0, drag.count, -1, false, {})
end

-- The area a cell lies in, if lines close it off on all sides.
local function enclosure(canvas, row, col)
  local count = api.nvim_buf_line_count(0)
  local r = { row0 = row, col0 = col, row1 = row, col1 = col }
  local seen, stack, size = {}, { { row, col } }, 0
  while #stack > 0 do
    local y, x = unpack(table.remove(stack))
    local key = y .. ":" .. x
    if not seen[key] and not (y >= 1 and lines.is_line(canvas, y, x)) then
      seen[key] = true
      if y < 1 or y > count or x < 1 or x > #canvas:row(y) then
        return nil
      end
      size = size + 1
      r.row0, r.row1 = math.min(r.row0, y), math.max(r.row1, y)
      r.col0, r.col1 = math.min(r.col0, x), math.max(r.col1, x)
      for _, d in pairs(dirs) do
        stack[#stack + 1] = { y + d.row, x + d.col }
      end
    end
  end
  return { row0 = r.row0 - 1, col0 = r.col0 - 1, row1 = r.row1 + 1, col1 = r.col1 + 1 }, size
end

---The smallest frame around the cursor, or the one the cursor is on.
function M.frame()
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  if not lines.is_line(canvas, row, col) then
    return (enclosure(canvas, row, col))
  end
  local best, best_size
  for dr = -1, 1 do
    for dc = -1, 1 do
      local y, x = row + dr, col + dc
      if y >= 1 and x >= 1 and not lines.is_line(canvas, y, x) then
        local frame, size = enclosure(canvas, y, x)
        if frame and (not best or size < best_size) then
          best, best_size = frame, size
        end
      end
    end
  end
  return best
end

local steps = {}
for dir, keys in pairs({
  left = { "h", "H", "<Left>" },
  down = { "j", "J", "<Down>" },
  up = { "k", "K", "<Up>" },
  right = { "l", "L", "<Right>" },
}) do
  for _, key in ipairs(keys) do
    steps[vim.keycode(key)] = dirs[dir]
  end
end

---Moves the frame at the cursor, or a selection, with the keyboard.
---@param region drawit.Region?
---@return string? problem
function M.interactive(region)
  local cursor_row, cursor_col = Canvas.cursor()
  local r = region
    and {
      row0 = math.min(region.row0, region.row1),
      row1 = math.max(region.row0, region.row1),
      col0 = math.min(region.col0, region.col1),
      col1 = math.max(region.col0, region.col1),
    }
  if r and r.col1 == math.huge then
    local canvas = Canvas.new()
    r.col1 = 1
    for row = r.row0, r.row1 do
      r.col1 = math.max(r.col1, #canvas:row(row))
    end
  end
  r = r or M.frame()
  if not r then
    return "there is no closed frame around the cursor, select what to move instead"
  end

  local original = reroute.snapshot()
  local links = reroute.take(r)
  local drag = M.lift(r, { opaque = not region, frame = not region })
  M.to(drag, r.row0, r.col0)
  local plain = reroute.snapshot()
  -- Draws the lines to where the block is now.
  local function follow(final)
    if #links == 0 then
      return
    end
    plain = reroute.snapshot()
    pcall(vim.cmd.undojoin)
    if drag.row == r.row0 and drag.col == r.col0 then
      reroute.restore(original)
    else
      local problem, row, col = reroute.put(links, drag.row - r.row0, drag.col - r.col0, final)
      if final then
        cursor_row, cursor_col = cursor_row + row, cursor_col + col
      end
      return problem
    end
  end
  follow(false)
  Canvas.set_cursor(cursor_row, cursor_col)
  notify.state("move: hjkl, Enter = done, Esc = cancel")

  local count = ""
  local cancelled, problem = false, nil
  while true do
    vim.cmd.redraw()
    local ok, key = pcall(fn.getcharstr)
    if not ok or key == "\27" or key == "\3" then
      M.cancel(drag)
      reroute.restore(original)
      cancelled = true
      Canvas.set_cursor(cursor_row, cursor_col)
      break
    elseif key == "\r" then
      pcall(vim.cmd.undojoin)
      reroute.restore(plain)
      problem = follow(true)
      Canvas.set_cursor(cursor_row + drag.row - r.row0, cursor_col + drag.col - r.col0)
      break
    elseif key:match("^%d$") and not (key == "0" and count == "") then
      count = count .. key
    else
      local step = steps[key]
      if step then
        local n = math.min(tonumber(count) or 1, 1000)
        local row = math.max(1, drag.row + n * step.row)
        local col = math.max(1, drag.col + n * step.col)
        pcall(vim.cmd.undojoin)
        reroute.restore(plain)
        M.to(drag, row, col)
        plain = reroute.snapshot()
        -- Not while keys are waiting, so that a key that is held down is not slow.
        if fn.getchar(1) == 0 then
          follow(false)
        end
        Canvas.set_cursor(cursor_row + row - r.row0, cursor_col + col - r.col0)
      end
      count = ""
    end
  end
  notify.state(cancelled and "move cancelled" or "moved")
  return problem
end

return M
