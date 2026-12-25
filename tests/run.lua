-- Run with: nvim --clean --headless -l tests/run.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)
vim.g.maplocalleader = "\\"
vim.cmd.runtime("plugin/drawit.lua")

local drawit = require("drawit")
local failed, passed = 0, 0

local function keys(input)
  vim.api.nvim_feedkeys(vim.keycode(input), "mtx", false)
end

local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function eq(expected, actual)
  if not vim.deep_equal(expected, actual) then
    local function show(value)
      return type(value) == "table" and "\n" .. table.concat(vim.tbl_map(vim.inspect, value), "\n")
        or vim.inspect(value)
    end
    error(("expected: %s\nactual: %s"):format(show(expected), show(actual)), 2)
  end
end

local function test(name, body)
  vim.cmd("silent! %bwipeout!")
  vim.o.virtualedit = ""
  drawit.setup()
  local ok, err = xpcall(body, debug.traceback)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    print(("FAIL %s\n%s\n"):format(name, err))
  end
end

local function start(content, mode)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, content or { "" })
  vim.fn.cursor(1, 1)
  drawit.start(mode)
end

-- drawing with the cursor ----------------------------------------------------

test("closed square, every mode", function()
  for mode, expected in pairs({
    ascii = { "+---+", "|   |", "+---+" },
    single = { "┌───┐", "│   │", "└───┘" },
    double = { "╔═══╗", "║   ║", "╚═══╝" },
  }) do
    vim.cmd.enew({ bang = true })
    start(nil, mode)
    keys("4L2J4H2K")
    eq(expected, lines())
  end
end)

test("arrow keys draw too", function()
  start(nil, "single")
  keys("<Right><Right><Down>")
  eq({ "──┐", "  │" }, lines())
end)

test("crossings and tees", function()
  start({ "", "", "" }, "single")
  keys("2G4L")
  eq({ "", "─────", "" }, lines())
  keys("2h<S-Up>2J")
  eq({ "  │", "──┼──", "  │" }, lines())
  keys("<S-Right><S-Right>2K")
  eq({ "  │ │", "──┼─┤", "  │ │" }, lines())
end)

test("mixed single and double lines", function()
  start({ "", "", "" }, "single")
  keys("2G4L2h<S-Up>")
  drawit.start("double")
  keys("2J")
  eq({ "  ║", "──╫──", "  ║" }, lines())
end)

test("drawing up from the first line adds lines", function()
  start({ "ab" })
  keys("l<S-Right>2K")
  eq({ "  |", "  |", "ab|" }, lines())
end)

test("drawing left stops at the margin", function()
  start({ "" })
  keys("2l5H")
  eq({ "---" }, lines())
  eq(1, vim.fn.virtcol("."))
end)

test("diagonals cross", function()
  start({ "", "", "" })
  keys("2Dk2h2l")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "", "", "" })
  keys("gg0")
  keys("2D")
  eq({ "\\", " \\", "  \\" }, lines())
  keys("2h2E")
  eq({ "\\ /", " X", "/ \\" }, lines())
  drawit.start("single")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "" })
  keys("gg02l2A")
  eq({ "  ╱", " ╱", "╱" }, lines())
  keys("2l2Q")
  eq({ "╲ ╱", " ╳", "╱ ╲" }, lines())
end)

test("erase leaves no trailing blanks", function()
  start({ "-----" })
  keys("$<BS>2H")
  eq({ "--" }, lines())
  eq("DRAW: [ERASE]", vim.g.DrawItState)
  keys("<BS>")
  eq("DRAW: [ON]", vim.g.DrawItState)
end)

test("arrowheads", function()
  start(nil, "single")
  keys("3L>")
  eq({ "───>" }, lines())
  keys("0<lt>")
  eq({ "<──>" }, lines())
end)

test("fat arrowheads", function()
  start(nil, "single")
  keys("2L\\>")
  eq({ "───▶" }, lines())
  keys("\\v")
  eq({ "───▶", "   ▼" }, lines())
  vim.cmd.enew()
  start()
  keys("2l\\^")
  eq({ "  .", " /_\\" }, vim.list_slice(lines(), 1, 2))
  vim.cmd.enew({ bang = true })
  start()
  keys("2L\\>")
  eq({ "---|>" }, lines())
end)

test("one undo step per key", function()
  start({ "x" })
  vim.cmd("let &undolevels = &undolevels")
  keys("$l4L")
  eq({ "x-----" }, lines())
  keys("u")
  eq({ "x" }, lines())
end)

