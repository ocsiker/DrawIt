-- The symbols at the ends of a relation between two tables ("crow's foot"). Each
-- is two cells of the line, one cell away from the box:
--
--   +-||--  one                 +->|--  one or many
--   +-|o--  one or none         +->o--  any number
--
-- On an upright line, "-" takes the place of "|", and "v" or "^" that of ">" or "<".
--
-- The rest of the plugin must not take them for text, arrowheads or sides of a
-- box. So a canvas shows the plain line in their place, see canvas.lua. This is
-- where they are recognised.
local config = require("drawit.config")
local glyphs = require("drawit.glyphs")

local M = {}

---@alias drawit.Relation "one"|"zero_one"|"one_many"|"zero_many"

-- From the box outwards: a bar, a ring, or a fork that opens towards the box.
local kinds = {
  one = { "bar", "bar" },
  zero_one = { "bar", "ring" },
  one_many = { "fork", "bar" },
  zero_many = { "fork", "ring" },
}

-- How a pair is read, going right or down: which end of a line it belongs to.
-- Two bars look the same at both ends.
local forwards = { barbar = "one", barring = "zero_one", forkbar = "one_many", forkring = "zero_many" }
local backwards = { barbar = "one", ringbar = "zero_one", barfork = "one_many", ringfork = "zero_many" }

local RIGHT, DOWN, LEFT, UP = 2, 3, 4, 1

-- Where the lines are in the direction of a line, and across it.
local axes = {
  level = { ahead = RIGHT, back = LEFT, side_a = UP, side_b = DOWN, row = 0, col = 1, first = ">", second = "<" },
  upright = { ahead = DOWN, back = UP, side_a = LEFT, side_b = RIGHT, row = 1, col = 0, first = "v", second = "^" },
}

local function is_bar(char, axis)
  if axis == axes.level then
    return char == "│" or char == config.options.chars.vertical
  end
  return char == "─" or char == config.options.chars.horizontal
end

-- The kind of a pair of cells whose first one is at (row, col), if there is a
-- line before and after it. Does not look at what is beside it.
local function shape(get, row, col, axis)
  local function part(char, fork)
    return is_bar(char, axis) and "bar" or char == "o" and "ring" or char == fork and "fork" or nil
  end
  local dr, dc = axis.row, axis.col
  local first = part(get(row, col), axis.first)
  local second = first and part(get(row + dr, col + dc), axis.second)
  local pair = second and first .. second
  if not pair or not (forwards[pair] or backwards[pair]) then
    return nil
  end
  local before, after = glyphs.arms(get(row - dr, col - dc)), glyphs.arms(get(row + 2 * dr, col + 2 * dc))
  if before[axis.ahead] == 0 or after[axis.back] == 0 then
    return nil
  end
  -- One of them is a plain part of the line, not a corner or a side.
  if before[axis.side_a] + before[axis.side_b] > 0 and after[axis.side_a] + after[axis.side_b] > 0 then
    return nil
  end
  return pair, math.max(before[axis.ahead], after[axis.back])
end

-- Whether a bar is a part of a line that goes across, such as the side of a box
-- that an arrow points to.
local function goes_across(get, row, col, axis, offset)
  local r, c = row + offset * axis.row, col + offset * axis.col
  if not is_bar(get(r, c), axis) then
    return false
  end
  for _, side in ipairs({ -1, 1 }) do
    local dr, dc = side * axis.col, side * axis.row
    local arm = side == -1 and axis.side_b or axis.side_a
    -- Relations of rows below each other have their bars below each other.
    if glyphs.arms(get(r + dr, c + dc))[arm] == 0 or shape(get, row + dr, col + dc, axis) then
      return false
    end
  end
  return true
end

