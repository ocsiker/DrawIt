local M = {}

---Shows the state of DrawIt. Notification plugins replace the previous message
---with the same id, so what is on the screen is the current state.
---@param message string
function M.state(message)
  vim.notify("DrawIt " .. message, vim.log.levels.INFO, { title = "DrawIt", id = "drawit" })
end

---@param message string
function M.warn(message)
  vim.notify("DrawIt: " .. message, vim.log.levels.WARN, { title = "DrawIt" })
end

---@param message string
function M.error(message)
  vim.notify("DrawIt: " .. message, vim.log.levels.ERROR, { title = "DrawIt" })
end

return M
