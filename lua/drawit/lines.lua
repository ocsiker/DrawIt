-- Telling lines from text, and erasing lines.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")

local M = {}

local heads = glyphs.heads

M.heads = heads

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
  if char ~= "v" then
    return true
  end
  for _, c in ipairs({ col - 1, col + 1 }) do
    local beside = canvas:get(row, c)
    local other_head = beside == "v" and glyphs.arms(canvas:get(row - 1, c))[dirs.down.index] > 0
    if beside:find("%w") and not other_head then
      return false
    end
  end
  return true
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

M.connections = connections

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

---Erases cells, then redraws junctions without the lines that are gone.
function M.erase_cells(canvas, cells, junctions)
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

-- Whether a cell is the arrowhead of a line and touches the next line with its tip.
local function touches(canvas, row, col, dir)
  if heads[canvas:get(row, col)] ~= dir or not tail(canvas, row, col) then
    return false
  end
  local r, c = neighbour(row, col, dir)
  return r >= 1 and c >= 1 and M.is_line(canvas, r, c)
end

-- What makes the line behind an arrowhead longer.
local function shaft(canvas, row, col)
  local r, c = tail(canvas, row, col)
  local dir = heads[canvas:get(row, col)]
  local weight = glyphs.arms(canvas:get(r, c))[dirs[dir].index]
  local arms = dirs[dir].row ~= 0 and { weight, 0, weight, 0 } or { 0, weight, 0, weight }
  return glyphs.render(arms, is_ascii(canvas:get(r, c)) and "ascii" or "single")
end

---What continues the lines that go from a row to the next one, by column.
---@param canvas drawit.Canvas
---@param row integer
---@return table<integer, string>
function M.bridges(canvas, row)
  local found = {}
  if row >= 1 and row < vim.api.nvim_buf_line_count(0) then
    for col = 1, math.max(#canvas:row(row), #canvas:row(row + 1)) do
      if touches(canvas, row, col, "down") then
        found[col] = shaft(canvas, row, col)
      elseif touches(canvas, row + 1, col, "up") then
        found[col] = shaft(canvas, row + 1, col)
      else
        found[col] = bridge(canvas, row, col)
      end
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
  -- Arrowheads stay at what they point to.
  local moved = {}
  for col, char in pairs(bridges) do
    if touches(canvas, row, col, "down") then
      moved[#moved + 1] = { row, row + count, col, canvas:get(row, col), char }
    elseif touches(canvas, row + 1, col, "up") then
      moved[#moved + 1] = { row + count + 1, row + 1, col, canvas:get(row + 1, col), char }
    end
  end
  -- So do both parts of the symbol of a relation: the lower one goes to the first
  -- new row, and the line takes its place.
  local split = {}
  for col, char in pairs(bridges) do
    if canvas:is_second(row + 1, col) and canvas:real(row, col) ~= canvas:get(row, col) then
      split[#split + 1] = { col = col, symbol = canvas:real(row + 1, col), plain = char }
    end
  end
  canvas:commit()
  canvas.rows = {}
  vim.api.nvim_buf_set_lines(0, row, row, false, vim.fn["repeat"]({ "" }, count))
  for col, char in pairs(bridges) do
    for r = row + 1, row + count do
      canvas:set(r, col, char)
    end
  end
  for _, head in ipairs(moved) do
    canvas:set(head[1], head[3], head[5])
    canvas:set(head[2], head[3], head[4])
  end
  for _, cell in ipairs(split) do
    canvas:set(row + 1, cell.col, cell.symbol)
    canvas:set(row + count + 1, cell.col, cell.plain)
  end
end

---What to insert before a column: a blank, or a part of the line that crosses it.
---@param canvas drawit.Canvas
---@param row integer
---@param col integer
---@return string
function M.blank_at(canvas, row, col)
  if col <= 1 then
    return " "
  end
  local before, after = canvas:get(row, col - 1), canvas:get(row, col)
  local cross = config.options.chars.cross
  local right, left = glyphs.arms(before)[2], glyphs.arms(after)[4]
  local weight, char = 0, before
  if right > 0 and (left > 0 or after ~= " " and before ~= cross and M.is_line(canvas, row, col - 1)) then
    weight = right
  elseif left > 0 and before ~= " " and after ~= cross and M.is_line(canvas, row, col) then
    weight, char = left, after
  end
  if weight == 0 then
    return " "
  end
  return glyphs.render({ 0, weight, 0, weight }, is_ascii(char) and "ascii" or "single")
end

-- Where to insert instead of at a column, so that the symbol of a relation stays
-- whole and beside its box.
local function beside_symbol(canvas, row, col)
  local function is_side(c)
    local found = connections(canvas, row, c)
    return found.up ~= nil and found.down ~= nil
  end
  for first = math.max(col - 3, 1), col + 1 do
    if canvas:is_second(row, first + 1) and canvas:real(row, first) ~= canvas:get(row, first) then
      local a, b = canvas:real(row, first), canvas:real(row, first + 1)
      local box_left, box_right = a == ">" or b == "o", a == "o" or b == "<"
      if not box_left and not box_right then
        box_left = is_side(first - 2)
        box_right = not box_left and is_side(first + 3)
      end
      if box_left and col >= first - 1 and col <= first + 1 then
        return first + 2
      elseif box_right and col > first and col <= first + 3 then
        return first
      elseif col == first + 1 then
        return first + 2
      end
    end
  end
  return col
end

---Where to insert blanks so that no arrowhead is separated from what it points to
---and no symbol from its box, and what to insert.
---@param canvas drawit.Canvas
---@param row integer
---@param col integer
---@return integer col, string fill
function M.seam(canvas, row, col)
  if col > 1 and touches(canvas, row, col, "left") then
    return col + 1, shaft(canvas, row, col)
  elseif col > 1 and touches(canvas, row, col - 1, "right") then
    return col - 1, shaft(canvas, row, col - 1)
  end
  col = beside_symbol(canvas, row, col)
  -- The mark of a condition stays whole.
  while canvas:is_condition(row, col - 1) and canvas:is_condition(row, col) do
    col = col + 1
  end
  return col, M.blank_at(canvas, row, col)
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
  local fill
  col, fill = M.seam(canvas, row, col)
  for _ = 1, count do
    table.insert(cells, col, fill)
  end
  canvas.dirty[row] = true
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
    M.erase_cells(canvas, trace_loose(canvas, row, col))
    Canvas.set_cursor(cursor_row, cursor_col)
    return
  elseif not has_arms(canvas, row, col) then
    return "there is no line under the cursor"
  end
  local run = loose_run(canvas, row, col)
  if run and in_slope(canvas, run) then
    M.erase_cells(canvas, trace_loose(canvas, row, col))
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
  M.erase_cells(canvas, cells, junctions)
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
  M.erase_cells(canvas, cells)
end

return M
