-- Colors of boxes and of the text on lines, and hiding that text.
local Canvas = require("drawit.canvas")
local color_file = require("drawit.color_file")
local jump = require("drawit.jump")
local links = require("drawit.links")
local notify = require("drawit.notify")
local track = require("drawit.track")

local api, fn = vim.api, vim.fn
local M = {}

local namespace = api.nvim_create_namespace("drawit-colors")
local group = api.nvim_create_augroup("drawit-colors", { clear = true })

-- Above syntax and semantic tokens, below the mark of a condition and the letters
-- for jumping. A box in a box is above it.
local FILL, MOST_FILLS, SIDE, HIDDEN = 130, 19, 150, 190

-- The key, the name, and the colors on a dark and on a light background: of the
-- sides or the text, and behind them. The numbers are for terminals with 256 colors.
local palette = {
  { "r", "red", { "#f7768e", 204, "#4b2532", 52 }, { "#c4314b", 161, "#fbd5da", 224 } },
  { "o", "orange", { "#ff9e64", 215, "#4a3022", 94 }, { "#b15c00", 130, "#fde0c5", 223 } },
  { "y", "yellow", { "#e5c76b", 221, "#443c1e", 58 }, { "#8c6c00", 94, "#f8ecb8", 229 } },
  { "g", "green", { "#9ece6a", 114, "#283d25", 22 }, { "#3d7a1f", 28, "#d5efc7", 194 } },
  { "b", "blue", { "#7aa2f7", 111, "#24365f", 17 }, { "#2e5fc9", 26, "#d3e1fb", 189 } },
  { "p", "purple", { "#bb9af7", 141, "#3b2b5a", 54 }, { "#7a43c9", 92, "#e6dafa", 225 } },
  { "c", "cyan", { "#7dcfff", 117, "#1b3f4d", 23 }, { "#00758f", 30, "#c9ecf5", 195 } },
}

local by_key = {}
for _, color in ipairs(palette) do
  by_key[color[1]] = color[2]
end

---@class drawit.Colors
---@field drawing drawit.Drawing
---@field tick integer the changedtick that the drawing is of
---@field count integer the number of lines when the colors were last put on the screen
---@field hidden boolean whether the text on lines is hidden

---@type table<integer, drawit.Colors> by buffer
local buffers = {}

local function group_of(name, fill)
  return "DrawIt" .. name:sub(1, 1):upper() .. name:sub(2) .. (fill and "Fill" or "")
end

local function set_highlights()
  local light = vim.o.background == "light"
  for _, color in ipairs(palette) do
    local c = light and color[4] or color[3]
    api.nvim_set_hl(0, group_of(color[2]), { default = true, fg = c[1], ctermfg = c[2] })
    api.nvim_set_hl(0, group_of(color[2], true), { default = true, bg = c[3], ctermbg = c[4] })
  end
end

local function has_styles(items)
  for _, item in ipairs(items) do
    if item.style then
      return true
    end
  end
  return false
end

-- on the screen ------------------------------------------------------------------

