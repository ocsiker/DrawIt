-- Telling lines from text, and erasing lines.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")

local M = {}

local heads = {
  [">"] = "right", ["▶"] = "right",
  ["<"] = "left", ["◀"] = "left",
  ["^"] = "up", ["▲"] = "up",
  ["v"] = "down", ["▼"] = "down",
}

local function neighbour(row, col, dir)
  return row + dirs[dir].row, col + dirs[dir].col
end

-- Whether a cell is an arrowhead at the end of a line that goes in `dir`.
local function is_head(canvas, row, col, dir)
  local char = canvas:get(row, col)
  if heads[char] ~= dir then
    return false
  end
  -- The letter in a word that happens to be below a line is not a head.
  return char ~= "v" or not (canvas:get(row, col - 1) .. canvas:get(row, col + 1)):find("%w")
end

-- The directions in which a cell is joined to another line or to an arrowhead.
local function connections(canvas, row, col)
  local arms = glyphs.arms(canvas:get(row, col))
  local found = {}
  for name, d in pairs(dirs) do
    if arms[d.index] > 0 then
      local r, c = neighbour(row, col, name)
      if glyphs.arms(canvas:get(r, c))[dirs[d.opposite].index] > 0 then
        found[name] = "line"
      elseif is_head(canvas, r, c, name) then
        found[name] = "head"
      end
    end
  end
  return found
end

-- The cell an arrowhead under (row, col) is attached to.
local function tail(canvas, row, col)
  local dir = heads[canvas:get(row, col)]
  if dir and is_head(canvas, row, col, dir) then
    local r, c = neighbour(row, col, dirs[dir].opposite)
    if glyphs.arms(canvas:get(r, c))[dirs[dir].index] > 0 then
      return r, c
    end
  end
end

local function is_ascii(char)
  return #char == 1
end

---Whether a cell is part of a drawing. Characters that are also used in text,
---such as "-", count only if their surroundings look like a line.
---@param canvas drawit.Canvas
function M.is_line(canvas, row, col)
  local char = canvas:get(row, col)
  local chars = config.options.chars
  if char == " " or char == "" then
    return false
  elseif char == "╱" or char == "╲" or char == "╳" or tail(canvas, row, col) then
    return true
  elseif not is_ascii(char) then
    local arms = glyphs.arms(char)
    return arms[1] + arms[2] + arms[3] + arms[4] > 0
  end

  if char == chars.down_right or char == chars.down_left or char == chars.diagonal_cross then
    for _, step in ipairs({ char ~= chars.down_left and 1 or false, char ~= chars.down_right and -1 or false }) do
      local stroke = step == 1 and chars.down_right or chars.down_left
      for _, sign in ipairs(step and { 1, -1 } or {}) do
        local other = canvas:get(row + sign, col + sign * step)
        if other == stroke or other == chars.diagonal_cross then
          return true
        end
      end
    end
    return false
  end

  local found = connections(canvas, row, col)
  if char ~= chars.horizontal then
    return next(found) ~= nil
  end
  -- "--flag" and "a-b" are text.
  local length = 1
  for _, step in ipairs({ -1, 1 }) do
    local c = col + step
    while canvas:get(row, c) == char do
      length = length + 1
      c = c + step
    end
    local last = canvas:get(row, c)
    if last == chars.cross or tail(canvas, row, c) then
      return true
    end
  end
  return length >= 3
end

-- Adds a cell to a set of cells. Returns false if it was there already.
local function add(set, row, col)
  local key = row .. ":" .. col
  if set[key] then
    return false
  end
  set[key] = { row, col }
  return true
end

-- Erases cells, then redraws junctions without the lines that are gone.
local function erase(canvas, cells, junctions)
  for _, cell in pairs(cells) do
    canvas:set(cell[1], cell[2], " ")
  end
  for _, cell in pairs(junctions or {}) do
    local row, col = cell[1], cell[2]
    local char = canvas:get(row, col)
    local own, arms = glyphs.arms(char), { 0, 0, 0, 0 }
    for name in pairs(connections(canvas, row, col)) do
      arms[dirs[name].index] = own[dirs[name].index]
    end
    if arms[1] + arms[2] + arms[3] + arms[4] == 0 then
      canvas:set(row, col, " ")
    else
      canvas:set(row, col, glyphs.render(arms, is_ascii(char) and "ascii" or "single"))
    end
  end
  canvas:commit()
end

-- Characters of sloped lines and ellipses, which have no arms to follow.
local function is_loose(char)
  local chars = config.options.chars
  return char == "╱"
    or char == "╲"
    or char == "╳"
    or char == "_"
    or char == chars.down_left
    or char == chars.down_right
    or char == chars.diagonal_cross
    or char == chars.ellipse
end

local function has_arms(canvas, row, col)
  local arms = glyphs.arms(canvas:get(row, col))
  return arms[1] + arms[2] + arms[3] + arms[4] > 0
end

