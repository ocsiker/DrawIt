local config = require("drawit.config")
local notify = require("drawit.notify")

local api = vim.api
local M = {}

---@class drawit.State
---@field mode drawit.Mode
---@field erase boolean
---@field brush string register painted with shift + left mouse button
---@field maps table mappings to undo, see keymaps.lua
---@field mode_autocmd integer
---@field align fun() puts lines back in their columns after an edit
---@field before fun(): string[]? the text before the edit that is not aligned yet
---@field settle fun() takes the text as it is, without aligning anything
---@field connected? { cell: integer[], tick: integer } the line drawn last between two boxes
---@field drag? drawit.Drag
---@field virtualedit? string the value found when drawing started
---@field window? { win: integer, virtualedit: string }

---@type table<integer, drawit.State> by buffer
local states = {}

local group = api.nvim_create_augroup("drawit", { clear = true })

local function current()
  return states[api.nvim_get_current_buf()]
end

---Text for a statusline; empty when DrawIt is off in the current buffer.
---@return string
function M.status()
  local state = current()
  if not state then
    return ""
  end
  return state.erase and "DRAW: [ERASE]" or "DRAW: [ON]"
end

---Whether DrawIt is on in the current buffer.
---@return boolean
function M.is_active()
  return current() ~= nil
end

local function update_status()
  vim.g.DrawItState = M.status()
  vim.cmd.redrawstatus()
end

-- 'virtualedit' belongs to the window, so it is set only while the cursor is in
-- a buffer that is being drawn in.
local function enter(state)
  if not state.window then
    local win = api.nvim_get_current_win()
    local scope = { scope = "local", win = win }
    local value = api.nvim_get_option_value("virtualedit", scope)
    if not state.virtualedit then
      state.virtualedit = value
    elseif value == "all" then
      -- A split of the drawing window has copied our setting.
      value = state.virtualedit
    end
    state.window = { win = win, virtualedit = value }
    api.nvim_set_option_value("virtualedit", "all", scope)
  end
end

local function leave(state)
  local window = state.window
  state.window = nil
  if window and api.nvim_win_is_valid(window.win) then
    api.nvim_set_option_value("virtualedit", window.virtualedit, { scope = "local", win = window.win })
  end
end

-- Aligns lines after text was edited. What is compared with is the text after the
-- last edit that is dealt with, so it does not matter which command it was.
local function watch_edits(buf, state)
  local tick, text, change

  local function last_change()
    return vim.fn.undotree().seq_last
  end

  function state.before()
    return text
  end

  function state.settle()
    if config.options.auto_align and api.nvim_buf_is_valid(buf) and api.nvim_buf_get_changedtick(buf) ~= tick then
      tick = api.nvim_buf_get_changedtick(buf)
      text = api.nvim_buf_get_lines(buf, 0, -1, false)
      change = api.nvim_buf_call(buf, last_change)
    end
  end

  function state.align()
    if states[buf] ~= state or api.nvim_get_current_buf() ~= buf then
      return
    end
    -- Undo and redo do not add a change. They bring back text that was aligned.
    if
      config.options.auto_align
      and text
      and api.nvim_buf_get_changedtick(buf) ~= tick
      and last_change() ~= change
      and vim.bo[buf].modifiable
    then
      require("drawit.repair").after_edit(text)
    end
    state.settle()
    require("drawit.colors").refresh()
  end

  state.settle()
  local block = false
  state.mode_autocmd = api.nvim_create_autocmd("ModeChanged", {
    group = group,
    pattern = { "*:no*", "*:[vV\22]*" },
    callback = function()
      block = vim.v.event.new_mode:sub(1, 1) == "\22"
    end,
  })
  api.nvim_create_autocmd("InsertEnter", {
    group = group,
    buffer = buf,
    callback = function()
      -- After rows were added or removed there is nothing to compare rows with.
      if text and #text ~= api.nvim_buf_line_count(buf) then
        state.settle()
      end
    end,
  })
  api.nvim_create_autocmd("TextChanged", { group = group, buffer = buf, callback = state.align })
  api.nvim_create_autocmd("InsertLeave", {
    group = group,
    buffer = buf,
    callback = function()
      if block then
        -- The text gets to the other rows of a block only after this event.
        vim.schedule(state.align)
      else
        state.align()
      end
      block = false
    end,
  })
end

