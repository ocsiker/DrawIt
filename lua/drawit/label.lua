-- Text on a line between two boxes: at both ends, such as "1" and "N" for a
-- relation in a database, and in the middle.
local Canvas = require("drawit.canvas")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local lines = require("drawit.lines")
local notify = require("drawit.notify")
local widen = require("drawit.widen")

local api, fn = vim.api, vim.fn
local M = {}

local function inside(box, row, col)
  return row >= box.row0 and row <= box.row1 and col >= box.col0 and col <= box.col1
end

local function on_side(boxes, row, col)
  for _, box in ipairs(boxes) do
    if inside(box, row, col) and (row == box.row0 or row == box.row1 or col == box.col0 or col == box.col1) then
      return box
    end
  end
end

local function is_text(canvas, row, col)
  return canvas:get(row, col) ~= " " and not lines.is_line(canvas, row, col)
end

-- following a line ------------------------------------------------------------

-- Follows a line from a cell until it ends or reaches a box. Where lines cross,
-- it goes straight on. Returns the cells after the first one, and the box.
local function follow(canvas, boxes, row, col, dir)
  local cells, seen = {}, { [row .. ":" .. col] = true }
  while true do
    local found = lines.connections(canvas, row, col)
    if #cells > 0 and not found[dir] then
      local turn
      for name in pairs(found) do
        if name ~= dirs[dir].opposite then
          if turn then
            -- It ends on another line.
            return cells
          end
          turn = name
        end
      end
      if not turn then
        return cells, on_side(boxes, row + dirs[dir].row, col + dirs[dir].col)
      end
      dir = turn
    end
    row, col = row + dirs[dir].row, col + dirs[dir].col
    local box = on_side(boxes, row, col)
    if box or seen[row .. ":" .. col] then
      return cells, box
    end
    seen[row .. ":" .. col] = true
    cells[#cells + 1] = { row, col, dir = dir }
    if found[dir] == "head" then
      return cells, on_side(boxes, row + dirs[dir].row, col + dirs[dir].col)
    end
  end
end

-- The line at a cell. The first cell is where an arrow comes from, or else the
-- left or upper end.
---@return { cells: integer[][], from: table?, to: table? }?
local function trace(canvas, boxes, row, col)
  local head = lines.heads[canvas:get(row, col)]
  if head and lines.is_line(canvas, row, col) then
    local back = dirs[dirs[head].opposite]
    row, col = row + back.row, col + back.col
  end
  if on_side(boxes, row, col) then
    -- An arrow that is only a head, or a side of a box.
    if not head then
      return nil
    end
    local d = dirs[head]
    row, col = row + d.row, col + d.col
    return {
      cells = { { row, col } },
      from = on_side(boxes, row - d.row, col - d.col),
      to = on_side(boxes, row + d.row, col + d.col),
    }
  end

  local found = lines.connections(canvas, row, col)
  local first, second
  for _, name in ipairs({ "left", "up", "right", "down" }) do
    if found[name] then
      if not first then
        first = name
      elseif not second and (name == dirs[first].opposite or not found[dirs[first].opposite]) then
        second = name
      end
    end
  end
  if not first then
    return nil
  end
  local ahead, to = follow(canvas, boxes, row, col, first)
  local behind, from = {}, nil
  if second then
    behind, from = follow(canvas, boxes, row, col, second)
  else
    local d = dirs[dirs[first].opposite]
    from = on_side(boxes, row + d.row, col + d.col)
  end

  local cells = {}
  for i = #behind, 1, -1 do
    cells[#cells + 1] = { behind[i][1], behind[i][2] }
  end
  cells[#cells + 1] = { row, col }
  for _, cell in ipairs(ahead) do
    cells[#cells + 1] = { cell[1], cell[2] }
  end

  local a, b = cells[1], cells[#cells]
  local head_a = lines.heads[canvas:get(a[1], a[2])] ~= nil
  local head_b = lines.heads[canvas:get(b[1], b[2])] ~= nil
  local backwards = head_a and not head_b
  if head_a == head_b then
    backwards = b[2] < a[2] or b[2] == a[2] and b[1] < a[1]
  end
  if backwards then
    local reversed = {}
    for i = #cells, 1, -1 do
      reversed[#reversed + 1] = cells[i]
    end
    cells, from, to = reversed, to, from
  end
  return { cells = cells, from = from, to = to }
end

-- The straight parts of a line, without the corners between them.
local function parts_of(canvas, cells)
  local parts = {}
  local function is_level(i)
    local a, b = cells[i], cells[i + 1] or cells[i - 1]
    if b then
      return a[1] == b[1]
    end
    local head = lines.heads[canvas:get(a[1], a[2])]
    return head == "left" or head == "right" or not head and glyphs.arms(canvas:get(a[1], a[2]))[2] > 0
  end
  local part
  for i, cell in ipairs(cells) do
    local before, after = cells[i - 1], cells[i + 1]
    if before and after and before[1] ~= after[1] and before[2] ~= after[2] then
      part = nil
    else
      if not part then
        part = { level = is_level(i), row0 = cell[1], row1 = cell[1], col0 = cell[2], col1 = cell[2] }
        parts[#parts + 1] = part
      end
      part.row0, part.row1 = math.min(part.row0, cell[1]), math.max(part.row1, cell[1])
      part.col0, part.col1 = math.min(part.col0, cell[2]), math.max(part.col1, cell[2])
    end
  end
  return parts
end

-- text that is there already --------------------------------------------------

-- Finds the text along a line. Returns the cells it covers and its words by place.
local function existing(canvas, boxes, line)
  local anchor = line.cells[1]
  -- Text in a box belongs to the box, unless the line is in there too.
  local function is_label(row, col)
    if row < 1 or col < 1 or not is_text(canvas, row, col) then
      return false
    end
    for _, box in ipairs(boxes) do
      if inside(box, row, col) and not inside(box, anchor[1], anchor[2]) then
        return false
      end
    end
    return true
  end
  local function phrase(row, col)
    local first, last = col, col
    while is_label(row, first - 1) or is_label(row, first - 2) and canvas:get(row, first - 1) == " " do
      first = first - 1
    end
    while is_label(row, last + 1) or is_label(row, last + 2) and canvas:get(row, last + 1) == " " do
      last = last + 1
    end
    return first, last
  end

  local found, seen = {}, {}
  for _, part in ipairs(parts_of(canvas, line.cells)) do
    for row = part.row0, part.row1 do
      for col = part.col0, part.col1 do
        local near = part.level and { { row - 1, col }, { row + 1, col } } or { { row, col + 2 }, { row, col - 2 } }
        for _, cell in ipairs(near) do
          if is_label(cell[1], cell[2]) then
            local first, last = phrase(cell[1], cell[2])
            local id = cell[1] .. ":" .. first
            -- Longer text next to the line is not written on it.
            local fits = not part.level or first >= part.col0 - 1 and last <= part.col1 + 1
            if fits and not seen[id] then
              seen[id] = true
              found[#found + 1] = { row = cell[1], first = first, last = last, level = part.level }
            end
          end
        end
      end
    end
  end

  -- How far the text is from an end of the line.
  local function distance(text, cell)
    local across = math.max(text.first - cell[2], cell[2] - text.last, 0)
    return across + 2 * math.max(0, math.abs(text.row - cell[1]) - (text.level and 1 or 0))
  end
  local a, b = line.cells[1], line.cells[#line.cells]
  local words = {}
  for _, text in ipairs(found) do
    local chars = {}
    for col = text.first, text.last do
      chars[#chars + 1] = canvas:get(text.row, col)
    end
    text.text = table.concat(chars)
    local to_a, to_b = distance(text, a), distance(text, b)
    local place = to_a <= 2 and to_a <= to_b and "from" or to_b <= 2 and "to" or "middle"
    if words[place] then
      place = not words.middle and "middle" or nil
    end
    if place then
      words[place] = text
    end
  end
  return words
end

-- writing ----------------------------------------------------------------------

local function width_of(text)
  return fn.strdisplaywidth(text)
end

local function put(canvas, row, col, text)
  for _, char in ipairs(Canvas.parse(text)) do
    if char ~= "" then
      canvas:set(row, col, char)
      col = col + width_of(char)
    end
  end
end

-- Whether text fits in a place without touching other text.
local function is_free(canvas, row, first, last)
  if row < 1 or first < 1 then
    return false
  end
  for col = first, last do
    if canvas:get(row, col) ~= " " then
      return false
    end
  end
  for _, col in ipairs({ first - 2, first - 1, last + 1, last + 2 }) do
    if col >= 1 and is_text(canvas, row, col) then
      return false
    end
  end
  return true
end

-- What one part of a line needs for its texts, in cells or rows.
local function needed(part, texts)
  local need = 0
  for _, place in ipairs({ "from", "middle", "to" }) do
    if texts[place] then
      need = need + (part.level and width_of(texts[place]) + 2 or 1)
    end
  end
  return need
end

-- Decides which text goes on which part: the ends on the first and last one, the
-- middle on the longest one that has room.
local function assign(parts, words)
  local texts = {}
  for i = 1, #parts do
    texts[i] = {}
  end
  texts[1].from = words.from
  texts[#parts].to = words.to
  if words.middle then
    local best, most
    for i, part in ipairs(parts) do
      local length = part.level and part.col1 - part.col0 + 1 or (part.row1 - part.row0 + 1)
      local with = vim.tbl_extend("force", texts[i], { middle = words.middle })
      local room = length - needed(part, with)
      -- Making a row is cheaper than making many columns.
      local score = room >= 0 and 1000 + (part.level and 500 or 0) + room or room
      if not best or score > most then
        best, most = i, score
      end
    end
    texts[best].middle = words.middle
  end
  return texts
end

local function plain(like, vertical, mode)
  local weight = mode == "double" and 2 or 1
  local arms = vertical and { weight, 0, weight, 0 } or { 0, weight, 0, weight }
  return glyphs.render(arms, #like == 1 and "ascii" or mode == "ascii" and "single" or mode)
end

-- Makes a part longer. Returns a cell that is on the line afterwards.
local function lengthen(canvas, part, count, mode)
  local like = canvas:get(part.row0, part.col0)
  local head = lines.heads[like]
  if part.level then
    local col = head == "left" and part.col0 + 1 or part.col0
    widen.insert(canvas, widen.places(canvas, part.row0, part.row0, col), count)
    for c = col, col + count - 1 do
      canvas:set(part.row0, c, plain(like, false, mode))
    end
    canvas:commit()
    return { part.row0, col }
  end
  local after = head == "up" and part.row0 or part.row0 - 1
  lines.insert_rows(canvas, after, count)
  for row = after + 1, after + count do
    canvas:set(row, part.col0, plain(like, true, mode))
  end
  canvas:commit()
  return { after + 1, part.col0 }
end

-- The best free place for a text beside a part, or nil.
local function find_place(canvas, part, text, place, ideal)
  local width = width_of(text)
  local best, least
  local function try(row, col, first, last, cost)
    if (not best or cost < least) and is_free(canvas, row, first, last) then
      best, least = { row = row, col = col, text = text }, cost
    end
  end
  if part.level then
    for col = part.col0, part.col1 - width + 1 do
      local away = math.abs(col - ideal)
      if place == "middle" or away <= 4 then
        try(part.row0 - 1, col, col, col + width - 1, away)
        try(part.row0 + 1, col, col, col + width - 1, away + 3)
      end
    end
  else
    for row = part.row0, part.row1 do
      local away = 2 * math.abs(row - ideal)
      if place == "middle" or away <= 2 then
        try(row, part.col0 + 2, part.col0 + 1, part.col0 + 1 + width, away)
        try(row, part.col0 - 1 - width, part.col0 - 1 - width, part.col0 - 1, away + 1)
      end
    end
  end
  return best
end

-- Writes the texts of one part. Returns the first one that found no place.
local function write(canvas, part, texts, forward)
  -- From left to right, or from top to bottom.
  local first, last = forward and "from" or "to", forward and "to" or "from"
  local low, high = part.row0, part.row1
  if part.level then
    low, high = part.col0 + 1, part.col1 - 1
  end
  local function size(place)
    return texts[place] and (part.level and width_of(texts[place]) + 2 or 1) or 0
  end
  local ideal = {
    [first] = low,
    [last] = part.level and texts[last] and high - width_of(texts[last]) + 1 or high,
  }
  if texts.middle then
    local from, to = low + size(first), high - size(last)
    ideal.middle = math.floor((from + to + (part.level and 1 - width_of(texts.middle) or 0)) / 2)
  end
  for _, place in ipairs({ "from", "to", "middle" }) do
    if texts[place] then
      local spot = find_place(canvas, part, texts[place], place, ideal[place])
      if not spot then
        return texts[place]
      end
      put(canvas, spot.row, spot.col, spot.text)
    end
  end
end

-- Which way the line goes through a part at one of its ends.
local function goes_forward(line, part, texts, single)
  local a, b = line.cells[1], line.cells[#line.cells]
  if single then
    return part.level and a[2] <= b[2] or not part.level and a[1] <= b[1]
  end
  local cell = texts.from and a or b
  local at_start = part.level and cell[2] == part.col0 or not part.level and cell[1] == part.row0
  return at_start == (texts.from ~= nil)
end

-- Tries to write all texts, making room where needed.
local function write_all(cell, words, mode)
  local rows_added = false
  -- Making room moves things, so start over after that.
  for _ = 1, 8 do
    local canvas = Canvas.new()
    local line = trace(canvas, jump.boxes(canvas), cell[1], cell[2])
    local parts = line and parts_of(canvas, line.cells) or {}
    if #parts == 0 then
      return false
    end
    local again
    for i, texts in ipairs(assign(parts, words)) do
      local part = parts[i]
      local length = part.level and part.col1 - part.col0 + 1 or part.row1 - part.row0 + 1
      local short = needed(part, texts) - length
      local failed
      if short <= 0 and next(texts) then
        failed = write(canvas, part, texts, goes_forward(line, part, texts, #parts == 1))
      end
      if short > 0 or failed then
        -- What is written so far is not kept.
        local clean = Canvas.new()
        if short > 0 then
          again = lengthen(clean, part, short, mode)
        elseif not part.level then
          widen.insert(clean, widen.places(clean, part.row0, part.row1, part.col0 + 1), width_of(failed) + 2)
          clean:commit()
          again = { part.row0, part.col0 }
        elseif not rows_added then
          rows_added = true
          lines.insert_rows(clean, part.row0 - 1, 1)
          clean:commit()
          again = { part.row0 + 1, part.col0 }
        else
          again = lengthen(clean, part, width_of(failed) + 2, mode)
        end
        break
      end
    end
    if not again then
      canvas:commit()
      return true
    end
    cell = again
  end
  return false
end

---Puts texts on the line at a cell and removes those that were there.
---@param cell integer[]
---@param words { from?: string, middle?: string, to?: string }
---@param mode drawit.Mode
---@return string? problem in which case nothing has changed
function M.set(cell, words, mode)
  local before = api.nvim_buf_get_lines(0, 0, -1, false)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  local boxes = jump.boxes(canvas)
  local line = trace(canvas, boxes, cell[1], cell[2])
  if line then
    for _, text in pairs(existing(canvas, boxes, line)) do
      for c = text.first, text.last do
        canvas:set(text.row, c, " ")
      end
    end
    canvas:commit()
    if not next(words) or write_all(cell, words, mode) then
      return nil
    end
  end
  api.nvim_buf_set_lines(0, 0, -1, false, before)
  Canvas.set_cursor(row, col)
  return "there is no room for this text on the line"
end

-- asking ------------------------------------------------------------------------

local function name_of(canvas, box)
  if box then
    for row = box.row0 + 1, box.row1 - 1 do
      local text = vim.trim(table.concat(vim.list_slice(canvas:row(row), box.col0 + 1, box.col1 - 1)))
      if text ~= "" then
        return fn.strcharpart(text, 0, 20)
      end
    end
  end
  return "?"
end

---Splits "1 | has | N". Text without a "|" goes in the middle.
---@param input string
---@return { from?: string, middle?: string, to?: string }
function M.parse(input)
  local fields = vim.tbl_map(vim.trim, vim.split(input, "|", { plain = true }))
  local words = {}
  if #fields == 1 then
    words.middle = fields[1]
  elseif #fields == 2 then
    words.from, words.to = fields[1], fields[2]
  else
    words.from, words.middle, words.to = fields[1], fields[2], fields[3]
  end
  for place, text in pairs(words) do
    words[place] = text ~= "" and text or nil
  end
  return words
end

---Asks for the texts of the line at the cursor. If the cursor is not on a line,
---takes the one that was just drawn, or lets the user choose one by letter.
---@param state drawit.State
---@return string? problem
function M.edit(state)
  local canvas = Canvas.new()
  local boxes = jump.boxes(canvas)
  local row, col = Canvas.cursor()
  local cell = { row, col }
  local line = lines.is_line(canvas, row, col) and trace(canvas, boxes, row, col)
  if not line then
    local latest = state.connected
    if latest and latest.tick == api.nvim_buf_get_changedtick(0) then
      cell = latest.cell
    else
      local problem
      cell, problem = jump.choose_line()
      if not cell then
        return problem
      end
    end
    line = trace(canvas, boxes, cell[1], cell[2])
  end
  if not line then
    return "text can only be put on a line with straight parts"
  end

  local words = existing(canvas, boxes, line)
  local default = ""
  if next(words) then
    local function text(place)
      return words[place] and words[place].text or ""
    end
    default = ("%s | %s | %s"):format(text("from"), text("middle"), text("to"))
  end
  local buf, tick = api.nvim_get_current_buf(), api.nvim_buf_get_changedtick(0)
  vim.ui.input({
    prompt = ("%s to %s (start | middle | end): "):format(name_of(canvas, line.from), name_of(canvas, line.to)),
    default = default,
  }, function(input)
    if not input then
      return
    end
    vim.schedule(function()
      if api.nvim_get_current_buf() ~= buf or api.nvim_buf_get_changedtick(buf) ~= tick then
        notify.warn("the buffer has changed, nothing was written")
        return
      end
      local problem = M.set(cell, M.parse(input), state.mode)
      if problem then
        notify.warn(problem)
      end
      state.settle()
    end)
  end)
end

return M
