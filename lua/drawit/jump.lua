-- Moving the cursor to the boxes and lines of a drawing.
local Canvas = require("drawit.canvas")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local lines = require("drawit.lines")

local api = vim.api
local M = {}

local UP, RIGHT, DOWN, LEFT = 1, 2, 3, 4

local function key(row, col)
  return row .. ":" .. col
end

local function has_arms(canvas, row, col)
  local arms = glyphs.arms(canvas:get(row, col))
  return arms[1] + arms[2] + arms[3] + arms[4] > 0
end

-- The smallest box that has its upper left corner in a cell.
local function box_at(canvas, row, col, count)
  local function arm(r, c, index)
    return glyphs.arms(canvas:get(r, c))[index] > 0
  end
  local function to_right(r, c)
    return arm(r, c, RIGHT) and arm(r, c + 1, LEFT)
  end
  local function to_below(r, c)
    return arm(r, c, DOWN) and arm(r + 1, c, UP)
  end
  if not (to_right(row, col) and to_below(row, col)) then
    return nil
  end

  local right = col
  while to_right(row, right) do
    right = right + 1
    local bottom = row
    while bottom < count and to_below(bottom, col) and to_below(bottom, right) do
      bottom = bottom + 1
      if right - col > 1 and bottom - row > 1 then
        local c = col
        while c < right and to_right(bottom, c) do
          c = c + 1
        end
        if c == right then
          return { row0 = row, col0 = col, row1 = bottom, col1 = right }
        end
      end
    end
  end
end

---All boxes in the buffer.
---@param canvas drawit.Canvas
---@return { row0: integer, col0: integer, row1: integer, col1: integer }[]
function M.boxes(canvas)
  local boxes = {}
  local count = api.nvim_buf_line_count(0)
  for row = 1, count do
    for col = 1, #canvas:row(row) do
      boxes[#boxes + 1] = box_at(canvas, row, col, count)
    end
  end
  return boxes
end

-- Where to put the cursor in each box: on its first text, or else in its upper
-- left. What is in a box inside the box does not count.
local function box_targets(canvas)
  local boxes = M.boxes(canvas)
  local function area(box)
    return (box.row1 - box.row0) * (box.col1 - box.col0)
  end
  table.sort(boxes, function(a, b)
    return area(a) < area(b)
  end)

  local targets, taken = {}, {}
  for _, box in ipairs(boxes) do
    local first, text
    for row = box.row0 + 1, box.row1 - 1 do
      for col = box.col0 + 1, box.col1 - 1 do
        if not taken[key(row, col)] then
          taken[key(row, col)] = true
          if not lines.is_line(canvas, row, col) then
            local char = canvas:get(row, col)
            first = first or { row, col }
            text = text or char ~= " " and char ~= "" and { row, col } or nil
          end
        end
      end
    end
    targets[#targets + 1] = text or first
  end
  return targets
end

-- The first cell of every line that is not a side of a box. Lines that are
-- joined to each other count as one.
local function line_targets(canvas)
  local sides = {}
  for _, box in ipairs(M.boxes(canvas)) do
    for col = box.col0, box.col1 do
      sides[key(box.row0, col)], sides[key(box.row1, col)] = true, true
    end
    for row = box.row0, box.row1 do
      sides[key(row, box.col0)], sides[key(row, box.col1)] = true, true
    end
  end

  local seen = {}
  local function is_free(row, col)
    return row >= 1 and col >= 1 and not sides[key(row, col)] and lines.is_line(canvas, row, col)
  end
  local function size(row, col)
    local stack, cells = { { row, col } }, 0
    while #stack > 0 do
      local r, c = unpack(table.remove(stack))
      if not seen[key(r, c)] and is_free(r, c) then
        seen[key(r, c)] = true
        cells = cells + 1
        for name in pairs(lines.connections(canvas, r, c)) do
          stack[#stack + 1] = { r + dirs[name].row, c + dirs[name].col }
        end
        -- Arrowheads and sloped lines have no arms, so take what touches them.
        local straight = has_arms(canvas, r, c)
        for dr = -1, 1 do
          for dc = -1, 1 do
            if not (straight and has_arms(canvas, r + dr, c + dc)) and is_free(r + dr, c + dc) then
              stack[#stack + 1] = { r + dr, c + dc }
            end
          end
        end
      end
    end
    return cells
  end

  local targets = {}
  for row = 1, api.nvim_buf_line_count(0) do
    for col = 1, #canvas:row(row) do
      if not seen[key(row, col)] and size(row, col) > 1 then
        targets[#targets + 1] = { row, col }
      end
    end
  end
  return targets
end

---Moves the cursor to the next box or line in reading order. Continues at the
---other end of the buffer.
---@param kind "box"|"line"
---@param count integer negative to go back
---@return string? problem
function M.jump(kind, count)
  local canvas = Canvas.new()
  local targets = (kind == "box" and box_targets or line_targets)(canvas)
  if #targets == 0 then
    return ("there is no %s in this buffer"):format(kind)
  end
  local function before(a, b)
    return a[1] < b[1] or a[1] == b[1] and a[2] < b[2]
  end
  table.sort(targets, before)

  local cursor = { Canvas.cursor() }
  local index
  if count > 0 then
    index = 0
    while targets[index + 1] and not before(cursor, targets[index + 1]) do
      index = index + 1
    end
  else
    index = #targets + 1
    while targets[index - 1] and not before(targets[index - 1], cursor) do
      index = index - 1
    end
  end
  local target = targets[(index + count - 1) % #targets + 1]
  vim.cmd("normal! m'")
  Canvas.set_cursor(target[1], target[2])
  vim.cmd("normal! zv")
end

return M
