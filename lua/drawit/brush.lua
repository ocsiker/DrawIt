-- Brushes: blocks of text kept in registers, pasted over the drawing or moved
-- with the mouse.
local Canvas = require("drawit.canvas")
local move = require("drawit.move")

local api, fn = vim.api, vim.fn
local M = {}

local function register_block(register)
  local block = {}
  -- A blockwise register has a type such as "\22" .. width.
  local width = tonumber(fn.getregtype(register):match("^\22(%d+)")) or 0
  for i, line in ipairs(fn.getreg(register, 1, true)) do
    block[i] = Canvas.parse(line)
    for j = #block[i] + 1, width do
      block[i][j] = " "
    end
  end
  return block
end

---Pastes a register over the text, with its top left corner under the cursor.
---@param register string
---@param opaque boolean whether blanks replace what is below them
function M.put(register, opaque)
  local row, col = Canvas.cursor()
  local canvas = Canvas.new()
  move.stamp(canvas, register_block(register), row, col, opaque)
  canvas:commit()
  Canvas.set_cursor(row, col)
end

local function mouse_cell()
  local mouse = fn.getmousepos()
  if mouse.line == 0 or mouse.winid ~= api.nvim_get_current_win() then
    return nil
  end
  return Canvas.cell({ 0, mouse.line, mouse.column, mouse.coladd })
end

---Paints with the current brush under the mouse.
---@param state drawit.State
---@param continued boolean whether this belongs to a drag that already painted
function M.paint(state, continued)
  local row, col = mouse_cell()
  if not row then
    return
  end
  if continued then
    pcall(vim.cmd.undojoin)
  end
  Canvas.set_cursor(row, col)
  M.put(state.brush, false)
end

---Picks up the last selected block so that it follows the mouse.
---@param state drawit.State
function M.move_start(state)
  local row0, col0 = Canvas.cell(fn.getpos("'<"))
  local row1, col1 = Canvas.cell(fn.getpos("'>"))
  local row, col = mouse_cell()
  if row0 == 0 or row1 == 0 or not row then
    return
  end
  state.drag = move.lift({
    row0 = row0,
    col0 = math.min(col0, col1),
    row1 = row1,
    col1 = math.max(col0, col1),
  }, { opaque = true })
  move.to(state.drag, row, col)
  Canvas.set_cursor(row, col)
end

---@param state drawit.State
function M.move_drag(state)
  local row, col = mouse_cell()
  if state.drag and row then
    move.to(state.drag, row, col)
    Canvas.set_cursor(row, col)
  end
end

---@param state drawit.State
function M.move_end(state)
  M.move_drag(state)
  state.drag = nil
end

return M
