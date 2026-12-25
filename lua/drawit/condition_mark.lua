-- The mark of a box that holds a condition: "<?>" in its upper side.
--
--   +----<?>----+
--   | In stock? |
--   +-----------+
--
-- Like the symbols of relations, a canvas shows the plain side in its place, so
-- the rest of the plugin takes it for a part of the box. See canvas.lua.
--
-- It was "[?]" at first, which is a link in Markdown: with 'conceallevel' set, the
-- brackets are hidden and the side looks too short. Then it was "(?)". Both are
-- still recognised, and become "<?>" when the side is drawn again.
local glyphs = require("drawit.glyphs")

local M = {}

local UP, RIGHT, DOWN, LEFT = 1, 2, 3, 4
local TEXT = { "<", "?", ">" }
local CLOSING = { ["<"] = ">", ["("] = ")", ["["] = "]" }
-- What it costs to be right beside a corner or a line, in cells from the middle.
local TOUCHING = 1.5

-- Finds what can be a mark in a line of text. at() tells whether it is one.
M.PATTERN = "[<%(%[]%?[>%)%]]"

local function is_level(arms)
  return arms[LEFT] > 0 and arms[RIGHT] > 0 and arms[UP] + arms[DOWN] == 0
end

---Whether a character is a plain part of an upper or lower side.
---@param char string
---@return boolean
function M.is_plain(char)
  return is_level(glyphs.arms(char))
end

---Whether a character joins a level line with one that goes up or down.
---@param char string
---@return boolean
function M.is_joined(char)
  local arms = glyphs.arms(char)
  return arms[LEFT] > 0 and arms[RIGHT] > 0 and arms[UP] + arms[DOWN] > 0
end

---Whether a mark starts in a cell: in a level line with a corner at both ends
---from which a side can go down.
---@param cells string[] a row as it is in the buffer
---@param col integer
---@return string? plain the character of the side without the mark
function M.at(cells, col)
  local closing = CLOSING[cells[col]]
  if not closing or cells[col + 1] ~= "?" or cells[col + 2] ~= closing then
    return nil
  end
  for step, back in pairs({ [-1] = RIGHT, [1] = LEFT }) do
    local c = step == 1 and col + #TEXT or col - 1
    local arms = glyphs.arms(cells[c])
    while arms[LEFT] > 0 and arms[RIGHT] > 0 and arms[DOWN] == 0 do
      c = c + step
      arms = glyphs.arms(cells[c])
    end
    if arms[back] == 0 or arms[DOWN] == 0 then
      return nil
    end
  end
  local before = cells[col - 1]
  local weight = glyphs.arms(before)[RIGHT]
  return glyphs.render({ 0, weight, 0, weight }, #before == 1 and "ascii" or "single")
end

-- Where the side that a cell is on ends, and whether that is at a corner.
local function side_end(canvas, row, col, step)
  local c = col + step
  while true do
    local arms = glyphs.arms(canvas:get(row, c))
    local corner = arms[DOWN] > 0 and glyphs.arms(canvas:get(row + 1, c))[UP] > 0
    if corner or arms[LEFT] == 0 or arms[RIGHT] == 0 then
      return c, corner
    end
    c = c + step
  end
end

---Puts a mark on a side, as close to its middle as the lines that end there allow.
---@param canvas drawit.Canvas
---@param row integer
---@param col0 integer the corners
---@param col1 integer
---@return boolean done false if there is no room
function M.put(canvas, row, col0, col1)
  local ideal = col0 + math.floor((col1 - col0 - 2) / 2)
  local best, least
  for first = col0 + 1, col1 - #TEXT do
    local free = true
    for c = first, first + #TEXT - 1 do
      free = free and M.is_plain(canvas:get(row, c)) and canvas:real(row, c) == canvas:get(row, c)
    end
    local cost = math.abs(first - ideal)
    for _, c in ipairs({ first - 1, first + #TEXT }) do
      -- It is easier to read if it does not touch the lines that end there.
      cost = cost + (M.is_plain(canvas:get(row, c)) and 0 or TOUCHING)
    end
    if free and (not best or cost < least) then
      best, least = first, cost
    end
  end
  if best then
    canvas:set_condition(row, best, TEXT)
  end
  return best ~= nil
end

---The first cell of the mark between two columns.
---@return integer?
function M.find(canvas, row, col0, col1)
  for col = col0, col1 do
    if canvas:is_condition(row, col) then
      return col
    end
  end
end

---Removes the mark between two columns and leaves the plain side.
function M.remove(canvas, row, col0, col1)
  for col = col0, col1 do
    if canvas:is_condition(row, col) then
      canvas:clear_condition(row, col)
    end
  end
end

---Puts a mark back that a line has been drawn through, beside that line.
function M.move_aside(canvas, row, col)
  M.put(canvas, row, (side_end(canvas, row, col, -1)), (side_end(canvas, row, col, 1)))
end

---Puts the marks on a row back in the middle, after boxes got wider or lines that
---were in the way are gone.
---@param canvas drawit.Canvas
---@param row integer
function M.center(canvas, row)
  local col = 1
  while col <= #canvas:row(row) do
    if canvas:is_condition(row, col) then
      local left, is_left = side_end(canvas, row, col, -1)
      local right, is_right = side_end(canvas, row, col, 1)
      if is_left and is_right then
        M.remove(canvas, row, left, right)
        M.put(canvas, row, left, right)
      end
      col = right
    end
    col = col + 1
  end
end

---Centers the marks on the rows of the buffer that have changed.
---@param before string[] the buffer before that
function M.center_changed(before)
  local Canvas = require("drawit.canvas")
  local canvas
  for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if line ~= before[row] and line:find(M.PATTERN) then
      canvas = canvas or Canvas.new()
      M.center(canvas, row)
    end
  end
  if canvas and canvas:differs() then
    local row, col = Canvas.cursor()
    pcall(vim.cmd.undojoin)
    canvas:commit()
    Canvas.set_cursor(row, col)
  end
end

return M
