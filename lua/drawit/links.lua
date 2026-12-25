-- Lines between boxes: which cells they consist of and what they lead to.
local config = require("drawit.config")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local lines = require("drawit.lines")

local M = {}

function M.inside(box, row, col)
  return row >= box.row0 and row <= box.row1 and col >= box.col0 and col <= box.col1
end

---The smallest box around a cell.
function M.box_at(boxes, row, col)
  local best
  for _, box in ipairs(boxes) do
    if
      M.inside(box, row, col)
      and (not best or M.inside(best, box.row0, box.col0) and M.inside(best, box.row1, box.col1))
    then
      best = box
    end
  end
  return best
end

---The cell in front of the place where a line leaves a box.
---@param door table
---@return integer[]
function M.front(door)
  return { door.row + dirs[door.dir].row, door.col + dirs[door.dir].col }
end

---Whether a cell is on a side of a box, or on a line that divides it.
function M.is_side(box, row, col)
  return M.inside(box, row, col)
    and (
      row == box.row0
      or row == box.row1
      or col == box.col0
      or col == box.col1
      or box.dividers ~= nil and vim.tbl_contains(box.dividers, row)
    )
end

function M.on_side(boxes, row, col)
  for _, box in ipairs(boxes) do
    if M.is_side(box, row, col) then
      return box
    end
  end
end

local function is_corner(boxes, row, col)
  for _, box in ipairs(boxes) do
    if (row == box.row0 or row == box.row1) and (col == box.col0 or col == box.col1) then
      return true
    end
  end
  return false
end

-- The directions in which a line goes on from a cell. A "+" that happens to be
-- beside the corner of a box is not joined to it.
local function ways(canvas, boxes, row, col)
  local found = lines.connections(canvas, row, col)
  for name, d in pairs(dirs) do
    if vim.tbl_count(found) > 2 and found[name] and canvas:get(row, col) == config.options.chars.cross then
      if is_corner(boxes, row + d.row, col + d.col) then
        found[name] = nil
      end
    end
  end
  return found
end

M.ways = ways

-- The arrowhead at the end of a line that turns right at its tip, as in "---v".
local function turned_head(canvas, boxes, row, col, dir)
  local head = lines.heads[canvas:get(row, col)]
  if head and head ~= dir and head ~= dirs[dir].opposite then
    return head, M.on_side(boxes, row + dirs[head].row, col + dirs[head].col)
  end
end