test("tabs and wide characters keep their columns", function()
  vim.bo.tabstop = 4
  start({ "\tab", "漢字x" }, "single")
  keys("gg06|2J")
  eq({ "    a│", "漢字x│", "     │" }, lines())
  vim.fn.cursor(2, 1)
  keys("<Down>")
  eq("│ 字x│", lines()[2])
end)

test("untouched lines keep their tabs", function()
  start({ "\ta", "" })
  keys("j2L")
  eq({ "\ta", "---" }, lines())
end)

test("custom characters", function()
  drawit.setup({ chars = { horizontal = "=", vertical = "!" } })
  start()
  keys("2L1J")
  eq({ "==+", "  !" }, lines())
end)

-- shapes ---------------------------------------------------------------------

test("boxes join each other", function()
  start({ "", "", "", "" }, "single")
  keys("<C-v>4l2j\\b")
  eq({ "┌───┐", "│   │", "└───┘", "" }, lines())
  keys("gg04l<C-v>3l2j\\b")
  eq({ "┌───┬──┐", "│   │  │", "└───┴──┘", "" }, lines())
end)

test("ascii box", function()
  start({ "", "", "" })
  keys("<C-v>4l2j\\b")
  eq({ "+---+", "|   |", "+---+" }, lines())
end)

test("arrow points at the cursor", function()
  start({ "" }, "single")
  keys("<C-v>4l\\a")
  eq({ "────>" }, lines())
  start({ "" })
  keys("4l<C-v>4h\\a")
  eq({ "<────" }, lines())
end)

test("sloped line", function()
  start({ "", "", "" })
  keys("<C-v>8l2j\\l")
  eq({ "__", "  \\___", "      \\__" }, lines())
  vim.cmd("%d")
  start({ "", "", "" })
  keys("G0<C-v>2l2k\\l")
  eq({ "  |", " /", "/" }, lines())
end)