-- Maps a key with a snacks.nvim toggle, so that which-key shows whether DrawIt
-- is on. Returns false without snacks.nvim.
local function map_toggle(key)
  local snacks = rawget(_G, "Snacks")
  if not (snacks and snacks.toggle) then
    return false
  end
  snacks
    .toggle({
      id = "drawit",
      name = "DrawIt",
      get = M.is_active,
      set = function(on)
        if on then
          M.start()
        else
          M.stop()
        end
      end,
      notify = false,
    })
    :map(key)
  return true
end

---@param opts? drawit.Config
function M.setup(opts)
  config.setup(opts)
  local key = config.options.toggle_key
  if key and not map_toggle(key) then
    vim.keymap.set("n", key, function()
      M.toggle()
    end, { desc = "Toggle DrawIt" })
  end
  -- Keys that were mapped to the command show the state too. lazy.nvim may map
  -- them after it has called setup().
  vim.schedule(function()
    for _, map in ipairs(api.nvim_get_keymap("n")) do
      local rhs = (map.rhs or ""):lower()
      if rhs == "<cmd>drawit toggle<cr>" or rhs == ":drawit toggle<cr>" then
        map_toggle(map.lhs)
      end
    end
  end)
end

-- Lines that have not changed are not drawn again, so the marks of conditions would
-- keep the color they had before.
local function redraw()
  vim.cmd("redraw!")
end

---Starts drawing in the current buffer, or changes the mode if already started.
---@param mode? string "ascii", "single" or "double"
function M.start(mode)
  local buf = api.nvim_get_current_buf()
  if mode and mode ~= "" then
    local name = config.normalize_mode(mode)
    if not name then
      notify.error(("unknown mode %q"):format(mode))
      return
    end
    mode = name
  else
    mode = nil
  end

  local state = states[buf]
  if state then
    state.mode = mode or state.mode
    notify.state("on (" .. state.mode .. " lines)")
    return
  end
  if not vim.bo[buf].modifiable then
    notify.error("this buffer is not modifiable")
    return
  end

  state = { mode = mode or config.options.mode, erase = false, brush = "a", maps = {} }
  states[buf] = state
  enter(state)
  require("drawit.highlight").setup(function(other)
    return states[other] ~= nil
  end)

  local keymaps = require("drawit.keymaps")
  keymaps.set(buf, state)
  api.nvim_buf_create_user_command(buf, "SetBrush", function(args)
    M.set_brush(args.args, args.range > 0)
  end, { nargs = 1, range = true, desc = "DrawIt: set the brush register" })

  api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = group,
    buffer = buf,
    callback = function()
      enter(state)
      state.settle()
      update_status()
    end,
  })
  api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
    group = group,
    buffer = buf,
    callback = function()
      leave(state)
      vim.g.DrawItState = ""
    end,
  })
  watch_edits(buf, state)
  api.nvim_create_autocmd("LspAttach", {
    group = group,
    buffer = buf,
    callback = function()
      -- Other LspAttach handlers may map K and friends; run after them.
      vim.schedule(function()
        if states[buf] == state then
          keymaps.set(buf, state)
        end
      end)
    end,
  })
  api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    callback = function()
      states[buf] = nil
      api.nvim_del_autocmd(state.mode_autocmd)
    end,
  })

  update_status()
  redraw()
  notify.state("on (" .. state.mode .. " lines)")
end

---Stops drawing in the current buffer and restores options and mappings.
function M.stop()
  local buf = api.nvim_get_current_buf()
  local state = states[buf]
  if state then
    -- The key that shows it again is about to go.
    require("drawit.colors").toggle_labels(false)
    states[buf] = nil
    api.nvim_clear_autocmds({ group = group, buffer = buf })
    api.nvim_del_autocmd(state.mode_autocmd)
    require("drawit.keymaps").del(buf, state)
    api.nvim_buf_del_user_command(buf, "SetBrush")
    leave(state)
    update_status()
    redraw()
  end
  notify.state("off")
end

---@param mode? string
function M.toggle(mode)
  if current() then
    M.stop()
  else
    M.start(mode)
  end
end

function M.toggle_erase()
  local state = current()
  if state then
    state.erase = not state.erase
    update_status()
    notify.state(state.erase and "erasing" or "on (" .. state.mode .. " lines)")
  end
end

---Selects the register that shift + left mouse button paints with.
---@param register string a letter
---@param yank? boolean also yank the last visual selection into it
function M.set_brush(register, yank)
  local state = current()
  if not state then
    return
  end
  if not register:match("^%a$") then
    notify.error("a brush is a register from a to z")
    return
  end
  state.brush = register:lower()
  if yank then
    vim.cmd.normal({ 'gv"' .. state.brush .. "y", bang = true })
  end
end

return M
