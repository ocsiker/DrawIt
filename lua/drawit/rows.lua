-- Adding rows while typing, without cutting the lines that cross them.
local Canvas = require("drawit.canvas")
local config = require("drawit.config")
local lines = require("drawit.lines")

local M = {}

-- The column where text starts next to a cell, or nil if a line comes first.
local function text_start(canvas, row, col)
  local start
  for c = math.min(col, #canvas:row(row)), 1, -1 do
    if lines.is_line(canvas, row, c) then
      break
    elseif canvas:get(row, c) ~= " " then
      start = c
    end
  end
  if start then
    return start
  end
  for c = col + 1, #canvas:row(row) do
    if lines.is_line(canvas, row, c) then
      return nil
    elseif canvas:get(row, c) ~= " " then
      return c
    end
  end
end

---Whether lines go from a row to the next one.
---@param row integer
---@return boolean
function M.crossed(row)
  return next(lines.bridges(Canvas.new(), row)) ~= nil
end

-- Adds rows, continues the lines that cross them, and puts the cursor where text
-- starts next to `col` on `row`.
local function add_rows(canvas, row, col, after, count)
  local target = text_start(canvas, row, col) or col
  lines.insert_rows(canvas, after, count)
  while lines.is_line(canvas, after + 1, target) do
    target = target + 2
  end
  return target
end

local function start_typing(row, col)
  Canvas.set_cursor(row, col)
  if config.options.auto_align then
    vim.cmd.startinsert()
  else
    -- Without aligning afterwards, typing must not push the sides aside.
    vim.cmd.startgreplace()
  end
end

---Opens a row below or above the cursor like `o` and `O`. If lines cross it, it
---continues them.
---@param above boolean
function M.open(above)
  local row, col = Canvas.cursor()
  local after = above and row - 1 or row
  if not M.crossed(after) then
    vim.api.nvim_feedkeys(vim.v.count1 .. (above and "O" or "o"), "in", false)
    return
  end
  local canvas = Canvas.new()
  local target = add_rows(canvas, row, col, after, vim.v.count1)
  canvas:commit()
  start_typing(after + 1, target)
end

-- What <CR> did before DrawIt mapped it.
local function default_enter()
  for _, map in ipairs(vim.api.nvim_get_keymap("i")) do
    if map.lhs == "<CR>" and map.expr == 1 then
      local ok, keys
      if map.callback then
        ok, keys = pcall(map.callback)
      else
        ok, keys = pcall(vim.api.nvim_eval, map.rhs)
      end
      if ok and type(keys) == "string" then
        return map.replace_keycodes == 1 and vim.keycode(keys) or keys
      end
    end
  end
  return "\r"
end

---Starts a new row in the frame, with the text after the cursor on it. This runs
---after insert mode has ended, when the sides that typing had pushed aside are
---back in place. So a side can now be where the cursor was.
---@param col integer where the cursor was
---@param anchor integer the last cell before it that is not blank
function M.next_row(col, anchor)
  local row = vim.fn.line(".")
  local canvas = Canvas.new()
  for c = anchor + 1, col do
    if lines.is_line(canvas, row, c) then
      col = math.max(anchor + 1, c - 1)
      break
    end
  end

  local rest = {}
  for c = col, #canvas:row(row) do
    if lines.is_line(canvas, row, c) then
      break
    end
    rest[#rest + 1] = canvas:get(row, c)
  end
  local text = vim.trim(table.concat(rest))
  local target = add_rows(canvas, row, col, row, 1)
  if text ~= "" then
    for i = 0, #rest - 1 do
      canvas:set(row, col + i, " ")
    end
    local at = target
    for _, char in ipairs(Canvas.parse(text)) do
      if char ~= "" then
        canvas:set(row + 1, at, char)
        at = at + vim.fn.strdisplaywidth(char)
      end
    end
  end
  canvas:commit()
  start_typing(row + 1, target)
end

---Does what <CR> does in insert mode: starts a new row in the frame if lines cross
---it. This must not be an expression mapping, because those are evaluated before
---the characters typed just before are in the text.
function M.enter()
  local row, col = Canvas.cursor()
  if not M.crossed(row) then
    vim.api.nvim_feedkeys(default_enter(), "in", false)
    return
  end
  local canvas = Canvas.new()
  local anchor = col - 1
  while anchor > 0 and canvas:get(row, anchor) == " " do
    anchor = anchor - 1
  end
  local keys = ("<Esc><Cmd>lua require('drawit.rows').next_row(%d, %d)<CR>"):format(col, anchor)
  vim.api.nvim_feedkeys(vim.keycode(keys), "in", false)
end

return M
