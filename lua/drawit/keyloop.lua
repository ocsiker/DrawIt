-- Reading keys while something is moved.
local M = {}

local steps = {}
for dir, keys in pairs({
  left = { "h", "H", "<Left>" },
  down = { "j", "J", "<Down>" },
  up = { "k", "K", "<Up>" },
  right = { "l", "L", "<Right>" },
}) do
  for _, key in ipairs(keys) do
    steps[vim.keycode(key)] = dir
  end
end

---Whether no further keys are waiting. What takes long is left out otherwise, so
---that a key that is held down is not slow.
function M.is_idle()
  return vim.fn.getchar(1) == 0
end

---Reads keys until Enter or Esc.
---@param on_step fun(dir: "up"|"down"|"left"|"right", count: integer)
---@param others? table<string, function> what other keys do
---@return boolean done false if cancelled
function M.run(on_step, others)
  local count = ""
  while true do
    if M.is_idle() then
      require("drawit.colors").preview()
    end
    vim.cmd.redraw()
    local ok, key = pcall(vim.fn.getcharstr)
    if not ok or key == "\27" or key == "\3" then
      return false
    elseif key == "\r" then
      return true
    elseif key:match("^%d$") and not (key == "0" and count == "") then
      count = count .. key
    else
      if steps[key] then
        on_step(steps[key], math.min(tonumber(count) or 1, 1000))
      elseif others and others[key] then
        others[key]()
      end
      count = ""
    end
  end
end

return M
