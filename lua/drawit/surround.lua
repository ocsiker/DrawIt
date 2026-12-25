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

-- Whether text is the label of a horizontal line, such as the title of a frame.
local function is_label(canvas, row, first, last)
  return lines.is_line(canvas, row, first - 1) and glyphs.arms(canvas:get(row, first - 1))[2] > 0
    or lines.is_line(canvas, row, last + 1) and glyphs.arms(canvas:get(row, last + 1))[4] > 0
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
    if not seen[key] and (r == row or not is_label(canvas, r, first, last)) then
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
    local need = 2
    if obstacle >= 1 and canvas:get(row, obstacle) ~= " " and (blanks < 2 or is_text(canvas, row, obstacle)) then
      need = 3
    end
    most = math.max(most, need - blanks)
  end
  return most
end

---Inserts blanks before a column in the rows of a block. If that would move
---lines, the rows of the whole drawing move, so that it stays in one piece.
---@param canvas drawit.Canvas
---@param block { row0: integer, row1: integer }
---@param col integer
---@param count integer
---@param intact? drawit.Canvas the drawing to go by, if this one is damaged
---@param skip? table<integer, any> rows to leave alone
function M.insert_columns(canvas, block, col, count, intact, skip)
  if count < 1 then
    return
  end
  local by = intact or canvas
  local row0, row1 = block.row0, block.row1
  local moves_lines = false
  for row = row0, row1 do
    moves_lines = moves_lines or has_line(by, row, col)
  end
  if moves_lines or skip then
    while row0 > 1 and #by:row(row0 - 1) > 0 do
      row0 = row0 - 1
    end
    while row1 < vim.api.nvim_buf_line_count(0) and #by:row(row1 + 1) > 0 do
      row1 = row1 + 1
    end
  end
  -- Find all places first: whether something is a line depends on other rows.
  local places = {}
  for row = row0, row1 do
    local at = col
    if row < block.row0 or row > block.row1 then
      if not has_line(by, row, 1) then
        at = nil
      elseif is_text(by, row, col) or is_text(by, row, col - 1) and is_text(by, row, col + 1) then
        -- Do not split words.
        local _, last = phrase(by, row, is_text(by, row, col) and col or col - 1)
        at = last + 1
      end
    end
    places[row] = at
  end
  for row, at in pairs(places) do
    if not (skip and skip[row]) then
      lines.insert_cells(canvas, row, at, count)
    end
  end
end

-- Makes room on the left and right.
local function widen(canvas, block)
  local left = missing(canvas, block, block.col0, -1)
  local right = missing(canvas, block, block.col1, 1)
  M.insert_columns(canvas, block, block.col1 + 1, right)
  M.insert_columns(canvas, block, block.col0, left)
  block.col0, block.col1 = block.col0 + left, block.col1 + left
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
  widen(canvas, block)
  if not is_free(canvas, block.row1 + 1, block) then
    lines.insert_rows(canvas, block.row1, 1)
  end
  if not is_free(canvas, block.row0 - 1, block) then
    lines.insert_rows(canvas, block.row0 - 1, 1)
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