-- The bytes of a row that cells are in, counted from 0, the end exclusive.
local function bytes(text, col0, col1)
  if not text:find("[^\32-\126]") then
    return math.min(col0 - 1, #text), math.min(col1, #text)
  end
  local col, byte, first = 0, 0, nil
  for _, char in ipairs(fn.split(text, "\\zs")) do
    local width = fn.strdisplaywidth(char, col)
    if col >= col1 and width > 0 then
      break
    end
    if not first and col + width >= col0 then
      first = byte
    end
    col, byte = col + width, byte + #char
  end
  return first or byte, byte
end

local function paint(buf, state, drawing)
  api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
  state.count = #drawing.text
  local function mark(row, col0, col1, opts)
    local text = drawing.text[row]
    if text then
      local first, last = bytes(text, col0, col1)
      opts.end_col = opts.hl_group and last or nil
      api.nvim_buf_set_extmark(buf, namespace, row - 1, first, opts)
    end
  end

  local filled = {}
  for _, item in ipairs(drawing.boxes) do
    local style, box = item.style, item.box
    if style and style.bg then
      filled[#filled + 1] = item
    end
    if style and style.fg then
      local hl = group_of(style.fg)
      local rows = vim.list_extend({ box.row0, box.row1 }, box.dividers or {})
      for _, row in ipairs(rows) do
        mark(row, box.col0, box.col1, { hl_group = hl, priority = SIDE })
      end
      for row = box.row0 + 1, box.row1 - 1 do
        if not vim.tbl_contains(rows, row) then
          mark(row, box.col0, box.col0, { hl_group = hl, priority = SIDE })
          mark(row, box.col1, box.col1, { hl_group = hl, priority = SIDE })
        end
      end
    end
  end
  local function area(item)
    return (item.box.row1 - item.box.row0) * (item.box.col1 - item.box.col0)
  end
  table.sort(filled, function(a, b)
    return area(a) > area(b)
  end)
  for i, item in ipairs(filled) do
    for row = item.box.row0, item.box.row1 do
      mark(row, item.box.col0, item.box.col1, {
        hl_group = group_of(item.style.bg, true),
        priority = FILL + math.min(i, MOST_FILLS),
      })
    end
  end

  for _, line in ipairs(drawing.lines) do
    for _, word in pairs(line.words) do
      if state.hidden then
        mark(word.row, word.first, word.last, {
          virt_text = { { (" "):rep(word.last - word.first + 1) } },
          virt_text_pos = "overlay",
          hl_mode = "combine",
          priority = HIDDEN,
        })
      elseif line.style then
        for kind, name in pairs(line.style) do
          mark(word.row, word.first, word.last, { hl_group = group_of(name, kind == "bg"), priority = SIDE })
        end
      end
    end
  end
end

-- following the text ---------------------------------------------------------------

-- What is in the current buffer now, with the styles it had.
local function look(state)
  local old = state.drawing
  local with_lines = state.hidden or has_styles(old.lines) or has_styles(old.lost.lines)
  return track.carry(old, track.describe(Canvas.new(), with_lines))
end

local function take(buf, state, drawing)
  state.drawing = drawing
  state.tick = api.nvim_buf_get_changedtick(buf)
  paint(buf, state, drawing)
end

---Puts the colors where their boxes and lines are after the text has changed.
function M.refresh()
  local buf = api.nvim_get_current_buf()
  local state = buffers[buf]
  if state and state.tick ~= api.nvim_buf_get_changedtick(buf) then
    take(buf, state, look(state))
  end
end

---The same while a change is not finished: a box that is covered or open for a
---moment is not forgotten.
---@param whole? boolean leave the colors as they are if a box is not found
function M.preview(whole)
  local buf = api.nvim_get_current_buf()
  local state = buffers[buf]
  if not state then
    return
  end
  local drawing = look(state)
  if not whole or #drawing.lost.boxes <= #state.drawing.lost.boxes then
    paint(buf, state, drawing)
  end
end

local function forget(buf)
  if buffers[buf] then
    buffers[buf] = nil
    api.nvim_clear_autocmds({ group = group, buffer = buf })
    if api.nvim_buf_is_valid(buf) then
      api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    end
  end
end

local function save(buf, state)
  local problem = color_file.write(buf, state.drawing)
  if problem then
    notify.warn(problem)
  end
end

-- Starts to follow the current buffer.
local function watch(buf, drawing)
  forget(buf)
  set_highlights()
  local state = { drawing = drawing, tick = -1, count = 0, hidden = false }
  buffers[buf] = state

  local function on(events, callback)
    api.nvim_create_autocmd(events, { group = group, buffer = buf, callback = callback })
  end
  on({ "TextChanged", "InsertLeave" }, function()
    -- While DrawIt is on, it aligns lines first and calls refresh() after that.
    if not require("drawit").is_active() then
      M.refresh()
    end
  end)
  on("TextChangedI", function()
    -- Colors move with what is typed in a row, but not with rows that are added.
    if api.nvim_buf_line_count(buf) ~= state.count then
      M.preview(true)
    end
  end)
  on("BufWritePost", function()
    M.refresh()
    save(buf, state)
  end)
  on("BufUnload", function()
    forget(buf)
  end)
  return state
end

api.nvim_create_autocmd("ColorScheme", { group = group, callback = set_highlights })

---Brings back the colors of the file in the current buffer.
function M.load()
  local buf = api.nvim_get_current_buf()
  forget(buf)
  local saved = color_file.read(buf)
  if saved then
    watch(buf, saved)
    M.refresh()
  end
end

-- keys -----------------------------------------------------------------------------

local function current(buf)
  return buffers[buf] or watch(buf, track.empty())
end

-- Stops following a buffer in which nothing is colored or hidden.
local function tidy(buf, state)
  local drawing = state.drawing
  local used = state.hidden
  for _, items in ipairs({ drawing.boxes, drawing.lines, drawing.lost.boxes, drawing.lost.lines }) do
    used = used or has_styles(items)
  end
  if not used then
    forget(buf)
  end
end

local function covers(line, row, col)
  for _, word in pairs(line.words) do
    if word.row == row and col >= word.first and col <= word.last then
      return true
    end
  end
  for _, cell in ipairs(line.cells) do
    if cell[1] == row and cell[2] == col then
      return true
    end
  end
  return false
end

-- The line at the cursor or whose text is there, or else the box.
local function target(drawing)
  local row, col = Canvas.cursor()
  local boxes = vim.tbl_map(function(item)
    return item.box
  end, drawing.boxes)
  if not links.on_side(boxes, row, col) then
    for _, line in ipairs(drawing.lines) do
      if covers(line, row, col) then
        if not next(line.words) then
          return nil, "there is no text on this line"
        end
        return line
      end
    end
  end
  local box, problem = links.box_at(boxes, row, col), nil
  if not box then
    box, problem = jump.choose_box(boxes)
  end
  for _, item in ipairs(drawing.boxes) do
    if item.box == box then
      return item
    end
  end
  return nil, problem
end

-- Asks for a color by its letter.
local function ask()
  local prompt = { { "Color: " } }
  for _, color in ipairs(palette) do
    prompt[#prompt + 1] = { color[1] .. " ", group_of(color[2]) }
  end
  prompt[#prompt + 1] = { " capital: fill  x: none" }
  api.nvim_echo(prompt, false, {})
  local ok, key = pcall(fn.getcharstr)
  api.nvim_echo({ { "" } }, false, {})
  return ok and key or nil
end

---Asks for a color for the box at the cursor, or for the text of the line there.
---@return string? problem
function M.pick()
  local buf = api.nvim_get_current_buf()
  local state = current(buf)
  -- Lines are looked at only if one of them has a color, so look again.
  local drawing = track.carry(state.drawing, track.describe(Canvas.new(), true))
  local item, problem = target(drawing)
  if item then
    local key = ask()
    local name = key and by_key[key:lower()]
    if name then
      item.style = vim.tbl_extend("force", item.style or {}, { [key == key:lower() and "fg" or "bg"] = name })
    elseif key == "x" then
      item.style = nil
    end
    if name or key == "x" then
      take(buf, state, drawing)
      if not vim.bo[buf].modified then
        -- Otherwise it is saved together with the text.
        save(buf, state)
      end
    end
  end
  tidy(buf, state)
  return problem
end

---Hides the text on lines, or shows it again. The text stays in the buffer.
---@param hidden? boolean the other way than it is now if not given
---@return string? problem
function M.toggle_labels(hidden)
  local buf = api.nvim_get_current_buf()
  local state = buffers[buf]
  local was = state ~= nil and state.hidden
  if hidden == nil then
    hidden = not was
  end
  if hidden == was then
    return nil
  end
  state = current(buf)
  state.hidden = hidden
  local drawing = look(state)
  if hidden then
    local found = false
    for _, line in ipairs(drawing.lines) do
      found = found or next(line.words) ~= nil
    end
    if not found then
      state.hidden = false
      tidy(buf, state)
      return "there is no text on the lines"
    end
  end
  take(buf, state, drawing)
  tidy(buf, state)
  notify.state(hidden and "text on lines hidden" or "text on lines shown")
end

return M
