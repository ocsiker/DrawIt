-- Boxes with a title: a box with a line below its first row of text.
local Canvas = require("drawit.canvas")
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local links = require("drawit.links")
local move = require("drawit.move")
local notify = require("drawit.notify")
local prompt = require("drawit.prompt")
local shapes = require("drawit.shapes")
local surround = require("drawit.surround")

local api, fn = vim.api, vim.fn
local M = {}

local function is_text(canvas, row, col)
  return canvas:get(row, col) ~= " " and not lines.is_line(canvas, row, col)
end

local function mode_of(canvas, box)
  local corner = canvas:get(box.row0, box.col0)
  if #corner == 1 then
    return "ascii"
  end
  return glyphs.arms(corner)[2] == 2 and "double" or "single"
end

-- The first cell with text in a box, from a row on.
local function first_text(canvas, box, from)
  for row = from, box.row1 - 1 do
    for col = box.col0 + 1, box.col1 - 1 do
      if is_text(canvas, row, col) then
        return row, col
      end
    end
  end
end

-- Puts the cursor where the content of a titled box starts.
local function go_to_content(box, divider)
  local row, col = first_text(Canvas.new(), box, divider + 1)
  Canvas.set_cursor(row or divider + 1, col or math.min(box.col0 + 2, box.col1 - 1))
end

-- Draws a line below the first text in a box.
local function divide(canvas, box)
  if box.dividers then
    return "this box has a title already"
  end
  local title = first_text(canvas, box, box.row0 + 1) or box.row0 + 1
  local mode = mode_of(canvas, box)
  local function is_blank(row)
    for col = box.col0 + 1, box.col1 - 1 do
      if canvas:get(row, col) ~= " " then
        return false
      end
    end
    return true
  end

  local bottom = box.row1
  -- A blank row below the title is where the line goes, such as the one that is
  -- there after the box beside this one got a title.
  if title + 2 >= box.row1 or not is_blank(title + 1) then
    if title + 1 < box.row1 then
      for col in pairs(lines.bridges(canvas, title)) do
        if col > box.col0 and col < box.col1 then
          return "there is a line in the way below the first row of this box"
        end
      end
    end
    -- A box with a single row also gets one for the content.
    local count = title + 1 == box.row1 and 2 or 1
    lines.insert_rows(canvas, title, count)
    -- Lines that lead to the bottom from below are not continued into the box.
    for row = title + 1, title + count do
      for col = box.col0 + 1, box.col1 - 1 do
        canvas:set(row, col, " ")
      end
    end
    canvas:commit()
    bottom = bottom + count
  end
  shapes.line({ row0 = title + 1, col0 = box.col0, row1 = title + 1, col1 = box.col1 }, { mode = mode })
  go_to_content({ row0 = box.row0, col0 = box.col0, row1 = bottom, col1 = box.col1 }, title + 1)
end

---Splits "User | id | name" into the title and the rows below it.
---@param input string
---@return string[]
function M.parse(input)
  local texts = vim.tbl_map(vim.trim, vim.split(input, "|", { plain = true }))
  while #texts > 0 and texts[#texts] == "" do
    table.remove(texts)
  end
  return texts
end

---Draws a new box with its corner at a cell, or below that if something is there.
---@param row integer
---@param col integer
---@param texts string[]
---@param mode drawit.Mode
---@param has_title boolean whether to draw a line below the first text
---@return table box
function M.draw(row, col, texts, mode, has_title)
  local width = 1
  for _, text in ipairs(texts) do
    width = math.max(width, fn.strdisplaywidth(text))
  end
  local height, right = has_title and math.max(#texts, 2) + 3 or #texts + 2, col + width + 3

  local canvas = Canvas.new()
  local top, r = row, row - 1
  while r <= top + height do
    for c = col - 1, right + 1 do
      if canvas:get(r, c) ~= " " then
        top = r + 2
        break
      end
    end
    r = r + 1
  end

  local box = { row0 = top, col0 = col, row1 = top + height - 1, col1 = right }
  local state = { mode = mode }
  shapes.box(box, state)
  if has_title then
    shapes.line({ row0 = top + 2, col0 = col, row1 = top + 2, col1 = right }, state)
  end
  canvas = Canvas.new()
  for i, text in ipairs(texts) do
    move.stamp(canvas, { Canvas.parse(text) }, top + i + (has_title and i > 1 and 1 or 0), col + 2, false)
  end
  canvas:commit()
  return box
end

---Asks for the texts in a new box.
---@param question string
---@param state drawit.State
---@param run fun(texts: string[]) draws the box
function M.ask(question, state, run)
  local buf, tick = api.nvim_get_current_buf(), api.nvim_buf_get_changedtick(0)
  prompt.input({ prompt = question }, function(input)
    local texts = M.parse(input or "")
    if #texts == 0 then
      return
    end
    vim.schedule(function()
      if api.nvim_get_current_buf() ~= buf or api.nvim_buf_get_changedtick(buf) ~= tick then
        notify.warn("the buffer has changed, nothing was drawn")
        return
      end
      run(texts)
      state.settle()
    end)
  end)
end

---Whether a cell is on text, or on a blank between two words.
---@return boolean
function M.is_on_text(canvas, row, col)
  return is_text(canvas, row, col)
    or canvas:get(row, col) == " " and is_text(canvas, row, col - 1) and is_text(canvas, row, col + 1)
end

---Makes a box with a title: from the selection, the box or the text at the
---cursor, or else from what the user types.
---@param region drawit.Region?
---@param state drawit.State
---@return string? problem
function M.titled(region, state)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  if not region then
    local box = links.box_at(jump.boxes(canvas), row, col)
    if box then
      return divide(canvas, box)
    end
    if not M.is_on_text(canvas, row, col) then
      M.ask("Box (title | row | row ...): ", state, function(texts)
        local box = M.draw(row, col, texts, state.mode, true)
        go_to_content(box, box.row0 + 2)
      end)
      return nil
    end
  end

  local problem = surround.surround(region, state)
  if problem then
    return problem
  end
  canvas = Canvas.new()
  -- The cursor is on the first cell in the new box now.
  return divide(canvas, links.box_at(jump.boxes(canvas), Canvas.cursor()))
end

return M
