-- Marking a row of a box, such as a column of a database table, as a foreign key.
local Canvas = require("drawit.canvas")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local links = require("drawit.links")
local move = require("drawit.move")
local widen = require("drawit.widen")

local M = {}

local MARK = "FK"

---Puts "FK" after the text of the row at the cursor, or removes it. The box gets
---wider if it has to.
---@return string? problem
function M.toggle()
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local box = links.box_at(jump.boxes(canvas), row, col)
  if not box then
    return "move onto a row in a box to mark it as a foreign key"
  elseif row == box.row0 or row == box.row1 or vim.tbl_contains(box.dividers or {}, row) then
    return "this is a line of the box, move onto a row with text"
  elseif box.dividers and row < math.min(unpack(box.dividers)) then
    return "this is the title of the box, move onto a row below it"
  end

  local first, last
  for c = box.col0 + 1, box.col1 - 1 do
    if lines.is_line(canvas, row, c) then
      return "there are lines in this row, only text can be marked"
    elseif canvas:get(row, c) ~= " " then
      first, last = first or c, c
    end
  end
  if not first then
    return "there is no text in this row"
  end

  local text = table.concat(vim.list_slice(canvas:row(row), first, last))
  if text == MARK or text:find("%s" .. MARK .. "$") then
    for c = last - #MARK + 1, last do
      canvas:set(row, c, " ")
    end
  else
    local start = last + 2
    -- One blank stays in front of the side.
    local short = start + #MARK + 1 - box.col1
    if short > 0 then
      widen.insert(canvas, widen.places(canvas, row, row, box.col1), short)
    end
    move.stamp(canvas, { Canvas.parse(MARK) }, row, start, false)
  end
  canvas:commit()
  Canvas.set_cursor(row, col)
end

return M
