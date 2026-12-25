-- Adding rows while typing, without cutting the lines that cross them.
local Canvas = require("drawit.canvas")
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

---Opens a row below or above the cursor like `o` and `O`. If lines cross it, it
---continues them and starts virtual replace mode, so that typing does not push
---them aside.
---@param above boolean
function M.open(above)
  local row, col = Canvas.cursor()
  local after = above and row - 1 or row
  if not M.crossed(after) then
    vim.api.nvim_feedkeys(vim.v.count1 .. (above and "O" or "o"), "in", false)
    return
  end
  local canvas = Canvas.new()
  local target = text_start(canvas, row, col) or col
  lines.insert_rows(canvas, after, vim.v.count1)
  while lines.is_line(canvas, after + 1, target) do
    target = target + 2
  end
  canvas:commit()
  Canvas.set_cursor(after + 1, target)
  vim.cmd.startgreplace()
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

---For an expression mapping of <CR>: opens a row below if lines cross it and no
---text would have to move down with the cursor.
---@return string keys
function M.enter()
  local row, col = Canvas.cursor()
  if M.crossed(row) then
    local canvas = Canvas.new()
    local splits = false
    for c = col, #canvas:row(row) do
      if lines.is_line(canvas, row, c) then
        break
      elseif canvas:get(row, c) ~= " " then
        splits = true
      end
    end
    if not splits then
      return vim.keycode("<Esc><Cmd>lua require('drawit.rows').open(false)<CR>")
    end
  end
  return default_enter()
end

return M
