-- Sloped lines that lead to a frame: they are taken off the drawing when it is
-- moved, and drawn again to where it is put down.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local draw = require("drawit.draw")
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local links = require("drawit.links")
local shapes = require("drawit.shapes")

local dirs = draw.dirs
local M = {}

-- What makes a way worse: another place at a box than before, and crossing a line.
local OTHER_PLACE, CROSSING = 6, 4
-- For cells along a side of a box.
local BESIDE = 4
-- For a level or upright line that ends beyond a corner, where it misses the box.
local MISSED = 15
-- For a new line: cells that are not strokes, distance from the middle of a side,
-- corners, and cells next to something else.
local FLAT, OFF_CENTER, CORNER, CLOSE = 1, 0.5, 6, 3

---@class drawit.Frame
---@field box { row0: integer, col0: integer, row1: integer, col1: integer }
---@field members? table<string, boolean> its cells, if it is not a rectangle

---@class drawit.Slope a straight sloped line from a frame that is moved
---@field frame drawit.Frame
---@field near integer[] the cell next to the frame
---@field far integer[] the other end, or the next bend
---@field to? table the box there
---@field to_moves boolean whether that one is moved too
---@field cells table[] what is erased, with the characters
---@field chars { far?: string } the character that is kept at a bend
---@field heads { near?: string, far?: string } arrowheads
---@field stroke? string what it looks like if there is room for only one character
---@field mode drawit.Mode
---@field level? string the horizontal character of a flat slope
---@field is_new? boolean whether it can start and end anywhere at its two boxes

function M.key(row, col)
  return row .. ":" .. col
end

local function has(frame, row, col)
  if frame.members then
    return frame.members[M.key(row, col)] == true
  end
  return links.inside(frame.box, row, col)
end

-- "down_right", "down_left", "both", or nil if the cell is not on a slope.
local function slope_of(char)
  local chars = config.options.chars
  if char == chars.down_right or char == "╲" then
    return "down_right"
  elseif char == chars.down_left or char == "╱" then
    return "down_left"
  elseif char == chars.diagonal_cross or char == "╳" then
    return "both"
  end
end

-- "level", "upright", "both", or nil if the cell is not on a straight line.
local function straight_of(char)
  if char == "_" then
    return "level"
  end
  local arms = glyphs.arms(char)
  local upright, level = arms[1] + arms[3] > 0, arms[2] + arms[4] > 0
  return upright and level and "both" or upright and "upright" or level and "level" or nil
end

local function is_word(canvas, row, col)
  return canvas:get(row, col):find("[%w\128-\255]") ~= nil and not straight_of(canvas:get(row, col))
end

local function is_near_word(canvas, row, col)
  for c = col - 2, col + 2 do
    if is_word(canvas, row, c) then
      return true
    end
  end
  return false
end

local function is_head(canvas, row, col)
  return lines.heads[canvas:get(row, col)] ~= nil and not is_word(canvas, row, col - 1) and not is_word(canvas, row, col + 1)
end

-- sides ----------------------------------------------------------------------

