-- A view of the current buffer as a grid of screen cells. Reads are cached and
-- writes are collected until commit(), so one drawing action is one undo step
-- and touches only the lines it changed.
local api, fn = vim.api, vim.fn

---@class drawit.Canvas
---@field rows table<integer, string[]>
---@field dirty table<integer, boolean>
---@field trim table<integer, boolean>
local Canvas = {}
Canvas.__index = Canvas

---Splits a line into cells. A wide character is followed by "" for every
---further cell it covers. Tabs become spaces.
---@param line string
---@return string[]
local function parse(line)
  local cells = {}
  if not line:find("[^\32-\126]") then
    for i = 1, #line do
      cells[i] = line:sub(i, i)
    end
    return cells
  end
  for _, char in ipairs(fn.split(line, "\\zs")) do
    local width = fn.strdisplaywidth(char, #cells)
    if char == "\t" then
      for _ = 1, width do
        cells[#cells + 1] = " "
      end
    elseif width == 0 and #cells > 0 then
      cells[#cells] = cells[#cells] .. char
    else
      cells[#cells + 1] = char
      for _ = 2, width do
        cells[#cells + 1] = ""
      end
    end
  end
  return cells
end
Canvas.parse = parse

---@return drawit.Canvas
function Canvas.new()
  return setmetatable({ rows = {}, dirty = {}, trim = {} }, Canvas)
end

---@param row integer
---@return string[]
function Canvas:row(row)
  local cells = self.rows[row]
  if not cells then
    cells = parse(api.nvim_buf_get_lines(0, row - 1, row, false)[1] or "")
    self.rows[row] = cells
  end
  return cells
end

---@return string char " " outside the text, "" in the tail of a wide character
function Canvas:get(row, col)
  if row < 1 or col < 1 then
    return " "
  end
  return self:row(row)[col] or " "
end

---@param row integer
---@param col integer
---@param char string
function Canvas:set(row, col, char)
  if row < 1 or col < 1 then
    return
  end
  local cells = self:row(row)
  local width = math.max(1, fn.strdisplaywidth(char))
  local last = col + width - 1
  for i = #cells + 1, last do
    cells[i] = " "
  end

  -- Blank what is left of wide characters that are only partly overwritten.
  local i = col
  while cells[i] == "" and i > 1 do
    i = i - 1
    cells[i] = " "
  end
  i = last + 1
  while cells[i] == "" do
    cells[i] = " "
    i = i + 1
  end

  cells[col] = char
  for j = col + 1, last do
    cells[j] = ""
  end
  self.dirty[row] = true
  if char == " " then
    self.trim[row] = true
  end
end

---Writes the changed lines, adding lines at the end of the buffer if needed.
function Canvas:commit()
  local rows = vim.tbl_keys(self.dirty)
  table.sort(rows)
  local count = api.nvim_buf_line_count(0)
  for _, row in ipairs(rows) do
    local line = table.concat(self.rows[row])
    if self.trim[row] then
      line = line:gsub("%s+$", "")
    end
    if row > count then
      local new = {}
      for _ = count + 1, row - 1 do
        new[#new + 1] = ""
      end
      new[#new + 1] = line
      api.nvim_buf_set_lines(0, count, count, false, new)
      count = row
    elseif line ~= api.nvim_buf_get_lines(0, row - 1, row, false)[1] then
      api.nvim_buf_set_lines(0, row - 1, row, false, { line })
    end
  end
  self.dirty, self.trim = {}, {}
end

---Adds an empty line above the first one. Pending writes are committed.
function Canvas:insert_top()
  self:commit()
  self.rows = {}
  api.nvim_buf_set_lines(0, 0, 0, false, { "" })
end

---The cell of a position as returned by getpos(), getcurpos().
---@param pos integer[] [_, lnum, col, off]
---@return integer row, integer col
function Canvas.cell(pos)
  local lnum, col, off = pos[2], pos[3], pos[4]
  local line = api.nvim_buf_get_lines(0, lnum - 1, lnum, false)[1] or ""
  return lnum, fn.strdisplaywidth(line:sub(1, col - 1)) + 1 + off
end

---@return integer row, integer col
function Canvas.cursor()
  return Canvas.cell(fn.getcurpos())
end

---Moves the cursor to a cell, also past the end of the line.
function Canvas.set_cursor(row, col)
  local line = api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
  local width = fn.strdisplaywidth(line)
  if col > width then
    fn.cursor({ row, #line + 1, col - width - 1, col })
    return
  end
  local byte = fn.virtcol2col(0, row, col)
  local start = fn.strdisplaywidth(line:sub(1, byte - 1)) + 1
  local off = line:sub(byte, byte) == "\t" and col - start or 0
  fn.cursor({ row, byte, off, col })
end

return Canvas
