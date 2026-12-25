-- Lines from one box to another that find their own way.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local links = require("drawit.links")
local shapes = require("drawit.shapes")
local symbols = require("drawit.symbols")
local widen = require("drawit.widen")

local api = vim.api
local M = {}

-- What makes a way longer than it is. Rows count twice, because cells are about
-- twice as high as they are wide.
local TURN, LATE_TURN, CROSSING, BESIDE, OFF_CENTER, SIDEWAYS_FIRST = 6, 2, 15, 2, 1.25, 4
-- For another place on the side than before, also if a line goes on in the box.
local OTHER_DOOR, BROKEN = 4, 40
-- For a line without an arrowhead at the mark of a condition, which has to move.
local AT_MARK = 20
-- For a corner that touches another line, where it looks joined to it.
local TOUCHING = 8
-- How far around the two boxes to look.
local MARGIN = 8

local order = { "down", "right", "left", "up" }

local function inside(box, row, col)
  return row >= box.row0 and row <= box.row1 and col >= box.col0 and col <= box.col1
end

local function contains(outer, box)
  return inside(outer, box.row0, box.col0) and inside(outer, box.row1, box.col1)
end

-- A queue that gives back the entry with the lowest cost.
local function new_queue()
  local heap, count = {}, 0
  local function before(a, b)
    return a.cost < b.cost or a.cost == b.cost and a.id < b.id
  end
  return {
    push = function(entry)
      count = count + 1
      entry.id = count
      heap[#heap + 1] = entry
      local i = #heap
      while i > 1 and before(heap[i], heap[math.floor(i / 2)]) do
        local parent = math.floor(i / 2)
        heap[i], heap[parent] = heap[parent], heap[i]
        i = parent
      end
    end,
    pop = function()
      local top = heap[1]
      heap[1] = heap[#heap]
      heap[#heap] = nil
      local i = 1
      while true do
        local least = i
        for child = 2 * i, 2 * i + 1 do
          if heap[child] and before(heap[child], heap[least]) then
            least = child
          end
        end
        if least == i then
          return top
        end
        heap[i], heap[least] = heap[least], heap[i]
        i = least
      end
    end,
  }
end

-- The cells on a box where a line can start in each direction, with the cost of
-- not being in the middle. Corners and cells with a line already are left out.
-- With `old`, the door that was used before is best, or the only one if `fixed`.
-- `head` says whether the line has an arrowhead there.
-- `rate` returns the cost of a door instead, or nil if it must not be used.
local function doors(canvas, box, old, fixed, rate, head)
  local result = {}
  local other = 0
  if old then
    local arms = glyphs.arms(canvas:get(old.row, old.col))
    other = arms[1] + arms[3] > 0 and arms[2] + arms[4] > 0 and BROKEN or OTHER_DOOR
  end
  local function add(row, col, dir, off)
    local rated = rate and rate(row, col, dir)
    if rate and not rated then
      return
    end
    local arms = glyphs.arms(canvas:get(row, col))
    local vertical, horizontal = arms[1] + arms[3] > 0, arms[2] + arms[4] > 0
    local sideways = dir == "left" or dir == "right"
    local at_mark = not head and canvas:is_condition(row, col) and AT_MARK or 0
    if old and old.row == row and old.col == col and old.dir == dir then
      result[#result + 1] = { row = row, col = col, dir = dir, cost = 0 }
    elseif not (old and fixed) and vertical == sideways and horizontal ~= sideways then
      result[#result + 1] = { row = row, col = col, dir = dir, cost = rated or off * OFF_CENTER + other + at_mark }
    end
  end
  local middle_row, middle_col = (box.row0 + box.row1) / 2, (box.col0 + box.col1) / 2
  for col = box.col0 + 1, box.col1 - 1 do
    add(box.row1, col, "down", math.abs(col - middle_col))
    add(box.row0, col, "up", math.abs(col - middle_col))
  end
  for row = box.row0 + 1, box.row1 - 1 do
    add(row, box.col1, "right", math.abs(row - middle_row))
    add(row, box.col0, "left", math.abs(row - middle_row))
  end
  return result
end

---@class drawit.Ends what is known about the ends of a line
---@field from? table the door that was used before
---@field to? table
---@field fixed? boolean whether these doors have to be used
---@field rate_from? fun(row: integer, col: integer, dir: string): number? the cost of
---  a door, nil if it must not be used
---@field rate_to? fun(row: integer, col: integer, dir: string): number?
---@field head_from? boolean whether there is an arrowhead
---@field head_to? boolean
---@field symbol_from? boolean whether to go straight for the length of a symbol first
---@field symbol_to? boolean

---Finds the best way between two boxes.
---@param canvas drawit.Canvas
---@param boxes table[] all boxes
---@param from table one of the boxes
---@param to table one of the boxes, or a single cell as a box, with the direction
---  in which the line has to arrive there as `dir` if that matters
---@param old? drawit.Ends
---@return integer[][]? cells from the side of the first box to the side of the second one
---@return string? dir the direction it ends in
function M.find_way(canvas, boxes, from, to, old)
  old = old or {}
  local area = {
    row0 = math.max(1, math.min(from.row0, to.row0) - MARGIN),
    row1 = math.max(from.row1, to.row1) + MARGIN,
    col0 = math.max(1, math.min(from.col0, to.col0) - 2 * MARGIN),
    col1 = math.max(from.col1, to.col1) + 2 * MARGIN,
  }

  -- Boxes must not be crossed, except those that only one of the two is in.
  local walls = {}
  for _, box in ipairs(boxes) do
    local around_from, around_to = contains(box, from), contains(box, to)
    if box == from or box == to or not around_from and not around_to then
      walls[#walls + 1] = { box = box, solid = true }
    elseif around_from and around_to then
      walls[#walls + 1] = { box = box }
    end
  end
  local function is_wall(row, col)
    for _, wall in ipairs(walls) do
      local box = wall.box
      if inside(box, row, col) then
        if wall.solid or links.is_side(box, row, col) then
          return true
        end
      end
    end
    return false
  end

  -- "free", "crossing", or nil if the way cannot go through a cell.
  local function kind(row, col, dir)
    if not inside(area, row, col) or is_wall(row, col) then
      return nil
    elseif canvas:get(row, col) == " " then
      return "free"
    elseif canvas:real(row, col) ~= canvas:get(row, col) then
      -- The symbol of a relation has to stay readable.
      return nil
    end
    local arms = glyphs.arms(canvas:get(row, col))
    local vertical, horizontal = arms[1] + arms[3] > 0, arms[2] + arms[4] > 0
    local sideways = dir == "left" or dir == "right"
    if vertical == sideways and horizontal ~= sideways and lines.is_line(canvas, row, col) then
      return "crossing"
    end
  end

  local function is_joined(row, col, dir)
    local d = dirs[dir]
    return glyphs.arms(canvas:get(row + d.row, col + d.col))[dirs[d.opposite].index] > 0
  end

  local function key(row, col, dir)
    return row .. ":" .. col .. ":" .. dir
  end
  -- The cells in front of a door that are kept for a symbol, or nil if there is
  -- no room for it.
  local function straight(door)
    local d, cells = dirs[door.dir], {}
    for i = 1, symbols.LENGTH do
      cells[i] = { door.row + i * d.row, door.col + i * d.col }
      if kind(cells[i][1], cells[i][2], door.dir) ~= "free" then
        return nil
      end
    end
    return cells
  end

  -- Where the way can end, by the cell in front of the second box, or in front of
  -- its symbol, and the direction from there.
  local ends = {}
  local targets
  if to.row0 == to.row1 and to.col0 == to.col1 then
    targets = {}
    for _, dir in ipairs(order) do
      if not to.dir or dirs[to.dir].opposite == dir then
        targets[#targets + 1] = { row = to.row0, col = to.col0, dir = dir, cost = 0 }
      end
    end
  end
  for _, door in ipairs(targets or doors(canvas, to, old.to, old.fixed, old.rate_to, old.head_to)) do
    local out = dirs[door.dir]
    local kept = old.symbol_to and straight(door) or nil
    if kept or not old.symbol_to then
      local away = kept and #kept + 1 or 1
      door.kept = kept
      ends[key(door.row + away * out.row, door.col + away * out.col, out.opposite)] = door
    end
  end

  local is_relation = old.symbol_from or old.symbol_to
  local queue, done = new_queue(), {}
  local apart = from.row1 < to.row0 or from.row0 > to.row1
  for _, door in ipairs(doors(canvas, from, old.from, old.fixed, old.rate_from, old.head_from)) do
    local d = dirs[door.dir]
    local kept = old.symbol_from and straight(door) or nil
    local away = kept and #kept + 1 or 1
    local row, col = door.row + away * d.row, door.col + away * d.col
    local next_kind = (kept or not old.symbol_from) and kind(row, col, door.dir)
    if next_kind == "free" or kept and next_kind then
      local first = apart and d.row == 0 and SIDEWAYS_FIRST or 0
      local previous
      for i, cell in ipairs(kept or {}) do
        previous = { row = cell[1], col = cell[2], previous = previous, door = i == 1 and door or nil }
      end
      queue.push({
        row = row,
        col = col,
        dir = door.dir,
        cost = door.cost + first,
        door = not kept and door or nil,
        previous = previous,
      })
    end
  end

  -- Straight from one symbol to the other, less room is enough.
  if old.symbol_from and old.symbol_to then
    for _, door in ipairs(doors(canvas, from, old.from, old.fixed, old.rate_from, old.head_from)) do
      local d = dirs[door.dir]
      for _, other in ipairs(doors(canvas, to, old.to, old.fixed, old.rate_to, old.head_to)) do
        local rows, cols = other.row - door.row, other.col - door.col
        local distance = rows * d.row + cols * d.col
        local faces = other.dir == d.opposite and rows == distance * d.row and cols == distance * d.col
        if faces and distance >= 2 * symbols.LENGTH and distance <= 2 * symbols.LENGTH + 1 then
          local cells = { { door.row, door.col } }
          for i = 1, distance - 1 do
            cells[#cells + 1] = { door.row + i * d.row, door.col + i * d.col }
            if kind(cells[#cells][1], cells[#cells][2], door.dir) ~= "free" then
              cells = nil
              break
            end
          end
          if cells then
            cells[#cells + 1] = { other.row, other.col }
            local cost = door.cost + other.cost + distance * (d.row ~= 0 and 2 or 1)
            queue.push({ finish = other, cells = cells, dir = door.dir, cost = cost })
          end
        end
      end
    end
  end

  local function crosses_itself(cells)
    local seen = {}
    for _, cell in ipairs(cells) do
      local id = cell[1] .. ":" .. cell[2]
      if seen[id] then
        return true
      end
      seen[id] = true
    end
    return false
  end

  while true do
    local entry = queue.pop()
    if not entry or entry.cost == math.huge then
      return nil
    end
    if entry.cells then
      return entry.cells, entry.dir
    elseif entry.finish then
      local cells = { { entry.finish.row, entry.finish.col } }
      local step = entry.previous
      while step do
        table.insert(cells, 1, { step.row, step.col })
        if step.door then
          table.insert(cells, 1, { step.door.row, step.door.col })
        end
        step = step.previous
      end
      -- These are in order from the box.
      local kept = entry.finish.kept or {}
      for i = #kept, 1, -1 do
        table.insert(cells, #cells, kept[i])
      end
      -- Only a way around the cells for a symbol can do that.
      if not crosses_itself(cells) then
        return cells, entry.dir
      end
    end

    local id = not entry.finish and key(entry.row, entry.col, entry.dir)
    if id and not done[id] then
      done[id] = true
      local here = kind(entry.row, entry.col, entry.dir)
      for _, dir in ipairs(order) do
        local d = dirs[dir]
        local turns = dir ~= entry.dir
        if dir ~= dirs[entry.dir].opposite and not (turns and here == "crossing") then
          local cost = entry.cost + (turns and TURN or 0)
          if turns and (is_joined(entry.row, entry.col, entry.dir) or is_joined(entry.row, entry.col, d.opposite)) then
            -- Two relations that look joined would say something else.
            cost = cost + (is_relation and math.huge or TOUCHING)
          end
          local door = ends[key(entry.row, entry.col, dir)]
          door = door and (here == "free" or door.kept) and door
          if door then
            local late = turns and LATE_TURN or 0
            queue.push({ finish = door, dir = dir, cost = cost + door.cost + late, previous = entry })
          end
          local row, col = entry.row + d.row, entry.col + d.col
          local next_kind = kind(row, col, dir)
          if next_kind and not done[key(row, col, dir)] then
            cost = cost + (d.row ~= 0 and 2 or 1) + (next_kind == "crossing" and CROSSING or 0)
            -- Keep away from lines and text beside the way.
            for _, side in ipairs({ -1, 1 }) do
              if next_kind == "free" and canvas:get(row + side * d.col, col + side * d.row) ~= " " then
                cost = cost + BESIDE
              end
            end
            queue.push({ row = row, col = col, dir = dir, cost = cost, previous = entry })
          end
        end
      end
    end
  end
end

-- How much room there is between two boxes side by side, nil if they are not.
local function gap(a, b)
  if a.col0 > b.col0 then
    a, b = b, a
  end
  local cols = b.col0 - a.col1 - 1
  return cols >= 0 and cols or nil, b
end

---Finds a way for a relation, which needs room for its symbols. Moves boxes to
---the right if there is not enough. Pending writes of the canvas are lost.
---@param from integer index of one of the boxes
---@param to integer
---@param ends fun(from: table, to: table): drawit.Ends called for the boxes as they are
---@return integer[][]? cells nil if there is no way, then nothing has moved
---@return string? dir
function M.find_room(from, to, ends)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local count = #boxes
  local original = api.nvim_buf_get_lines(0, 0, -1, false)
  local function search()
    canvas = Canvas.new()
    boxes = jump.boxes(canvas)
    if #boxes ~= count then
      return nil
    end
    return M.find_way(canvas, boxes, boxes[from], boxes[to], ends(boxes[from], boxes[to]))
  end
  local function make_room(box, col, cols)
    widen.insert(canvas, widen.places(canvas, box.row0, box.row1, col), cols)
    canvas:commit()
  end
  local function is_between(cells)
    local a, b = boxes[from], boxes[to]
    local left, right = math.min(a.col1, b.col1), math.max(a.col0, b.col0)
    for _, cell in ipairs(cells) do
      if cell[2] < left or cell[2] > right then
        return false
      end
    end
    return true
  end

  local cells, dir = search()
  local known = ends(boxes[from], boxes[to])
  local needed = ((known.symbol_from and symbols.LENGTH or 0) + (known.symbol_to and symbols.LENGTH or 0)) + 1
  local cols = from ~= to and gap(boxes[from], boxes[to])
  if cols and needed > 1 and not (cells and is_between(cells)) then
    -- Lines that go up or down between the boxes need room too.
    for extra = 0, 6, 2 do
      local now, right = gap(boxes[from], boxes[to])
      if now and now < needed + extra then
        make_room(right, right.col0, needed + extra - now)
        cells, dir = search()
        if #boxes ~= count then
          break
        elseif cells and is_between(cells) then
          return cells, dir
        end
      end
    end
  elseif cells then
    return cells, dir
  end
  api.nvim_buf_set_lines(0, 0, -1, false, original)
  cells, dir = search()
  if cells then
    return cells, dir
  end

  -- Then to the right of both.
  for _, index in ipairs({ from, to }) do
    make_room(boxes[index], boxes[index].col1 + 1, needed)
    cells, dir = search()
    if cells then
      return cells, dir
    elseif #boxes ~= count then
      break
    end
  end
  api.nvim_buf_set_lines(0, 0, -1, false, original)
  return nil
end

-- The ends of a sloped line between the sides of two boxes that face each other.
local function facing(from, to)
  local function middle(a, b)
    return math.floor((a + b) / 2)
  end
  local r = {
    row0 = middle(from.row0, from.row1),
    col0 = middle(from.col0, from.col1),
    row1 = middle(to.row0, to.row1),
    col1 = middle(to.col0, to.col1),
  }
  if from.row1 + 1 < to.row0 then
    r.row0, r.row1 = from.row1 + 1, to.row0 - 1
  elseif to.row1 + 1 < from.row0 then
    r.row0, r.row1 = from.row0 - 1, to.row1 + 1
  elseif from.col1 + 1 < to.col0 then
    r.col0, r.col1 = from.col1 + 1, to.col0 - 1
  elseif to.col1 + 1 < from.col0 then
    r.col0, r.col1 = from.col0 - 1, to.col1 + 1
  else
    return nil
  end
  return r
end

---Draws a line from the box at the cursor to one that is chosen by letter. If the
---cursor is not in a box, the first one is chosen the same way.
---@param state drawit.State
---@param opts { arrow: boolean, other?: boolean } other: the way `connectors` does not say
---@return string? problem
function M.connect(state, opts)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local from = links.box_at(boxes, Canvas.cursor())
  if not from then
    if #boxes < 2 then
      return "there are no two boxes to connect"
    end
    from = jump.choose_box(boxes)
    if not from then
      return nil
    end
  end
  local others = vim.tbl_filter(function(box)
    return not contains(box, from) and not contains(from, box)
  end, boxes)
  local to, problem = jump.choose_box(others)
  if not to then
    return problem
  end

  if (config.options.connectors == "direct") ~= (opts.other or false) then
    local region = facing(from, to)
    if not region then
      return "there is no room for a line between these boxes"
    end
    -- Always sloped, whatever `connectors` says.
    local other = config.options.connectors ~= "direct"
    shapes[opts.arrow and "arrow" or "line"](region, state, other)
    return nil
  end

  local cells, dir = M.find_way(canvas, boxes, from, to, { head_to = opts.arrow })
  if not cells then
    return "there is no room for a line between these boxes"
  end
  shapes.path(canvas, cells, state.mode, opts.arrow and dir or nil)
  canvas:commit()
  -- So that text can be put on it right away, see label.lua.
  state.connected = { cell = cells[2], tick = api.nvim_buf_get_changedtick(0) }
end

return M
