-- Lining up the rows of a box that describes a database table: names, types, and
-- the marks for keys.
local Canvas = require("drawit.canvas")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local links = require("drawit.links")
local move = require("drawit.move")
local widen = require("drawit.widen")

local M = {}

---Splits "user_id int PK FK" into the text and its marks.
---@param text string
---@return string text, table<"PK"|"FK", true> marks
function M.split_marks(text)
  local marks = {}
  while true do
    local rest, mark = text:match("^(.-)%s*%f[%w]([PF]K)$")
    -- "FK" must not be the end of a word such as "a_FK".
    if not rest or marks[mark] or rest ~= "" and not text:find("%s" .. mark .. "$") then
      return text, marks
    end
    text, marks[mark] = rest, true
  end
end

---@param marks table<"PK"|"FK", true>
---@return string
function M.join_marks(marks)
  if marks.PK and marks.FK then
    return "PK FK"
  end
  return marks.PK and "PK" or marks.FK and "FK" or ""
end

---The first and last column of the text on a row of a box.
---@return integer|false|nil first nil if the row is blank, false if there are lines
---@return integer? last
function M.text_in(canvas, box, row)
  local first, last
  for col = box.col0 + 1, box.col1 - 1 do
    if lines.is_line(canvas, row, col) then
      return false
    elseif canvas:get(row, col) ~= " " then
      first, last = first or col, col
    end
  end
  return first, last
end

---The marks of a row in a box.
---@return table<"PK"|"FK", true>
function M.marks_of(canvas, box, row)
  local first, last = M.text_in(canvas, box, row)
  if not first then
    return {}
  end
  local _, marks = M.split_marks(table.concat(vim.list_slice(canvas:row(row), first, last)))
  return marks
end

-- The rows below the title, or all rows if there is none, and how they look when
-- they are lined up.
local function layout(canvas, box)
  local top = box.dividers and math.min(unpack(box.dividers)) or box.row0
  local rows, left, widths = {}, math.huge, { 0, 0, 0 }
  for row = top + 1, box.row1 - 1 do
    local first, last = M.text_in(canvas, box, row)
    if first then
      local text, marks = M.split_marks(table.concat(vim.list_slice(canvas:row(row), first, last)))
      -- What follows the name is the type, such as "varchar(20) not null".
      local name, kind = text:match("^(%S*)%s*(.*)$")
      local fields = { name, (kind:gsub("%s+", " ")), M.join_marks(marks) }
      rows[#rows + 1] = { row = row, first = first, last = last, fields = fields }
      left = math.min(left, first)
      for i, field in ipairs(fields) do
        widths[i] = math.max(widths[i], vim.fn.strdisplaywidth(field))
      end
    end
  end

  local result = { rows = rows, left = left, width = 0, has_types = widths[2] > 0, changed = false }
  for _, entry in ipairs(rows) do
    local cells, start = {}, 0
    for i, field in ipairs(entry.fields) do
      if widths[i] > 0 then
        if field ~= "" then
          while #cells < start do
            cells[#cells + 1] = " "
          end
          vim.list_extend(cells, Canvas.parse(field))
        end
        start = start + widths[i] + 1
      end
    end
    entry.cells = cells
    result.width = math.max(result.width, #cells)
    local now = vim.list_slice(canvas:row(entry.row), entry.first, entry.last)
    if entry.first ~= left or not vim.deep_equal(now, cells) then
      result.changed = true
    end
  end
  return result
end

---Whether the rows of a box have types, and are lined up.
---@param canvas drawit.Canvas
---@param box table
---@return boolean
function M.are_aligned(canvas, box)
  local found = layout(canvas, box)
  return found.has_types and not found.changed
end

---Lines up the rows of the box at the cursor. It gets wider if it has to.
---@return string? problem
function M.align()
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local box = links.box_at(jump.boxes(canvas), row, col)
  if not box then
    return "move into a box to line up its rows"
  end
  local found = layout(canvas, box)
  if #found.rows == 0 then
    return "there are no rows with text in this box"
  elseif not found.changed then
    return "the rows of this box are lined up already"
  end

  -- One blank stays in front of the side.
  local short = found.left + found.width + 1 - box.col1
  if short > 0 then
    local first, last = found.rows[1].row, found.rows[#found.rows].row
    widen.insert(canvas, widen.places(canvas, first, last, box.col1), short)
  end
  for _, entry in ipairs(found.rows) do
    for c = entry.first, entry.last do
      canvas:set(entry.row, c, " ")
    end
    move.stamp(canvas, { entry.cells }, entry.row, found.left, false)
  end
  canvas:commit()
  Canvas.set_cursor(row, col)
end

return M
