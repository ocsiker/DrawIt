-- A window that lists the keys, as they are configured.
local config = require("drawit.config")

local api, fn = vim.api, vim.fn
local M = {}

-- { title, { description, action names... }... }
local sections = {
  {
    "Draw",
    { "draw left, down, up, right", "draw_left", "draw_down", "draw_up", "draw_right" },
    { "draw diagonally", "draw_up_left", "draw_up_right", "draw_down_left", "draw_down_right" },
    {
      "draw diagonally in insert mode",
      "insert_draw_up_left",
      "insert_draw_up_right",
      "insert_draw_down_left",
      "insert_draw_down_right",
    },
    { "move without drawing", "move_left", "move_down", "move_up", "move_right" },
    { "arrowheads", "arrow_left", "arrow_right", "arrow_up", "arrow_down" },
    { "fat arrowheads", "fat_arrow_left", "fat_arrow_right", "fat_arrow_up", "fat_arrow_down" },
  },
  {
    "Go to",
    { "box or line on the screen, by letter", "jump" },
    { "next, previous box", "next_box", "prev_box" },
    { "next, previous line", "next_line", "prev_line" },
  },
  {
    "Select with <C-v>, then",
    { "box", "box" },
    { "line   %s", "line" },
    { "arrow  %s", "arrow" },
    { "line and arrow   %s", "line_other", "arrow_other" },
    { "ellipse", "ellipse" },
    { "box around the selected text", "surround" },
    { "the same, first row is the title", "titled_box" },
    { "the same, for a condition", "condition" },
    { "erase the selected lines, keep text", "erase_line" },
    { "move the selection", "move" },
  },
  {
    "In a box, connect it to another one",
    { "arrow  %s", "arrow" },
    { "line   %s", "line" },
    { "arrow and line   %s", "arrow_other", "line_other" },
  },
  {
    "Change",
    { "box around the text at the cursor", "surround" },
    { "box with a title, new or from text or a box", "titled_box" },
    { "box for a condition, or <?> on or off", "condition" },
    { "mark a row in a box as foreign, primary key", "foreign_key", "primary_key" },
    { "connect a foreign key, or change a relation", "relation" },
    { "line up names, types and keys in a box", "align_columns" },
    { "move the frame at the cursor", "move" },
    { "erase the line at the cursor", "erase_line" },
    { "erase everything connected to it", "erase_figure" },
    { "erase the box at the cursor, not its lines", "erase_box" },
    { "erase only the sides of the box", "erase_frame" },
    { "erase mode on or off", "toggle_erase" },
    { "text at the ends and in the middle of a line", "label" },
    { "hide or show the text on all lines", "toggle_labels" },
    { "color of a box, or of the text on a line", "color" },
    { "move the start or end of a line along its box", "move_end" },
    { "repair the drawing", "repair" },
    { "fill an area", "fill" },
    { "new row, lines are continued", "open_below", "open_above" },
    { "blank rows below", "canvas" },
    { "put a register, blanks transparent or not", "put_brush", "replace_brush" },
  },
  { "DrawIt", { "stop", "stop" }, { "this list", "help" } },
}

local function first_key(name)
  local keys = (config.options.keymaps or {})[name]
  if type(keys) == "table" then
    -- The shortest one, such as H rather than <Left>.
    keys = vim.deepcopy(keys)
    table.sort(keys, function(a, b)
      return #a < #b
    end)
    keys = keys[1]
  end
  return keys and require("drawit.keymaps").expand(keys) or nil
end

---@param state drawit.State
---@return string[] lines
---@return integer[] titles indices of the lines that are titles
function M.lines(state)
  local styles = { elbow = "+--", direct = "\\__" }
  local usual = config.options.connectors
  local other = usual == "elbow" and "direct" or "elbow"

  local rows, width = {}, 0
  for _, section in ipairs(sections) do
    local entries = {}
    for i = 2, #section do
      local entry = section[i]
      local keys = {}
      for j = 2, #entry do
        keys[#keys + 1] = first_key(entry[j])
      end
      if #keys > 0 then
        local style = entry[2]:find("_other$") and other or usual
        local text = entry[1]:gsub("%%s", function()
          return ("(%s %s)"):format(style, styles[style])
        end)
        local shown = table.concat(keys, " ")
        width = math.max(width, fn.strdisplaywidth(shown))
        entries[#entries + 1] = { shown, text }
      end
    end
    if #entries > 0 then
      rows[#rows + 1] = section[1]
      vim.list_extend(rows, entries)
    end
  end

  local result, titles = {}, {}
  for _, row in ipairs(rows) do
    if type(row) == "string" then
      if #result > 0 then
        result[#result + 1] = ""
      end
      result[#result + 1] = " " .. row
      titles[#titles + 1] = #result
    else
      local padding = (" "):rep(width - fn.strdisplaywidth(row[1]))
      result[#result + 1] = ("   %s%s   %s "):format(row[1], padding, row[2])
    end
  end
  vim.list_extend(result, { "", (" Line style: %s   (:DInrml  :DIsngl  :DIdbl) "):format(state.mode) })
  return result, titles
end

---@param state drawit.State
function M.open(state)
  if fn.mode() ~= "n" then
    vim.cmd.normal({ "\27", bang = true })
  end
  local content, titles = M.lines(state)
  local width = 0
  for _, line in ipairs(content) do
    width = math.max(width, fn.strdisplaywidth(line))
  end

  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(buf, 0, -1, false, content)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "drawit-help"
  local namespace = api.nvim_create_namespace("drawit-help")
  for _, line in ipairs(titles) do
    api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, { line_hl_group = "Title" })
  end

  width = math.min(width, vim.o.columns - 4)
  local height = math.min(#content, math.max(1, vim.o.lines - 6))
  local win = api.nvim_open_win(buf, true, {
    relative = "editor",
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    width = width,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " DrawIt keys ",
    title_pos = "center",
    footer = " q or Esc to close ",
    footer_pos = "center",
  })

  local function close()
    if api.nvim_win_is_valid(win) then
      api.nvim_win_close(win, true)
    end
  end
  for _, key in ipairs({ "q", "<Esc>", "<CR>" }) do
    vim.keymap.set("n", key, close, { buffer = buf, nowait = true })
  end
  api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = vim.schedule_wrap(close) })
end

return M
