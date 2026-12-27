local M = {}

---@alias drawit.Mode "ascii"|"single"|"double"

---@class drawit.Config
M.defaults = {
  ---@type drawit.Mode
  mode = "ascii",

  -- How the line and arrow keys connect two places that are not in one row or
  -- column: "elbow" goes down or up and then sideways, "direct" draws a slope.
  ---@type "elbow"|"direct"
  connectors = "elbow",

  -- A key that starts and stops DrawIt, in every buffer, such as "<leader>uo".
  -- With snacks.nvim (LazyVim), which-key shows whether DrawIt is on.
  ---@type string|false
  toggle_key = false,

  -- Also make the draw_* and move_* keys that are not printable characters
  -- (arrows, <S-Up>, ...) work in insert mode.
  insert_mode = false,

  -- After an edit in insert or normal mode, put lines that it has moved back in
  -- their columns, and widen the drawing if the text needs more room.
  auto_align = true,

  -- Mouse support: drag to select a block, shift-drag to paint with the
  -- brush, ctrl-drag to move the selected block.
  mouse = true,

  -- Characters used in "ascii" mode. `ellipse` is used in every mode.
  chars = {
    vertical = "|",
    horizontal = "-",
    cross = "+",
    down_right = "\\",
    down_left = "/",
    diagonal_cross = "X",
    ellipse = "*",
  },

  -- Active only while DrawIt is on, and only in that buffer. A value is a key,
  -- a list of keys, or false. `keymaps = false` disables all of them.
  keymaps = {
    -- normal mode; all of these take a count
    draw_left = { "<Left>", "H" },
    draw_right = { "<Right>", "L" },
    draw_up = { "<Up>", "K" },
    draw_down = { "<Down>", "J" },
    draw_up_left = false, -- diagonals have keys in insert mode, so that E, A and D stay Vim's
    draw_up_right = false,
    draw_down_left = false,
    draw_down_right = false,
    move_left = "<S-Left>",
    move_right = "<S-Right>",
    move_up = "<S-Up>",
    move_down = "<S-Down>",

    -- normal mode
    arrow_left = "<",
    arrow_right = ">",
    arrow_up = "^",
    arrow_down = "v",
    fat_arrow_left = "<localleader><",
    fat_arrow_right = "<localleader>>",
    fat_arrow_up = "<localleader>^",
    fat_arrow_down = "<localleader>v",
    toggle_erase = "<BS>",
    erase_figure = "<localleader>X",
    erase_box = "<localleader>d", -- with what is in it
    erase_frame = "<localleader>D", -- only its sides
    fill = "<localleader>f",
    canvas = "<localleader>c",
    repair = "<localleader>j",
    open_below = "o",
    open_above = "O",
    put_brush = "<localleader>p",
    replace_brush = "<localleader>r",
    stop = "<localleader>q",
    label = "<localleader>t", -- text on a line
    toggle_labels = "<localleader>T", -- hide or show the text on all lines
    color = "<localleader>C", -- of a box, or of the text on a line
    move_end = "<localleader>e", -- where a line starts or ends on its box
    foreign_key = "<localleader>k", -- "FK" after the text of a row in a box
    primary_key = "<localleader>K", -- "PK"
    relation = "<localleader>R", -- from a foreign key to a primary key
    align_columns = "<localleader>=", -- names, types and keys in a box
    help = "<localleader>?",
    jump = "<localleader><localleader>",
    next_box = "]]",
    prev_box = "[[",
    next_line = "]l",
    prev_line = "[l",

    -- normal and visual mode
    erase_line = "<localleader>x",
    surround = "<localleader>s",
    titled_box = "<localleader>S", -- a title, a line and rows below it
    condition = "<localleader>i", -- "<?>" on a box, for an "if" in a flowchart
    move = "<localleader>m",

    -- insert mode
    enter = "<CR>",
    -- A letter draws only on blank space and on slopes. Next to text and in a box
    -- it is typed, and always after <C-v>.
    insert_draw_up_left = "Q",
    insert_draw_up_right = "E",
    insert_draw_down_left = "A",
    insert_draw_down_right = "D",

    -- visual mode
    box = "<localleader>b",
    line = "<localleader>l",
    arrow = "<localleader>a",
    line_other = "<localleader>L", -- the way `connectors` does not say
    arrow_other = "<localleader>A",
    ellipse = "<localleader>e",
  },
}

M.modes = { "ascii", "single", "double" }

---@type drawit.Config
M.options = vim.deepcopy(M.defaults)

local aliases = { n = "ascii", s = "single", d = "double" }

---Accepts the full names and the one-letter names of the Vim script version.
---@param name string
---@return drawit.Mode?
function M.normalize_mode(name)
  name = name:lower()
  name = aliases[name] or name
  return vim.tbl_contains(M.modes, name) and name or nil
end

---@param opts? table
function M.setup(opts)
  opts = opts or {}
  local options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)

  local mode = M.normalize_mode(tostring(options.mode))
  if not mode then
    error(("drawit: invalid mode %q (expected ascii, single or double)"):format(tostring(options.mode)), 0)
  end
  options.mode = mode

  if options.connectors ~= "elbow" and options.connectors ~= "direct" then
    error(("drawit: invalid connectors %q (expected elbow or direct)"):format(tostring(options.connectors)), 0)
  end

  for name in pairs(options.keymaps or {}) do
    if M.defaults.keymaps[name] == nil then
      error(("drawit: unknown keymap %q"):format(name), 0)
    end
  end
  for name, char in pairs(options.chars) do
    if M.defaults.chars[name] == nil then
      error(("drawit: unknown char %q"):format(name), 0)
    end
    if type(char) ~= "string" or vim.fn.strdisplaywidth(char) ~= 1 then
      error(("drawit: chars.%s must be one single-width character"):format(name), 0)
    end
  end

  M.options = options
end

return M
