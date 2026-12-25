-- Asking for text in a window where plugins for typing Vietnamese work too.
--
-- The input window of snacks.nvim (LazyVim) is a buffer of the type "prompt", which
-- plugins such as vietnamese.nvim leave alone. DrawIt asks for text of a drawing, so
-- its own windows get another type. Those of other plugins stay as they are.
local M = {}

---Like vim.ui.input().
---@param opts table
---@param on_confirm fun(input: string?)
function M.input(opts, on_confirm)
  -- `win` is an option of snacks.nvim. Others ignore it.
  opts = vim.tbl_extend("keep", opts, { win = { bo = { buftype = "nofile" } } })
  vim.ui.input(opts, on_confirm)
end

return M