-- Follows a line from a cell until it ends or reaches a box. Where lines cross,
-- it goes straight on; where a third one joins, it ends. Returns the cells after
-- the first one, and the box.
local function follow(canvas, boxes, row, col, dir)
  local cells, seen = {}, { [row .. ":" .. col] = true }
  while true do
    local found = ways(canvas, boxes, row, col)
    if #cells > 0 and found[dir] and vim.tbl_count(found) == 3 then
      -- Another line ends on it.
      return cells
    elseif #cells > 0 and not found[dir] then
      local turn
      for name in pairs(found) do
        if name ~= dirs[dir].opposite then
          if turn then
            -- It ends on another line.
            return cells
          end
          turn = name
        end
      end
      if not turn then
        row, col = row + dirs[dir].row, col + dirs[dir].col
        local head, box = turned_head(canvas, boxes, row, col, dir)
        if box then
          cells[#cells + 1] = { row, col, dir = head }
        end
        return cells, box or M.on_side(boxes, row, col)
      end
      dir = turn
    end
    row, col = row + dirs[dir].row, col + dirs[dir].col
    local box = M.on_side(boxes, row, col)
    if box or seen[row .. ":" .. col] then
      return cells, box
    end
    seen[row .. ":" .. col] = true
    cells[#cells + 1] = { row, col, dir = dir }
    if found[dir] == "head" then
      return cells, M.on_side(boxes, row + dirs[dir].row, col + dirs[dir].col)
    end
  end
end

-- The line at a cell. The first cell is where an arrow comes from, or else the
-- left or upper end.
---@return { cells: integer[][], from: table?, to: table? }?
function M.trace(canvas, boxes, row, col)
  local head = lines.heads[canvas:get(row, col)]
  if head and lines.is_line(canvas, row, col) then
    local back = dirs[dirs[head].opposite]
    row, col = row + back.row, col + back.col
  end
  if M.on_side(boxes, row, col) then
    -- An arrow that is only a head, or a side of a box.
    if not head then
      return nil
    end
    local d = dirs[head]
    row, col = row + d.row, col + d.col
    return {
      cells = { { row, col } },
      from = M.on_side(boxes, row - d.row, col - d.col),
      to = M.on_side(boxes, row + d.row, col + d.col),
    }
  end

  local found = lines.connections(canvas, row, col)
  local first, second
  for _, name in ipairs({ "left", "up", "right", "down" }) do
    if found[name] then
      if not first then
        first = name
      elseif not second and (name == dirs[first].opposite or not found[dirs[first].opposite]) then
        second = name
      end
    end
  end
  if not first then
    return nil
  end
  local ahead, to = follow(canvas, boxes, row, col, first)
  local behind, from = {}, nil
  if second then
    behind, from = follow(canvas, boxes, row, col, second)
  else
    local d = dirs[dirs[first].opposite]
    from = M.on_side(boxes, row + d.row, col + d.col)
  end

  local cells = {}
  for i = #behind, 1, -1 do
    cells[#cells + 1] = { behind[i][1], behind[i][2] }
  end
  cells[#cells + 1] = { row, col }
  for _, cell in ipairs(ahead) do
    cells[#cells + 1] = { cell[1], cell[2] }
  end

  local a, b = cells[1], cells[#cells]
  local head_a = lines.heads[canvas:get(a[1], a[2])] ~= nil
  local head_b = lines.heads[canvas:get(b[1], b[2])] ~= nil
  local backwards = head_a and not head_b
  if head_a == head_b then
    backwards = b[2] < a[2] or b[2] == a[2] and b[1] < a[1]
  end
  if backwards then
    local reversed = {}
    for i = #cells, 1, -1 do
      reversed[#reversed + 1] = cells[i]
    end
    cells, from, to = reversed, to, from
  end
  return { cells = cells, from = from, to = to }
end

-- The line that leaves a box from a cell on its side, or nil.
local function leaving(canvas, boxes, row, col, dir)
  local d = dirs[dir]
  local r, c = row + d.row, col + d.col
  if r < 1 or c < 1 or M.on_side(boxes, r, c) then
    return nil
  end
  local function faces_back(y, x)
    return glyphs.arms(canvas:get(y, x))[dirs[d.opposite].index] > 0
  end

  local head = lines.heads[canvas:get(r, c)]
  if head == dir or head == d.opposite then
    local beyond = M.on_side(boxes, r + d.row, c + d.col)
    if beyond then
      return { { r, c, dir = dir } }, beyond
    elseif head == dir then
      if glyphs.arms(canvas:get(row, col))[d.index] == 0 then
        return nil
      end
      return { { r, c, dir = dir } }
    elseif not (lines.is_line(canvas, r, c) and faces_back(r + d.row, c + d.col)) then
      for name, side in pairs(dirs) do
        local y, x = r + side.row, c + side.col
        local joined = glyphs.arms(canvas:get(y, x))[dirs[side.opposite].index] > 0
        if joined and name ~= d.opposite and lines.is_line(canvas, y, x) and not M.on_side(boxes, y, x) then
          local cells, to = follow(canvas, boxes, r, c, name)
          table.insert(cells, 1, { r, c, dir = dir })
          return cells, to
        end
      end
      return nil
    end
    local cells, to = follow(canvas, boxes, r, c, dir)
    table.insert(cells, 1, { r, c, dir = dir })
    return cells, to
  end

  -- A "+" that touches the side is not always joined to it.
  local cross = canvas:get(r, c) == config.options.chars.cross
  if
    not faces_back(r, c)
    or not lines.is_line(canvas, r, c)
    or cross and (glyphs.arms(canvas:get(row, col))[d.index] == 0 or is_corner(boxes, row, col))
  then
    return nil
  end
  return follow(canvas, boxes, row, col, dir)
end

---The lines that lead to a box from outside, in the order of its sides.
---@param canvas drawit.Canvas
---@param boxes table[] all boxes
---@param box table
---@return { cells: table[], door: table, to: table? }[] from the box to the other end
function M.attached(canvas, boxes, box)
  local found = {}
  local function look(row, col, dir)
    local cells, to = leaving(canvas, boxes, row, col, dir)
    if cells and #cells > 0 then
      found[#found + 1] = { cells = cells, door = { row = row, col = col, dir = dir }, to = to }
    end
  end
  for col = box.col0, box.col1 do
    look(box.row0, col, "up")
    look(box.row1, col, "down")
  end
  for row = box.row0, box.row1 do
    look(row, box.col0, "left")
    look(row, box.col1, "right")
  end
  return found
end

return M
