-- Shapes drawn between two cells, and filling.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local draw = require("drawit.draw")
local glyphs = require("drawit.glyphs")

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

-- Bresenham's algorithm, always from top to bottom. `level` replaces the
-- horizontal character of a flat slope.
local function sloped(canvas, row0, col0, row1, col1, mode, level)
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
  canvas:set(row, col, plain)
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
    canvas:set(row, col, char)
  end
end

local function draw_line(canvas, r, mode, level)
  if r.row0 == r.row1 or r.col0 == r.col1 then
    straight(canvas, r.row0, r.col0, r.row1, r.col1, mode)
  else
    sloped(canvas, r.row0, r.col0, r.row1, r.col1, mode, level)
  end
end

---@param r drawit.Region
---@param state drawit.State
function M.line(r, state)
  local canvas = Canvas.new()
  -- "_" meets the foot of "\\" and the next "\\", "-" would leave gaps.
  draw_line(canvas, r, state.mode, "_")
  canvas:commit()
end

---A line with an arrowhead where the cursor is.
---@param r drawit.Region
---@param state drawit.State
function M.arrow(r, state)
  local canvas = Canvas.new()
  draw_line(canvas, r, state.mode)
  local height, width = r.row1 - r.row0, r.col1 - r.col0
  local head
  if math.abs(width) > math.abs(height) then
    head = width > 0 and ">" or "<"
  else
    head = height < 0 and "^" or "v"
  end
  canvas:set(r.row1, r.col1, head)
  canvas:commit()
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
