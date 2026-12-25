-- Marking a row of a box, such as a column of a database table, as a primary or
-- foreign key.
local Canvas = require("drawit.canvas")
local columns = require("drawit.columns")
local jump = require("drawit.jump")
local links = require("drawit.links")
local move = require("drawit.move")
local widen = require("drawit.widen")

local M = {}

---The row at the cursor, if it is one with text in a box, below its title.
---@param canvas drawit.Canvas
---@return { box: table, row: integer, col: integer, first: integer, last: integer }?
---@return string? problem
function M.row_at_cursor(canvas)
  local row, col = Canvas.cursor()
  local box = links.box_at(jump.boxes(canvas), row, col)
  if not box then
    return nil, "move onto a row in a box first"
  elseif row == box.row0 or row == box.row1 or vim.tbl_contains(box.dividers or {}, row) then
    return nil, "this is a line of the box, move onto a row with text"
  elseif box.dividers and row < math.min(unpack(box.dividers)) then
    return nil, "this is the title of the box, move onto a row below it"
  end
  local first, last = columns.text_in(canvas, box, row)
  if first == false then
    return nil, "there are lines in this row, only text can be marked"
  elseif not first then
    return nil, "there is no text in this row"
  end
  return { box = box, row = row, col = col, first = first, last = last }
end

---Puts "PK" or "FK" after the text of the row at the cursor, or removes it. A row
---can have both. The box gets wider if it has to, and rows that were lined up stay so.
---@param mark "PK"|"FK"
---@return string? problem
function M.toggle(mark)
  local canvas = Canvas.new()
  local found, problem = M.row_at_cursor(canvas)
  if not found then
    return problem
  end
  local box, row, col, first, last = found.box, found.row, found.col, found.first, found.last

  local aligned = columns.are_aligned(canvas, box)
  local text, marks = columns.split_marks(table.concat(vim.list_slice(canvas:row(row), first, last)))
  marks[mark] = not marks[mark] or nil
  local suffix = columns.join_marks(marks)
  local new = Canvas.parse(vim.trim(text .. " " .. suffix))
  -- One blank stays in front of the side.
  local short = first + #new + 1 - box.col1
  if #new > last - first + 1 and short > 0 then
    widen.insert(canvas, widen.places(canvas, row, row, box.col1), short)
  end
  for c = first, last do
    canvas:set(row, c, " ")
  end
  move.stamp(canvas, { new }, row, first, false)
  canvas:commit()
  Canvas.set_cursor(row, col)
  if aligned then
    columns.align()
  end
end

return M
