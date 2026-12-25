-- Relations between tables: a line from the row of a foreign key to the row of a
-- primary key, with symbols at its ends that say how many there can be.
local Canvas = require("drawit.canvas")
local columns = require("drawit.columns")
local jump = require("drawit.jump")
local key_mark = require("drawit.key_mark")
local label = require("drawit.label")
local lines = require("drawit.lines")
local links = require("drawit.links")
local notify = require("drawit.notify")
local reroute = require("drawit.reroute")
local symbols = require("drawit.symbols")

local api = vim.api
local M = {}

local NO_ROOM = "there is no room for this relation"
local NOT_BOXES = "only a line between two boxes can be a relation"

-- The rows of a box that are marked as primary key, except one.
local function primary_rows(canvas, box, except)
  local rows = {}
  local top = box.dividers and math.min(unpack(box.dividers)) or box.row0
  for row = top + 1, box.row1 - 1 do
    if row ~= except and columns.marks_of(canvas, box, row).PK then
      rows[row] = true
    end
  end
  return rows
end

local function connect(state, found, from_marks)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local targets = vim.tbl_filter(function(box)
    local same = box.row0 == found.box.row0 and box.col0 == found.box.col0
    return next(primary_rows(canvas, box, same and found.row or nil)) ~= nil
  end, boxes)
  if #targets == 0 then
    return "no other row is marked as primary key (PK)"
  end
  local chosen, problem = jump.choose_box(targets, links.box_at(boxes, found.row, found.col))
  if not chosen then
    return problem
  end
  local from, to
  for i, box in ipairs(boxes) do
    from = links.box_at(boxes, found.row, found.col) == box and i or from
    to = box == chosen and i or to
  end

  local original = reroute.snapshot()
  if not from_marks.FK then
    problem = key_mark.toggle("FK")
    if problem then
      return problem
    end
    boxes = jump.boxes(Canvas.new())
  end
  local rows = primary_rows(Canvas.new(), boxes[to], from == to and found.row or nil)
  local link = {
    box = boxes[from],
    to = boxes[to],
    heads = {},
    symbols = { near = "zero_many", far = "one" },
    mode = state.mode,
    words = {},
    cells = {},
    make_room = true,
    rate = {
      near = function(row)
        return row == found.row and 0 or nil
      end,
      far = function(row)
        return rows[row] and 0 or nil
      end,
    },
  }
  local before = reroute.snapshot()
  local _, _, right, stuck, cell = reroute.put({ link }, 0, 0, true)
  if stuck > 0 then
    -- Other lines have taken both ends of the row. Then the line leads to the table
    -- as a whole, not to a row that has nothing to do with it.
    reroute.restore(before)
    local title = boxes[to].dividers and math.min(unpack(boxes[to].dividers)) or boxes[to].row0
    link.rate.far = function(row, _, dir)
      if dir == "up" or dir == "down" then
        return 10
      end
      return row < title and 0 or nil
    end
    _, _, right, stuck, cell = reroute.put({ link }, 0, 0, true)
  end
  if stuck > 0 then
    reroute.restore(original)
    Canvas.set_cursor(found.row, found.col)
    return NO_ROOM
  end
  Canvas.set_cursor(found.row, found.col + right)
  state.connected = { cell = cell, tick = api.nvim_buf_get_changedtick(0) }
end

---Splits "1 | 0..N" into the kinds at the start and at the end of a line.
---@param input string
---@return { from?: drawit.Relation, to?: drawit.Relation }?
---@return string? problem
function M.parse(input)
  local fields = vim.split(input, "|", { plain = true })
  if vim.trim(input) == "" then
    return {}
  elseif #fields ~= 2 then
    return nil, 'write both ends, such as "1 | 0..N"'
  end
  local kinds = {}
  for i, place in ipairs({ "from", "to" }) do
    local text = vim.trim(fields[i])
    kinds[place] = symbols.parse(text)
    if text ~= "" and not kinds[place] then
      return nil, ("%q is not one of 1, 0..1, 1..N and 0..N"):format(text)
    end
  end
  return kinds
end

local function is_upright(door)
  return door.dir == "up" or door.dir == "down"
end

