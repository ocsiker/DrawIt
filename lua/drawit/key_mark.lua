-- Marking a row of a box, such as a column of a database table, as a primary or
-- foreign key.
local Canvas = require("drawit.canvas")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local links = require("drawit.links")
local move = require("drawit.move")
local widen = require("drawit.widen")

local M = {}

-- Splits "user_id PK FK" into the text and its marks.
local function split(text)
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

---Puts "PK" or "FK" after the text of the row at the cursor, or removes it. A row
---can have both. The box gets wider if it has to.
---@param mark "PK"|"FK"
---@return string? problem
function M.toggle(mark)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local box = links.box_at(jump.boxes(canvas), row, col)
  if not box then
    return "move onto a row in a box to mark it as a key"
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

  local text, marks = split(table.concat(vim.list_slice(canvas:row(row), first, last)))
  marks[mark] = not marks[mark] or nil
  local parts = { text ~= "" and text or nil }
  for _, name in ipairs({ "PK", "FK" }) do
    parts[#parts + 1] = marks[name] and name or nil
  end
  local new = Canvas.parse(table.concat(parts, " "))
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
end

return M
