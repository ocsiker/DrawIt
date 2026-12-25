-- Repairing drawings: sides pushed out of place by editing, gaps, and stray
-- characters.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local lines = require("drawit.lines")
local widen = require("drawit.widen")

local api = vim.api
local M = {}

-- Gaps in lines are closed up to these sizes.
local MAX_ROWS, MAX_COLS = 10, 4

local function arm(canvas, row, col, dir)
  return glyphs.arms(canvas:get(row, col))[dirs[dir].index]
end

local function is_vertical(canvas, row, col)
  return arm(canvas, row, col, "up") > 0 or arm(canvas, row, col, "down") > 0
end

local function vertical_glyph(like, weight)
  return glyphs.render({ weight, 0, weight, 0 }, #like == 1 and "ascii" or "single")
end

-- Moves what is at `from` on a row to the column `to`, together with all that
-- follows it, by adding or removing blanks in front of it. Returns how many
-- cells it still is too far to the right, because there is text in the way.
local function align(canvas, row, from, to)
  if from <= to then
    lines.insert_cells(canvas, row, from, to - from)
    return 0
  end
  local cells = canvas:row(row)
  local first = from
  while first > 1 and cells[first - 1] == " " do
    first = first - 1
  end
  -- Leave one blank after text.
  if first > 1 and not is_vertical(canvas, row, first - 1) then
    first = first + 1
  end
  local remove = math.min(from - to, math.max(0, from - first))
  for _ = 1, remove do
    table.remove(cells, from - remove)
  end
  canvas.dirty[row] = true
  return from - to - remove
end

-- editing --------------------------------------------------------------------

local function snapshot_canvas(text)
  local canvas = Canvas.new()
  for row, line in ipairs(text) do
    canvas.rows[row] = Canvas.parse(line)
  end
  return canvas
end

-- Whether a line that crosses a row goes through a cell.
local function crosses(canvas, row, col)
  local found = lines.connections(canvas, row, col)
  return found.up ~= nil or found.down ~= nil
end

local function verticals(canvas, row)
  local cols = {}
  for col = 1, #canvas:row(row) do
    if is_vertical(canvas, row, col) then
      cols[#cols + 1] = col
    end
  end
  return cols
end

-- The first line crossing a row that is not in the column where it was before
-- the row was edited. Returns both columns.
local function pushed(old, new, row)
  local before, after = verticals(old, row), verticals(new, row)
  if #before == #after then
    for i, col in ipairs(before) do
      if col ~= after[i] and crosses(old, row, col) then
        return col, after[i]
      end
    end
    return nil
  end

  -- A side was removed, or something like a side was typed. Go by the text that
  -- follows the edit.
  local a, b = old:row(row), new:row(row)
  local prefix, suffix = 0, 0
  while prefix < math.min(#a, #b) and a[prefix + 1] == b[prefix + 1] do
    prefix = prefix + 1
  end
  while suffix < math.min(#a, #b) - prefix and a[#a - suffix] == b[#b - suffix] do
    suffix = suffix + 1
  end
  for col = #a - suffix + 1, #a do
    if crosses(old, row, col) and #a ~= #b then
      return col, col + #b - #a
    end
  end
end

-- Commands such as `C` and `d$` in a frame also remove its side and what is to
-- the right of it. Puts that back.
local function restore_end(old, new, row)
  local before, after = old:row(row), new:row(row)
  local prefix = 0
  while prefix < #after and before[prefix + 1] == after[prefix + 1] do
    prefix = prefix + 1
  end
  local inside, side = false, nil
  for _, col in ipairs(verticals(old, row)) do
    if crosses(old, row, col) then
      if col <= prefix then
        inside = true
      else
        side = side or col
      end
    end
  end
  -- If the edit starts at the side itself, it was meant to go.
  if not inside or not side or side == prefix + 1 then
    return
  end
  for col = prefix + 1, #after do
    if is_vertical(new, row, col) then
      return
    end
  end
  while after[#after] == " " and #after >= side do
    table.remove(after)
  end
  while #after < side - 1 do
    after[#after + 1] = " "
  end
  if #after >= side then
    after[#after + 1] = " "
  end
  for col = side, #before do
    after[#after + 1] = before[col]
  end
  new.dirty[row] = true
end

---Puts lines that cross the edited rows back in their columns. If the text needs
---more room, the drawing gets wider.
---@param text string[] the buffer before the edit
function M.after_edit(text)
  if #text ~= api.nvim_buf_line_count(0) then
    return
  end
  local old, new = snapshot_canvas(text), Canvas.new()
  local edited = {}
  for row, line in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    if line ~= text[row] then
      edited[#edited + 1] = row
      restore_end(old, new, row)
    end
  end

  -- Every pass puts one side of each row in place, or makes room for it.
  for _ = 1, 100 do
    -- Rows next to each other are in the same box. Others have their turn in the
    -- next pass.
    local col, most, late, moved = nil, 0, {}, false
    for _, row in ipairs(edited) do
      local from, to = pushed(old, new, row)
      if from then
        local excess = align(new, row, to, from)
        moved = true
        if excess > 0 and (not col or from == col and late[row - 1]) then
          col, late[row], most = from, excess, math.max(most, excess)
        end
      end
    end
    if col then
      local rows = vim.tbl_keys(late)
      local row0, row1 = math.min(unpack(rows)), math.max(unpack(rows))
      local places = widen.places(old, row0, row1, col)
      widen.insert(new, places, most, late)
      -- `old` says where the sides have to be, so it gets wider too.
      widen.insert(old, places, most)
    elseif not moved then
      break
    end
  end

  if next(new.dirty) then
    local row, column = Canvas.cursor()
    pcall(vim.cmd.undojoin)
    new:commit()
    Canvas.set_cursor(row, column)
  end
end

-- whole drawings -------------------------------------------------------------

-- The rows of the drawing at a row. A few empty rows do not end it.
local function region(canvas, row)
  local count = api.nvim_buf_line_count(0)
  local function has_line(r)
    for col = 1, #canvas:row(r) do
      if glyphs.arms(canvas:get(r, col))[1] > 0 or lines.is_line(canvas, r, col) then
        return true
      end
    end
    return false
  end
  local ends = {}
  for _, step in ipairs({ -1, 1 }) do
    local last, r = row, row
    while r >= 1 and r <= count and math.abs(r - last) <= 3 do
      if has_line(r) or #canvas:row(r) > 0 and math.abs(r - last) <= 1 then
        last = r
      end
      r = r + step
    end
    ends[#ends + 1] = last
  end
  return ends[1], ends[2]
end

-- Whether a "+" has no line on the side away from `dir`, so that it is not just
-- the corner where a frame ends.
local function open_cross(canvas, row, col, dir)
  return not lines.connections(canvas, row, col)[dirs[dir].opposite]
end

-- Whether two "+" above each other are corners of one box, such as the content of
-- a box with a title: level lines lead from both to the same column, end there,
-- and are joined by a side.
local function are_corners(canvas, r0, r1, col)
  for _, dir in ipairs({ "left", "right" }) do
    local step, back = dirs[dir].col, dirs[dir].opposite
    local function goes_on(row, c)
      return arm(canvas, row, c, dir) > 0 and arm(canvas, row, c + step, back) > 0
    end
    local c = col
    while goes_on(r0, c) and goes_on(r1, c) do
      c = c + step
    end
    if c ~= col and not goes_on(r0, c) and not goes_on(r1, c) then
      local row = r0
      while row < r1 and arm(canvas, row, c, "down") > 0 and arm(canvas, row + 1, c, "up") > 0 do
        row = row + 1
      end
      if row == r1 then
        return true
      end
    end
  end
  return false
end

-- Whether two loose ends, with a gap between them, are parts of one line.
-- `dir` leads from the first to the second.
local function belong(canvas, r0, c0, r1, c1, dir)
  local a, b = canvas:get(r0, c0), canvas:get(r1, c1)
  local back = dirs[dir].opposite
  local cross = config.options.chars.cross
  local from_a, from_b = arm(canvas, r0, c0, dir) > 0, arm(canvas, r1, c1, back) > 0
  if from_a and from_b then
    if dir == "right" then
      return (a ~= cross or open_cross(canvas, r0, c0, dir)) and (b ~= cross or open_cross(canvas, r1, c1, back))
    end
    -- On the side of a frame, a "+" with a line on one side only is usually a
    -- junction next to the gap.
    return a ~= cross
      or b ~= cross
      or open_cross(canvas, r0, c0, dir) and open_cross(canvas, r1, c1, back)
      or are_corners(canvas, r0, r1, c0)
  elseif from_a then
    return lines.heads[b] == dir and (a ~= cross or open_cross(canvas, r0, c0, dir))
  elseif from_b then
    return lines.heads[a] == back and (b ~= cross or open_cross(canvas, r1, c1, back))
  end
  return false
end

-- Vertical characters that are joined to each other at most, not to a corner,
-- a junction or an arrowhead.
local function is_floating(canvas, row, col)
  for _, dir in ipairs({ "up", "down" }) do
    local r = row
    while true do
      if arm(canvas, r, col, "left") > 0 or arm(canvas, r, col, "right") > 0 then
        return false
      end
      local kind = lines.connections(canvas, r, col)[dir]
      if kind == "head" then
        return false
      elseif not kind then
        break
      end
      r = r + dirs[dir].row
    end
  end
  return true
end

-- Where vertical lines are interrupted: missing[row][col] = character
local function find_missing(canvas, first, last)
  local missing = {}
  local width = 0
  for row = first, last do
    missing[row] = {}
    width = math.max(width, #canvas:row(row))
  end
  for col = 1, width do
    local top
    for row = first, last do
      local char = canvas:get(row, col)
      local vertical = is_vertical(canvas, row, col)
      if vertical or lines.heads[char] and lines.heads[char] ~= "left" and lines.heads[char] ~= "right" then
        if top and row - top > 1 and row - top - 1 <= MAX_ROWS and belong(canvas, top, col, row, col, "down") then
          local like = arm(canvas, top, col, "down") > 0 and canvas:get(top, col) or char
          local weight = math.max(arm(canvas, top, col, "down"), arm(canvas, row, col, "up"))
          for r = top + 1, row - 1 do
            missing[r][col] = vertical_glyph(like, weight)
          end
        end
        top = row
      end
    end
  end
  return missing
end

-- Matches the vertical characters found on a row with the columns where they
-- should be, in order and with the least movement.
local function match(found, expected)
  local skip = 12
  local cost, choice = {}, {}
  for i = 0, #found do
    cost[i], choice[i] = {}, {}
    for j = 0, #expected do
      if i == 0 or j == 0 then
        cost[i][j] = (i + j) * skip
        choice[i][j] = i == 0 and "expected" or "found"
      else
        local both = cost[i - 1][j - 1] + math.min(math.abs(found[i] - expected[j]), 2 * skip + 1)
        local no_found, no_expected = cost[i - 1][j] + skip, cost[i][j - 1] + skip
        cost[i][j] = math.min(both, no_found, no_expected)
        choice[i][j] = cost[i][j] == both and "both" or cost[i][j] == no_found and "found" or "expected"
      end
    end
  end
  local pairs_, i, j = {}, #found, #expected
  while i > 0 or j > 0 do
    local c = choice[i][j]
    if c == "both" then
      table.insert(pairs_, 1, { found[i], expected[j] })
      i, j = i - 1, j - 1
    elseif c == "found" then
      i = i - 1
    else
      j = j - 1
    end
  end
  return pairs_
end

-- Puts the sides on one row back in their columns. Returns whether the drawing
-- was widened, which moves the columns on every row.
local function realign(canvas, row, all_missing)
  local missing = all_missing[row]
  if not next(missing) then
    return false
  end
  local found, expected = {}, vim.tbl_keys(missing)
  for col = 1, #canvas:row(row) do
    if is_vertical(canvas, row, col) then
      found[#found + 1] = col
      if not is_floating(canvas, row, col) then
        expected[#expected + 1] = col
      end
    end
  end
  table.sort(expected)
  local moved = 0
  for _, pair in ipairs(match(found, expected)) do
    local from, to = pair[1] + moved, pair[2]
    if from ~= to then
      local excess = align(canvas, row, from, to)
      if excess > 0 then
        -- Go by the drawing as it looks without the gaps.
        local whole = Canvas.new()
        for r = 1, api.nvim_buf_line_count(0) do
          whole.rows[r] = vim.deepcopy(canvas:row(r))
        end
        for r, cols in pairs(all_missing) do
          for c, char in pairs(cols) do
            whole:set(r, c, char)
          end
        end
        widen.insert(canvas, widen.places(whole, row, row, to), excess, { [row] = true })
        return true
      end
      moved = moved + to - from
    end
  end
  return false
end

local function fill_vertical(canvas, missing)
  for row, cols in pairs(missing) do
    for col, char in pairs(cols) do
      if canvas:get(row, col) == " " then
        canvas:set(row, col, char)
      end
    end
  end
end

local function fill_horizontal(canvas, first, last)
  for row = first, last do
    local left
    for col = 1, #canvas:row(row) do
      local char = canvas:get(row, col)
      if char ~= " " then
        if left and col - left > 1 and col - left - 1 <= MAX_COLS and belong(canvas, row, left, row, col, "right") then
          local reach = arm(canvas, row, left, "right")
          local like = reach > 0 and canvas:get(row, left) or char
          local weight = math.max(reach, arm(canvas, row, col, "left"))
          for c = left + 1, col - 1 do
            canvas:set(row, c, glyphs.render({ 0, weight, 0, weight }, #like == 1 and "ascii" or "single"))
          end
        end
        left = col
      end
    end
  end
end

-- Adds corners and junctions where lines from two sides point at a blank.
local function fill_corners(canvas, first, last)
  local cross = config.options.chars.cross
  local corners = {}
  for row = first, last do
    local width = math.max(#canvas:row(row), row > first and #canvas:row(row - 1) or 0, row < last and #canvas:row(row + 1) or 0)
    for col = 1, width + 1 do
      if canvas:get(row, col) == " " then
        local arms, like = { 0, 0, 0, 0 }, nil
        for dir, d in pairs(dirs) do
          local r, c = row + d.row, col + d.col
          local char = canvas:get(r, c)
          if char ~= cross and lines.is_line(canvas, r, c) then
            arms[d.index] = arm(canvas, r, c, d.opposite)
            like = arms[d.index] > 0 and char or like
          end
        end
        if arms[1] + arms[3] > 0 and arms[2] + arms[4] > 0 then
          corners[#corners + 1] = { row, col, glyphs.render(arms, #like == 1 and "ascii" or "single") }
        end
      end
    end
  end
  for _, corner in ipairs(corners) do
    canvas:set(corner[1], corner[2], corner[3])
  end
end

-- Removes "|", "||", "-" and "--" that are joined to nothing. Next to text they
-- may be meant as text, such as "- item" or "a | b".
local function remove_strays(canvas, first, last)
  local strays = {}
  for row = first, last do
    local col, width = 1, #canvas:row(row)
    while col <= width do
      local arms = glyphs.arms(canvas:get(row, col))
      local stop = col
      if arms[1] + arms[2] + arms[3] + arms[4] > 0 then
        local char = canvas:get(row, col)
        while canvas:get(row, stop + 1) == char do
          stop = stop + 1
        end
        local alone = stop - col < 2
        for c = col, stop do
          for dir in pairs(lines.connections(canvas, row, c)) do
            local inside = dir == "left" and c > col or dir == "right" and c < stop
            alone = alone and inside
          end
        end
        for _, c in ipairs({ col - 1, col - 2, stop + 1, stop + 2 }) do
          local near = canvas:get(row, c)
          local between = c < col and canvas:get(row, col - 1) or canvas:get(row, stop + 1)
          local is_text = near ~= " " and glyphs.arms(near)[1] + glyphs.arms(near)[2] + glyphs.arms(near)[4] == 0
          if is_text and (c == col - 1 or c == stop + 1 or between == " ") then
            alone = false
          end
        end
        if alone then
          for c = col, stop do
            strays[#strays + 1] = { row, c }
          end
        end
      end
      col = stop + 1
    end
  end
  for _, cell in ipairs(strays) do
    canvas:set(cell[1], cell[2], " ")
  end
end

---Repairs the drawing at the cursor.
---@return string? problem
function M.repair()
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local first, last = region(canvas, row)

  -- Empty rows first, because they would end the drawing when it is widened.
  local empty = find_missing(canvas, first, last)
  for r in pairs(empty) do
    if #canvas:row(r) > 0 then
      empty[r] = nil
    end
  end
  fill_vertical(canvas, empty)
  -- Gaps get bigger when the drawing is widened, so close them before.
  fill_horizontal(canvas, first, last)

  for _ = 1, 50 do
    local missing = find_missing(canvas, first, last)
    local widened = false
    for r = first, last do
      widened = realign(canvas, r, missing)
      if widened then
        break
      end
    end
    if not widened then
      break
    end
  end
  fill_vertical(canvas, find_missing(canvas, first, last))
  fill_horizontal(canvas, first, last)
  fill_corners(canvas, first, last)
  remove_strays(canvas, first, last)

  local tick = api.nvim_buf_get_changedtick(0)
  canvas:commit()
  Canvas.set_cursor(row, col)
  if api.nvim_buf_get_changedtick(0) == tick then
    return "found nothing to repair here"
  end
end

return M