-- Puts symbols on the line at a cell, instead of those and the arrowheads there.
local function set(cell, kinds)
  local original = reroute.snapshot()
  local row, col = Canvas.cursor()
  local canvas = Canvas.new()
  local line = links.trace(canvas, jump.boxes(canvas), cell[1], cell[2])
  if line then
    local now, places = symbols.find(canvas, line.cells)
    if next(now) and (now.near == nil) == (kinds.from == nil) and (now.far == nil) == (kinds.to == nil) then
      -- The line can stay where it is.
      for place, kind in pairs({ near = kinds.from, far = kinds.to }) do
        symbols.put(canvas, places[place][1], places[place][2], kind)
      end
      canvas:commit()
      Canvas.set_cursor(row, col)
      return nil
    end
  end
  local link = reroute.take_line(cell)
  if not line or not link or link.point then
    reroute.restore(original)
    return NOT_BOXES
  end
  local first, door = line.cells[1], link.door
  local front = links.front(door)
  local forward = front[1] == first[1] and front[2] == first[2]
  if #line.cells == 1 then
    forward = line.from.row0 == link.box.row0 and line.from.col0 == link.box.col0
  end
  link.symbols = forward and { near = kinds.from, far = kinds.to } or { near = kinds.to, far = kinds.from }
  for place in pairs(link.symbols) do
    link.heads[place] = nil
  end
  link.make_room = next(link.symbols) ~= nil
  local erased = reroute.snapshot()
  local problem, down, right, stuck = reroute.put({ link }, 0, 0, true)
  if stuck > 0 and (is_upright(link.door) or is_upright(link.to_door)) then
    -- Boxes below each other are not moved apart, but the line can start elsewhere.
    reroute.restore(erased)
    link.door = not is_upright(link.door) and link.door or nil
    link.to_door = not is_upright(link.to_door) and link.to_door or nil
    problem, down, right, stuck = reroute.put({ link }, 0, 0, true)
  end
  if stuck > 0 then
    reroute.restore(original)
    Canvas.set_cursor(row, col)
    return NO_ROOM
  end
  Canvas.set_cursor(row + down, col + right)
  return problem
end

-- Asks for the symbols of the line at a cell.
local function edit(state, cell)
  local canvas = Canvas.new()
  local line = links.trace(canvas, jump.boxes(canvas), cell[1], cell[2])
  if not line or not line.from or not line.to then
    return NOT_BOXES
  end
  local now = symbols.find(canvas, line.cells)
  local buf, tick = api.nvim_get_current_buf(), api.nvim_buf_get_changedtick(0)
  vim.ui.input({
    prompt = ("%s to %s (1, 0..1, 1..N or 0..N at both ends): "):format(
      label.name_of(canvas, line.from),
      label.name_of(canvas, line.to)
    ),
    default = next(now) and ("%s | %s"):format(symbols.name(now.near), symbols.name(now.far)) or "",
  }, function(input)
    if not input then
      return
    end
    vim.schedule(function()
      if api.nvim_get_current_buf() ~= buf or api.nvim_buf_get_changedtick(buf) ~= tick then
        notify.warn("the buffer has changed, nothing was drawn")
        return
      end
      local kinds, problem = M.parse(input)
      problem = problem or set(cell, kinds)
      if problem then
        notify.warn(problem)
      end
      state.settle()
    end)
  end)
end

---On a line between two boxes, or on a row that has a relation, asks which one it
---is. On another row of a box, connects it to the primary key of a box that is
---chosen by letter.
---@param state drawit.State
---@return string? problem
function M.relate(state)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local row, col = Canvas.cursor()
  if lines.is_line(canvas, row, col) and not links.box_at(boxes, row, col) then
    return edit(state, { row, col })
  end
  local found, problem = key_mark.row_at_cursor(canvas)
  if not found then
    return problem
  end
  local marks = columns.marks_of(canvas, found.box, row)
  if marks.PK and not marks.FK then
    return "this is a primary key, start from a foreign key"
  end
  for _, line in ipairs(links.attached(canvas, boxes, links.box_at(boxes, row, col))) do
    local sideways = line.door.dir == "left" or line.door.dir == "right"
    if sideways and line.door.row == row and symbols.has_any(canvas, line.cells) then
      return edit(state, line.cells[1])
    end
  end
  return connect(state, found, marks)
end

return M
