-- Lines that follow a box when it is moved: they are taken off the drawing with
-- their texts, and find a new way to where the box is put down.
local Canvas = require("drawit.canvas")
local connect = require("drawit.connect")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local label = require("drawit.label")
local lines = require("drawit.lines")
local links = require("drawit.links")
local shapes = require("drawit.shapes")
local symbols = require("drawit.symbols")

local api = vim.api
local M = {}

---@class drawit.Link a line from a box that is moved to something else
---@field box table the box
---@field door? table where the line leaves it, if it was there before
---@field to? table the box at the other end
---@field to_moves boolean whether that one is moved too
---@field to_door? table
---@field point? table the cell at the other end, if there is no box
---@field point_moves? boolean whether that is at a shape that is moved, and not the box
---@field heads { near?: string, far?: string } arrowheads at its ends
---@field symbols { near?: drawit.Relation, far?: drawit.Relation }
---@field rate? { near?: function, far?: function } which doors to use, see drawit.Ends
---@field make_room? boolean whether to move boxes rather than go around them
---@field mode drawit.Mode
---@field words { near?: string, middle?: string, far?: string }
---@field cells table[] what is erased, with the characters
---@field fixed? boolean whether it must use these doors

---@return string[]
function M.snapshot()
  return api.nvim_buf_get_lines(0, 0, -1, false)
end

---Brings the text back, touching only the lines that differ.
---@param text string[]
function M.restore(text)
  local now = M.snapshot()
  local first, last_now, last = 1, #now, #text
  while first <= last and first <= last_now and now[first] == text[first] do
    first = first + 1
  end
  while last >= first and last_now >= first and now[last_now] == text[last] do
    last, last_now = last - 1, last_now - 1
  end
  if first <= last or first <= last_now then
    api.nvim_buf_set_lines(0, first - 1, last_now, false, vim.list_slice(text, first, last))
  end
end

local function is_in(r, box)
  return links.inside(r, box.row0, box.col0) and links.inside(r, box.row1, box.col1)
end

-- The style of a line.
local function mode_of(canvas, link)
  local mode = "ascii"
  local door = link.door
  for _, cell in ipairs({ { door.row, door.col }, unpack(link.cells) }) do
    local char = canvas:get(cell[1], cell[2])
    for _, weight in ipairs(glyphs.arms(char)) do
      if weight > 0 and #char > 1 then
        mode = weight == 2 and "double" or "single"
      end
    end
  end
  return mode
end

