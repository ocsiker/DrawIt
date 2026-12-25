-- Finds the boxes and lines of a drawing again after the text has changed.
--
-- A color belongs to a box, not to a place in the text: nearly every key replaces
-- whole lines, which would take extmarks away. So a drawing is described before and
-- after a change, and what is the same box or line in both keeps its style and id.
local jump = require("drawit.jump")
local label = require("drawit.label")
local links = require("drawit.links")

local M = {}

---@class drawit.Style
---@field fg? string name of a color, for the sides of a box or for text on a line
---@field bg? string the same for what is behind it

---@class drawit.Item a box or a line
---@field row integer the upper left corner, or the first cell
---@field col integer
---@field text string stands for the text, but does not contain it
---@field style? drawit.Style

---@class drawit.Drawing
---@field boxes table[] items, with `id` and `box`
---@field lines table[] items, with `from` and `to` (ids of boxes or 0), `cells` and `words`
---@field text? string[] the lines of the buffer
---@field lost { boxes: table[], lines: table[] } what had a style and is gone
---@field next_id integer

-- Colors are kept in a file outside of the project, where the text has no business.
local function digest(words)
  local text = vim.trim(table.concat(words, "\n"))
  return text == "" and "" or vim.fn.sha256(text):sub(1, 16)
end

