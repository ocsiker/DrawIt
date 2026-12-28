if vim.g.loaded_drawit then
  return
end
vim.g.loaded_drawit = true
vim.g.DrawItState = ""

if vim.fn.has("nvim-0.10") == 0 then
  vim.notify("DrawIt needs Neovim 0.10 or later", vim.log.levels.ERROR)
  return
end

-- Colors are shown whether DrawIt is on or not.
local function load_colors()
  local dir = vim.fs.joinpath(vim.fn.stdpath("state"), "drawit")
  if package.loaded["drawit.colors"] or vim.uv.fs_stat(dir) then
    require("drawit.colors").load()
  end
end

vim.api.nvim_create_autocmd("BufReadPost", {
  group = vim.api.nvim_create_augroup("drawit-load-colors", { clear = true }),
  callback = load_colors,
})
-- A plugin manager may load this after the first files.
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  if vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) ~= "" then
    vim.api.nvim_buf_call(buf, load_colors)
  end
end

-- So are sloped lines in Markdown. This waits for plugins that are loaded for the
-- same event.
local function show_strokes()
  vim.schedule(function()
    require("drawit.unhide").setup()
  end)
end
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("drawit-show-strokes", { clear = true }),
  pattern = "*markdown*",
  callback = show_strokes,
})
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  if vim.bo[buf].filetype:find("markdown") then
    show_strokes()
    break
  end
end

local command = vim.api.nvim_create_user_command

local function complete(words)
  return function(lead)
    return vim.tbl_filter(function(word)
      return vim.startswith(word, lead)
    end, words)
  end
end

command("DrawIt", function(args)
  local drawit = require("drawit")
  local arg = args.args
  if args.bang or arg == "stop" then
    drawit.stop()
  elseif arg == "toggle" then
    drawit.toggle()
  elseif arg == "erase" then
    drawit.toggle_erase()
  elseif arg == "start" then
    drawit.start()
  else
    drawit.start(arg)
  end
end, {
  bang = true,
  nargs = "?",
  complete = complete({ "start", "stop", "toggle", "erase", "ascii", "single", "double" }),
  desc = "Start DrawIt; with ! stop it",
})

command("DIstart", function(args)
  require("drawit").start(args.args)
end, { nargs = "?", complete = complete({ "ascii", "single", "double" }), desc = "Start DrawIt" })

command("DIstop", function()
  require("drawit").stop()
end, { desc = "Stop DrawIt" })

for name, mode in pairs({ DInrml = "ascii", DIsngl = "single", DIdbl = "double" }) do
  command(name, function()
    require("drawit").start(mode)
  end, { desc = "DrawIt: draw with " .. mode .. " lines" })
end
