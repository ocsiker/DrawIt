-- Drawing by moving the cursor.
local Canvas = require("drawit.canvas")
local glyphs = require("drawit.glyphs")

local M = {}

-- index: the arm of a character (see glyphs.lua) that points this way
local dirs = {
  up = { index = 1, row = -1, col = 0, opposite = "down" },
  right = { index = 2, row = 0, col = 1, opposite = "left" },
  down = { index = 3, row = 1, col = 0, opposite = "up" },
  left = { index = 4, row = 0, col = -1, opposite = "right" },
}

M.dirs = dirs

local diagonals = {
  up_left = { row = -1, col = -1, slope = "down_right" },
  up_right = { row = -1, col = 1, slope = "down_left" },
  down_left = { row = 1, col = -1, slope = "down_left" },
  down_right = { row = 1, col = 1, slope = "down_right" },
}

-- Adds one arm to a cell. A line continues only where the neighbour has an arm
-- that points back, so loose ends turn into corners. Once a cell joins lines in
-- both directions, it takes in every neighbour that points at it.
local function add_arm(canvas, row, col, dir, mode)
  local own = glyphs.arms(canvas:get(row, col))
  local arms, pointing = { 0, 0, 0, 0 }, { 0, 0, 0, 0 }
  for _, d in pairs(dirs) do
    local neighbour = glyphs.arms(canvas:get(row + d.row, col + d.col))
    pointing[d.index] = neighbour[dirs[d.opposite].index]
    local head = glyphs.heads[canvas:get(row + d.row, col + d.col)]
    if pointing[d.index] > 0 or head and dirs[head] == d then
      arms[d.index] = own[d.index]
    end
  end
  arms[dirs[dir].index] = mode == "double" and 2 or 1
  if arms[1] + arms[3] > 0 and arms[2] + arms[4] > 0 then
    for i = 1, 4 do
      arms[i] = arms[i] > 0 and arms[i] or pointing[i]
    end
  end
  canvas:set(row, col, glyphs.render(arms, mode))
end

---Joins a cell to the next one in a direction, forming corners and junctions
---with the lines that are already there.
---@param canvas drawit.Canvas
---@param dir "up"|"down"|"left"|"right"
---@param mode drawit.Mode
function M.connect(canvas, row, col, dir, mode)
  local d = dirs[dir]
  add_arm(canvas, row, col, dir, mode)
  add_arm(canvas, row + d.row, col + d.col, d.opposite, mode)
end

-- Moves from a cell, growing the buffer upwards if needed. Returns the row the
-- step starts from and the cell it ends in, or nil at the left margin.
local function advance(canvas, row, col, d)
  if col + d.col < 1 then
    return nil
  end
  if row + d.row < 1 then
    canvas:insert_top()
    row = row + 1
  end
  return row, row + d.row, col + d.col
end

local function finish(canvas, row, col)
  -- The cursor can only be put on a line that exists.
  if row > vim.api.nvim_buf_line_count(0) then
    canvas:row(row)
    canvas.dirty[row] = true
  end
  canvas:commit()
  Canvas.set_cursor(row, col)
end

-- Draws a part of a slope. Straight lines stay whole, so that a slope can start at
-- the side of a box without leaving a gap in it.
local function stroke(canvas, row, col, slope, mode)
  local char = canvas:get(row, col)
  local arms = glyphs.arms(char)
  if arms[1] + arms[2] + arms[3] + arms[4] == 0 then
    canvas:set(row, col, glyphs.cross_diagonal(char, slope, mode))
  end
end

---@param dir string a straight or diagonal direction
---@param count integer
---@param state drawit.State
function M.draw(dir, count, state)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local d = dirs[dir] or diagonals[dir]
  for _ = 1, count do
    local from, to_row, to_col = advance(canvas, row, col, d)
    if not from then
      break
    end
    if state.erase then
      canvas:set(from, col, " ")
      canvas:set(to_row, to_col, " ")
    elseif d.slope then
      stroke(canvas, from, col, d.slope, state.mode)
      stroke(canvas, to_row, to_col, d.slope, state.mode)
    else
      M.connect(canvas, from, col, dir, state.mode)
    end
    row, col = to_row, to_col
  end
  finish(canvas, row, col)
end

---Moves without drawing.
---@param dir "up"|"down"|"left"|"right"
---@param count integer
function M.move(dir, count)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  for _ = 1, count do
    local from, to_row, to_col = advance(canvas, row, col, dirs[dir])
    if not from then
      break
    end
    row, col = to_row, to_col
  end
  finish(canvas, row, col)
end

local heads = { left = "<", right = ">", up = "^", down = "v" }

---Puts an arrowhead under the cursor and moves on.
---@param dir "up"|"down"|"left"|"right"
function M.arrow(dir)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  canvas:set(row, col, heads[dir])
  canvas:commit()
  M.move(dir, 1)
end

local fat_heads = { left = "◀", right = "▶", up = "▲", down = "▼" }

-- { row, column, character } relative to the cursor; the cursor ends on the last
local fat_ascii = {
  left = { { 0, -1, "|" }, { 0, -2, "<" } },
  right = { { 0, 1, "|" }, { 0, 2, ">" } },
  up = { { -1, 0, "_" }, { -1, 1, "\\" }, { -1, -1, "/" }, { -2, 0, "." } },
  down = { { 0, 1, "_" }, { 0, -1, "_" }, { 1, -1, "\\" }, { 1, 1, "/" }, { 2, 0, "'" } },
}

---Draws a fat arrowhead in front of the cursor.
---@param dir "up"|"down"|"left"|"right"
---@param state drawit.State
function M.fat_arrow(dir, state)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local parts = fat_ascii[dir]
  if state.mode ~= "ascii" then
    parts = { { dirs[dir].row, dirs[dir].col, fat_heads[dir] } }
  end
  local last = parts[#parts]
  if col + last[2] < 1 then
    return
  end
  while row + last[1] < 1 do
    canvas:insert_top()
    row = row + 1
  end
  for _, part in ipairs(parts) do
    canvas:set(row + part[1], col + part[2], part[3])
  end
  finish(canvas, row + last[1], col + last[2])
end

return M