local function text_of(canvas, box)
  local words = {}
  for row = box.row0 + 1, box.row1 - 1 do
    if not (box.dividers and vim.tbl_contains(box.dividers, row)) then
      local text = table.concat(vim.list_slice(canvas:row(row), box.col0 + 1, box.col1 - 1))
      text = vim.trim(text:gsub("%s+", " "))
      if text ~= "" then
        words[#words + 1] = text
      end
    end
  end
  return digest(words)
end

---The lines that lead to a box, each of them once, with the text on them.
---@param canvas drawit.Canvas
---@param boxes table[]
---@return { cells: integer[][], from?: table, to?: table, words: table }[]
function M.lines(canvas, boxes)
  local result, seen = {}, {}
  for _, box in ipairs(boxes) do
    for _, found in ipairs(links.attached(canvas, boxes, box)) do
      -- Lines join at their ends, so the middle is on this one only.
      local cell = found.cells[math.ceil(#found.cells / 2)]
      local line = links.trace(canvas, boxes, cell[1], cell[2])
      if line then
        local a, b = line.cells[1], line.cells[#line.cells]
        local id = table.concat({ a[1], a[2], b[1], b[2], #line.cells }, ":")
        if not seen[id] then
          seen[id] = true
          line.words = label.existing(canvas, boxes, line)
          result[#result + 1] = line
        end
      end
    end
  end
  return result
end

---Describes the current buffer. Nothing has a style yet.
---@param canvas drawit.Canvas
---@param with_lines boolean
---@return drawit.Drawing
function M.describe(canvas, with_lines)
  local drawing = { boxes = {}, lines = {}, lost = { boxes = {}, lines = {} }, next_id = 1 }
  drawing.text = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local boxes, items = jump.boxes(canvas), {}
  for _, box in ipairs(boxes) do
    local item = { row = box.row0, col = box.col0, text = text_of(canvas, box), box = box }
    items[box] = item
    table.insert(drawing.boxes, item)
  end
  for _, line in ipairs(with_lines and M.lines(canvas, boxes) or {}) do
    local words = {}
    for _, word in pairs(line.words) do
      words[#words + 1] = word.text
    end
    -- The start and the end can change places.
    table.sort(words)
    local cell = line.cells[1]
    table.insert(drawing.lines, {
      row = cell[1],
      col = cell[2],
      text = digest(words),
      cells = line.cells,
      words = line.words,
      from = items[line.from],
      to = items[line.to],
    })
  end
  return drawing
end

-- Pairs what has the same key. The first keys say the most, so they come first.
-- on_pair() is called with each pair.
local function pair(old, new, keys, on_pair)
  local taken = {}
  for _, key_of in ipairs(keys) do
    local groups = {}
    local function add(items, side)
      for _, item in ipairs(items) do
        local key = not taken[item] and key_of(item)
        if key then
          groups[key] = groups[key] or { old = {}, new = {} }
          table.insert(groups[key][side], item)
        end
      end
    end
    add(old, "old")
    add(new, "new")
    for _, group in pairs(groups) do
      local function take(i, j)
        local from, to = table.remove(group.old, i), table.remove(group.new, j)
        taken[from], taken[to] = true, true
        on_pair(from, to)
      end
      if #group.old == #group.new then
        -- They are in reading order, also after all of them have moved.
        while #group.old > 0 do
          take(1, 1)
        end
      end
      while #group.old > 0 and #group.new > 0 do
        local best_i, best_j, least
        for i, a in ipairs(group.old) do
          for j, b in ipairs(group.new) do
            local distance = 2 * math.abs(a.row - b.row) + math.abs(a.col - b.col)
            if not least or distance < least then
              best_i, best_j, least = i, j, distance
            end
          end
        end
        take(best_i, best_j)
      end
    end
  end
  local function rest(items)
    return vim.tbl_filter(function(item)
      return not taken[item]
    end, items)
  end
  return rest(old), rest(new)
end

local function by_place(item)
  return item.row .. ":" .. item.col
end

local function by_place_and_text(item)
  return by_place(item) .. ":" .. item.text
end

local function by_text(item)
  return item.text ~= "" and item.text or nil
end

local function by_text_or_size(item)
  local box = item.box
  return by_text(item) or ("%d:%d"):format(box.row1 - box.row0, box.col1 - box.col0)
end

local function by_ends(line)
  return math.min(line.from, line.to) .. ":" .. math.max(line.from, line.to)
end

local function by_ends_and_text(line)
  return by_ends(line) .. ":" .. line.text
end

-- Where rows are after others were added or removed above them.
local function row_shift(before, after)
  if not before then
    return function(row)
      return row
    end
  end
  local most = math.min(#before, #after)
  local first = 0
  while first < most and before[first + 1] == after[first + 1] do
    first = first + 1
  end
  local last = 0
  while last < most - first and before[#before - last] == after[#after - last] do
    last = last + 1
  end
  return function(row)
    return row > #before - last and row + #after - #before or row
  end
end

local function moved(items, shift)
  return vim.tbl_map(function(item)
    local copy = vim.tbl_extend("force", {}, item)
    copy.row = shift(item.row)
    return copy
  end, items)
end

local function styled(items)
  return vim.tbl_filter(function(item)
    return item.style ~= nil
  end, items)
end

---Gives the boxes and lines of a new description the styles and ids they had in
---the old one, which is not changed.
---@param old drawit.Drawing
---@param new drawit.Drawing
---@return drawit.Drawing new
function M.carry(old, new)
  local shift = row_shift(old.text, new.text)
  new.next_id = old.next_id

  local function carry(kind, keys, lost_keys, on_pair)
    local function keep(from, to)
      to.style = from.style
      on_pair(from, to)
    end
    local gone, left = pair(moved(old[kind], shift), new[kind], keys, keep)
    -- Undo, or repairing a box, brings back what was gone.
    local still_gone
    still_gone, left = pair(moved(old.lost[kind], shift), left, lost_keys, keep)
    new.lost[kind] = vim.list_extend(still_gone, styled(gone))
    return left
  end

  local box_keys = { by_place_and_text, by_text_or_size, by_place }
  local created = carry("boxes", box_keys, box_keys, function(from, to)
    to.id = from.id
  end)
  for _, item in ipairs(created) do
    item.id = new.next_id
    new.next_id = new.next_id + 1
  end

  for _, line in ipairs(new.lines) do
    line.from, line.to = line.from and line.from.id or 0, line.to and line.to.id or 0
  end
  carry("lines", { by_ends_and_text, by_ends, by_text, by_place }, { by_ends_and_text, by_text }, function() end)
  return new
end

---@return drawit.Drawing
function M.empty()
  return { boxes = {}, lines = {}, lost = { boxes = {}, lines = {} }, next_id = 1 }
end

return M