---Whether a symbol starts in a cell, that is, has its left or upper part there.
---@param get fun(row: integer, col: integer): string
---@param row integer
---@param col integer
---@return "level"|"upright"|nil direction of the line
---@return string? plain the character of the line without the symbol
function M.at(get, row, col)
  for name, axis in pairs(axes) do
    local pair, weight = shape(get, row, col, axis)
    if pair and not goes_across(get, row, col, axis, 0) and not goes_across(get, row, col, axis, 1) then
      local in_word = false
      if name == "upright" then
        for offset = 0, 1 do
          in_word = in_word
            or get(row + offset, col - 1):find("^%w") ~= nil
            or get(row + offset, col + 1):find("^%w") ~= nil
        end
      end
      if not in_word then
        local arms = axis == axes.level and { 0, weight, 0, weight } or { weight, 0, weight, 0 }
        local ascii = #get(row - axis.row, col - axis.col) == 1
        return name, glyphs.render(arms, ascii and "ascii" or "single")
      end
    end
  end
end

---The characters that can be a part of a symbol on a level and on an upright line.
---at() is slow, so this tells where it is worth asking.
---@return table<string, true> level
---@return table<string, true> upright
function M.parts()
  local chars = config.options.chars
  return { o = true, ["<"] = true, [">"] = true, ["│"] = true, [chars.vertical] = true },
    { o = true, ["^"] = true, ["v"] = true, ["─"] = true, [chars.horizontal] = true }
end

---Finds the symbols at both ends of a line.
---@param canvas drawit.Canvas
---@param cells integer[][] the line
---@return { near?: drawit.Relation, far?: drawit.Relation } near: at the first cell
---@return { near?: integer[][], far?: integer[][] } cells the inner and the outer cell of each
function M.find(canvas, cells)
  local found, places = {}, {}
  local function part(cell)
    local real = canvas:real(cell[1], cell[2])
    if real == canvas:get(cell[1], cell[2]) or canvas:is_condition(cell[1], cell[2]) then
      return nil
    end
    return real == "o" and "ring" or glyphs.heads[real] and "fork" or "bar"
  end
  local i = 1
  while i < #cells do
    local first, second = part(cells[i]), part(cells[i + 1])
    if first and second then
      local pair = first .. second
      local near, far = forwards[pair], backwards[pair]
      if near and (not far or not found.near and i - 1 <= #cells - i - 1) then
        found.near, places.near = near, { cells[i], cells[i + 1] }
      else
        found.far, places.far = far, { cells[i + 1], cells[i] }
      end
      i = i + 2
    else
      i = i + 1
    end
  end
  return found, places
end

---Whether a line has a symbol at one of its ends.
---@return boolean
function M.has_any(canvas, cells)
  return next((M.find(canvas, cells))) ~= nil
end

-- How many cells in front of a box go straight: the symbol, and a part of the line
-- on both sides of it.
M.LENGTH = 4

---Puts a symbol on a line that has room for it.
---@param canvas drawit.Canvas
---@param inner integer[] the cell that is closer to the box
---@param outer integer[] the one next to it
---@param kind drawit.Relation
function M.put(canvas, inner, outer, kind)
  local level = inner[1] == outer[1]
  local fork
  if level then
    fork = outer[2] > inner[2] and ">" or "<"
  else
    fork = outer[1] > inner[1] and "v" or "^"
  end
  for i, part in ipairs(kinds[kind]) do
    local cell = i == 1 and inner or outer
    local ascii = #canvas:get(cell[1], cell[2]) == 1
    local char = part == "ring" and "o" or part == "fork" and fork
      or glyphs.render(level and { 1, 0, 1, 0 } or { 0, 1, 0, 1 }, ascii and "ascii" or "single")
    canvas:set(cell[1], cell[2], char)
  end
end

-- As written by the user, in lower case.
local names = {
  one = { "1", "1..1" },
  zero_one = { "0..1" },
  one_many = { "1..n", "1..m", "1..*" },
  zero_many = { "0..n", "0..m", "0..*", "n", "m", "*" },
}

---@param text string such as "0..N"
---@return drawit.Relation?
function M.parse(text)
  for kind, list in pairs(names) do
    if vim.tbl_contains(list, vim.trim(text):lower()) then
      return kind
    end
  end
end

---@param kind drawit.Relation?
---@return string
function M.name(kind)
  return kind and names[kind][1]:upper() or ""
end

return M
