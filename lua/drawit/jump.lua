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
    local char = canvas:get(r, c)
    -- Relations between two tables can go around an area, which is not a box.
    return glyphs.arms(char)[index] > 0 and (canvas:real(r, c) == char or canvas:is_condition(r, c))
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

-- Joins boxes that are on top of each other and share a whole side, such as the
-- title and the content of one box. The cells of a table with more than one
-- column stay as they are.
local function join_sections(boxes)
  local by_left, by_right, by_top = {}, {}, {}
  for _, box in ipairs(boxes) do
    by_left[box.col0] = by_left[box.col0] or {}
    by_right[box.col1] = by_right[box.col1] or {}
    table.insert(by_left[box.col0], box)
    table.insert(by_right[box.col1], box)
    by_top[key(box.row0, box.col0)] = box
  end
  local function is_cell(box)
    for _, others in ipairs({ by_left[box.col1] or {}, by_right[box.col0] or {} }) do
      for _, other in ipairs(others) do
        if other.row0 < box.row1 and other.row1 > box.row0 then
          return true
        end
      end
    end
    return false
  end

  -- Where one box stands right on top of another, the lower side of the first one
  -- seems to be the upper side of a box too, because "+" has arms on all sides.
  local function is_seam(box)
    local next_box = by_top[key(box.row0 + 1, box.col0)]
    return next_box ~= nil and next_box.col1 == box.col1 and next_box.row1 == box.row1
  end

  local result, joined = {}, {}
  -- Boxes are in the order of their first rows, so upper sections come first.
  for _, box in ipairs(boxes) do
    if not joined[box] and not is_seam(box) then
      local whole = box
      local below = by_top[key(box.row1, box.col0)]
      while below and below.col1 == box.col1 and not is_seam(below) and not is_cell(box) and not is_cell(below) do
        joined[below] = true
        local dividers = vim.list_extend({ below.row0 }, whole.dividers or {})
        whole = { row0 = box.row0, col0 = box.col0, row1 = below.row1, col1 = box.col1, dividers = dividers }
        below = by_top[key(below.row1, box.col0)]
      end
      result[#result + 1] = whole
    end
  end
  return result
end

---All boxes in the buffer. One with a title is a single box; `dividers` are the
---rows of the lines that go across it.
---@param canvas drawit.Canvas
---@return { row0: integer, col0: integer, row1: integer, col1: integer, dividers?: integer[] }[]
function M.boxes(canvas)
  local boxes = {}
  local count = api.nvim_buf_line_count(0)
  for row = 1, count do
    for col = 1, #canvas:row(row) do
      boxes[#boxes + 1] = box_at(canvas, row, col, count)
    end
  end
  return join_sections(boxes)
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
    local target = text or first
    if target then
      -- Its label goes on the corner, so that the text stays readable.
      targets[#targets + 1] = { target[1], target[2], label = { box.row0, box.col0 } }
    end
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
    for _, row in ipairs(box.dividers or {}) do
      for col = box.col0, box.col1 do
        sides[key(row, col)] = true
      end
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
      -- A line can also be just an arrowhead between two boxes.
      local least = lines.heads[canvas:get(row, col)] and 1 or 2
      if not seen[key(row, col)] and size(row, col) >= least then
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

local KEYS = "asdfghjklqwertyuiopzxcvbnm"
local namespace = api.nvim_create_namespace("drawit-jump")

-- The first and last row on the screen.
local function visible_rows()
  local first, last = vim.fn.line("w0"), vim.fn.line("w$")
  if last < first then
    -- Neovim 0.10 does not always know it when keys are typed quickly.
    last = math.min(first + api.nvim_win_get_height(0) - 1, api.nvim_buf_line_count(0))
  end
  return first, last
end

-- Whether a cell is on the screen.
local function is_visible(row, col, first, last)
  if row < first or row > last or vim.fn.foldclosed(row) ~= -1 then
    return false
  end
  local view = vim.fn.winsaveview()
  local info = vim.fn.getwininfo(api.nvim_get_current_win())[1]
  return vim.wo.wrap or col > view.leftcol and col <= view.leftcol + info.width - info.textoff
end

-- The closest first.
local function sort_targets(targets)
  table.sort(targets, function(a, b)
    if a.distance ~= b.distance then
      return a.distance < b.distance
    end
    return a.label[1] < b.label[1] or a.label[1] == b.label[1] and a.label[2] < b.label[2]
  end)
end

-- The boxes and lines on the screen, except the one at the cursor, the closest to the cursor first.
local function visible_targets(first, last)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local found = {}
  for kind, targets in pairs({ box = box_targets(canvas), line = line_targets(canvas) }) do
    for _, target in ipairs(targets) do
      local label = target.label or target
      local here = target[1] == row and target[2] == col
      if not here and is_visible(label[1], label[2], first, last) then
        found[#found + 1] = {
          kind = kind,
          row = target[1],
          col = target[2],
          label = { label[1], label[2] },
          -- Cells are about twice as high as they are wide.
          distance = math.abs(target[1] - row) * 2 + math.abs(target[2] - col),
        }
      end
    end
  end
  sort_targets(found)
  return found
end

-- Gives every target a key, or two keys if there are more targets than keys.
local function assign_keys(targets)
  for i, target in ipairs(targets) do
    if #targets <= #KEYS then
      target.keys = KEYS:sub(i, i)
    else
      local first, second = math.floor((i - 1) / #KEYS) + 1, (i - 1) % #KEYS + 1
      target.keys = KEYS:sub(first, first) .. KEYS:sub(second, second)
    end
  end
  return vim.list_slice(targets, 1, #KEYS * #KEYS)
end

local function show(targets, typed, first, last)
  api.nvim_buf_clear_namespace(0, namespace, 0, -1)
  api.nvim_buf_set_extmark(0, namespace, first - 1, 0, {
    end_row = last,
    end_col = 0,
    strict = false,
    hl_group = "Comment",
    hl_eol = true,
    priority = 5000,
  })
  for _, target in ipairs(targets) do
    if vim.startswith(target.keys, typed) then
      local byte = vim.fn.virtcol2col(0, target.label[1], target.label[2])
      api.nvim_buf_set_extmark(0, namespace, target.label[1] - 1, math.max(0, byte - 1), {
        virt_text = {
          { target.keys:sub(#typed + 1), target.kind == "box" and "DrawItLabelBox" or "DrawItLabelLine" },
        },
        virt_text_pos = "overlay",
        priority = 5001,
      })
    end
  end
  vim.cmd.redraw()
end

-- Shows the letters and waits for one. Returns nil if another key is typed.
local function choose(targets, first, last)
  targets = assign_keys(targets)
  api.nvim_set_hl(0, "DrawItLabelBox", { default = true, link = "IncSearch" })
  api.nvim_set_hl(0, "DrawItLabelLine", { default = true, link = "Substitute" })

  local buf = api.nvim_get_current_buf()
  local typed, chosen = "", nil
  local ok, err = pcall(function()
    while not chosen do
      show(targets, typed, first, last)
      local got, key = pcall(vim.fn.getcharstr)
      if not got then
        return
      end
      typed = typed .. key
      local possible = false
      for _, target in ipairs(targets) do
        chosen = target.keys == typed and target or chosen
        possible = possible or vim.startswith(target.keys, typed)
      end
      if not possible then
        return
      end
    end
  end)
  api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
  if not ok then
    error(err, 0)
  end
  return chosen
end

---Shows a letter on every box and line on the screen, and moves the cursor to the
---one whose letter is typed. Any other key cancels.
---@return string? problem
function M.pick()
  local first, last = visible_rows()
  local targets = visible_targets(first, last)
  if #targets == 0 then
    return "there is no other box or line on the screen"
  end
  local chosen = choose(targets, first, last)
  if chosen then
    vim.cmd("normal! m'")
    Canvas.set_cursor(chosen.row, chosen.col)
  end
end

---Lets the user choose one of some boxes by letter.
---@param boxes table[] as returned by boxes()
---@param unlikely? table one of them that gets the last letter
---@return table? box nil if cancelled
---@return string? problem
function M.choose_box(boxes, unlikely)
  local first, last = visible_rows()
  local row, col = Canvas.cursor()
  local targets = {}
  for _, box in ipairs(boxes) do
    if is_visible(box.row0, box.col0, first, last) then
      targets[#targets + 1] = {
        kind = "box",
        box = box,
        label = { box.row0, box.col0 },
        distance = box == unlikely and math.huge
          or math.abs((box.row0 + box.row1) / 2 - row) * 2 + math.abs((box.col0 + box.col1) / 2 - col),
      }
    end
  end
  if #targets == 0 then
    return nil, "there is no other box on the screen"
  end
  sort_targets(targets)
  local chosen = choose(targets, first, last)
  return chosen and chosen.box
end

---Lets the user choose a line on the screen by letter. A single one is taken
---without asking.
---@return integer[]? cell a cell on the line, nil if cancelled
---@return string? problem
function M.choose_line()
  local first, last = visible_rows()
  local targets = vim.tbl_filter(function(target)
    return target.kind == "line"
  end, visible_targets(first, last))
  if #targets == 0 then
    return nil, "there is no line on the screen"
  end
  local chosen = #targets == 1 and targets[1] or choose(targets, first, last)
  return chosen and { chosen.row, chosen.col }
end

return M
