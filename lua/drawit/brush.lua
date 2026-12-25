-- Brushes: blocks of text kept in registers, pasted over the drawing or moved
-- with the mouse.
local Canvas = require("drawit.canvas")

local api, fn = vim.api, vim.fn
local M = {}

-- Puts rows of cells on the canvas.
local function stamp(canvas, block, row, col, opaque)
  for i, cells in ipairs(block) do
    for j, char in ipairs(cells) do
      if char ~= "" and (opaque or char ~= " ") then
        canvas:set(row + i - 1, col + j - 1, char)
      end
    end
  end
end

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
  stamp(canvas, register_block(register), row, col, opaque)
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

---@class drawit.Drag
---@field block string[][]
---@field base table<integer, string> lines as they are without the block
---@field row integer
---@field col integer

local function drag_to(drag, row, col)
  pcall(vim.cmd.undojoin)
  local height = #drag.block
  for r = drag.row, drag.row + height - 1 do
    api.nvim_buf_set_lines(0, r - 1, r, false, { drag.base[r] })
  end
  local missing = row + height - 1 - api.nvim_buf_line_count(0)
  if missing > 0 then
    api.nvim_buf_set_lines(0, -1, -1, false, fn["repeat"]({ "" }, missing))
  end
  for r = row, row + height - 1 do
    drag.base[r] = drag.base[r] or api.nvim_buf_get_lines(0, r - 1, r, false)[1]
  end
  local canvas = Canvas.new()
  stamp(canvas, drag.block, row, col, true)
  canvas:commit()
  drag.row, drag.col = row, col
  Canvas.set_cursor(row, col)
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
  col0, col1 = math.min(col0, col1), math.max(col0, col1)

  local canvas = Canvas.new()
  local block, base = {}, {}
  for r = row0, row1 do
    local cells = {}
    for c = col0, col1 do
      cells[#cells + 1] = canvas:get(r, c)
    end
    for c = col0, col1 do
      canvas:set(r, c, " ")
    end
    block[#block + 1] = cells
  end
  canvas:commit()
  for r = row0, row1 do
    base[r] = api.nvim_buf_get_lines(0, r - 1, r, false)[1]
  end
  state.drag = { block = block, base = base, row = row0, col = col0 }
  drag_to(state.drag, row, col)
end

---@param state drawit.State
function M.move_drag(state)
  local row, col = mouse_cell()
  if state.drag and row then
    drag_to(state.drag, row, col)
  end
end

---@param state drawit.State
function M.move_end(state)
  M.move_drag(state)
  state.drag = nil
end

return M
