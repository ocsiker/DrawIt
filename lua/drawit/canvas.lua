-- A view of the current buffer as a grid of screen cells. Reads are cached and
-- writes are collected until commit(), so one drawing action is one undo step
-- and touches only the lines it changed.
--
-- Where a relation has a symbol, such as "||" or "o<", a canvas shows the line as
-- it would be without it. Such a cell holds both characters with a mark between
-- them, so the symbol moves with the cell and is written back if it was not
-- changed. The "(?)" of a box for a condition is held the same way.
local condition_mark = require("drawit.condition_mark")
local symbols = require("drawit.symbols")

local api, fn = vim.api, vim.fn

-- Between the plain and the real character: in the left or upper cell of a
-- symbol, and in the other one.
local FIRST, SECOND = "\1", "\2"
-- The same in all cells of the mark of a condition.
local CONDITION = "\3"

---@class drawit.Canvas
---@field rows table<integer, string[]>
---@field raw table<integer, string[]> rows as they are in the buffer
---@field text? string[] what is shown instead of the buffer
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

---@param text? string[] lines to show instead of the buffer
---@return drawit.Canvas
function Canvas.new(text)
  return setmetatable({ rows = {}, raw = {}, dirty = {}, trim = {}, text = text }, Canvas)
end

local function raw_row(self, row)
  local cells = self.raw[row]
  if not cells then
    local line
    if self.text then
      line = self.text[row]
    elseif row >= 1 then
      line = api.nvim_buf_get_lines(0, row - 1, row, false)[1]
    end
    cells = parse(line or "")
    self.raw[row] = cells
  end
  return cells
end

-- A copy of a row in which the cells of symbols hold the plain line too.
local function read_row(self, row)
  local raw = raw_row(self, row)
  local cells = vim.list_slice(raw)
  local level, upright = symbols.parts()
  local above, below
  local function get(r, c)
    return raw_row(self, r)[c] or " "
  end
  for col, char in ipairs(raw) do
    local side = (char == "(" or char == "[") and condition_mark.at(raw, col)
    if side then
      for c = col, col + 2 do
        cells[c] = side .. CONDITION .. raw[c]
      end
    end
    if level[char] and level[raw[col + 1]] then
      local direction, plain = symbols.at(get, row, col)
      if direction == "level" then
        cells[col] = plain .. FIRST .. char
        cells[col + 1] = plain .. SECOND .. raw[col + 1]
      end
    end
    if upright[char] then
      above, below = above or raw_row(self, row - 1), below or raw_row(self, row + 1)
      for first = row - 1, row do
        if upright[(first == row and below or above)[col]] then
          local direction, plain = symbols.at(get, first, col)
          if direction == "upright" then
            cells[col] = plain .. (first == row and FIRST or SECOND) .. char
          end
        end
      end
    end
  end
  return cells
end

-- The plain character, the mark and the real character of a cell with a symbol.
local function split(cell)
  if #cell > 2 then
    return cell:match("^([^\1\2\3]+)([\1\2\3])(.+)$")
  end
end

---@param row integer
---@return string[]
function Canvas:row(row)
  local cells = self.rows[row]
  if not cells then
    cells = read_row(self, row)
    self.rows[row] = cells
  end
  return cells
end

---@return string char " " outside the text, "" in the tail of a wide character
function Canvas:get(row, col)
  if row < 1 or col < 1 then
    return " "
  end
  local cell = self:row(row)[col] or " "
  return #cell > 2 and split(cell) or cell
end

---Like get(), but with the symbols of relations and the marks of conditions as they
---are in the text.
---@return string char
function Canvas:real(row, col)
  if row < 1 or col < 1 then
    return " "
  end
  local cell = self:row(row)[col] or " "
  local _, _, real = split(cell)
  return real or cell
end

---Whether a cell is the right or lower part of a symbol.
---@return boolean
function Canvas:is_second(row, col)
  local _, mark = split(self:row(row)[col] or " ")
  return mark == SECOND
end

---Whether a cell is a part of the "(?)" of a box for a condition.
---@return boolean
function Canvas:is_condition(row, col)
  if row < 1 or col < 1 then
    return false
  end
  local _, mark = split(self:row(row)[col] or " ")
  return mark == CONDITION
end

---Puts the characters of a mark on a side, which stays below them.
---@param row integer
---@param col integer the first cell
---@param chars string[]
function Canvas:set_condition(row, col, chars)
  local cells = self:row(row)
  for i, char in ipairs(chars) do
    cells[col + i - 1] = self:get(row, col + i - 1) .. CONDITION .. char
  end
  self.dirty[row] = true
end

---Leaves only the side in a cell of a mark.
function Canvas:clear_condition(row, col)
  self:row(row)[col] = self:get(row, col)
  self.dirty[row] = true
end

---Whether commit() would change the buffer.
---@return boolean
function Canvas:differs()
  for row in pairs(self.dirty) do
    for col, cell in ipairs(self:row(row)) do
      local _, _, real = split(cell)
      if (real or cell) ~= raw_row(self, row)[col] then
        return true
      end
    end
  end
  return false
end

---The mark of a condition stays when its side is drawn again, moves aside for a
---line that ends there, and is gone if anything else takes its place.
---@param row integer
---@param col integer
---@param char string
function Canvas:set(row, col, char)
  if row < 1 or col < 1 then
    return
  end
  local cells = self:row(row)
  if self:is_condition(row, col) then
    if condition_mark.is_plain(char) then
      local _, mark, real = split(cells[col])
      cells[col] = char .. mark .. real
      self.dirty[row] = true
      return
    end
    local first = col
    while self:is_condition(row, first - 1) do
      first = first - 1
    end
    condition_mark.remove(self, row, first, first + 2)
    self:set(row, col, char)
    if condition_mark.is_joined(char) then
      condition_mark.move_aside(self, row, col)
    end
    return
  end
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
    local cells = vim.tbl_map(function(cell)
      local _, _, real = split(cell)
      return real or cell
    end, self.rows[row])
    local line = table.concat(cells)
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
  self.dirty, self.trim, self.raw = {}, {}, {}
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
