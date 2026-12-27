-- Buffer-local mappings that exist only while DrawIt is on. Buffer-local
-- mappings they replace (such as K from an LSP client) are put back afterwards.
local Canvas = require("drawit.canvas")
local brush = require("drawit.brush")
local colors = require("drawit.colors")
local columns = require("drawit.columns")
local condition = require("drawit.condition")
local condition_mark = require("drawit.condition_mark")
local config = require("drawit.config")
local connect = require("drawit.connect")
local draw = require("drawit.draw")
local endpoint = require("drawit.endpoint")
local erase_box = require("drawit.erase_box")
local jump = require("drawit.jump")
local key_mark = require("drawit.key_mark")
local label = require("drawit.label")
local lines = require("drawit.lines")
local move = require("drawit.move")
local notify = require("drawit.notify")
local relation = require("drawit.relation")
local repair = require("drawit.repair")
local rows = require("drawit.rows")
local shapes = require("drawit.shapes")
local surround = require("drawit.surround")
local titled = require("drawit.titled")
local typed = require("drawit.typed")

local fn = vim.fn
local M = {}

local function read_key(prompt)
  vim.api.nvim_echo({ { prompt } }, false, {})
  local ok, key = pcall(fn.getcharstr)
  vim.api.nvim_echo({ { "" } }, false, {})
  if ok and fn.strcharlen(key) == 1 and not key:find("[%c\128]") then
    return key
  end
end

-- Ends visual mode and returns the two ends of the selection.
---@return drawit.Region
local function take_selection()
  local row0, col0 = Canvas.cell(fn.getpos("v"))
  local row1, col1 = Canvas.cursor()
  vim.cmd.normal({ "\27", bang = true })
  return { row0 = row0, col0 = col0, row1 = row1, col1 = col1 }
end

-- Runs a shape between the two ends of the selection.
local function visual(shape)
  return function(state)
    local region = take_selection()
    shape(region, state)
    Canvas.set_cursor(region.row1, region.col1)
  end
end

-- The selected cells, or nil in normal mode. Lines are taken whole unless the
-- selection is a block or within one line.
local function selected_cells()
  local mode = fn.mode()
  if mode == "n" then
    return nil
  end
  local region = take_selection()
  if mode == "V" or mode == "v" and region.row0 ~= region.row1 then
    region.col0, region.col1 = 1, math.huge
  end
  return region
end

local function put(opaque)
  return function()
    local register = read_key("Register: ")
    if register and register:match("^[%w\"*+%-]$") then
      brush.put(register, opaque)
    end
  end
end

-- A line between the ends of the selection, or in normal mode between two boxes.
local function connector(desc, opts)
  local draw_selected = visual(function(region, state)
    shapes[opts.arrow and "arrow" or "line"](region, state, opts.other)
  end)
  return {
    mode = { "n", "x" },
    desc = desc,
    run = function(state)
      if fn.mode() ~= "n" then
        draw_selected(state)
        return
      end
      local problem = connect.connect(state, opts)
      if problem then
        notify.warn(problem)
      end
    end,
  }
end