---Puts a side back where a slope starts in it, as in "--\--", so that the frame
---is whole again. Older versions drew slopes like that.
---@param canvas drawit.Canvas
---@return integer[][] cells
function M.close_sides(canvas)
  local closed = {}
  for row = 1, vim.api.nvim_buf_line_count(0) do
    for col = 1, #canvas:row(row) do
      local slope = slope_of(canvas:get(row, col))
      if slope then
        local arms, count, like = { 0, 0, 0, 0 }, 0, nil
        for _, d in pairs(dirs) do
          local char = canvas:get(row + d.row, col + d.col)
          local weight = glyphs.arms(char)[dirs[d.opposite].index]
          if weight > 0 and lines.is_line(canvas, row + d.row, col + d.col) then
            arms[d.index], count, like = weight, count + 1, char
          end
        end
        local side = arms[1] > 0 and arms[3] > 0 or arms[2] > 0 and arms[4] > 0
        local corner = count == 2 and not side
        -- A slope that goes on, away from the two sides. Others are round corners.
        local goes_on = false
        for _, step in ipairs({ { 1, 1, "down_right" }, { -1, -1, "down_right" }, { 1, -1, "down_left" }, { -1, 1, "down_left" } }) do
          local next_slope = slope_of(canvas:get(row + step[1], col + step[2]))
          local outward = arms[step[1] == 1 and 3 or 1] == 0 and arms[step[2] == 1 and 2 or 4] == 0
          if (slope == step[3] or slope == "both") and (next_slope == step[3] or next_slope == "both") then
            goes_on = goes_on or side or outward
          end
        end
        if goes_on and (side or corner) then
          closed[#closed + 1] = { row, col, glyphs.render(arms, #like == 1 and "ascii" or "single") }
        end
      end
    end
  end
  for _, cell in ipairs(closed) do
    canvas:set(cell[1], cell[2], cell[3])
  end
  return closed
end

-- finding --------------------------------------------------------------------

-- How a cell touches a frame: "side" if it is beside it, "corner" if it is diagonal
-- to it, "stroke" if it is part of a slope that points at it, or nil.
local function touch(canvas, row, col, is_frame)
  local slope = slope_of(canvas:get(row, col))
  local corner = false
  for _, step in ipairs({ { 1, 1, "down_right" }, { -1, -1, "down_right" }, { 1, -1, "down_left" }, { -1, 1, "down_left" } }) do
    if is_frame(row + step[1], col + step[2]) then
      if slope == step[3] or slope == "both" then
        return "stroke"
      end
      corner = true
    end
  end
  for _, d in pairs(dirs) do
    if is_frame(row + d.row, col + d.col) then
      return "side"
    end
  end
  return corner and "corner" or nil
end

-- Whether a straight line or an arrowhead in a cell points at the frame beside it.
local function is_joined(canvas, row, col, is_frame)
  local char = canvas:get(row, col)
  local arms = glyphs.arms(char)
  for _, d in pairs(dirs) do
    if (arms[d.index] > 0 or lines.heads[char]) and is_frame(row + d.row, col + d.col) then
      return true
    end
  end
  return false
end

-- The cells of the line between two cells, if it is there. Straight lines that
-- cross it are marked.
local function read(canvas, from, to, is_side)
  local cells = shapes.slope(from[1], from[2], to[1], to[2], "ascii")
  local direction = (to[1] - from[1]) * (to[2] - from[2]) > 0 and "down_right" or "down_left"
  local diagonal = config.options.chars[direction]
  -- A level or upright line has only one kind of character, and maybe arrowheads.
  local along = #cells > 1 and (from[1] == to[1] and "level" or from[2] == to[2] and "upright") or nil
  local result, strokes, crossed, single = {}, 0, false, false
  for i, cell in ipairs(cells) do
    local row, col = cell[1], cell[2]
    local char = canvas:get(row, col)
    local slope, straight = slope_of(char), straight_of(char)
    local is_end = i == 1 or i == #cells
    if is_side(row, col) then
      return nil
    end
    local own
    if is_end then
      own = is_head(canvas, row, col)
      if along then
        own = own and (dirs[lines.heads[char]].row == 0) == (along == "level") or straight == along
      else
        own = own or slope or straight and straight ~= "both"
      end
      -- "|" and "-" between words are text.
      single = single or straight and not lines.is_line(canvas, row, col) and is_near_word(canvas, row, col)
    elseif cell[3] == diagonal then
      own = slope == direction or slope == "both"
    else
      own = straight == straight_of(cell[3])
    end
    if not own then
      if is_end or crossed or not (slope or straight) then
        return nil
      end
    end
    crossed = not own
    strokes = strokes + (own and slope and 1 or 0)
    result[i] = { row, col, char, crossed = crossed or slope == "both" and not is_end or nil }
  end
  if strokes == 0 and (single or not along and #cells > 1) then
    return nil
  end
  return result, strokes
end

-- The longest line that starts in a cell.
local function trace(canvas, row, col, is_side, only_sloped)
  local best
  -- It cannot go on beyond an empty row.
  local first, last = row, row
  while first > 1 and vim.fn.getline(first - 1):find("%S") do
    first = first - 1
  end
  while vim.fn.getline(last + 1):find("%S") do
    last = last + 1
  end
  -- Whether there is anything beside the cell on the way to another one.
  local function leads_to(r, c)
    local down, right = r > row and 1 or r < row and -1 or 0, c > col and 1 or c < col and -1 or 0
    local steep = math.abs(r - row) > math.abs(c - col)
    return canvas:get(row + down, col + right) ~= " "
      or canvas:get(steep and row + down or row, steep and col or col + right) ~= " "
  end
  for r = first, last do
    for c = 1, #canvas:row(r) do
      local char = canvas:get(r, c)
      if char ~= " " and (slope_of(char) or straight_of(char) or lines.heads[char]) and leads_to(r, c) then
        local cells, strokes = read(canvas, { row, col }, { r, c }, is_side)
        if cells and (strokes > 0 or not only_sloped) and (not best or #cells > #best) then
          best = cells
        end
      end
    end
  end
  if best and #best == 1 then
    -- "/" can also be text.
    if not slope_of(best[1][3]) or is_near_word(canvas, row, col) then
      return nil
    end
  end
  if best and (best[1][1] ~= row or best[1][2] ~= col) then
    local reversed = {}
    for i = #best, 1, -1 do
      reversed[#reversed + 1] = best[i]
    end
    return reversed
  end
  return best
end

-- Whether a line goes on from one of its ends, other than to a box.
local function goes_on(canvas, cells, cell, is_side)
  local on_path = {}
  for _, other in ipairs(cells) do
    on_path[M.key(other[1], other[2])] = true
  end
  for dr = -1, 1 do
    for dc = -1, 1 do
      local row, col = cell[1] + dr, cell[2] + dc
      if not on_path[M.key(row, col)] and not is_side(row, col) and lines.is_line(canvas, row, col) then
        return true
      end
    end
  end
  return false
end

---@return drawit.Slope
local function describe(canvas, boxes, frame, cells)
  local near, far = cells[1], cells[#cells]
  local own = {}
  local down_right = (far[1] - near[1]) * (far[2] - near[2]) > 0
  local mode, level, stroke = "ascii", nil, nil
  for _, cell in ipairs(cells) do
    local char = cell[3]
    if not cell.crossed and #char > 1 and not lines.heads[char] then
      mode = straight_of(char) and math.max(unpack(glyphs.arms(char))) == 2 and "double" or mode == "double" and mode or "single"
    end
    level = level or char == "_" and char or nil
    stroke = stroke or not cell.crossed and slope_of(char) and slope_of(char) ~= "both" and char or nil
    if slope_of(char) == "both" and cell ~= near and cell ~= far then
      -- The other one of two slopes stays.
      cell.left = glyphs.diagonal(down_right and "down_left" or "down_right", #char == 1 and "ascii" or "single")
      own[#own + 1] = cell
    elseif not cell.crossed then
      own[#own + 1] = cell
    end
  end

  local to
  for dr = -1, 1 do
    for dc = -1, 1 do
      local box = links.on_side(boxes, far[1] + dr, far[2] + dc)
      if box and not vim.deep_equal(box, frame.box) then
        to = to or box
      end
    end
  end
  -- At a bend, the character belongs to the next part of the line too.
  local bends = goes_on(canvas, cells, far, function(row, col)
    return has(frame, row, col) or links.on_side(boxes, row, col) ~= nil
  end)
  return {
    frame = frame,
    near = { near[1], near[2] },
    far = { far[1], far[2] },
    to = to,
    to_moves = false,
    cells = own,
    stroke = stroke,
    chars = { far = bends and #cells > 1 and far[3] or nil },
    heads = {
      near = #cells > 1 and lines.heads[near[3]] and near[3] or nil,
      far = #cells > 1 and lines.heads[far[3]] and far[3] or nil,
    },
    mode = mode,
    level = level,
  }
end

---Takes the slopes off that lead from frames to somewhere else.
---@param canvas drawit.Canvas
---@param frames drawit.Frame[]
---@param opts? { region?: table, straight?: boolean } the selection if one is moved: what is
---  in it moves along anyway. With `straight`, also takes level and upright lines.
---@return drawit.Slope[]
function M.take(canvas, frames, opts)
  opts = opts or {}
  local region = opts.region
  local boxes = jump.boxes(canvas)
  local taken, seen = {}, {}
  local function is_side(row, col)
    if links.on_side(boxes, row, col) then
      return true
    end
    for _, frame in ipairs(frames) do
      if has(frame, row, col) then
        return true
      end
    end
    return false
  end

  for _, frame in ipairs(frames) do
    local box = frame.box
    local function is_frame(row, col)
      return has(frame, row, col)
    end
    for row = math.max(1, box.row0 - 1), box.row1 + 1 do
      for col = math.max(1, box.col0 - 1), box.col1 + 1 do
        local char = canvas:get(row, col)
        local candidate = char ~= " " and not seen[M.key(row, col)] and not is_side(row, col)
        if candidate and (slope_of(char) or straight_of(char) or lines.heads[char]) then
          local how = touch(canvas, row, col, is_frame)
          -- Straight lines that point at a side are taken off by reroute.lua, but not
          -- "--" between two sides, which could be text elsewhere.
          local is_other = lines.is_line(canvas, row, col) and is_joined(canvas, row, col, is_frame)
          local cells = how and trace(canvas, row, col, is_side, not opts.straight and is_other)
          if cells and how ~= "stroke" and goes_on(canvas, cells, cells[1], is_side) then
            -- It only passes by.
            cells = nil
          end
          local slope = cells and describe(canvas, boxes, frame, cells)
          local near, far = unpack(cells and { cells[1], cells[#cells] } or {})
          if cells and not opts.straight and #cells > 1 and (near[1] == far[1] or near[2] == far[2]) and not slope.to then
            cells = nil
          end
          local inside = cells ~= nil and region ~= nil
          for _, cell in ipairs(inside and cells or {}) do
            inside = inside and links.inside(region, cell[1], cell[2])
          end
          if cells and not inside then
            for _, other in ipairs(frames) do
              slope.to_moves = slope.to_moves or other ~= frame and slope.to ~= nil and vim.deep_equal(other.box, slope.to)
            end
            for _, cell in ipairs(cells) do
              seen[M.key(cell[1], cell[2])] = true
            end
            taken[#taken + 1] = slope
          end
        end
      end
    end
  end

  for _, slope in ipairs(taken) do
    for _, cell in ipairs(slope.cells) do
      canvas:set(cell[1], cell[2], cell.left or " ")
    end
  end
  return taken
end

-- drawing --------------------------------------------------------------------

-- Where a line can end at a box: where it did before, at the corners and in the
-- middle of the sides.
local function places(box, before)
  local middle_row, middle_col = math.floor((box.row0 + box.row1) / 2), math.floor((box.col0 + box.col1) / 2)
  return {
    before,
    { box.row1 + 1, middle_col, cost = OTHER_PLACE },
    { box.row0 - 1, middle_col, cost = OTHER_PLACE },
    { middle_row, box.col1 + 1, cost = OTHER_PLACE },
    { middle_row, box.col0 - 1, cost = OTHER_PLACE },
    { box.row1 + 1, box.col1 + 1, cost = OTHER_PLACE },
    { box.row1 + 1, box.col0 - 1, cost = OTHER_PLACE },
    { box.row0 - 1, box.col1 + 1, cost = OTHER_PLACE },
    { box.row0 - 1, box.col0 - 1, cost = OTHER_PLACE },
  }
end

-- The cells beside the sides of a box that face another one.
local function facing(box, other)
  local middle_row, middle_col = (box.row0 + box.row1) / 2, (box.col0 + box.col1) / 2
  local cells = {}
  local row = other.row0 > box.row1 and box.row1 + 1 or other.row1 < box.row0 and box.row0 - 1 or nil
  local col = other.col0 > box.col1 and box.col1 + 1 or other.col1 < box.col0 and box.col0 - 1 or nil
  -- No room: these cells are beside the other box, not between the two.
  row = row and (row < other.row0 or row > other.row1) and row or nil
  col = col and (col < other.col0 or col > other.col1) and col or nil
  if row then
    for c = box.col0 - 1, box.col1 + 1 do
      local corner = c < box.col0 or c > box.col1
      cells[#cells + 1] = { row, c, cost = OFF_CENTER * math.abs(c - middle_col) + (corner and CORNER or 0) }
    end
  end
  if col then
    for r = box.row0, box.row1 do
      local corner = r == box.row0 or r == box.row1
      cells[#cells + 1] = { r, col, cost = OFF_CENTER * math.abs(r - middle_row) + (corner and CORNER or 0) }
    end
  end
  return cells
end

local function shifted(box, row, col)
  return { row0 = box.row0 + row, col0 = box.col0 + col, row1 = box.row1 + row, col1 = box.col1 + col }
end

-- Whether a cell next to a box is diagonal to its corner.
local function is_corner(box, cell)
  return (cell[1] < box.row0 or cell[1] > box.row1) and (cell[2] < box.col0 or cell[2] > box.col1)
end

-- An arrowhead like `char` at the end of a line. It points at the box if it is
-- beside one, and else in the direction of the line.
local function head_for(char, from, to, box)
  local rows, cols = to[1] - from[1], to[2] - from[2]
  local dir
  if box and to[2] >= box.col0 and to[2] <= box.col1 then
    dir = to[1] < box.row0 and "down" or "up"
  elseif box and to[1] >= box.row0 and to[1] <= box.row1 then
    dir = to[2] < box.col0 and "right" or "left"
  end
  dir = dir or math.abs(cols) > math.abs(rows) and (cols > 0 and "right" or "left") or rows > 0 and "down" or rows < 0 and "up"
  for other, other_dir in pairs(lines.heads) do
    if other_dir == dir and (#other == 1) == (#char == 1) then
      return other
    end
  end
  return char
end

-- Draws a slope to where its frame is now. Returns false if there is no way.
local function put(canvas, boxes, slope, row, col)
  local frame = slope.frame
  local now = shifted(frame.box, row, col)
  local function is_wall(r, c)
    if has(frame, r - row, c - col) then
      return true
    end
    for _, box in ipairs(boxes) do
      if links.is_side(box, r, c) then
        return true
      elseif links.inside(box, r, c) then
        -- A box around both ends is no obstacle.
        local around = links.inside(box, now.row0, now.col0) and links.inside(box, now.row1, now.col1)
        if not around then
          return true
        end
      end
    end
    return false
  end
  local target = slope.to and shifted(slope.to, slope.to_moves and row or 0, slope.to_moves and col or 0)
  local function is_beside(box, r, c)
    return r >= box.row0 - 1 and r <= box.row1 + 1 and c >= box.col0 - 1 and c <= box.col1 + 1
  end
  local function cost_of(cells)
    local cost, crossed = #cells, false
    for i, cell in ipairs(cells) do
      local r, c = cell[1], cell[2]
      local is_end = i == 1 or i == #cells
      -- What is left at a bend may be the end of another line.
      local kept = slope.chars.far and r == slope.far[1] and c == slope.far[2]
      if r < 1 or c < 1 or is_wall(r, c) then
        return nil
      elseif canvas:get(r, c) == " " or kept then
        crossed = false
      elseif is_end or crossed or not lines.is_line(canvas, r, c) or lines.heads[canvas:get(r, c)] then
        return nil
      else
        crossed, cost = true, cost + CROSSING
      end
      if not is_end and (not frame.members and is_beside(now, r, c) or target and is_beside(target, r, c)) then
        cost = cost + BESIDE
      end
    end
    return cost
  end

  local starts, ends
  if slope.is_new then
    starts, ends = facing(now, target), facing(target, now)
  else
    local to_row, to_col = slope.to_moves and row or 0, slope.to_moves and col or 0
    local before = { slope.near[1] + row, slope.near[2] + col, cost = 0 }
    local far = { slope.far[1] + to_row, slope.far[2] + to_col, cost = 0 }
    starts = frame.members and { before } or places(now, before)
    ends = target and not slope.chars.far and places(target, far) or { far }
  end
  local best, from, to
  for _, a in ipairs(starts) do
    for _, b in ipairs(ends) do
      local cells = shapes.slope(a[1], a[2], b[1], b[2], slope.mode, not slope.heads.far and not slope.heads.near and slope.level or nil)
      if #cells > 1 and math.abs(a[1] - b[1]) == math.abs(a[2] - b[2]) then
        cells[1][3] = cells[2][3]
      end
      local cost = cost_of(cells)
      cost = cost and cost + a.cost + b.cost
      if cost and #cells > 1 and (a[1] == b[1] or a[2] == b[2]) then
        local missed = (not frame.members and is_corner(now, a) and 1 or 0) + (target and is_corner(target, b) and 1 or 0)
        cost = cost + missed * MISSED
        if slope.is_new and missed > 0 then
          cost = nil
        end
      end
      if cost and slope.is_new then
        local rows, cols = math.abs(a[1] - b[1]), math.abs(a[2] - b[2])
        cost = cost + FLAT * math.abs(rows - cols)
        for _, cell in ipairs(cells) do
          for _, step in ipairs({ -1, 1 }) do
            local r, c = cell[1], cell[2] + step
            if canvas:get(r, c) ~= " " and not is_wall(r, c) then
              cost = cost + CLOSE
            end
          end
        end
        if #cells == 1 then
          cost = nil
        end
      end
      if cost and (not best or cost < best.cost) then
        best, from, to = { cells = cells, cost = cost }, a, b
      end
    end
  end
  if not best then
    return false
  end

  for _, cell in ipairs(best.cells) do
    local r, c, char = cell[1], cell[2], cell[3]
    if r == to[1] and c == to[2] then
      char = slope.heads.far and head_for(slope.heads.far, from, to, target) or slope.chars.far or char
    end
    if r == from[1] and c == from[2] then
      char = slope.heads.near and head_for(slope.heads.near, to, from, not frame.members and now or nil) or char
    end
    if #best.cells == 1 and not slope.heads.far and not slope.heads.near then
      char = slope.chars.far or slope.stroke or char
    end
    local old = canvas:get(r, c)
    if old == " " or r == to[1] and c == to[2] then
      canvas:set(r, c, char)
    elseif slope_of(old) and slope_of(char) then
      canvas:set(r, c, glyphs.cross_diagonal(old, slope_of(char), slope.mode))
    end
  end
  return true
end

---Draws a sloped line from one box to another where it is closest to a diagonal.
---@param canvas drawit.Canvas
---@param boxes table[] all boxes
---@param from table
---@param to table
---@param mode drawit.Mode
---@param arrow boolean
---@return boolean drawn false if there is no way
function M.connect(canvas, boxes, from, to, mode, arrow)
  local slope = {
    frame = { box = from },
    to = to,
    chars = {},
    heads = { far = arrow and ">" or nil },
    mode = mode,
    is_new = true,
  }
  return put(canvas, boxes, slope, 0, 0)
end

---Draws the slopes again after their frames have moved.
---@param taken drawit.Slope[]
---@param row integer how far the frames have moved
---@param col integer
---@return string? problem
function M.put(taken, row, col)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local stuck = {}
  for _, slope in ipairs(taken) do
    if not put(canvas, boxes, slope, row, col) then
      stuck[#stuck + 1] = slope
    end
  end
  -- A line that cannot follow stays where it was.
  for _, slope in ipairs(stuck) do
    for _, cell in ipairs(slope.cells) do
      if canvas:get(cell[1], cell[2]) == " " then
        canvas:set(cell[1], cell[2], cell[3])
      end
    end
  end
  canvas:commit()
  if #stuck > 0 then
    return #stuck == 1 and "a sloped line stays behind, there is no room" or #stuck .. " sloped lines stay behind"
  end
end

return M
