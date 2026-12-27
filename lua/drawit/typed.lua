-- Telling text from drawing, for letters that draw in insert mode.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local links = require("drawit.links")

local api = vim.api
local M = {}

local function is_text(canvas, row, col)
  local char = canvas:get(row, col)
  return char ~= " " and not lines.is_line(canvas, row, col)
end

local function is_slope(canvas, row, col)
  local char = canvas:get(row, col)
  -- A single stroke is one if it leads away from a line, such as a side of a box.
  local chars = config.options.chars
  for _, step in ipairs({ char == chars.down_right and 1 or false, char == chars.down_left and -1 or false }) do
    for _, sign in ipairs(step and { 1, -1 } or {}) do
      if lines.is_line(canvas, row + sign, col + sign * step) then
        return true
      end
    end
  end
  -- Neither text nor a level or upright line.
  return lines.is_line(canvas, row, col)
    and not glyphs.heads[char]
    and vim.deep_equal(glyphs.arms(char), { 0, 0, 0, 0 })
end

-- Whether a cell is in a box for text. A frame around other boxes is not one.
-- `growth` is how far typing has pushed the right side away on this row.
local function in_text_box(canvas, row, col, growth)
  local boxes = jump.boxes(canvas)
  local box
  for c = col, math.max(1, col - growth), -1 do
    box = links.box_at(boxes, row, c)
    if box then
      if links.is_side(box, row, c) then
        return false
      end
      break
    end
  end
  if not box then
    return false
  end
  for _, other in ipairs(boxes) do
    if other ~= box and links.inside(box, other.row0, other.col0) and links.inside(box, other.row1, other.col1) then
      return false
    end
  end
  return true
end

---Whether a letter typed at the cursor is meant as text: next to other text, at
---most one blank away, or in a box. On a slope it goes on drawing.
---@param before? string[] the buffer before the text that is being typed
---@return boolean
function M.is_text(before)
  if vim.fn.mode():sub(1, 1) ~= "i" then
    return true
  end
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  if is_slope(canvas, row, col) then
    return false
  end
  for c = col, math.max(1, col - 2), -1 do
    if is_text(canvas, row, c) then
      return true
    elseif c < col and canvas:get(row, c) ~= " " then
      break
    end
  end
  if in_text_box(canvas, row, col, 0) then
    return true
  end
  -- Typing pushes a side out of its column, so that the box is not whole now.
  if before and #before == api.nvim_buf_line_count(0) then
    local old = Canvas.new(before)
    local growth = #canvas:row(row) - #old:row(row)
    return growth > 0 and in_text_box(old, row, col, growth)
  end
  return false
end

return M
