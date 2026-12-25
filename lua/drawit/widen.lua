-- Making room in a drawing without changing the size of other boxes.
--
-- Blanks are inserted at one place per row, and what follows on that row moves
-- to the right. The places on two rows may differ as long as no line that goes
-- from one row to the other is between them, because it would break. So from the
-- rows that need room, a path is searched up and down that goes around boxes
-- and words where it can, until nothing is left that has to move.
local config = require("drawit.config")
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local lines = require("drawit.lines")

local M = {}

-- What it costs to insert blanks somewhere.
local IN_BOX, IN_WORD, IN_PHRASE, IN_LINE, BEFORE_TITLE, MOVES = 100, 1000, 50, 1, 2, 0.1

local function is_text(canvas, row, col)
  return canvas:get(row, col) ~= " " and not lines.is_line(canvas, row, col)
end

-- The columns, in order, where something on a row is joined to the next row.
local function joints(canvas, row, boxes)
  local cross = config.options.chars.cross
  local function on_edge(name, r, col)
    for _, box in ipairs(boxes) do
      if box[name] == r and col >= box.col0 and col <= box.col1 then
        return true
      end
    end
    return false
  end
  local cols = {}
  for col in pairs(lines.bridges(canvas, row)) do
    -- Two boxes on top of each other look as if they were joined, because "+"
    -- does not say where it leads.
    local stacked = canvas:get(row, col) == cross
      and canvas:get(row + 1, col) == cross
      and on_edge("row1", row, col)
      and on_edge("row0", row + 1, col)
    if not stacked then
      cols[#cols + 1] = col
    end
  end
  -- Arrowheads stay with what they point at.
  for col = 1, math.max(#canvas:row(row), #canvas:row(row + 1)) do
    local above, below = canvas:get(row, col), canvas:get(row + 1, col)
    if
      lines.heads[above] == "down" and below ~= " " and lines.is_line(canvas, row, col)
      or lines.heads[below] == "up" and above ~= " " and lines.is_line(canvas, row + 1, col)
    then
      cols[#cols + 1] = col
    end
  end
  table.sort(cols)
  return cols
end

-- The cost of inserting before each column of a row. The last entry stands for
-- the end of the row, where nothing moves.
local function costs(canvas, row, boxes, col)
  local width = #canvas:row(row)
  local result = {}
  local before_text = false
  for c = width, 1, -1 do
    local arms = glyphs.arms(canvas:get(row, c))
    if is_text(canvas, row, c) then
      before_text = true
    elseif canvas:get(row, c) == " " or arms[1] + arms[3] > 0 then
      before_text = false
    end
    local cost = MOVES + math.abs(c - col) / 10000
    if is_text(canvas, row, c - 1) and is_text(canvas, row, c) then
      cost = cost + IN_WORD
    elseif
      is_text(canvas, row, c - 1) and is_text(canvas, row, c + 1)
      or is_text(canvas, row, c - 2) and is_text(canvas, row, c)
    then
      cost = cost + IN_PHRASE
    elseif c > 1 and canvas:get(row, c - 1) ~= " " and glyphs.arms(canvas:get(row, c))[4] > 0 then
      cost = cost + IN_LINE
    end
    if before_text and c > 1 and glyphs.arms(canvas:get(row, c - 1))[2] > 0 then
      cost = cost + BEFORE_TITLE
    end
    result[c] = cost
  end
  result[width + 1] = 0
  for _, box in ipairs(boxes) do
    if row >= box.row0 and row <= box.row1 then
      for c = box.col0 + 1, math.min(box.col1, width) do
        result[c] = result[c] + IN_BOX
      end
    end
  end
  return result
end

-- For every place on a row, the number of joints to the left of it. Places on
-- the next row must have the same number.
local function zones(count, cols)
  local result, passed = {}, 0
  for place = 1, count do
    -- The end of a row is to the right of everything on the other row too.
    while cols[passed + 1] and (cols[passed + 1] < place or place == count) do
      passed = passed + 1
    end
    result[place] = passed
  end
  return result
end

-- Searches the path from a row where the place is given, up or down.
local function follow(canvas, boxes, places, row, step)
  local last = step == 1 and vim.api.nvim_buf_line_count(0) or 1
  local col = places[row]
  local width = #canvas:row(row)
  local totals = {}
  for c = 1, width + 1 do
    totals[c] = c == math.min(col, width + 1) and 0 or math.huge
  end

  local trail = {}
  local r = row
  while r ~= last do
    local cols = joints(canvas, math.min(r, r + step), boxes)
    local best = {}
    for place, zone in ipairs(zones(#totals, cols)) do
      if totals[place] < math.huge and (not best[zone] or totals[place] < totals[best[zone]]) then
        best[zone] = place
      end
    end
    r = r + step
    local own = costs(canvas, r, boxes, col)
    local new_totals, from = {}, {}
    for place, zone in ipairs(zones(#own, cols)) do
      from[place] = best[zone]
      new_totals[place] = best[zone] and totals[best[zone]] + own[place] or math.huge
    end
    trail[#trail + 1] = { row = r, from = from }
    totals = new_totals
    if #cols == 0 then
      -- Nothing here is joined to the rows before, so nothing has to move.
      break
    end
  end

  local place = 1
  for c = 2, #totals do
    if totals[c] < totals[place] then
      place = c
    end
  end
  for i = #trail, 1, -1 do
    places[trail[i].row] = place
    place = trail[i].from[place]
  end
end

---Where to insert blanks on each row to make room at a column in some rows.
---@param canvas drawit.Canvas
---@param row0 integer
---@param row1 integer
---@param col integer
---@return table<integer, integer> columns by row
function M.places(canvas, row0, row1, col)
  local places = {}
  for row = row0, row1 do
    places[row] = col
  end
  local boxes = jump.boxes(canvas)
  follow(canvas, boxes, places, row0, -1)
  follow(canvas, boxes, places, row1, 1)
  return places
end

---@param canvas drawit.Canvas
---@param places table<integer, integer>
---@param count integer
---@param skip? table<integer, any> rows to leave alone
function M.insert(canvas, places, count, skip)
  -- Whether something is a line depends on other rows, so look at all of them
  -- before the first one changes.
  local cells = {}
  for row, col in pairs(places) do
    if not (skip and skip[row]) then
      cells[row] = lines.blank_at(canvas, row, col)
    end
  end
  for row, fill in pairs(cells) do
    local line = canvas:row(row)
    if places[row] <= #line then
      for _ = 1, count do
        table.insert(line, places[row], fill)
      end
      canvas.dirty[row] = true
    end
  end
end

return M