-- Takes lines off. `moves` says which boxes will be moved, `wanted` which of the
-- lines that lead from a box.
local function take(canvas, boxes, moves, wanted)
  local taken, seen = {}, {}
  local cells, junctions = {}, {}
  -- Where the lines cross others, with the arms that go.
  local crossings = {}
  local function id(cell)
    return cell[1] .. ":" .. cell[2]
  end

  for _, box in ipairs(boxes) do
    for _, line in ipairs(links.attached(canvas, boxes, box)) do
      local first, last = line.cells[1], line.cells[#line.cells]
      -- A line between two of the boxes is found from both ends.
      local known = seen[id(first)] and seen[id(last)]
      local ends = symbols.find(canvas, line.cells)
      -- A relation can lead from a table to itself.
      if not known and (line.to ~= box or next(ends)) and wanted(box, line) then
        seen[id(first)], seen[id(last)] = true, true
        local head_near = lines.heads[canvas:get(first[1], first[2])] == dirs[line.door.dir].opposite
        local far = lines.heads[canvas:get(last[1], last[2])]
        local head_far = far == last.dir and (#line.cells > 1 or not head_near)
        local link = {
          box = box,
          door = line.door,
          to = line.to,
          heads = {
            near = head_near and canvas:get(first[1], first[2]) or nil,
            far = head_far and canvas:get(last[1], last[2]) or nil,
          },
          symbols = ends,
          cells = {},
          words = {},
        }
        link.mode = mode_of(canvas, { door = line.door, cells = line.cells })
        local d = dirs[last.dir]
        if line.to then
          link.to_moves = moves(line.to)
          link.to_door = { row = last[1] + d.row, col = last[2] + d.col, dir = d.opposite }
          junctions[id({ link.to_door.row, link.to_door.col })] = { link.to_door.row, link.to_door.col }
          if line.to ~= box and is_in(line.to, box) then
            -- The side of the frame that the box is in.
            link.point = { row = link.to_door.row, col = link.to_door.col }
            link.to = nil
          end
        else
          -- If it ends at something, such as a diamond, it still has to do so.
          local beyond = canvas:get(last[1] + d.row, last[2] + d.col)
          link.point = { row = last[1], col = last[2], dir = (head_far or beyond ~= " ") and last.dir or nil }
        end
        junctions[id({ line.door.row, line.door.col })] = { line.door.row, line.door.col }

        for place, text in pairs(label.existing(canvas, boxes, line)) do
          link.words[({ from = "near", to = "far" })[place] or place] = text.text
          for col = text.first, text.last do
            link.cells[#link.cells + 1] = { text.row, col, canvas:get(text.row, col) }
          end
          for col = text.first, text.last do
            canvas:set(text.row, col, " ")
          end
        end
        for i, cell in ipairs(line.cells) do
          link.cells[#link.cells + 1] = { cell[1], cell[2], canvas:real(cell[1], cell[2]) }
          -- Where it meets another line, that one stays.
          local around = links.ways(canvas, boxes, cell[1], cell[2])
          local free_end = i == #line.cells and not line.to
          if vim.tbl_count(around) == 4 and i < #line.cells then
            local crossing = crossings[id(cell)] or { cell[1], cell[2], gone = {} }
            local d = dirs[cell.dir]
            crossing.gone[d.index], crossing.gone[dirs[d.opposite].index] = true, true
            crossings[id(cell)] = crossing
          elseif vim.tbl_count(around) > 2 or free_end and not head_far and vim.tbl_count(around) > 1 then
            junctions[id(cell)] = { cell[1], cell[2] }
          else
            cells[id(cell)] = { cell[1], cell[2] }
          end
        end
        taken[#taken + 1] = link
      end
    end
  end
  for _, cell in pairs(crossings) do
    local char, arms = canvas:get(cell[1], cell[2]), {}
    for i, weight in ipairs(glyphs.arms(canvas:get(cell[1], cell[2]))) do
      arms[i] = cell.gone[i] and 0 or weight
    end
    local empty = arms[1] + arms[2] + arms[3] + arms[4] == 0
    canvas:set(cell[1], cell[2], empty and " " or glyphs.render(arms, #char == 1 and "ascii" or "single"))
  end
  lines.erase_cells(canvas, cells, junctions)
  return taken
end

---Takes the lines off that lead from the boxes in a region to somewhere else.
---@param r { row0: integer, col0: integer, row1: integer, col1: integer }
---@param members? table<string, boolean> its cells, if it is a shape such as a diamond
---@return drawit.Link[]
function M.take(r, members)
  local canvas = Canvas.new()
  local function moves(box)
    return is_in(r, box)
  end
  local function ends_at_shape(line)
    local last = line.cells[#line.cells]
    local d = dirs[last.dir]
    return members and not line.to and members[(last[1] + d.row) .. ":" .. (last[2] + d.col)]
  end
  local taken = take(canvas, jump.boxes(canvas), moves, function(box, line)
    if not moves(box) then
      return ends_at_shape(line)
    end
    for _, cell in ipairs(line.cells) do
      if not links.inside(r, cell[1], cell[2]) then
        return true
      end
    end
    return false
  end)
  for _, link in ipairs(taken) do
    link.point_moves = not moves(link.box)
  end
  return taken
end

---Takes the line at a cell off, seen from the box whose end of it is closer.
---@param cell integer[]
---@return drawit.Link? nil if it leads to no box
function M.take_line(cell)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local best, least
  for _, box in ipairs(boxes) do
    for _, line in ipairs(links.attached(canvas, boxes, box)) do
      local index = line.door.row == cell[1] and line.door.col == cell[2] and 0 or nil
      for i, other in ipairs(line.cells) do
        index = index or other[1] == cell[1] and other[2] == cell[2] and i or nil
      end
      local possible = line.to ~= box or symbols.has_any(canvas, line.cells)
      if index and possible and (not best or index < least) then
        best, least = { box = box, door = line.door }, index
      end
    end
  end
  if not best then
    return nil
  end
  return take(canvas, boxes, function()
    return false
  end, function(box, line)
    local door = line.door
    return box == best.box and door.row == best.door.row and door.col == best.door.col and door.dir == best.door.dir
  end)[1]
end

local function find_box(boxes, box, row, col)
  for _, other in ipairs(boxes) do
    if
      other.row0 == box.row0 + row
      and other.col0 == box.col0 + col
      and other.row1 == box.row1 + row
      and other.col1 == box.col1 + col
    then
      return other
    end
  end
end

local function shift(door, row, col)
  return door and { row = door.row + row, col = door.col + col, dir = door.dir }
end

-- An arrowhead like another one that points in a direction.
local function head_like(char, dir)
  for other, other_dir in pairs(lines.heads) do
    if other_dir == dir and (#other == 1) == (#char == 1) then
      return other
    end
  end
end

local function reverse(cells)
  local result = {}
  for i = #cells, 1, -1 do
    result[#result + 1] = cells[i]
  end
  return result
end

-- The direction from one cell to the next one.
local function direction(from, to)
  for name, d in pairs(dirs) do
    if from[1] + d.row == to[1] and from[2] + d.col == to[2] then
      return name
    end
  end
end

-- The cost of the doors for an end with a symbol: it stays at its row of the table.
local function same_row(door)
  local sideways = dirs[door.dir].row == 0
  return function(row, col, dir)
    if sideways then
      return row == door.row and (dir == door.dir and 0 or 4) or nil
    elseif dirs[dir].row ~= 0 then
      return math.abs(col - door.col) + (dir == door.dir and 0 or 4)
    end
  end
end

local function index_of(boxes, box)
  for i, other in ipairs(boxes) do
    if other == box then
      return i
    end
  end
end

-- Draws a line to where its box is now. Returns its two ends, or nil if there is
-- no way. With `moved`, boxes may move to make room; it is called with all boxes
-- before and after that.
local function draw(link, row, col, moved)
  local point_row, point_col = 0, 0
  if link.point_moves then
    point_row, point_col, row, col = row, col, 0, 0
  end
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local near = find_box(boxes, link.box, row, col)
  local to_row, to_col = link.to_moves and row or 0, link.to_moves and col or 0
  local far
  if link.point then
    local point = link.point
    local r, c = point.row + point_row, point.col + point_col
    far = { row0 = r, row1 = r, col0 = c, col1 = c, dir = point.dir }
  else
    far = find_box(boxes, link.to, to_row, to_col)
  end
  if not near or not far then
    return nil
  end

  local near_door, far_door = shift(link.door, row, col), not link.point and shift(link.to_door, to_row, to_col) or nil
  local rate = link.rate or {}
  local function rate_of(kind, door)
    local stays = link.symbols[kind] and door and not link.fixed
    return rate[kind] or stays and same_row(door) or nil
  end
  -- What is known about the ends, for the boxes where they are now.
  local function ends(near_now, far_now)
    local a = shift(near_door, 0, near_now.col0 - near.col0)
    local b = shift(far_door, 0, far_now.col0 - far.col0)
    return {
      from = a,
      to = b,
      fixed = link.fixed,
      rate_from = rate_of("near", a),
      rate_to = rate_of("far", b),
      head_from = link.heads.near ~= nil,
      head_to = link.heads.far ~= nil,
      symbol_from = link.symbols.near ~= nil,
      symbol_to = link.symbols.far ~= nil,
    }
  end

  local cells
  if moved then
    if link.point then
      return nil
    end
    cells = connect.find_room(index_of(boxes, near), index_of(boxes, far), ends)
    canvas = Canvas.new()
    if cells then
      moved(boxes, jump.boxes(canvas))
    end
  elseif link.heads.near and not link.heads.far and not link.point then
    -- It is an arrow to the box, so look from where it starts.
    local known = ends(near, far)
    known.from, known.to = known.to, known.from
    known.rate_from, known.rate_to = known.rate_to, known.rate_from
    known.head_from, known.head_to = known.head_to, known.head_from
    known.symbol_from, known.symbol_to = known.symbol_to, known.symbol_from
    cells = connect.find_way(canvas, boxes, far, near, known)
    cells = cells and reverse(cells)
  else
    cells = connect.find_way(canvas, boxes, near, far, ends(near, far))
  end
  if not cells then
    return nil
  end

  local last = direction(cells[#cells - 1], cells[#cells])
  if link.point and link.heads.far then
    -- The arrowhead is on the last cell, not in front of a side.
    local d = dirs[last]
    cells[#cells + 1] = { cells[#cells][1] + d.row, cells[#cells][2] + d.col }
  end
  local first = direction(cells[2], cells[1])
  local path = vim.list_slice(cells)
  if link.heads.near then
    table.remove(cells, 1)
  end
  shapes.path(canvas, cells, link.mode, link.heads.far and last or nil)
  local a, b = cells[link.heads.near and 1 or 2], cells[#cells - 1]
  if link.heads.far then
    canvas:set(b[1], b[2], head_like(link.heads.far, last))
  end
  if link.heads.near then
    canvas:set(a[1], a[2], head_like(link.heads.near, first))
  end
  if link.symbols.near then
    symbols.put(canvas, path[3], path[4], link.symbols.near)
  end
  if link.symbols.far then
    symbols.put(canvas, path[#path - 2], path[#path - 3], link.symbols.far)
  end
  canvas:commit()
  return a, b
end

-- Which line of which box a cell belongs to. This stays the same when room is
-- made for text, while the cell can move.
local function name_line(cell)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  for i, box in ipairs(boxes) do
    for j, line in ipairs(links.attached(canvas, boxes, box)) do
      for k, other in ipairs({ line.cells[1], line.cells[#line.cells] }) do
        if other[1] == cell[1] and other[2] == cell[2] then
          return { i, j, k }
        end
      end
    end
  end
end

local function find_line(name)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local line = name and boxes[name[1]] and links.attached(canvas, boxes, boxes[name[1]])[name[2]]
  return line and (name[3] == 1 and line.cells[1] or line.cells[#line.cells])
end

-- Which boxes are joined, by their numbers. Making room must not change this.
local function joined_boxes()
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local result = { #boxes }
  for i, box in ipairs(boxes) do
    for _, line in ipairs(links.attached(canvas, boxes, box)) do
      for j, other in ipairs(boxes) do
        if other == line.to then
          result[#result + 1] = i .. "-" .. j
        end
      end
    end
  end
  return table.concat(result, " ")
end

-- Puts the texts back. Returns those for which there is no room.
local function write_labels(drawn, final)
  local left = {}
  for _, entry in ipairs(drawn) do
    local words = entry.link.words
    entry.words = { from = words.near, middle = words.middle, to = words.far }
    if next(entry.words) and not label.add(entry.cell, entry.cell, entry.words, entry.link.mode, true) then
      left[#left + 1] = entry
    end
  end
  local lost = {}
  for i, entry in ipairs(final and left or {}) do
    local names = {}
    for j = i + 1, #left do
      names[j] = name_line(left[j].cell)
    end
    local text, shape = M.snapshot(), joined_boxes()
    local done = label.add(entry.cell, entry.cell, entry.words, entry.link.mode, false)
    if done and joined_boxes() ~= shape then
      M.restore(text)
      done = false
    end
    if done then
      for j = i + 1, #left do
        left[j].cell = find_line(names[j]) or left[j].cell
      end
    else
      vim.list_extend(lost, vim.tbl_values(entry.words))
    end
  end
  return lost
end

-- Relations need room for their symbols. Draws those for which there was none, and
-- moves boxes for that. Removes them from `stuck` and adds them to `drawn`.
local function make_room_for(stuck, taken, drawn, row, col)
  for i = #stuck, 1, -1 do
    local link = stuck[i]
    if next(link.symbols) then
      local names = {}
      for j, entry in ipairs(drawn) do
        names[j] = name_line(entry.cell)
      end
      local cell = draw(link, row, col, function(old, new)
        for j, entry in ipairs(drawn) do
          entry.cell = find_line(names[j]) or entry.cell
        end
        -- What the lines know about their boxes.
        for _, other in ipairs(taken) do
          for _, name in ipairs({ { "box", "door", true }, { "to", "to_door", other.to_moves } }) do
            local box = other[name[1]]
            local moves = name[3]
            local index = box and index_of(old, find_box(old, box, moves and row or 0, moves and col or 0))
            local by = index and new[index].col0 - old[index].col0 or 0
            if by ~= 0 then
              local col1 = new[index].col1 - (moves and col or 0)
              other[name[1]] = vim.tbl_extend("force", box, { col0 = box.col0 + by, col1 = col1 })
              other[name[2]] = shift(other[name[2]], 0, by)
            end
          end
        end
      end)
      if cell then
        table.remove(stuck, i)
        drawn[#drawn + 1] = { link = link, cell = cell }
      end
    end
  end
end

---Draws the lines again after their boxes have moved.
---@param taken drawit.Link[]
---@param row integer how far the boxes have moved
---@param col integer
---@param final boolean whether other things may be moved to make room for text
---@return string? problem
---@return integer row how far the boxes were moved on to make room
---@return integer col
---@return integer stuck how many lines there is no way for
---@return integer[]? cell a cell on the first line that was drawn
function M.put(taken, row, col, final)
  local index, before
  if final and taken[1] then
    local boxes = jump.boxes(Canvas.new())
    before = not taken[1].point_moves and find_box(boxes, taken[1].box, row, col) or nil
    index = before and index_of(boxes, before)
  end
  local drawn, stuck = {}, {}
  for _, link in ipairs(taken) do
    local cell = not link.make_room and draw(link, row, col)
    if cell then
      drawn[#drawn + 1] = { link = link, cell = cell }
    else
      stuck[#stuck + 1] = link
    end
  end
  if final then
    make_room_for(stuck, taken, drawn, row, col)
  end
  -- A line that cannot follow stays where it was.
  local canvas = Canvas.new()
  for _, link in ipairs(stuck) do
    for _, cell in ipairs(link.cells) do
      if cell[3] ~= "" and canvas:get(cell[1], cell[2]) == " " then
        canvas:set(cell[1], cell[2], cell[3])
      end
    end
  end
  canvas:commit()

  local lost = write_labels(drawn, final)
  local after = index and jump.boxes(Canvas.new())[index] or before
  local down, right = 0, 0
  if after then
    down, right = after.row0 - before.row0, after.col0 - before.col0
  end

  local problem
  if #stuck > 0 then
    problem = #stuck == 1 and "a line stays behind, there is no way to where the box is now"
      or #stuck .. " lines stay behind, there is no way to where the box is now"
  elseif #lost > 0 then
    problem = "there is no room for this text on the lines: " .. table.concat(lost, ", ")
  end
  return problem, down, right, #stuck, drawn[1] and drawn[1].cell
end

return M