-- The straight run a cell belongs to, or nil if the run is part of a figure
-- with corners or junctions.
local function loose_run(canvas, row, col)
  local cells = {}
  local stack = { { row, col } }
  while #stack > 0 do
    local r, c = unpack(table.remove(stack))
    if add(cells, r, c) then
      local arms = glyphs.arms(canvas:get(r, c))
      if arms[1] + arms[3] > 0 and arms[2] + arms[4] > 0 then
        return nil
      end
      for name, kind in pairs(connections(canvas, r, c)) do
        if kind == "line" then
          stack[#stack + 1] = { neighbour(r, c, name) }
        end
      end
    end
  end
  return cells
end

-- Collects a sloped line or an ellipse.
local function trace_loose(canvas, row, col)
  local cells = {}
  local stack = { { row, col } }
  while #stack > 0 do
    local r, c = unpack(table.remove(stack))
    if add(cells, r, c) then
      for dr = -1, 1 do
        for dc = -1, 1 do
          local nr, nc = r + dr, c + dc
          local char = canvas:get(nr, nc)
          if is_loose(char) then
            stack[#stack + 1] = { nr, nc }
          elseif has_arms(canvas, nr, nc) then
            for _, cell in pairs(loose_run(canvas, nr, nc) or {}) do
              stack[#stack + 1] = cell
            end
          elseif heads[char] and is_head(canvas, nr, nc, heads[char]) then
            add(cells, nr, nc)
          end
        end
      end
    end
  end
  return cells
end

-- Whether a straight run is a flat or steep part of a sloped line.
local function in_slope(canvas, cells)
  for _, cell in pairs(cells) do
    for _, dr in ipairs({ -1, 1 }) do
      for _, dc in ipairs({ -1, 1 }) do
        local char = canvas:get(cell[1] + dr, cell[2] + dc)
        if is_loose(char) and char ~= "_" and char ~= config.options.chars.ellipse then
          return true
        end
      end
    end
  end
  return false
end

-- What has to be drawn between two rows, at a column, to keep the lines that
-- cross from one to the other whole when the rows are moved apart.
local function bridge(canvas, row, col)
  local above, below = canvas:get(row, col), canvas:get(row + 1, col)
  local down, up = glyphs.arms(above)[3], glyphs.arms(below)[1]
  local weight, char = 0, above
  -- A line may also end at an arrowhead, a side or a word on the other side.
  -- "+" does not say whether it reaches there.
  local cross = config.options.chars.cross
  if down > 0 and (up > 0 or below ~= " " and above ~= cross and M.is_line(canvas, row, col)) then
    weight = down
  elseif up > 0 and above ~= " " and below ~= cross and M.is_line(canvas, row + 1, col) then
    weight, char = up, below
  else
    -- A sloped line reaches the next row one column further.
    local chars = config.options.chars
    local function sloped(y, x, stroke, unicode)
      local c = canvas:get(y, x)
      return c == stroke or c == unicode or c == chars.diagonal_cross or c == "╳"
    end
    local function drawn(y, x)
      return is_loose(canvas:get(y, x)) or has_arms(canvas, y, x)
    end
    for _, slope in ipairs({ { 1, chars.down_right, "╲" }, { -1, chars.down_left, "╱" } }) do
      local from = col - slope[1]
      if
        drawn(row, from)
        and drawn(row + 1, col)
        and (sloped(row, from, slope[2], slope[3]) or sloped(row + 1, col, slope[2], slope[3]))
      then
        weight, char = 1, sloped(row, from, slope[2], slope[3]) and canvas:get(row, from) or below
      end
    end
  end
  if weight > 0 then
    return glyphs.render({ weight, 0, weight, 0 }, is_ascii(char) and "ascii" or "single")
  end
end

---What continues the lines that go from a row to the next one, by column.
---@param canvas drawit.Canvas
---@param row integer
---@return table<integer, string>
function M.bridges(canvas, row)
  local found = {}
  if row >= 1 and row < vim.api.nvim_buf_line_count(0) then
    for col = 1, math.max(#canvas:row(row), #canvas:row(row + 1)) do
      found[col] = bridge(canvas, row, col)
    end
  end
  return found
end

---Inserts empty rows below a row and continues the lines that cross them.
---Pending changes to the canvas are written first.
---@param canvas drawit.Canvas
---@param row integer
---@param count integer
function M.insert_rows(canvas, row, count)
  local bridges = M.bridges(canvas, row)
  canvas:commit()
  canvas.rows = {}
  vim.api.nvim_buf_set_lines(0, row, row, false, vim.fn["repeat"]({ "" }, count))
  for col, char in pairs(bridges) do
    for r = row + 1, row + count do
      canvas:set(r, col, char)
    end
  end
end

---Inserts blanks before a column, continuing a line that crosses it.
---@param canvas drawit.Canvas
---@param row integer
---@param col integer
---@param count integer
function M.insert_cells(canvas, row, col, count)
  local cells = canvas:row(row)
  if col > #cells or count < 1 then
    return
  end
  local before, after = canvas:get(row, col - 1), canvas:get(row, col)
  local cross = config.options.chars.cross
  local right, left = glyphs.arms(before)[2], glyphs.arms(after)[4]
  local fill = " "
  if col > 1 then
    local weight, char = 0, before
    if right > 0 and (left > 0 or after ~= " " and before ~= cross and M.is_line(canvas, row, col - 1)) then
      weight = right
    elseif left > 0 and before ~= " " and after ~= cross and M.is_line(canvas, row, col) then
      weight, char = left, after
    end
    if weight > 0 then
      fill = glyphs.render({ 0, weight, 0, weight }, is_ascii(char) and "ascii" or "single")
    end
  end
  for _ = 1, count do
    table.insert(cells, col, fill)
  end
  canvas.dirty[row] = true
end

-- Whether a "+" has no line on the side away from `dir`, so that it is not just
-- the corner where a frame ends.
local function open_cross(canvas, row, col, dir)
  return not connections(canvas, row, col)[dirs[dir].opposite]
end

-- Whether the lines above and below a gap belong together.
local function belong(canvas, top, bottom, col)
  local up, down = canvas:get(top, col), canvas:get(bottom, col)
  local cross = config.options.chars.cross
  local from_above, from_below = glyphs.arms(up)[3] > 0, glyphs.arms(down)[1] > 0
  if from_above and from_below then
    return up ~= cross
      or down ~= cross
      or open_cross(canvas, top, col, "down") and open_cross(canvas, bottom, col, "up")
  elseif from_above then
    return heads[down] == "down" and (up ~= cross or open_cross(canvas, top, col, "down"))
  elseif from_below then
    return heads[up] == "up" and (down ~= cross or open_cross(canvas, bottom, col, "up"))
  end
  return false
end

---Closes gaps in vertical lines on the row of the cursor and the rows next to
---it.
---@return string? problem
function M.repair()
  local canvas = Canvas.new()
  local row, cursor_col = Canvas.cursor()
  local count = vim.api.nvim_buf_line_count(0)
  local width = 0
  for r = math.max(1, row - 20), math.min(count, row + 20) do
    width = math.max(width, #canvas:row(r))
  end
  local gaps = {}
  for col = 1, width do
    if canvas:get(row, col) == " " then
      local top, bottom = row, row
      while top > 1 and canvas:get(top, col) == " " do
        top = top - 1
      end
      while bottom < count and canvas:get(bottom, col) == " " do
        bottom = bottom + 1
      end
      local up, down = canvas:get(top, col), canvas:get(bottom, col)
      if belong(canvas, top, bottom, col) then
        local weight = math.max(glyphs.arms(up)[3], glyphs.arms(down)[1])
        local char = glyphs.arms(up)[3] > 0 and up or down
        gaps[#gaps + 1] = {
          col = col,
          top = top + 1,
          bottom = bottom - 1,
          char = glyphs.render({ weight, 0, weight, 0 }, is_ascii(char) and "ascii" or "single"),
        }
      end
    end
  end
  if #gaps == 0 then
    return "there is no gap in a line on this row"
  end
  for _, gap in ipairs(gaps) do
    for r = gap.top, gap.bottom do
      canvas:set(r, gap.col, gap.char)
    end
  end
  canvas:commit()
  Canvas.set_cursor(row, cursor_col)
end

---Erases the line under the cursor: up to its ends or the junctions with other
---lines, or with `whole`, everything that is joined to it.
---@param whole boolean
---@return string? problem
function M.erase(whole)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local cursor_row, cursor_col = row, col
  local tail_row, tail_col = tail(canvas, row, col)
  if tail_row then
    row, col = tail_row, tail_col
  end

  if is_loose(canvas:get(row, col)) then
    erase(canvas, trace_loose(canvas, row, col))
    Canvas.set_cursor(cursor_row, cursor_col)
    return
  elseif not has_arms(canvas, row, col) then
    return "there is no line under the cursor"
  end
  local run = loose_run(canvas, row, col)
  if run and in_slope(canvas, run) then
    erase(canvas, trace_loose(canvas, row, col))
    Canvas.set_cursor(cursor_row, cursor_col)
    return
  end
  if not whole and vim.tbl_count(connections(canvas, row, col)) > 2 then
    return "lines meet under the cursor, move onto one of them"
  end

  local cells, junctions = {}, {}
  local stack = { { row, col } }
  while #stack > 0 do
    local r, c = unpack(table.remove(stack))
    if add(cells, r, c) then
      for name, kind in pairs(connections(canvas, r, c)) do
        local nr, nc = neighbour(r, c, name)
        if kind == "head" then
          add(cells, nr, nc)
        elseif not whole and vim.tbl_count(connections(canvas, nr, nc)) > 2 then
          add(junctions, nr, nc)
        else
          stack[#stack + 1] = { nr, nc }
        end
      end
    end
  end
  erase(canvas, cells, junctions)
  Canvas.set_cursor(cursor_row, cursor_col)
end

---Erases the lines inside a region and keeps the text.
---@param r drawit.Region
function M.erase_region(r)
  local canvas = Canvas.new()
  local cells = {}
  for row = math.min(r.row0, r.row1), math.max(r.row0, r.row1) do
    for col = math.min(r.col0, r.col1), math.min(math.max(r.col0, r.col1), #canvas:row(row)) do
      if M.is_line(canvas, row, col) then
        add(cells, row, col)
      end
    end
  end
  erase(canvas, cells)
end

return M
