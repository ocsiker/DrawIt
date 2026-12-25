-- Colors the marks of conditions in the buffers that are being drawn in.
local Canvas = require("drawit.canvas")
local condition_mark = require("drawit.condition_mark")

local api = vim.api
local M = {}

local namespace = api.nvim_create_namespace("drawit-condition")

local function on_line(_, _, buf, row)
  local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  local first, last = line:find(condition_mark.PATTERN)
  if not first then
    return
  end
  local cells = Canvas.parse(line)
  while first do
    if condition_mark.at(cells, #Canvas.parse(line:sub(1, first - 1)) + 1) then
      api.nvim_buf_set_extmark(buf, namespace, row, first - 1, {
        end_col = last,
        hl_group = "DrawItCondition",
        ephemeral = true,
        priority = 200, -- above syntax, below the letters for jumping
      })
    end
    first, last = line:find(condition_mark.PATTERN, last + 1)
  end
end

---@param is_active fun(buf: integer): boolean
function M.setup(is_active)
  api.nvim_set_hl(0, "DrawItCondition", { default = true, link = "DiagnosticWarn" })
  api.nvim_set_decoration_provider(namespace, {
    on_win = function(_, _, buf)
      return is_active(buf)
    end,
    on_line = on_line,
  })
end

return M
