-- Every line character is described by its four arms, in the order
-- up, right, down, left. An arm is 0 (none), 1 (single) or 2 (double).
local config = require("drawit.config")

local M = {}

local by_arms = {
  ["0101"] = "─", ["1010"] = "│",
  ["0110"] = "┌", ["0011"] = "┐", ["1100"] = "└", ["1001"] = "┘",
  ["1110"] = "├", ["1011"] = "┤", ["0111"] = "┬", ["1101"] = "┴", ["1111"] = "┼",

  ["0202"] = "═", ["2020"] = "║",
  ["0220"] = "╔", ["0022"] = "╗", ["2200"] = "╚", ["2002"] = "╝",
  ["2220"] = "╠", ["2022"] = "╣", ["0222"] = "╦", ["2202"] = "╩", ["2222"] = "╬",

  ["0210"] = "╒", ["0012"] = "╕", ["1200"] = "╘", ["1002"] = "╛",
  ["1210"] = "╞", ["1012"] = "╡", ["0212"] = "╤", ["1202"] = "╧", ["1212"] = "╪",

  ["0120"] = "╓", ["0021"] = "╖", ["2100"] = "╙", ["2001"] = "╜",
  ["2120"] = "╟", ["2021"] = "╢", ["0121"] = "╥", ["2101"] = "╨", ["2121"] = "╫",
}

local by_char = {}
for arms, char in pairs(by_arms) do
  local list = {}
  for digit in arms:gmatch(".") do
    list[#list + 1] = tonumber(digit)
  end
  by_char[char] = list
end
-- Rounded corners are never drawn, but lines connect to them.
by_char["╭"], by_char["╮"] = by_char["┌"], by_char["┐"]
by_char["╰"], by_char["╯"] = by_char["└"], by_char["┘"]

---The direction in which an arrowhead points.
M.heads = {
  [">"] = "right", ["▶"] = "right",
  ["<"] = "left", ["◀"] = "left",
  ["^"] = "up", ["▲"] = "up",
  ["v"] = "down", ["▼"] = "down",
}

local NONE = { 0, 0, 0, 0 }

---@param char string?
---@return integer[] arms
function M.arms(char)
  local chars = config.options.chars
  if not char or char == " " or char == "" then
    return NONE
  elseif char == chars.cross then
    return { 1, 1, 1, 1 }
  elseif char == chars.vertical then
    return { 1, 0, 1, 0 }
  elseif char == chars.horizontal then
    return { 0, 1, 0, 1 }
  end
  return by_char[char] or NONE
end

-- Unicode has no character whose opposite arms differ in weight, and the ends
-- of a line are drawn as full-width strokes.
local function balance(a, b, weight)
  if a == b then
    return a, b
  elseif a > 0 and b > 0 then
    return weight, weight
  end
  return a, b
end

---@param arms integer[]
---@param mode drawit.Mode
---@return string
function M.render(arms, mode)
  local up, right, down, left = arms[1], arms[2], arms[3], arms[4]
  local vertical, horizontal = up + down > 0, left + right > 0

  if mode == "ascii" then
    local chars = config.options.chars
    if vertical and horizontal then
      return chars.cross
    end
    return vertical and chars.vertical or chars.horizontal
  end

  local weight = mode == "double" and 2 or 1
  up, down = balance(up, down, weight)
  left, right = balance(left, right, weight)
  if not horizontal then
    up = math.max(up, down)
    down = up
  elseif not vertical then
    left = math.max(left, right)
    right = left
  end
  return by_arms[up .. right .. down .. left]
end

---@param slope "down_right"|"down_left"
---@param mode drawit.Mode
function M.diagonal(slope, mode)
  if mode == "ascii" then
    return config.options.chars[slope]
  end
  return slope == "down_right" and "╲" or "╱"
end

---The character for a diagonal stroke drawn on top of `existing`.
function M.cross_diagonal(existing, slope, mode)
  local chars = config.options.chars
  local other = slope == "down_right" and "down_left" or "down_right"
  if
    existing == chars[other]
    or existing == M.diagonal(other, "single")
    or existing == chars.diagonal_cross
    or existing == "╳"
  then
    return mode == "ascii" and chars.diagonal_cross or "╳"
  end
  return M.diagonal(slope, mode)
end

return M