test("ellipse stays inside the selection", function()
  start({ "", "", "", "", "" })
  keys("<C-v>12l4j\\e")
  local result = lines()
  eq(5, #result)
  eq(result[1], result[5])
  eq(result[2], result[4])
  for _, line in ipairs(result) do
    assert(#line <= 13)
  end
  eq("*           *", result[3])
end)

test("fill", function()
  start({ "┌──┐", "│a │", "│  │", "└──┘", "" }, "single")
  keys("3G2|\\f.")
  eq({ "┌──┐", "│a.│", "│..│", "└──┘", "" }, lines())
  keys("G\\f#")
  eq("", lines()[5])
end)

-- brushes --------------------------------------------------------------------

test("put and replace", function()
  start({ "a b", "", "xxxxx" })
  keys('gg0<C-v>2l"by')
  keys("3G2|\\pb")
  eq("xaxbx", lines()[3])
  keys("\\rb")
  eq("xa bx", lines()[3])
end)

test("SetBrush yanks the selection", function()
  start({ "abc", "def" })
  keys("gg0<C-v>1l1j<Esc>")
  vim.cmd("'<,'>SetBrush c")
  eq({ "ab", "de" }, vim.fn.getreg("c", 1, true))
end)

-- starting and stopping ------------------------------------------------------

test("options and mappings are restored", function()
  local hit = 0
  vim.keymap.set("n", "K", function() hit = hit + 1 end, { buffer = 0, desc = "hover" })
  vim.bo.textwidth = 99
  vim.o.virtualedit = "block"
  drawit.start()
  eq("all", vim.wo.virtualedit)
  eq("DRAW: [ON]", vim.g.DrawItState)
  drawit.stop()
  eq("", vim.g.DrawItState)
  eq("block", vim.o.virtualedit)
  eq("", vim.api.nvim_get_option_value("virtualedit", { scope = "local" }))
  eq(99, vim.bo.textwidth)
  local maps = vim.api.nvim_buf_get_keymap(0, "n")
  eq(1, #maps)
  keys("K")
  eq(1, hit)
  eq({}, vim.api.nvim_buf_get_keymap(0, "x"))
  eq(0, vim.fn.exists(":SetBrush"))
end)

test("keys mapped by an LSP client are taken back, then restored", function()
  drawit.start()
  vim.keymap.set("n", "K", function() end, { buffer = 0, desc = "hover" })
  vim.api.nvim_exec_autocmds("LspAttach", { buffer = 0, data = { client_id = 1 } })
  vim.wait(20)
  eq("DrawIt: Draw up", vim.fn.maparg("K", "n", false, true).desc)
  drawit.stop()
  eq("hover", vim.fn.maparg("K", "n", false, true).desc)
end)

test("other buffers and windows are not affected", function()
  vim.cmd.edit("one")
  drawit.start()
  vim.cmd.edit("two")
  eq("", vim.wo.virtualedit)
  eq("", vim.g.DrawItState)
  eq({}, vim.api.nvim_buf_get_keymap(0, "n"))
  vim.cmd.buffer("#")
  eq("all", vim.wo.virtualedit)
  vim.cmd.split()
  eq("all", vim.wo.virtualedit)
  drawit.stop()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    eq("", vim.api.nvim_get_option_value("virtualedit", { scope = "local", win = win }))
  end
  vim.cmd.only()
end)

test("commands", function()
  vim.cmd("DrawIt")
  eq(true, drawit.is_active())
  vim.cmd("DrawIt!")
  eq(false, drawit.is_active())
  vim.cmd("DrawIt toggle")
  eq(true, drawit.is_active())
  vim.cmd("DIstop")
  vim.cmd("DIstart S")
  keys("1L")
  eq({ "──" }, lines())
  vim.cmd("DIdbl")
  keys("1L")
  eq({ "─══" }, lines())
end)

test("keymap options", function()
  drawit.setup({ keymaps = { draw_left = false, draw_right = "gl" }, mouse = false })
  start()
  keys("glgl")
  eq({ "---" }, lines())
  eq("", vim.fn.maparg("H", "n"))
  drawit.stop()
  drawit.setup({ keymaps = false, mouse = false })
  start()
  eq({}, vim.api.nvim_buf_get_keymap(0, "n"))
  eq(false, (pcall(drawit.setup, { keymaps = { nope = "x" } })))
  eq(false, (pcall(drawit.setup, { mode = "triple" })))
end)

test("insert mode", function()
  drawit.setup({ insert_mode = true })
  start()
  keys("i<Right><Right><Esc>")
  eq({ "---" }, lines())
end)

-- mouse, in a child process because it needs a UI -----------------------------

local function child(content)
  local chan = vim.fn.jobstart({ vim.v.progpath, "--clean", "--embed" }, { rpc = true })
  local function request(method, ...)
    return vim.rpcrequest(chan, method, ...)
  end
  request("nvim_ui_attach", 60, 20, { rgb = true })
  request("nvim_exec_lua", "vim.opt.rtp:prepend(...) vim.cmd.runtime('plugin/drawit.lua')", { root })
  request("nvim_buf_set_lines", 0, 0, -1, false, content)
  request("nvim_command", "DrawIt")
  return {
    mouse = function(action, modifier, row, col)
      request("nvim_input_mouse", "left", action, modifier, 0, row - 1, col - 1)
      request("nvim_eval", "1")
    end,
    input = function(input)
      request("nvim_input", input)
      request("nvim_eval", "1")
    end,
    lines = function()
      return request("nvim_buf_get_lines", 0, 0, -1, false)
    end,
    mode = function()
      return request("nvim_get_mode").mode
    end,
    close = function()
      vim.fn.jobstop(chan)
    end,
  }
end

test("mouse: drag selects a block", function()
  local c = child({ "", "", "", "" })
  c.mouse("press", "", 1, 2)
  c.mouse("drag", "", 2, 4)
  c.mouse("drag", "", 3, 6)
  c.mouse("release", "", 3, 6)
  eq("\22", c.mode())
  c.input("\\b")
  eq({ " +---+", " |   |", " +---+", "" }, c.lines())
  c.close()
end)

test("mouse: ctrl-drag moves the block", function()
  local c = child({ "ab..", "cd..", "....", "...." })
  c.mouse("press", "", 1, 1)
  c.mouse("drag", "", 2, 2)
  c.mouse("release", "", 2, 2)
  c.mouse("press", "C", 1, 1)
  c.mouse("drag", "C", 2, 2)
  c.mouse("drag", "C", 3, 3)
  c.mouse("release", "C", 3, 3)
  eq({ "  ..", "  ..", "..ab", "..cd" }, c.lines())
  c.input("u")
  eq({ "ab..", "cd..", "....", "...." }, c.lines())
  c.close()
end)

test("mouse: shift-drag paints", function()
  local c = child({ "", "" })
  c.input(":let @a = 'o'<CR>")
  c.mouse("press", "S", 1, 2)
  c.mouse("drag", "S", 1, 3)
  c.mouse("drag", "S", 2, 5)
  c.mouse("release", "S", 2, 5)
  eq({ " oo", "    o" }, c.lines())
  c.close()
end)

print(("%d passed, %d failed"):format(passed, failed))
vim.cmd.cquit({ count = failed > 0 and 1 or 0, bang = true })
