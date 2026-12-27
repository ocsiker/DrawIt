-- Shapes drawn between two cells, and filling.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local draw = require("drawit.draw")
local glyphs = require("drawit.glyphs")
local lines = require("drawit.lines")

local M = {}

---@class drawit.Region
---@field row0 integer where the selection was started
---@field col0 integer
---@field row1 integer where the cursor is
---@field col1 integer

-- A horizontal or vertical line that joins the lines it meets.
local function straight(canvas, row0, col0, row1, col1, mode)
  if row0 == row1 then
    for col = math.min(col0, col1), math.max(col0, col1) - 1 do
      draw.connect(canvas, row0, col, "right", mode)
    end
  else
    for row = math.min(row0, row1), math.max(row0, row1) - 1 do
      draw.connect(canvas, row, col0, "down", mode)
    end
  end
end

---Bresenham's algorithm, always from top to bottom, so that a line consists of the
---same cells from both ends. `level` replaces the horizontal character of a flat
---slope.
---@return { [1]: integer, [2]: integer, [3]: string }[] cells with their characters
function M.slope(row0, col0, row1, col1, mode, level)
  if row0 > row1 then
    row0, col0, row1, col1 = row1, col1, row0, col0
  end
  local height, width = row1 - row0, math.abs(col1 - col0)
  local step = col1 > col0 and 1 or -1
  local diagonal = glyphs.diagonal(step > 0 and "down_right" or "down_left", mode)
  local flat = width > height
  local weight = mode == "double" and 2 or 1
  local plain = glyphs.render(flat and { 0, weight, 0, weight } or { weight, 0, weight, 0 }, mode)
  if flat and level then
    plain = level
  end

  local long, short = math.max(width, height), math.min(width, height)
  local row, col = row0, col0
  local fraction = 2 * short - long
  local cells = { { row, col, plain } }
  for _ = 1, long do
    local char = plain
    if fraction >= 0 then
      char = diagonal
      fraction = fraction - 2 * long
      if flat then
        row = row + 1
      else
        col = col + step
      end
    end
    if flat then
      col = col + step
    else
      row = row + 1
    end
    fraction = fraction + 2 * short
    cells[#cells + 1] = { row, col, char }
  end
  return cells
end

local function sloped(canvas, row0, col0, row1, col1, mode, level)
  for _, cell in ipairs(M.slope(row0, col0, row1, col1, mode, level)) do
    canvas:set(cell[1], cell[2], cell[3])
  end
end

local function sign(n)
  return n > 0 and 1 or n < 0 and -1 or 0
end

-- Which way a line leaves or enters a cell that is on a frame: "h" on its left
-- and right sides, "v" on its top and bottom, nil elsewhere and on corners.
local function side(canvas, row, col)
  if not lines.is_line(canvas, row, col) then
    return nil
  end
  local arms = glyphs.arms(canvas:get(row, col))
  local vertical, horizontal = arms[1] + arms[3] > 0, arms[2] + arms[4] > 0
  if vertical ~= horizontal then
    return vertical and "h" or "v"
  end
end

-- The corners of a line made of horizontal and vertical parts. Without a reason
-- to do otherwise, it goes up or down first and then sideways.
local function elbow(canvas, r, arrow)
  local row0, col0, row1, col1 = r.row0, r.col0, r.row1, r.col1
  local down, right = sign(row1 - row0), sign(col1 - col0)
  if down == 0 and right == 0 then
    return { { row0, col0 } }
  end
  local leave, enter = side(canvas, row0, col0), side(canvas, row1, col1)

  if down == 0 then
    enter = "h"
  elseif right == 0 then
    enter = "v"
  elseif not enter and not lines.is_line(canvas, row1, col1) then
    -- Next to a frame, point at it.
    if side(canvas, row1 + down, col1) == "v" and side(canvas, row1, col1 + right) ~= "h" then
      enter = "v"
    elseif side(canvas, row1, col1 + right) == "h" then
      enter = "h"
    end
  end
  enter = enter or (leave == "h" and "v" or "h")

  local middle_row, middle_col = math.floor((row0 + row1) / 2), math.floor((col0 + col1) / 2)

  -- An arrowhead goes in front of the frame, not into its side.
  if arrow and lines.is_line(canvas, row1, col1) then
    if enter == "h" and math.abs(col1 - col0) > 1 then
      col1 = col1 - right
    elseif enter == "v" and math.abs(row1 - row0) > 1 then
      row1 = row1 - down
    end
  end

  -- The bend stays between the ends, also when the arrowhead has moved.
  if middle_row == row1 then
    middle_row = middle_row - down
  end
  if middle_col == col1 then
    middle_col = middle_col - right
  end

  local points = { { row0, col0 } }
  if row0 ~= row1 and col0 ~= col1 then
    if leave == "h" and enter == "h" and math.abs(col1 - col0) > 1 then
      vim.list_extend(points, { { row0, middle_col }, { row1, middle_col } })
    elseif leave == "v" and enter == "v" and math.abs(row1 - row0) > 1 then
      vim.list_extend(points, { { middle_row, col0 }, { middle_row, col1 } })
    elseif enter == "h" then
      points[2] = { row1, col0 }
    else
      points[2] = { row0, col1 }
    end
  end
  points[#points + 1] = { row1, col1 }
  return points
end

-- Draws a line and returns where it ends and in which direction.
local function draw_line(canvas, r, state, direct, arrow)
  if direct and r.row0 ~= r.row1 and r.col0 ~= r.col1 then
    -- "_" meets the foot of "\\" and the next "\\", "-" would leave gaps.
    sloped(canvas, r.row0, r.col0, r.row1, r.col1, state.mode, not arrow and "_" or nil)
    local height, width = r.row1 - r.row0, r.col1 - r.col0
    if math.abs(width) > math.abs(height) then
      return r.row1, r.col1, 0, sign(width)
    end
    return r.row1, r.col1, sign(height), 0
  end
  local points = elbow(canvas, r, arrow)
  local last = points[#points]
  local down, right = 0, 0
  for i = 2, #points do
    local from, to = points[i - 1], points[i]
    straight(canvas, from[1], from[2], to[1], to[2], state.mode)
    if from[1] ~= to[1] or from[2] ~= to[2] then
      down, right = sign(to[1] - from[1]), sign(to[2] - from[2])
    end
  end
  return last[1], last[2], down, right
end

local function is_direct(other)
  return (config.options.connectors == "direct") ~= (other or false)
end

---A line between the two ends of a selection.
---@param r drawit.Region
---@param state drawit.State
---@param other? boolean draw it the other way than the option `connectors` says
function M.line(r, state, other)
  local canvas = Canvas.new()
  draw_line(canvas, r, state, is_direct(other), false)
  canvas:commit()
end

---A line with an arrowhead where the cursor is.
---@param r drawit.Region
---@param state drawit.State
---@param other? boolean draw it the other way than the option `connectors` says
function M.arrow(r, state, other)
  local canvas = Canvas.new()
  local row, col, down, right = draw_line(canvas, r, state, is_direct(other), true)
  canvas:set(row, col, right > 0 and ">" or right < 0 and "<" or down < 0 and "^" or "v")
  canvas:commit()
end

---Draws a line through cells that are next to each other.
---@param canvas drawit.Canvas
---@param cells integer[][]
---@param mode drawit.Mode
---@param head? "up"|"down"|"left"|"right" put an arrowhead on the last cell but one
function M.path(canvas, cells, mode, head)
  for i = 2, head and #cells - 1 or #cells do
    local from, to = cells[i - 1], cells[i]
    straight(canvas, from[1], from[2], to[1], to[2], mode)
  end
  if head then
    local cell = cells[#cells - 1]
    canvas:set(cell[1], cell[2], ({ up = "^", down = "v", left = "<", right = ">" })[head])
  end
end

---@param r drawit.Region
---@param state drawit.State
function M.box(r, state)
  local canvas = Canvas.new()
  straight(canvas, r.row0, r.col0, r.row0, r.col1, state.mode)
  straight(canvas, r.row1, r.col0, r.row1, r.col1, state.mode)
  if r.row0 ~= r.row1 then
    straight(canvas, r.row0, r.col0, r.row1, r.col0, state.mode)
    straight(canvas, r.row0, r.col1, r.row1, r.col1, state.mode)
  end
  canvas:commit()
end

---Charles E. Campbell's Bresenham-like ellipse.
---@param r drawit.Region
function M.ellipse(r)
  local canvas = Canvas.new()
  local char = config.options.chars.ellipse
  local col_mid, row_mid = math.floor((r.col0 + r.col1) / 2), math.floor((r.row0 + r.row1) / 2)
  local a = math.floor(math.abs(r.col1 - r.col0) / 2)
  local b = math.floor(math.abs(r.row1 - r.row0) / 2)
  local a2, b2 = a * a, b * b

  local x, y, err = 0, b, 0
  while x <= a and y >= 0 do
    canvas:set(row_mid + y, col_mid + x, char)
    canvas:set(row_mid + y, col_mid - x, char)
    canvas:set(row_mid - y, col_mid + x, char)
    canvas:set(row_mid - y, col_mid - x, char)

    local dy = a2 - 2 * a2 * y
    local right = err + 2 * b2 * x + b2
    local both = right + dy
    local down = err + dy
    local e_right, e_both, e_down = math.abs(right), math.abs(both), math.abs(down)
    if e_right <= e_both and e_right <= e_down then
      x, err = x + 1, right
    elseif e_both <= e_right and e_both <= e_down then
      x, y, err = x + 1, y - 1, both
    else
      y, err = y - 1, down
    end
  end
  canvas:commit()
end

---Fills the area around the cursor that has the same character as the cell
---under the cursor. A blank area must be closed on all sides.
---@param char string
---@return boolean filled
function M.fill(char)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local count = vim.api.nvim_buf_line_count(0)
  local target = canvas:get(row, col)
  if target == char or target == "" then
    return true
  end

  local stack = { { row, col } }
  local seen, area = {}, {}
  while #stack > 0 do
    local r, c = unpack(table.remove(stack))
    local key = r .. ":" .. c
    if not seen[key] then
      seen[key] = true
      if target == " " and (r < 1 or r > count or c < 1 or c > #canvas:row(r)) then
        return false
      end
      if r >= 1 and r <= count and c >= 1 and canvas:get(r, c) == target then
        area[#area + 1] = { r, c }
        stack[#stack + 1] = { r - 1, c }
        stack[#stack + 1] = { r + 1, c }
        stack[#stack + 1] = { r, c - 1 }
        stack[#stack + 1] = { r, c + 1 }
      end
    end
  end

  for _, cell in ipairs(area) do
    canvas:set(cell[1], cell[2], char)
  end
  canvas:commit()
  return true
end

return M
