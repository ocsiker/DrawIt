if vim.g.loaded_drawit then
  return
end
vim.g.loaded_drawit = true
vim.g.DrawItState = ""

if vim.fn.has("nvim-0.10") == 0 then
  vim.notify("DrawIt needs Neovim 0.10 or later", vim.log.levels.ERROR)
  return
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
