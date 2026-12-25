-- Boxes for a condition in a flowchart: a box with "<?>" in its upper side.
local Canvas = require("drawit.canvas")
local jump = require("drawit.jump")
local links = require("drawit.links")
local mark = require("drawit.condition_mark")
local surround = require("drawit.surround")
local titled = require("drawit.titled")
local widen = require("drawit.widen")

local M = {}

-- So that the mark has room beside a line that ends anywhere on its side.
local MIN_WIDTH = 9

local function add(box)
  local canvas = Canvas.new()
  local short = MIN_WIDTH - (box.col1 - box.col0 + 1)
  if short > 0 then
    widen.insert(canvas, widen.places(canvas, box.row0, box.row1, box.col1), short)
  end
  if not mark.put(canvas, box.row0, box.col0, box.col1 + math.max(short, 0)) then
    return "there is no room for <?> on this box"
  end
  canvas:commit()
end

---Makes a box for a condition from the selection or the text at the cursor, or from
---what the user types. In a box, adds the mark or removes it.
---@param region drawit.Region?
---@param state drawit.State
---@return string? problem
function M.condition(region, state)
  local canvas = Canvas.new()
  local row, col = Canvas.cursor()
  if not region then
    local box = links.box_at(jump.boxes(canvas), row, col)
    if box then
      local problem
      if mark.find(canvas, box.row0, box.col0, box.col1) then
        mark.remove(canvas, box.row0, box.col0, box.col1)
        canvas:commit()
      else
        problem = add(box)
      end
      Canvas.set_cursor(row, col)
      return problem
    elseif not titled.is_on_text(canvas, row, col) then
      titled.ask("Condition: ", state, function(texts)
        local box = titled.draw(row, col, texts, state.mode, false)
        add(box)
        Canvas.set_cursor(box.row0 + 1, box.col0 + 2)
      end)
      return nil
    end
  end

  local problem = surround.surround(region, state)
  if problem then
    return problem
  end
  row, col = Canvas.cursor()
  problem = add(links.box_at(jump.boxes(Canvas.new()), row, col))
  Canvas.set_cursor(row, col)
  return problem
end

return M