-- `insert`: also in insert mode with the option `insert_mode`. `typed`: if the key
-- is a letter, it is typed where text is expected.
---@type table<string, { mode: string|string[], desc: string, run: fun(state: drawit.State), insert?: boolean, typed?: boolean }>
local actions = {
  toggle_erase = {
    mode = "n",
    desc = "Toggle erase",
    run = function()
      require("drawit").toggle_erase()
    end,
  },
  erase_line = {
    mode = { "n", "x" },
    desc = "Erase line",
    run = function()
      local region = selected_cells()
      if region then
        lines.erase_region(region)
        return
      end
      local problem = lines.erase(false)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  erase_figure = {
    mode = "n",
    desc = "Erase connected lines",
    run = function()
      local problem = lines.erase(true)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  erase_box = {
    mode = "n",
    desc = "Erase box",
    run = function()
      local problem = erase_box.erase(false)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  erase_frame = {
    mode = "n",
    desc = "Erase sides of box",
    run = function()
      local problem = erase_box.erase(true)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  surround = {
    mode = { "n", "x" },
    desc = "Box around text",
    run = function(state)
      local problem = surround.surround(selected_cells(), state)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  titled_box = {
    mode = { "n", "x" },
    desc = "Box with title",
    run = function(state)
      local problem = titled.titled(selected_cells(), state)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  condition = {
    mode = { "n", "x" },
    desc = "Box for a condition",
    run = function(state)
      local problem = condition.condition(selected_cells(), state)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  relation = {
    mode = "n",
    desc = "Relation to a primary key",
    run = function(state)
      local problem = relation.relate(state)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  align_columns = {
    mode = "n",
    desc = "Line up columns",
    run = function()
      local problem = columns.align()
      if problem then
        notify.warn(problem)
      end
    end,
  },
  move = {
    mode = { "n", "x" },
    desc = "Move frame",
    run = function()
      local problem = move.interactive(selected_cells())
      if problem then
        notify.warn(problem)
      end
    end,
  },
  fill = {
    mode = "n",
    desc = "Fill area",
    run = function()
      local char = read_key("Fill with: ")
      if not char then
        return
      elseif fn.strdisplaywidth(char) ~= 1 then
        notify.warn("can only fill with a single-width character")
      elseif not shapes.fill(char) then
        notify.warn("the area around the cursor is not closed")
      end
    end,
  },
  canvas = {
    mode = "n",
    desc = "Add blank lines below",
    run = function()
      local count = vim.v.count
      if count == 0 then
        count = tonumber(fn.input("How many lines under the cursor? ")) or 0
      end
      local canvas = Canvas.new()
      lines.insert_rows(canvas, fn.line("."), count)
      canvas:commit()
    end,
  },
  repair = {
    mode = "n",
    desc = "Repair drawing",
    run = function()
      local problem = repair.repair()
      if problem then
        notify.warn(problem)
      end
    end,
  },
  open_below = {
    mode = "n",
    desc = "Open row below",
    run = function()
      rows.open(false)
    end,
  },
  open_above = {
    mode = "n",
    desc = "Open row above",
    run = function()
      rows.open(true)
    end,
  },
  enter = { mode = "i", desc = "New row", run = rows.enter },
  put_brush = { mode = "n", desc = "Put register, blanks transparent", run = put(false) },
  replace_brush = { mode = "n", desc = "Put register, blanks opaque", run = put(true) },
  stop = {
    mode = "n",
    desc = "Stop drawing",
    run = function()
      require("drawit").stop()
    end,
  },
  box = { mode = "x", desc = "Box", run = visual(shapes.box) },
  line = connector("Line", { arrow = false }),
  arrow = connector("Arrow", { arrow = true }),
  line_other = connector("Line, other style", { arrow = false, other = true }),
  arrow_other = connector("Arrow, other style", { arrow = true, other = true }),
  move_end = {
    mode = "n",
    desc = "Move end of line",
    run = function(state)
      local problem = endpoint.interactive(state)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  label = {
    mode = "n",
    desc = "Text on a line",
    run = function(state)
      local problem = label.edit(state)
      if problem then
        notify.warn(problem)
      end
    end,
  },
  color = {
    mode = "n",
    desc = "Color of box or text on a line",
    run = function()
      local problem = colors.pick()
      if problem then
        notify.warn(problem)
      end
    end,
  },
  toggle_labels = {
    mode = "n",
    desc = "Toggle text on lines",
    run = function()
      local problem = colors.toggle_labels()
      if problem then
        notify.warn(problem)
      end
    end,
  },
  jump = {
    mode = { "n", "x" },
    desc = "Jump to a box or line",
    run = function()
      local problem = jump.pick()
      if problem then
        notify.warn(problem)
      end
    end,
  },
  help = {
    mode = { "n", "x" },
    desc = "Show all keys",
    run = function(state)
      require("drawit.help").open(state)
    end,
  },
  ellipse = { mode = "x", desc = "Ellipse", run = visual(shapes.ellipse) },
}

for name, mark in pairs({ foreign = "FK", primary = "PK" }) do
  actions[name .. "_key"] = {
    mode = "n",
    desc = "Toggle " .. name .. " key",
    run = function()
      local problem = key_mark.toggle(mark)
      if problem then
        notify.warn(problem)
      end
    end,
  }
end

for _, kind in ipairs({ "box", "line" }) do
  for name, sign in pairs({ next = 1, prev = -1 }) do
    actions[name .. "_" .. kind] = {
      mode = "n",
      desc = (sign == 1 and "Next " or "Previous ") .. kind,
      run = function()
        local problem = jump.jump(kind, sign * vim.v.count1)
        if problem then
          notify.warn(problem)
        end
      end,
    }
  end
end

for _, dir in ipairs({ "left", "right", "up", "down", "up_left", "up_right", "down_left", "down_right" }) do
  local name = dir:gsub("_", " ")
  actions["draw_" .. dir] = {
    mode = "n",
    insert = true,
    desc = "Draw " .. name,
    run = function(state)
      draw.draw(dir, vim.v.count1, state)
    end,
  }
end

for _, dir in ipairs({ "up_left", "up_right", "down_left", "down_right" }) do
  actions["insert_draw_" .. dir] = {
    mode = "i",
    typed = true,
    desc = "Draw " .. dir:gsub("_", " "),
    run = function(state)
      draw.draw(dir, 1, state)
    end,
  }
end

for _, dir in ipairs({ "left", "right", "up", "down" }) do
  actions["move_" .. dir] = {
    mode = "n",
    insert = true,
    desc = "Move " .. dir .. " without drawing",
    run = function()
      draw.move(dir, vim.v.count1)
    end,
  }
  actions["arrow_" .. dir] = {
    mode = "n",
    desc = "Arrowhead " .. dir,
    run = function()
      draw.arrow(dir)
    end,
  }
  actions["fat_arrow_" .. dir] = {
    mode = "n",
    desc = "Fat arrowhead " .. dir,
    run = function(state)
      draw.fat_arrow(dir, state)
    end,
  }
end

local mouse = {
  { "n", "<S-LeftMouse>", "Paint with brush", function(state) brush.paint(state, false) end },
  { "n", "<S-LeftDrag>", "Paint with brush", function(state) brush.paint(state, true) end },
  { "n", "<S-LeftRelease>", "Paint with brush", function() end },
  { "n", "<C-LeftMouse>", "Move selected block", brush.move_start },
  {
    "x",
    "<C-LeftMouse>",
    "Move selected block",
    function(state)
      vim.cmd.normal({ "\27", bang = true })
      brush.move_start(state)
    end,
  },
  { "n", "<C-LeftDrag>", "Move selected block", brush.move_drag },
  { "n", "<C-LeftRelease>", "Move selected block", brush.move_end },
}

---Replaces <leader> and <localleader>, which maparg() does not know.
---@param lhs string
---@return string
function M.expand(lhs)
  local function leader(name)
    local value = vim.g[name]
    value = (value == nil or value == "") and "\\" or value
    return function()
      return (value:gsub("^<$", "<lt>"))
    end
  end
  lhs = lhs:gsub("<[lL][oO][cC][aA][lL][lL][eE][aA][dD][eE][rR]>", leader("maplocalleader"))
  return (lhs:gsub("<[lL][eE][aA][dD][eE][rR]>", leader("mapleader")))
end

-- Runs something that draws. Edits from before it are aligned first, and what it
-- draws is left as it is.
local function drawing(state, run)
  if fn.mode():sub(1, 1) == "i" or fn.mode():sub(1, 1) == "R" then
    return run(state)
  end
  state.align()
  local buf = vim.api.nvim_get_current_buf()
  local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local result = run(state)
  if vim.api.nvim_get_current_buf() == buf then
    condition_mark.center_changed(before)
  end
  state.settle()
  if vim.api.nvim_get_current_buf() == buf then
    colors.refresh()
  end
  return result
end

---@type table<integer, drawit.State> by buffer
local active = {}

-- Types a letter or runs its action. The letter has to come from an expression
-- mapping, because plugins for typing Vietnamese ignore it if it is fed.
local function type_or_run(name, key, state)
  return function()
    if typed.is_text(state.before()) then
      return key == "<" and "<lt>" or key
    end
    return ("<Cmd>lua require('drawit.keymaps').run_typed(%q, %d)<CR>"):format(name, key:byte())
  end
end

---Runs the action of a letter, unless it turns out to be text: the expression
---mapping can be evaluated before the characters typed just before are in the
---buffer, as in a macro.
---@param name string
---@param byte integer
function M.run_typed(name, byte)
  local state = active[vim.api.nvim_get_current_buf()]
  if not state or typed.is_text(state.before()) then
    vim.api.nvim_feedkeys(string.char(byte), "in", false)
    return
  end
  drawing(state, actions[name].run)
end

---Sets the mappings. Can be called again to take back keys that something else
---has mapped in the meantime.
---@param buf integer
---@param state drawit.State
function M.set(buf, state)
  local options = config.options
  active[buf] = state

  local function map(mode, lhs, rhs, desc, expr)
    lhs = M.expand(lhs)
    local id = mode .. lhs
    local current = vim.api.nvim_buf_call(buf, function()
      return fn.maparg(lhs, mode, false, true)
    end)
    local mapped = current.buffer == 1
    if mapped and state.maps[id] and current.desc == "DrawIt: " .. desc then
      return
    end
    state.maps[id] = { mode = mode, lhs = lhs, previous = mapped and current or nil }
    vim.keymap.set(mode, lhs, rhs, {
      buffer = buf,
      silent = true,
      nowait = true,
      expr = expr,
      desc = "DrawIt: " .. desc,
    })
  end

  for name, keys in pairs(options.keymaps or {}) do
    local action = actions[name]
    local function run()
      return drawing(state, action.run)
    end
    for _, lhs in ipairs(type(keys) == "table" and keys or { keys or nil }) do
      for _, mode in ipairs(type(action.mode) == "table" and action.mode or { action.mode }) do
        if action.typed and lhs:match("^[\33-\126]$") then
          map(mode, lhs, type_or_run(name, lhs, state), action.desc, true)
        else
          map(mode, lhs, run, action.desc)
        end
      end
      if options.insert_mode and action.insert and lhs:match("^<.+>$") and not lhs:lower():find("leader>") then
        map("i", lhs, run, action.desc)
      end
    end
  end

  if options.mouse then
    for _, m in ipairs(mouse) do
      map(m[1], m[2], function()
        drawing(state, m[4])
      end, m[3])
    end
    map("n", "<LeftDrag>", "<C-v><LeftDrag>", "Select block")
  end
end

---@param buf integer
---@param state drawit.State
function M.del(buf, state)
  vim.api.nvim_buf_call(buf, function()
    for _, map in pairs(state.maps) do
      pcall(vim.keymap.del, map.mode, map.lhs, { buffer = buf })
      if map.previous then
        fn.mapset(map.mode, false, map.previous)
      end
    end
  end)
  state.maps = {}
  active[buf] = nil
end

return M
