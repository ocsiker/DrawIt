-- Drawing a box around text, making room for it if needed.
local Canvas = require("drawit.canvas")
local glyphs = require("drawit.glyphs")
local lines = require("drawit.lines")
local shapes = require("drawit.shapes")

local M = {}

local function is_text(canvas, row, col)
  return canvas:get(row, col) ~= " " and not lines.is_line(canvas, row, col)
end

-- The text around a cell, across single blanks.
local function phrase(canvas, row, col)
  local first, last = col, col
  while is_text(canvas, row, first - 1) or is_text(canvas, row, first - 2) and canvas:get(row, first - 1) == " " do
    first = first - 1
  end
  while is_text(canvas, row, last + 1) or is_text(canvas, row, last + 2) and canvas:get(row, last + 1) == " " do
    last = last + 1
  end
  return first, last
end

-- The text cell closest to the cursor on its line, looking right first.
local function closest(canvas, row, col)
  for c = col, #canvas:row(row) do
    if is_text(canvas, row, c) then
      return c
    end
  end
  for c = col - 1, 1, -1 do
    if is_text(canvas, row, c) then
      return c
    end
  end
end

-- The block of text at the cursor: the phrase it is on, and the phrases above
-- and below that overlap it.
local function text_block(canvas)
  local row, col = Canvas.cursor()
  col = closest(canvas, row, col)
  if not col then
    return nil
  end
  local count = vim.api.nvim_buf_line_count(0)
  local block = { row0 = row, row1 = row, col0 = math.huge, col1 = 0 }
  local seen = {}
  local stack = { { row, col } }
  while #stack > 0 do
    local r, c = unpack(table.remove(stack))
    local first, last = phrase(canvas, r, c)
    local key = r .. ":" .. first
    if not seen[key] then
      seen[key] = true
      block.row0, block.row1 = math.min(block.row0, r), math.max(block.row1, r)
      block.col0, block.col1 = math.min(block.col0, first), math.max(block.col1, last)
      for _, next_row in ipairs({ r - 1, r + 1 }) do
        if next_row >= 1 and next_row <= count then
          for next_col = first, last do
            if is_text(canvas, next_row, next_col) then
              stack[#stack + 1] = { next_row, next_col }
            end
          end
        end
      end
    end
  end
  return block
end

-- Shrinks a selection to what is not blank in it.
local function trim(canvas, r)
  local block = { row0 = math.huge, row1 = 0, col0 = math.huge, col1 = 0 }
  for row = math.min(r.row0, r.row1), math.max(r.row0, r.row1) do
    for col = math.min(r.col0, r.col1), math.min(math.max(r.col0, r.col1), #canvas:row(row)) do
      if canvas:get(row, col) ~= " " then
        block.row0, block.row1 = math.min(block.row0, row), math.max(block.row1, row)
        block.col0, block.col1 = math.min(block.col0, col), math.max(block.col1, col)
      end
    end
  end
  return block.row1 > 0 and block or nil
end

local function has_line(canvas, row, from)
  for col = from, #canvas:row(row) do
    if lines.is_line(canvas, row, col) then
      return true
    end
  end
  return false
end

-- How many cells are missing next to a block for a blank and a side of the box,
-- and one more blank if text follows.
local function missing(canvas, block, edge, step)
  local most = 0
  for row = block.row0, block.row1 do
    local blanks = 0
    while blanks < 3 and edge + step * (blanks + 1) >= 1 and canvas:get(row, edge + step * (blanks + 1)) == " " do
      blanks = blanks + 1
    end
    local obstacle = edge + step * (blanks + 1)
    local need = obstacle >= 1 and is_text(canvas, row, obstacle) and 3 or 2
    most = math.max(most, need - blanks)
  end
  return most
end

local function insert_cells(canvas, row, col, count)
  local cells = canvas:row(row)
  if col > #cells then
    return
  end
  for _ = 1, count do
    table.insert(cells, col, " ")
  end
  canvas.dirty[row] = true
end

-- Makes room on the left and right. Returns false if that would tear a drawing.
local function widen(canvas, block)
  local left = missing(canvas, block, block.col0, -1)
  local right = missing(canvas, block, block.col1, 1)
  local row0, row1, at = block.row0, block.row1, block.col0

  local torn = false
  for row = row0, row1 do
    torn = torn or left > 0 and has_line(canvas, row, block.col0) or right > 0 and has_line(canvas, row, block.col1 + 1)
  end
  if torn then
    -- At the left margin, everything that hangs together can move instead.
    if right > 0 or block.col0 > 2 then
      return false
    end
    at = 1
    while row0 > 1 and #canvas:row(row0 - 1) > 0 do
      row0 = row0 - 1
    end
    while row1 < vim.api.nvim_buf_line_count(0) and #canvas:row(row1 + 1) > 0 do
      row1 = row1 + 1
    end
  end

  if right > 0 then
    for row = row0, row1 do
      insert_cells(canvas, row, block.col1 + 1, right)
    end
  end
  if left > 0 then
    for row = row0, row1 do
      insert_cells(canvas, row, at, left)
    end
  end
  block.col0, block.col1 = block.col0 + left, block.col1 + left
  return true
end

local function is_free(canvas, row, block)
  if row < 1 then
    return false
  end
  for col = block.col0 - 2, block.col1 + 2 do
    if canvas:get(row, col) ~= " " then
      return false
    end
  end
  return true
end

-- Inserts a line below `row`, continuing the vertical lines that cross it.
local function insert_row(canvas, row)
  local cells = {}
  if row >= 1 then
    for col, char in ipairs(canvas:row(row)) do
      local down, up = glyphs.arms(char)[3], glyphs.arms(canvas:get(row + 1, col))[1]
      if down > 0 and up > 0 then
        cells[col] = glyphs.render({ down, 0, down, 0 }, #char == 1 and "ascii" or "single")
      end
    end
  end
  canvas:commit()
  canvas.rows = {}
  vim.api.nvim_buf_set_lines(0, row, row, false, { "" })
  for col, char in pairs(cells) do
    canvas:set(row + 1, col, char)
  end
end

---Draws a box around the text at the cursor, or around a selection.
---@param region drawit.Region?
---@param state drawit.State
---@return string? problem
function M.surround(region, state)
  local canvas = Canvas.new()
  local block
  if region then
    block = trim(canvas, region)
  else
    block = text_block(canvas)
  end
  if not block then
    return "there is no text to surround"
  end
  if not widen(canvas, block) then
    return "there is no room for a box, the lines beside the text are too close"
  end
  if not is_free(canvas, block.row1 + 1, block) then
    insert_row(canvas, block.row1)
  end
  if not is_free(canvas, block.row0 - 1, block) then
    insert_row(canvas, block.row0 - 1)
    block.row0, block.row1 = block.row0 + 1, block.row1 + 1
  end
  canvas:commit()
  shapes.box({
    row0 = block.row0 - 1,
    col0 = block.col0 - 2,
    row1 = block.row1 + 1,
    col1 = block.col1 + 2,
  }, state)
  Canvas.set_cursor(block.row0, block.col0)
end

return M
