-- Erasing a box without the lines that lead to it.
local Canvas = require("drawit.canvas")
local condition_mark = require("drawit.condition_mark")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local links = require("drawit.links")

local M = {}

-- Whether a line goes through a side of the box here, from inside to outside.
local function goes_through(canvas, box, row, col)
  local in_row = row > box.row0 and row < box.row1
  local in_col = col > box.col0 and col < box.col1
  if in_row == in_col then
    return false
  end
  local found = lines.connections(canvas, row, col)
  if in_row then
    return found.left and found.right
  end
  return found.up and found.down
end

---Erases the box at the cursor, or one that is chosen by letter.
---@param keep_content boolean whether to erase only its sides
---@return string? problem
function M.erase(keep_content)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local boxes = jump.boxes(canvas)
  if #boxes == 0 then
    return "there is no box in this buffer"
  end
  local box = links.box_at(boxes, row, col)
  if not box then
    local problem
    box, problem = jump.choose_box(boxes)
    if not box then
      return problem
    end
  end

  local others = vim.tbl_filter(function(other)
    local within = links.inside(box, other.row0, other.col0) and links.inside(box, other.row1, other.col1)
    return other ~= box and (keep_content or not within)
  end, boxes)
  local cells, shared = {}, {}
  for r = box.row0, box.row1 do
    for c = box.col0, box.col1 do
      if links.is_side(box, r, c) then
        local stays = links.on_side(others, r, c) or keep_content and goes_through(canvas, box, r, c)
        table.insert(stays and shared or cells, { r, c })
      elseif not keep_content then
        cells[#cells + 1] = { r, c }
      end
    end
  end
  -- Also where another box shares this side.
  condition_mark.remove(canvas, box.row0, box.col0, box.col1)
  lines.erase_cells(canvas, cells, shared)
  Canvas.set_cursor(row, col)
end

return M
