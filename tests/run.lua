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

test("E, A, D and Q stay Vim's", function()
  start({ "one-two three" })
  for _, key in ipairs({ "Q", "E", "A", "D" }) do
    eq("", vim.fn.maparg(key, "n"))
  end
  keys("E")
  eq(7, vim.fn.col("."))
  keys("D")
  eq({ "one-tw" }, lines())
  keys("Ax<Esc>")
  eq({ "one-twx" }, lines())
end)

test("diagonals cross", function()
  drawit.setup({
    keymaps = { draw_up_left = "Q", draw_up_right = "E", draw_down_left = "A", draw_down_right = "D" },
  })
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
  keys("<C-v>8l2j\\L")
  eq({ "__", "  \\___", "      \\__" }, lines())
  vim.cmd("%d")
  start({ "", "", "" })
  keys("G0<C-v>2l2k\\L")
  eq({ "  |", " /", "/" }, lines())
end)

local function on(content, input, mode)
  start(content, mode or "single")
  keys(input)
  return lines()
end

test("connectors go down and then sideways", function()
  -- The example this was asked for with.
  local content = {
    "+-------+",
    "| câu c |",
    "+-------+",
    "",
    "",
    "                 +----------+",
    "                 | con trâu |",
    "                 +----------+",
  }
  local expected = {
    "+-------+",
    "| câu c ||",
    "+-------+|",
    "         |",
    "         |",
    "         |       +----------+",
    "         +------>| con trâu |",
    "                 +----------+",
  }
  eq(expected, on(content, "2G010|<C-v>5j7l\\a", "ascii"))
  drawit.stop()
  -- ending on the side of the frame
  eq(expected, on(content, "2G010|<C-v>5j8l\\a", "ascii"))
  drawit.stop()
  expected[7] = "         +-------+ con trâu |"
  eq(expected, on(content, "2G010|<C-v>5j8l\\l", "ascii"))
end)

test("connectors leave and enter frames at a right angle", function()
  local content = { "┌───┐", "│ a │", "└───┘", "", "", "        ┌───┐", "        │ b │", "        └───┘" }
  -- from the bottom to the left side
  eq(
    { "┌───┐", "│ a │", "└─┬─┘", "  │", "  │", "  │     ┌───┐", "  └────>│ b │", "        └───┘" },
    on(content, "3G3|<C-v>4j6l\\a")
  )
  drawit.stop()
  -- from the right side to the top
  eq(
    { "┌───┐", "│ a ├─────┐", "└───┘     │", "          │", "          v", "        ┌───┐", "        │ b │", "        └───┘" },
    on(content, "2G5|<C-v>4j6l\\a")
  )
  drawit.stop()
  -- from the right side to the left side
  eq(
    { "┌───┐", "│ a ├─┐", "└───┘ │", "      │", "      │", "      │ ┌───┐", "      └>│ b │", "        └───┘" },
    on(content, "2G5|<C-v>5j4l\\a")
  )
  drawit.stop()
  -- from the bottom to the top, going up
  eq(
    { "┌───┐", "│ a │", "└───┘", "  ^", "  └───────┐", "        ┌─┴─┐", "        │ b │", "        └───┘" },
    on(content, "6G11|<C-v>3k8h\\a")
  )
end)

test("the option connectors", function()
  drawit.setup({ connectors = "direct" })
  eq({ "|", " \\", "  v" }, on({ "", "", "" }, "<C-v>2l2j\\a", "ascii"))
  drawit.stop()
  eq({ "|", "|", "+->" }, on({ "", "", "" }, "<C-v>2l2j\\A", "ascii"))
  eq(false, (pcall(drawit.setup, { connectors = "round" })))
end)

-- Where the cursor is after each of the inputs, as screen cells.
local function stops(content, mode, ...)
  start(content, mode)
  local found = {}
  for _, input in ipairs({ ... }) do
    keys(input)
    found[#found + 1] = vim.fn.line(".") .. ":" .. vim.fn.virtcol(".")
  end
  eq(content, lines())
  return found
end

test("jump to boxes", function()
  local content = {
    "note - a | b",
    "+-------+    +---+",
    "| câu c |--->|   |",
    "+-------+    +---+",
    "",
    "+---+---+",
    "| a | b |",
    "+---+---+",
  }
  eq(
    { "3:3", "3:15", "7:3", "7:7", "3:3", "7:7", "7:3", "3:3" },
    stops(content, "ascii", "]]", "]]", "]]", "]]", "]]", "[[", "[[", "2[[")
  )
  keys("<C-o>")
  eq(7, vim.fn.line("."))
end)

test("jump to a box in a box", function()
  local content = {
    "┌─────────┐",
    "│ ┌───┐   │",
    "│ │ a │ b │",
    "│ └───┘   │",
    "└─────────┘",
  }
  eq({ "3:5", "3:9", "3:5" }, stops(content, "single", "]]", "]]", "]]"))
end)

test("jump to lines", function()
  local content = {
    "+---+    +---+",
    "| a |--->| b |  - item",
    "+---+    +---+",
    "  |     \\",
    "  +-->   \\",
    "          v",
  }
  eq({ "2:6", "4:3", "4:9", "2:6", "4:9" }, stops(content, "ascii", "]l", "]l", "]l", "]l", "[l"))
end)

-- Types text for the line at a cell, or at the cursor.
local function labelled(content, position, ...)
  start(content, "ascii")
  local original, defaults = vim.ui.input, {}
  for _, answer in ipairs({ ... }) do
    vim.ui.input = function(opts, on_confirm)
      defaults[#defaults + 1] = opts.default
      on_confirm(answer)
    end
    keys(position .. "\\t")
    vim.wait(20)
  end
  vim.ui.input = original
  local result = lines()
  drawit.stop()
  return result, defaults
end

local relation = {
  "+------+               +-------+",
  "| User +-------------->| Order |",
  "+------+               +-------+",
}

test("text at the ends and in the middle of a line", function()
  local result, defaults = labelled(relation, "2G12|", "1 | has | N", "1 | owns | 0..*")
  eq({ "+------+ 1  owns  0..* +-------+", relation[2], relation[3] }, result)
  eq({ "", "1 | has | N" }, defaults)
  -- removed again, and only in the middle
  eq(relation, (labelled(relation, "2G12|", "1 | has | N", "")))
  eq({ "+------+      has      +-------+", relation[2], relation[3] }, (labelled(relation, "2G12|", "has")))
end)

test("text makes room on a short line", function()
  eq(
    { "+---+ 1  has  N +---+", "| a +---------->| b |", "+---+           +---+" },
    (labelled({ "+---+ +---+", "| a +>| b |", "+---+ +---+" }, "2G7|", "1 | has | N"))
  )
end)

test("text beside a line that goes down", function()
  local content = { "+---+", "| a |", "+-+-+", "  |", "  v", "+---+", "| b |", "+---+" }
  eq(
    { "+---+", "| a |", "+-+-+", "  | 1", "  | has", "  v N", "+---+", "| b |", "+---+" },
    (labelled(content, "4G3|", "1 | has | N"))
  )
end)

test("the start of the text is where an arrow comes from", function()
  eq(
    { "+---+ N         1 +---+", "| a |<------------+ b |", "+---+             +---+" },
    (labelled({ "+---+             +---+", "| a |<------------+ b |", "+---+             +---+" }, "2G9|", "1 | N"))
  )
end)

test("text is not asked for in a prompt buffer, which input methods skip", function()
  local original, types = vim.ui.input, {}
  vim.ui.input = function(opts)
    types[#types + 1] = opts.win.bo.buftype
  end
  start(relation, "ascii")
  keys("2G12|\\t")
  keys("G5o<Esc>\\S")
  keys("\\i")
  vim.ui.input = original
  eq({ "nofile", "nofile", "nofile" }, types)
end)

test("jump without anything to jump to", function()
  eq({ "1:1", "1:1" }, stops({ "a - b | c" }, "ascii", "]]", "]l"))
end)

test("help lists the configured keys", function()
  drawit.setup({ keymaps = { fill = false, box = "gb" } })
  start({ "a" })
  keys("\\?")
  eq("drawit-help", vim.bo.filetype)
  local text = table.concat(lines(), "\n")
  assert(text:find("H J K L", 1, true))
  assert(text:find("gb +box"))
  assert(text:find("\\s +box around the text"))
  assert(not text:find("fill"))
  keys("q")
  eq({ "a" }, lines())
  eq(true, drawit.is_active())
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

-- erasing lines --------------------------------------------------------------

local joined = { "┌───┐   ┌───┐", "│ a ├──>│ b │", "└───┘   └───┘" }

test("erase the line between two boxes", function()
  local expected = { "┌───┐   ┌───┐", "│ a │   │ b │", "└───┘   └───┘" }
  eq(expected, on(joined, "2G7|\\x"))
  drawit.stop()
  eq(expected, on(joined, "2G8|\\x"))
end)

test("erase a line at a junction and at a crossing", function()
  eq({ "  │", "  │", "  │" }, on({ "  │", "  ├──", "  │" }, "2G5|\\x"))
  drawit.stop()
  eq({ "  │", "  ├──", "  │" }, on({ "  │", "──┼──", "  │" }, "2G1|\\x"))
  drawit.stop()
  eq({ "  │", "──┼──", "  │" }, on({ "  │", "──┼──", "  │" }, "2G3|\\x"))
end)

test("erase follows corners and keeps text", function()
  eq({ "", "  a-b", "" }, on({ "┌─────┐", "│ a-b │", "└─────┘" }, "\\x"))
  drawit.stop()
  eq({ "", "  a-b", "" }, on({ "+-----+", "| a-b |", "+-----+" }, "\\x", "ascii"))
end)

test("erase ascii junctions", function()
  eq({ "+--+", "|  |", "+--+" }, on({ "+--+", "|  +-->", "+--+" }, "2G6|\\x", "ascii"))
end)

test("erase everything connected", function()
  eq({ "        ┌───┐", "  a     │ b │", "        └───┘" }, on(joined, "\\X"))
end)

test("erase a box and keep its lines", function()
  local pair = { "┌───┐   ┌───┐", "│ a ├──>│ b │", "└─┬─┘   └───┘", "  │" }
  eq({ "┌───┐", "│ a ├──>", "└─┬─┘", "  │" }, on(pair, "2G11|\\d"))
  eq({ "        ┌───┐", "     ──>│ b │", "        └───┘", "  │" }, on(pair, "2G3|\\d"))
  eq({ "", "  a  ──>  b", "", "  │" }, on(on(pair, "2G3|\\D"), "2G11|\\D"))
  eq({ "", "     -->", "" }, on(on({ "+---+   +---+", "| a +-->| b |", "+---+   +---+" }, "2G3|\\d", "ascii"), "1G9|\\d", "ascii"))
end)

test("erase a box that shares a side or is around others", function()
  local shared = { "┌───┬───┐", "│ a │ b │", "└───┴───┘" }
  eq({ "    ┌───┐", "    │ b │", "    └───┘" }, on(shared, "2G3|\\d"))
  eq({ "┌───┐", "│ a │ b", "└───┘" }, on(shared, "2G7|\\D"))
  local nested = { "┌───────┐", "│ ┌───┐ │", "│ │ a ├─┼──", "│ └───┘ │", "└───────┘" }
  eq({ "", "  ┌───┐", "  │ a ├────", "  └───┘", "" }, on(nested, "1G1|\\D"))
  eq({ "", "", "         ──", "", "" }, on(nested, "1G1|\\d"))
  eq({ "┌───────┐", "│       │", "│      ─┼──", "│       │", "└───────┘" }, on(nested, "3G5|\\d"))
end)

test("erase sloped lines and ellipses", function()
  local box = { "┌─┐", "│ │", "└─┘" }
  for _, content in ipairs({
    { "__", "  \\___", "      \\__>" },
    { "|", " \\", "  |", "  v" },
    { "  ***", "**   **", "  ***" },
    { "──", "  ╲──", "     ╲─" },
  }) do
    for _, cell in ipairs({ "1G$", "2G$" }) do
      local all = vim.list_extend(vim.deepcopy(content), vim.list_extend({ "" }, box))
      local result = on(all, cell .. "\\x")
      eq("", table.concat(vim.list_slice(result, 1, #content)))
      eq(box, vim.list_slice(result, #content + 2))
      drawit.stop()
    end
  end
end)

test("erase drawn ellipses and arrows of any size", function()
  for _, size in ipairs({ "12l4j", "20l6j", "7l2j", "30l3j" }) do
    for _, shape in ipairs({ "e", "a", "l", "A", "L" }) do
      for _, mode in ipairs({ "ascii", "single", "double" }) do
        start({ "", "", "", "", "", "", "" }, mode)
        keys("gg0<C-v>" .. size .. "\\" .. shape)
        local row = 1
        local col = lines()[1]:find("%S")
        vim.fn.cursor(row, col)
        keys("\\x")
        eq("", table.concat(lines()))
        drawit.stop()
      end
    end
  end
end)

test("erase lines in a selection", function()
  eq({ "", "  --flag a|b", "" }, on({ "┌───────────────┐", "│ --flag a|b ──>│", "└───────────────┘" }, "V2j\\x"))
  drawit.stop()
  eq({ "--", "  c" }, on({ "-----", "  c" }, "3|<C-v>4l\\x", "ascii"))
end)

test("erase is one undo step and needs a line", function()
  start({ "abc ──" }, "single")
  vim.cmd("let &undolevels = &undolevels")
  keys("5|\\x")
  eq({ "abc" }, lines())
  keys("u")
  eq({ "abc ──" }, lines())
  keys("0\\x")
  eq({ "abc ──" }, lines())
end)

-- boxes around text ----------------------------------------------------------

test("surround text at the margin", function()
  eq({ "┌─────────────┐", "│ hello world │", "└─────────────┘" }, on({ "hello world" }, "\\s"))
end)

test("surround a paragraph between others", function()
  eq(
    { "# title", "┌─────────┐", "│ one two │", "│ three   │", "└─────────┘", "end" },
    on({ "# title", "", "one two", "three", "", "end" }, "4G\\s")
  )
end)

test("surround only the text at the cursor", function()
  eq({ "       ┌─────┐", " left  │ mid │  right", "       └─────┘" }, on({ "", " left    mid    right", "" }, "2G11|\\s"))
end)

test("surround a selected word makes room", function()
  eq({ "    ┌─────┐", "foo │ bar │ baz", "    └─────┘" }, on({ "foo bar baz" }, "5|<C-v>2l\\s"))
end)

test("surround selected lines", function()
  eq({ "+------+", "| a    |", "|      |", "| bcde |", "+------+" }, on({ "a", "", "bcde" }, "V2j\\s", "ascii"))
end)

test("surround text with wide characters", function()
  eq({ "┌────────────┐", "│ Tiếng 漢字 │", "└────────────┘" }, on({ "Tiếng 漢字" }, "\\s"))
end)

test("surround text that a line leads to", function()
  eq({ "     ┌─────┐", "───> │ end │", "     └─────┘" }, on({ "───>   end" }, "8|\\s"))
  drawit.stop()
  eq({ "┌───────┐", "│ begin │ ──┐", "└───────┘   │" }, on({ "begin   ──┐", "          │" }, "\\s"))
end)

test("surround keeps vertical lines whole when it adds rows", function()
  eq(
    { "├──────┤", "│┌────┐│", "││ ab ││", "│└────┘│", "└──────┘" },
    on({ "├──────┤", "│  ab  │", "└──────┘" }, "2G4|\\s")
  )
end)

test("surround widens a frame that is too tight", function()
  eq(
    { "┌──────────┐", "│ ┌──────┐ │", "│ │ ab   │ │", "│ │ cdef │ │", "│ └──────┘ │", "└──────────┘" },
    on({ "┌──────┐", "│ ab   │", "│ cdef │", "└──────┘" }, "2G3|\\s")
  )
  drawit.stop()
  eq(
    { "title", "+---------+   +-+", "| +-----+ |   | |", "| | abc | +-->| |", "| +-----+ |   | |", "+---------+   +-+" },
    on({ "title", "+-----+   +-+", "| abc +-->| |", "+-----+   +-+" }, "3G3|\\s", "ascii")
  )
end)

test("surround does not split words above", function()
  eq(
    { "+-long name----+", "| +-----+      |", "| | abc |      |", "| +-----+      |", "+--------------+" },
    on({ "+-long name--+", "| abc        |", "+------------+" }, "2G3|\\s", "ascii")
  )
end)

test("a new box can be erased again", function()
  eq({ "", "  hello", "" }, on({ "hello" }, "\\sk\\x"))
end)

-- lines that cross inserted rows ----------------------------------------------

test("inserted rows do not cut arrows, slopes or lines to a word", function()
  eq(
    { "     ┌───────┐", "  │  │ hello │", "  │  └───────┘", "  v   ─────" },
    on({ "  │    hello", "  v   ─────" }, "8|\\s")
  )
  drawit.stop()
  eq(
    { "      +-------+", "  \\   | hello |", "   |  +-------+", "   \\   ------" },
    on({ "  \\     hello", "   \\   ------" }, "10|\\s", "ascii")
  )
  drawit.stop()
  eq({ "  /", " |", " /" }, on({ "  /", " /" }, "1\\c", "ascii"))
  drawit.stop()
  eq({ "|", "|", "|", "abc" }, on({ "|", "|", "abc" }, "j1\\c", "ascii"))
  drawit.stop()
  eq({ "^", "|", "|", "|" }, on({ "^", "|", "|" }, "1\\c", "ascii"))
end)

test("blank lines stretch the frames they cross", function()
  eq({ "╔═╗", "║ ║", "║ ║", "║ ║", "╚═╝" }, on({ "╔═╗", "║ ║", "╚═╝" }, "2\\c", "double"))
end)

test("inserted rows do not extend corners or text", function()
  eq({ "+--+", "", "abcd" }, on({ "+--+", "abcd" }, "1\\c", "ascii"))
  drawit.stop()
  eq({ "a|b", "", "a/b" }, on({ "a|b", "a/b" }, "1\\c", "ascii"))
end)

-- opening rows ---------------------------------------------------------------

local small = { "┌──────┐", "│ ab   │", "└──────┘" }

test("o and O continue lines and keep the sides in place", function()
  eq({ "┌──────┐", "│ ab   │", "│ cd   │", "└──────┘" }, on(small, "2G3|ocd<Esc>"))
  drawit.stop()
  eq({ "┌──────┐", "│ cd   │", "│ ab   │", "└──────┘" }, on(small, "2G4|Ocd<Esc>"))
  drawit.stop()
  eq({ "a", "  b", "c" }, on({ "a", "c" }, "o  b<Esc>"))
end)

test("enter continues lines", function()
  eq({ "┌──────┐", "│ ab   │", "│ cd   │", "│ ef   │", "└──────┘" }, on(small, "2G4|a<CR>cd<CR>ef<Esc>"))
  drawit.stop()
  eq({ "ab", "cd" }, on({ "abcd" }, "la<CR><Esc>"))
end)

test("repair closes gaps", function()
  eq(
    { "┌───┐ │", "│   │ │", "│   │ │", "└───┘ v" },
    on({ "┌───┐ │", "", "│   │ │", "└───┘ v" }, "2G\\j")
  )
  drawit.stop()
  eq({ "+-+", "| |", "| |", "+-+", "", "+-+", "+-+" }, on({ "+-+", "| |", "", "+-+", "", "+-+", "+-+" }, "3G\\j", "ascii"))
  drawit.stop()
  eq(
    { "+---+  +-+", "| a +->| |", "|   |  | |", "| x |  | |", "+---+  +-+" },
    on({ "+---+  +-+", "| a +->| |", "", "| x |  | |", "+---+  +-+" }, "3G\\j", "ascii")
  )
  drawit.stop()
  local stacked = { "+-+", "| |", "+-+", "", "+-+", "| |", "+-+" }
  eq(stacked, on(stacked, "4G\\j", "ascii"))
end)

test("toggle key", function()
  drawit.setup({ toggle_key = "gz" })
  keys("gz")
  eq(true, drawit.is_active())
  keys("gz")
  eq(false, drawit.is_active())
  local toggle
  _G.Snacks = { toggle = function(opts)
    toggle = opts
    return { map = function(_, lhs) toggle.lhs = lhs end }
  end }
  drawit.setup({ toggle_key = "gz" })
  _G.Snacks = nil
  eq("gz", toggle.lhs)
  toggle.set(true)
  eq(true, toggle.get())
  toggle.set(false)
  eq(false, toggle.get())
  vim.keymap.del("n", "gz")
end)

test("a key mapped to the command becomes a toggle too", function()
  -- Let what earlier calls of setup() have scheduled run first.
  local idle = false
  vim.schedule(function() idle = true end)
  vim.wait(100, function() return idle end)

  local mapped = {}
  _G.Snacks = { toggle = function()
    return { map = function(_, lhs) mapped[#mapped + 1] = lhs end }
  end }
  drawit.setup({})
  -- lazy.nvim maps the keys of a plugin after setup().
  vim.keymap.set("n", "gz", "<cmd>DrawIt toggle<cr>")
  vim.keymap.set("n", "gy", "<cmd>DrawIt erase<cr>")
  vim.wait(100, function() return #mapped > 0 end)
  _G.Snacks = nil
  vim.keymap.del("n", "gz")
  vim.keymap.del("n", "gy")
  eq({ "gz" }, mapped)
end)

-- keeping sides in place -----------------------------------------------------

local pair = { "+------+  +---+", "| ab   |  | x |", "| cd   |  | y |", "+------+  +---+" }

-- Edits in normal mode; the event does not fire by itself without a screen.
local function edited(content, ...)
  start(content, "ascii")
  for _, input in ipairs({ ... }) do
    keys(input)
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
  end
  local result = lines()
  drawit.stop()
  return result
end

test("edits in normal mode do not move sides", function()
  local rest = { pair[3], pair[4] }
  local function row(text)
    return { pair[1], text, unpack(rest) }
  end
  eq(row("| b    |  | x |"), edited(pair, "2G3|x"))
  eq(row("|      |  | x |"), edited(pair, "2G3|dw"))
  eq(row("|      |  | x |"), edited(pair, "2G3|d$"))
  eq(row("| new  |  | x |"), edited(pair, "2G3|Cnew<Esc>"))
  eq(row("| abab |  | x |"), edited(pair, "2G3|yiwP"))
  eq({ pair[1], "| b    |  | x |", "| d    |  | y |", pair[4] }, edited(pair, "2G3|<C-v>jd"))
end)

test("an edit in normal mode widens every frame that needs it", function()
  eq(
    { "+---------+  +------+", "| abababa |  | xxxx |", "| cd      |  | y    |", "+---------+  +------+" },
    edited(pair, ":2s/ab/abababa/ | 2s/x/xxxx/<CR>")
  )
end)

test("undo and redo are left alone", function()
  eq(pair, edited(pair, "2G3|x", "u"))
  eq({ pair[1], "| b    |  | x |", pair[3], pair[4] }, edited(pair, "2G3|x", "u", "<C-r>"))
end)

test("only the box that is edited gets wider", function()
  -- on top of each other
  eq(
    { "+-------+", "| xxabc |", "+-------+", "+-----+", "| def |", "+-----+" },
    edited({ "+-----+", "| abc |", "+-----+", "+-----+", "| def |", "+-----+" }, "2G3|ixx<Esc>")
  )
  -- joined by a line, from both sides
  local joined_boxes = { "+-----+", "| abc |", "+--+--+", "   |", "   v", "+-----+", "| def |", "+-----+" }
  eq(
    { "+-------+", "| xxabc |", "+--+----+", "   |", "   v", "+-----+", "| def |", "+-----+" },
    edited(joined_boxes, "2G3|ixx<Esc>")
  )
  eq(
    { "+-----+", "| abc |", "+--+--+", "   |", "   v", "+-------+", "| xxdef |", "+-------+" },
    edited(joined_boxes, "7G3|ixx<Esc>")
  )
  -- in a box
  eq(
    { "+-----------+", "| +-------+ |", "| | xxabc | |", "| +-------+ |", "| +-----+   |", "| | def |   |", "| +-----+   |", "+-----------+" },
    edited(
      { "+---------+", "| +-----+ |", "| | abc | |", "| +-----+ |", "| +-----+ |", "| | def | |", "| +-----+ |", "+---------+" },
      "3G5|ixx<Esc>"
    )
  )
end)

test("boxes that are joined to one that moves go with it", function()
  eq(
    {
      "+-------+  +---+",
      "| xxabc |->| x |",
      "+-------+  +-+-+",
      "             |",
      "+-------+    |  +---+",
      "| wide  |    +->| y |",
      "+-------+       +---+",
    },
    edited({
      "+-----+  +---+",
      "| abc |->| x |",
      "+-----+  +-+-+",
      "           |",
      "+-------+  |  +---+",
      "| wide  |  +->| y |",
      "+-------+     +---+",
    }, "2G3|ixx<Esc>")
  )
end)

test("the cells of a table get wider together", function()
  eq(
    { "+-------+---+", "| xxabc | x |", "+-------+---+", "| def   | y |", "+-------+---+" },
    edited({ "+-----+---+", "| abc | x |", "+-----+---+", "| def | y |", "+-----+---+" }, "2G3|ixx<Esc>")
  )
end)

test("enter after typing stays in the frame", function()
  -- Typing moves the side to the right until insert mode ends. Blanks at the end
  -- must not take the cursor to the other side of it.
  local box = { "+-----+", "| abc |", "+-----+" }
  for _, blanks in ipairs({ "", " ", "    " }) do
    eq(
      { "+--------+", "| abc de |", "| fg     |", "+--------+" },
      edited(box, "2G5|a de" .. blanks .. "<CR>fg<Esc>")
    )
  end
  eq({ "+-----+", "| a   |", "| b   |", "| c   |", "+-----+" }, edited({ "+-----+", "|     |", "+-----+" }, "2G3|ia <CR>b <CR>c<Esc>"))
end)

test("a new row that is too long does not write over the box beside it", function()
  eq(
    { "+----------+  +---+", "| ab       |  | x |", "| long one |  |   |", "| more     |  |   |", "| cd       |  | y |", "+----------+  +---+" },
    edited(pair, "2G4|a<CR>long one<CR>more<Esc>")
  )
  eq(
    { "+----------+  +---+", "| ab       |  | x |", "| long one |  |   |", "| cd       |  | y |", "+----------+  +---+" },
    edited(pair, "2G4|olong one<Esc>")
  )
end)

test("a side can still be removed", function()
  eq({ pair[1], "| ab   |  | x ", pair[3], pair[4] }, edited(pair, "2G15|x"))
  eq({ pair[1], "| ab   ", pair[3], pair[4] }, edited(pair, "2G8|d$"))
end)

test("drawing is not taken for an edit", function()
  eq({ "+--+", "|  |", "+--+", "xx" }, edited({ "", "", "", "xx" }, "3L2J3H2K", "4G", "4G"))
end)

test("enter in a frame moves the text after the cursor down", function()
  eq(
    { "+------+  +---+", "| a    |  | x |", "| zb   |  |   |", "| cd   |  | y |", "+------+  +---+" },
    edited(pair, "2G3|a<CR>z<Esc>")
  )
end)

test("typing does not push sides away", function()
  eq(
    { "+------+  +---+", "| abcd |  | x |", "| cd   |  | y |", "+------+  +---+" },
    on(pair, "2G4|acd<Esc>", "ascii")
  )
  drawit.stop()
  eq(
    { "+------+  +---+", "| b    |  | x |", "| cd   |  | y |", "+------+  +---+" },
    on(pair, "2G3|cl<Esc>", "ascii")
  )
  drawit.stop()
  eq({ "+------+  +---+", "| xy   |  | x |", pair[3], pair[4] }, on(pair, "2G3|cwxy<Esc>", "ascii"))
  drawit.stop()
  eq({ "+------+  +---+", "| zzb  |  | x |", pair[3], pair[4] }, on(pair, "2G3|szz<Esc>", "ascii"))
  drawit.stop()
  eq({ "+------+  +---+", "| q    |  | x |", pair[3], pair[4] }, on(pair, "2G3|<C-v>lcq<Esc>", "ascii") and (function()
    vim.wait(20)
    return lines()
  end)())
end)

test("typing more than fits widens the drawing", function()
  eq(
    { "+---------+  +---+", "| abcdefg |  | x |", "| cd      |  | y |", "+---------+  +---+" },
    on(pair, "2G4|acdefg<Esc>", "ascii")
  )
  drawit.stop()
  eq(
    { "title", "╔════════╗", "║ chữ ab ║", "╚═══╤════╝", "    │" },
    on({ "title", "╔═════╗", "║ chữ ║", "╚═══╤═╝", "    │" }, "3G5|a ab<Esc>", "double")
  )
end)

test("typing with a block insert widens once", function()
  on({ "+----+", "| ab |", "| cd |", "+----+" }, "2G3|<C-v>jI--<Esc>", "ascii")
  vim.wait(20)
  eq({ "+------+", "| --ab |", "| --cd |", "+------+" }, lines())
end)

test("typing and aligning are one undo step", function()
  start(pair, "ascii")
  vim.cmd("let &undolevels = &undolevels")
  keys("2G4|acdefg<Esc>")
  keys("u")
  eq(pair, lines())
end)

test("typing outside of drawings changes nothing else", function()
  eq({ "say ab  --->", "cd" }, on({ "ab  --->", "cd" }, "isay <Esc>", "ascii"))
  drawit.stop()
  drawit.setup({ auto_align = false })
  eq({ "+----+", "| xab |", "+----+" }, on({ "+----+", "| ab |", "+----+" }, "2G3|ix<Esc>", "ascii"))
end)

-- repairing --------------------------------------------------------------------

local function repaired(content, input, mode)
  return on(content, (input or "") .. "\\j", mode or "ascii")
end

test("repair moves sides back and widens if needed", function()
  eq(
    { "+------+", "| abcd |", "| cd   |", "+------+" },
    repaired({ "+------+", "| abcd   |", "| cd   |", "+------+" })
  )
  drawit.stop()
  eq(
    { "+----------+", "| abcdefgh |", "| cd       |", "+----------+" },
    repaired({ "+------+", "| abcdefgh   |", "| cd   |", "+------+" })
  )
  drawit.stop()
  eq(
    { "+------+", "| a    |", "| b    |", "| cd   |", "+------+" },
    repaired({ "+------+", "| a  |", "| b  |", "| cd   |", "+------+" })
  )
end)

test("repair fixes several kinds of damage at once", function()
  eq(
    { "+----------+", "| abcdefgh |", "| cd       |", "|          |", "| ef       |", "+----------+" },
    repaired({ "+--  --+", "| abcdefgh   |  -", "| cd   |     ||", "", "| ef   |", "+------+" }, "2G")
  )
end)

test("repair handles nested and neighbouring frames", function()
  eq(
    { "┌─────────┐ ┌─┐", "│ ┌─────┐ │ │ │", "│ │ abc │ │ │ │", "│ └─────┘ │ │ │", "└─────────┘ └─┘" },
    repaired(
      { "┌─────────┐ ┌─┐", "│ ┌─────┐ │ │ │", "│ │ abc    │ │ │ │", "│ └─────┘ │ │ │", "└─────────┘ └─┘" },
      "",
      "single"
    )
  )
end)

test("repair adds missing borders and corners", function()
  eq(
    { "+------+", "| ab   |", "|      |", "+------+" },
    repaired({ "+--  --+", "| ab   |", "", "+------+" })
  )
  drawit.stop()
  eq({ "┌────┐", "│ ab │", "└────┘" }, repaired({ "┌──── ", "│ ab │", "└────┘" }, "", "single"))
end)

test("repair removes strays but not text", function()
  eq(
    { "+------+", "| - ab |", "| a | b|", "+------+", "  item - x" },
    repaired({ "+------+   |", "| - ab |     ||", "| a | b|  -", "+------+", "  item - x" })
  )
end)

test("repair leaves good drawings and labels alone", function()
  for _, content in ipairs({
    pair,
    joined,
    { "+---+", "| a |", "+-+-+", "  |", " yes", "  |", "  v", "+---+", "| b |", "+---+" },
    { "+---+", "| a |", "+---+", "", "+---+", "| b |", "+---+" },
    { "| a | b |", "|---|---|", "| 1 | 2 |" },
    { "- one", "- two", "a || b" },
  }) do
    eq(content, repaired(content))
    drawit.stop()
  end
end)

-- moving frames --------------------------------------------------------------

local frame = { "┌────┐ giữ", "│ chữ│ yên", "└────┘ đây" }

test("move the frame around the cursor", function()
  eq(
    { "       giữ", "       yên", "       đây", " ┌────┐", " │ chữ│", " └────┘" },
    on(frame, "2G3|\\m3Jl<CR>")
  )
  eq({ 5, 4 }, { vim.fn.line("."), vim.fn.virtcol(".") })
end)

test("move from the border, with arrow keys", function()
  eq({ "", " ┌─┐", " │a│", " └─┘" }, on({ "┌─┐", "│a│", "└─┘" }, "\\m<Down><Right><CR>"))
  drawit.stop()
  eq({ "", " +-+", " |a|", " +-+" }, on({ "+-+", "|a|", "+-+" }, "\\mjl<CR>", "ascii"))
end)

test("what a frame passes over stays", function()
  eq({ "         ┌─┐", "     text│a│", "         └─┘" }, on({ "┌─┐", "│a│  text", "└─┘" }, "\\m9l<CR>"))
end)

test("cancel a move", function()
  eq(frame, on(frame, "2G3|\\m9J5l<Esc>"))
  eq({ 2, 3 }, { vim.fn.line("."), vim.fn.virtcol(".") })
end)

test("a move is one undo step", function()
  start(frame, "single")
  vim.cmd("let &undolevels = &undolevels")
  keys("2G3|\\m5J5lkh<CR>")
  assert(not vim.deep_equal(frame, lines()))
  keys("u")
  eq(frame, lines())
end)

test("move the start and the end of a line along the boxes", function()
  local pair = { "+-----+     +-----+", "|     +---->|     |", "|  a  |     |  b  |", "|     |     |     |", "+-----+     +-----+" }
  eq(
    { "+-----+     +-----+", "|     |     |     |", "|  a  |     |  b  |", "|     +---->|     |", "+-----+     +-----+" },
    on(pair, "2G8|\\e2j<Tab>2j<CR>", "ascii")
  )
  -- Around a corner, by the end that is closer.
  local result = on(pair, "2G11|\\e3jl<CR>", "ascii")
  eq({ "+-----+   | +-----+", "          |   ^", "          +---+" }, vim.list_slice(result, 5))
  eq(pair, on(pair, "2G8|\\e2j<Esc>", "ascii"))
  eq(pair, on(pair, "2G8|\\ejk<CR>", "ascii"))
end)

test("the moved end skips other lines and keeps the text", function()
  local two = { "+---+    +---+", "|   +--->|   |", "| a +--->| b |", "|   |    |   |", "+---+    +---+" }
  eq("|   +--->|   |", on(two, "2G6|\\ej<Tab>j<CR>", "ascii")[4])
  local result = on({ "+------+ 1  has  N +-------+", "| User +---------->| Order |", "+------+           +-------+" }, "2G9|\\ejhhh<CR>", "ascii")
  eq({
    "+------+           N +-------+",
    "| User |         +-->| Order |",
    "+--+---+         |   +-------+",
    "   | 1   has     |",
    "   +-------------+",
  }, result)
end)

test("an end moves to the top of a box on the first row", function()
  local pair = { "+---+    +---+", "| a +--->| b |", "+---+    +---+" }
  eq({ "       +--+", "       |  v", "+---+  | +---+", "| a +--+ | b |", "+---+    +---+" }, on(pair, "2G9|\\ek<CR>", "ascii"))
  eq(pair, on(pair, "2G9|\\ek<Esc>", "ascii"))
  eq(pair, on(pair, "2G9|\\ekj<BS>h<CR>", "ascii"))
end)

test("lines follow a moved frame", function()
  local pair = { "+---+    +---+", "| a +--->| b |", "+---+    +---+" }
  eq(
    { "         +---+", "  +----->| b |", "  |      +---+", "+-+-+", "| a |", "+---+" },
    on(pair, "2G3|\\m3j<CR>", "ascii")
  )
  eq({ "+---+       +---+", "| a +------>| b |", "+---+       +---+" }, on(pair, "2G12|\\m3l<CR>", "ascii"))
  -- Back at its place, or cancelled, everything is as it was.
  eq(pair, vim.list_slice(on(pair, "2G12|\\m3l3h<CR>", "ascii"), 1, 3))
  eq(pair, on(pair, "2G12|\\m3l2j<Esc>", "ascii"))
end)

test("moving a frame and its lines is one undo step", function()
  local pair = { "+---+    +---+", "| a +--->| b |", "+---+    +---+" }
  start(pair)
  vim.cmd("let &undolevels = &undolevels")
  keys("2G12|\\m3l3j<CR>")
  assert(not vim.deep_equal(pair, lines()))
  keys("u")
  eq(pair, lines())
end)

test("lines of a moved frame keep their text", function()
  eq({
    "+------+",
    "| User |",
    "+---+--+",
    "    | 1",
    "    |",
    "    |    has     N +-------+",
    "    +------------->| Order |",
    "                   +-------+",
  }, on({
    "+------+ 1  has  N +-------+",
    "| User +---------->| Order |",
    "+------+           +-------+",
  }, "2G22|\\m5j<CR>", "ascii"))
end)

test("a branch follows, the rest of the line stays", function()
  local tree = {
    "    +---+",
    "    | a |",
    "    +-+-+",
    "      |",
    "  +---+---+",
    "  |       |",
    "  v       v",
    "+---+   +---+",
    "| b |   | c |",
    "+---+   +---+",
  }
  local result = on(tree, "9G11|\\m4l<CR>", "ascii")
  eq({ "  +---+-------+", "  |           |", "  v           v", "+---+       +---+" }, vim.list_slice(result, 5, 8))
end)

test("only the crossed line stays where a line is taken away", function()
  eq(
    { "      │", "      │    ┌───┐", "   ┌──┼───>│ b │", "┌──┴┐ │    └───┘", "│ a │ │", "└───┘ │" },
    on({ "      │", "┌───┐ │    ┌───┐", "│ a ├─┼───>│ b │", "└───┘ │    └───┘", "      │", "      │" }, "3G3|\\m2j<CR>")
  )
end)

test("a new row does not take an arrowhead from its frame", function()
  local tall = { " |", " v", "+-+", "|a|", "+-+" }
  eq({ " |", " |", " v", "+-+", "|a|", "+-+" }, on(tall, "2Go<Esc>", "ascii"))
end)

test("a frame that shares a side leaves it behind", function()
  eq(
    { "    ┌───┐", "    │ b │", "    └───┘", "┌───┐", "│ a │", "└───┘" },
    on({ "┌───┬───┐", "│ a │ b │", "└───┴───┘" }, "2G3|\\m3j<CR>")
  )
end)

test("the inner of two frames moves", function()
  eq(
    { "┌──────┐", "│  ┌─┐ │", "│  │a│ │", "│  └─┘ │", "└──────┘" },
    on({ "┌──────┐", "│ ┌─┐  │", "│ │a│  │", "│ └─┘  │", "└──────┘" }, "3G4|\\ml<CR>")
  )
end)

local sloped = { "+---+", "| a |", "+---+", "     \\", "      \\", "       \\", "        +---+", "        | b |", "        +---+" }

test("a slope that starts at a box leaves its side whole", function()
  local pair = { "+---+", "| a |", "+---+", "", "", "", "        +---+", "        | b |", "        +---+" }
  drawit.setup({ keymaps = { draw_down_right = "D" } })
  eq(sloped, on(pair, "3G5|4D", "ascii"))
  eq({ "+---+", "| a |", "+---+", "   \\", "    \\" }, on({ "+---+", "| a |", "+---+", "", "" }, "3G3|2D", "ascii"))
end)

test("slopes follow a moved frame", function()
  local wide = {
    "+---+",
    "| a |",
    "+---+",
    "     --",
    "       \\--",
    "          \\-",
    "            +---+",
    "            | b |",
    "            +---+",
  }
  eq(wide, on(sloped, "8G11|\\m4l<CR>", "ascii"))
  eq(sloped, on(sloped, "8G11|\\m4l<CR>\\m4h<CR>", "ascii"))
  eq(sloped, on(sloped, "8G11|\\m4l<Esc>", "ascii"))
  eq(sloped, on(sloped, "8G11|\\m4l4h<CR>", "ascii"))
  eq({
    "    +---+",
    "    | a |",
    "    +---+",
    "         /",
    "        /",
    "       /",
    "        +---+",
    "        | b |",
    "        +---+",
  }, on(sloped, "2G3|\\m4l<CR>", "ascii"))
end)

test("connect two boxes with a sloped line", function()
  local jump = require("drawit.jump")
  local choose = jump.choose_box
  jump.choose_box = function(boxes)
    return boxes[#boxes]
  end
  local ok, err = pcall(function()
    local pair = { "+---+", "| a |", "+---+", "", "", "           +---+", "           | b |", "           +---+" }
    local arrow = {
      "+---+",
      "| a |\\",
      "+---+ \\",
      "       \\",
      "        \\",
      "         \\ +---+",
      "          >| b |",
      "           +---+",
    }
    eq(arrow, on(pair, "2G3|\\A", "ascii"))
    eq("          \\| b |", on(pair, "2G3|\\L", "ascii")[7])
    eq(arrow, on(pair, "2G3|\\A7G14|\\m3l<CR>\\m3h<CR>", "ascii"))
    eq(vim.list_slice(pair, 1, 5), vim.list_slice(on(pair, "2G3|\\A4G8|\\x", "ascii"), 1, 5))
    -- side by side
    eq("| a |-------->| b |", on({ "+---+         +---+", "| a |         | b |", "+---+         +---+" }, "2G3|\\A", "ascii")[2])
    -- no room, or a box in the way
    local tight = { "+---+", "| a |", "+---+", "+---+", "| b |", "+---+" }
    eq(tight, on(tight, "2G3|\\A", "ascii"))
    local blocked = { "+---+", "| a |", "+---+", "", "+---+", "| c |", "+---+", "", "+---+", "| b |", "+---+" }
    eq(blocked, on(blocked, "2G3|\\A", "ascii"))
  end)
  jump.choose_box = choose
  assert(ok, err)
end)

test("a slope is taken up to its next bend", function()
  eq(
    { "  +---+", "  | a |", "  +---+", "    -", "     \\-      +---+", "       ----->| b |", "             +---+" },
    on({ "+---+", "| a |", "+---+", "     \\", "      \\      +---+", "       ----->| b |", "             +---+" }, "2G3|\\m2l<CR>", "ascii")
  )
end)

test("a side with a slope in it is closed when the frame is moved", function()
  local result = on({ "+---+", "| a |", "+-\\-+", "   \\", "    \\", "" }, "2G3|\\ml<CR>", "ascii")
  eq({ " +---+", " | a |", " +---+" }, vim.list_slice(result, 1, 3))
end)

test("a diamond moves without the text around it, and its lines follow", function()
  eq(
    { "ab       cd", "      X", "     / \\", "ef  X a X  gh", "     \\ /", "      X" },
    on({ "ab   X   cd", "    / \\", "   X a X", "ef  \\ /    gh", "     X", "" }, "3G6|\\mlj<CR>", "ascii")
  )
  local arrow = { "  X", " / \\      +---+", "X a X---->| b |", " \\ /      +---+", "  X" }
  eq(
    { "   X", "  / \\     +---+", " X a X--->| b |", "  \\ /     +---+", "   X" },
    on(arrow, "3G3|\\ml<CR>", "ascii")
  )
  eq(
    { "  X", " / \\        +---+", "X a X------>| b |", " \\ /        +---+", "  X" },
    on(arrow, "3G13|\\m2l<CR>", "ascii")
  )
end)

test("a slash next to a box is text", function()
  eq({ "+---+", "| a |  x/y", "+---+/ or" }, vim.list_slice(on({ "+---+", "| a |  x/y", "+---+/ or", "" }, "2G3|\\mj<Esc>", "ascii"), 1, 3))
  eq("     / or", on({ "+---+", "| a |  x/y", "+---+/ or", "", "", "" }, "2G3|\\m3j<CR>", "ascii")[3])
end)

test("move a selection with its connections", function()
  eq({ "", " ┌─┐  ┌─┐", " │a├─>│b│", " └─┘  └─┘" }, on({ "┌─┐  ┌─┐", "│a├─>│b│", "└─┘  └─┘" }, "V2j\\mjl<CR>"))
end)

test("no frame to move", function()
  eq({ "┌──", "│ a", "└──" }, on({ "┌──", "│ a", "└──" }, "2G3|\\m"))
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

-- boxes with a title ---------------------------------------------------------

-- Presses keys that ask for text, and answers.
local function titled(content, input, answer, mode)
  local original = vim.ui.input
  vim.ui.input = function(_, on_confirm)
    on_confirm(answer)
  end
  start(content, mode or "ascii")
  keys(input)
  vim.wait(20)
  vim.ui.input = original
  return lines()
end

local user = {
  "+------+",
  "| User |",
  "+------+",
  "| id   |",
  "| name |",
  "+------+",
}

test("a new box with a title", function()
  eq(user, titled({ "" }, "\\S", "User | id | name"))
  eq({ 4, 3 }, { vim.fn.line("."), vim.fn.virtcol(".") })
  eq({ "╔═════╗", "║ Tên ║", "╠═════╣", "║     ║", "╚═════╝" }, titled({ "" }, "\\S", "Tên", "double"))
  eq({ "" }, titled({ "" }, "\\S", nil))
  eq({ "" }, titled({ "" }, "\\S", " | "))
end)

test("a new box with a title goes below what is in the way", function()
  local expected = { "", "", "some text", "" }
  vim.list_extend(expected, user)
  eq(expected, titled({ "", "", "some text" }, "\\S", "User | id | name"))
end)

test("a title for text, a selection and a box", function()
  eq(user, on({ "User", "id", "name" }, "\\S", "ascii"))
  eq(user, on({ "User", "id", "name" }, "VG\\S", "ascii"))
  local plain = { "+------+", "| User |", "| id   |", "| name |", "+------+" }
  eq(user, on(plain, "4G4|\\S", "ascii"))
  eq({ "┌───┐", "│ a │", "├───┤", "│   │", "└───┘" }, on({ "┌───┐", "│ a │", "└───┘" }, "2G3|\\S", "ascii"))
  -- A second time, nothing changes.
  eq(user, on(user, "4G4|\\S", "ascii"))
  -- Boxes side by side get their lines in the same row.
  eq(
    { "+---+ +---+", "| a | | c |", "+---+ +---+", "| b | | d |", "+---+ +---+" },
    on({ "+---+ +---+", "| a | | c |", "| b | | d |", "+---+ +---+" }, "2G3|\\S2G9|\\S", "ascii")
  )
  -- Lines beside and below the box go on, but not into it.
  eq(
    { "+---+ |", "| a | |", "+---+ |", "|   | |", "+-+-+ |", "  |   |" },
    on({ "+---+ |", "| a | |", "+-+-+ |", "  |   |" }, "2G3|\\S", "ascii")
  )
end)

test("a box with a title is one box", function()
  local jump, Canvas = require("drawit.jump"), require("drawit.canvas")
  local function boxes(content)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, content)
    return jump.boxes(Canvas.new())
  end
  eq({ { row0 = 1, col0 = 1, row1 = 6, col1 = 8, dividers = { 3 } } }, boxes(user))
  eq(1, #boxes({ "┌─┐", "│a│", "├─┤", "│b│", "├─┤", "│c│", "└─┘" }))
  -- Two boxes on top of each other, and the cells of a table, are not.
  eq(2, #boxes({ "+-+", "|a|", "+-+", "+-+", "|b|", "+-+" }))
  eq(4, #boxes({ "+-+-+", "|a|b|", "+-+-+", "|c|d|", "+-+-+" }))
end)

test("move, erase and edit a box with a title", function()
  local moved = { "" }
  vim.list_extend(moved, user)
  for _, cell in ipairs({ "2G4|", "5G4|", "3G4|", "1G1|" }) do
    eq(moved, on(user, cell .. "\\mj<CR>", "ascii"))
    eq({ "", "", "", "", "", "" }, on(user, cell .. "\\d", "ascii"))
    eq({ "", "  User", "", "  id", "  name", "" }, on(user, cell .. "\\D", "ascii"))
    eq(user, on(user, cell .. "\\j", "ascii"))
  end
  eq(
    { "+--------+", "| UserXX |", "+--------+", "| id     |", "| name   |", "+--------+" },
    on(user, "2G6|aXX<Esc>", "ascii")
  )
  eq(
    { "+------+", "| User |", "+------+", "| id   |", "| name |", "| age  |", "+------+" },
    on(user, "5G3|oage<Esc>", "ascii")
  )
end)

test("repair a box with a title", function()
  local damaged = vim.deepcopy(user)
  damaged[4], damaged[5] = "| id  |", "| name|"
  eq(user, on(damaged, "4G2|\\j", "ascii"))
  eq({ "+-----+", "| ab  |", "+-----+", "| c   |", "+-----+" }, on({ "+-----+", "| ab |", "+-----+", "| c     |", "+-----+" }, "2G2|\\j", "ascii"))
  -- What is between two boxes stays open.
  local stacked = { "+-----+", "| a   |", "+--+--+", "   |", "   |", "+--+--+", "| b   |", "+-----+" }
  eq(stacked, on(stacked, "2G2|\\j", "ascii"))
end)

-- boxes for a condition ------------------------------------------------------

-- Like on(), but in a new buffer, so that edits are not compared with older text.
local function fresh(content, input)
  vim.cmd.enew({ bang = true })
  vim.cmd.redraw()
  return on(content, input, "ascii")
end

local stock = { "", "+----<?>----+", "| In stock? |", "+-----------+" }

test("a new box for a condition", function()
  eq(vim.list_slice(stock, 2), titled({ "" }, "\\i", "In stock?"))
  eq({ 2, 3 }, { vim.fn.line("."), vim.fn.virtcol(".") })
  eq({ "╔══<?>══╗", "║ Còn?  ║", "╚═══════╝" }, titled({ "" }, "\\i", "Còn?", "double"))
  eq({ "text", "", "+--<?>--+", "| a     |", "| b     |", "+-------+" }, titled({ "text", "" }, "2G\\i", "a | b"))
  eq({ "" }, titled({ "" }, "\\i", nil))
end)

test("a condition from text, a selection and a box", function()
  eq(vim.list_slice(stock, 2), on({ "In stock?" }, "\\i", "ascii"))
  eq({ "┌───<?>────┐", "│ a b c    │", "│ next one │", "└──────────┘" }, on({ "a b c", "next one" }, "VG\\i"))
  local plain = { "", "+-----------+", "| In stock? |", "+-----------+" }
  eq(stock, on(plain, "3G4|\\i", "ascii"))
  eq({ 3, 4 }, { vim.fn.line("."), vim.fn.virtcol(".") })
  eq(plain, on(stock, "3G4|\\i", "ascii"))
  eq(plain, on(stock, "2G7|\\i", "ascii"))
  eq({ "+--<?>--+", "| a     |", "+-------+" }, on({ "+---+", "| a |", "+---+" }, "2G3|\\i", "ascii"))
end)

test("move, erase, edit and repair a condition", function()
  for _, cell in ipairs({ "3G4|", "2G7|" }) do
    local moved = { "", "" }
    for i = 2, 4 do
      moved[#moved + 1] = "  " .. stock[i]
    end
    eq(moved, fresh(stock, cell .. "\\m2lj<CR>"))
    eq({ "", "", "", "" }, fresh(stock, cell .. "\\d"))
    eq({ "", "", "  In stock?", "" }, fresh(stock, cell .. "\\D"))
  end
  eq({ "", "", "  In stock?", "" }, fresh(stock, "2G7|\\x"))
  local wide = { "", "+------<?>------+", "| In stock? now |", "+---------------+" }
  eq(wide, fresh(stock, "3G11|a now<Esc>"))
  eq(stock, fresh(stock, "3G11|a now<Esc>u"))
  eq({ stock[1], stock[2], stock[3], "| b         |", stock[4] }, fresh(stock, "3G3|ob<Esc>"))
  eq(stock, fresh({ "", stock[2], "| In stock?   |", stock[4] }, "3G3|\\j"))
end)

test("the mark of a condition moves aside for a line and comes back", function()
  local drawn = { "      |", "+-<?>-+-----+", stock[3], stock[4] }
  eq(drawn, fresh(stock, "1G7|J"))
  eq(stock, fresh(stock, "1G7|J1G7|\\x"))
  eq(stock, fresh(stock, "2G1|12L"))
end)

test("the old mark of a condition is replaced", function()
  for _, mark in ipairs({ "[?]", "(?)" }) do
    local old = { "", "+----" .. mark .. "----+", stock[3], stock[4] }
    local moved = { "", "", " " .. stock[2], " " .. stock[3], " " .. stock[4] }
    eq(moved, fresh(old, "3G4|\\mlj<CR>"))
    eq({ "", "+-----------+", stock[3], stock[4] }, fresh(old, "3G4|\\i"))
  end
end)

test("Markdown hides nothing of a condition", function()
  vim.cmd.enew({ bang = true })
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.list_slice(stock, 2))
  vim.treesitter.start(0, "markdown")
  local parser = vim.treesitter.get_parser(0, "markdown")
  parser:parse(true)
  parser:for_each_tree(function(tree, language)
    local query = vim.treesitter.query.get(language:lang(), "highlights")
    for _, _, metadata in query:iter_captures(tree:root(), 0) do
      eq(nil, metadata.conceal)
    end
  end)
  vim.treesitter.stop(0)
end)

test("<?> in text is not a condition", function()
  local content = { "a<?>b <?>", "---<?>---", stock[2], "| x <?> y   |", stock[4] }
  local expected = { content[1], content[2], "", content[3], content[4], content[5] }
  eq(expected, on(content, "4G3|\\mj<CR>", "ascii"))
end)

test("mark a row as a foreign key", function()
  local order = { "+---------+", "| Order   |", "+---------+", "| id      |", "| user_id |", "+---------+" }
  local marked = {
    "+------------+",
    "| Order      |",
    "+------------+",
    "| id         |",
    "| user_id FK |",
    "+------------+",
  }
  eq(marked, on(order, "5G5|\\k", "ascii"))
  eq({ 5, 5 }, { vim.fn.line("."), vim.fn.virtcol(".") })
  -- Where there is room, nothing gets wider.
  eq("| id FK   |", on(order, "4G3|\\k", "ascii")[4])
  eq("| id PK   |", on(order, "4G3|\\K", "ascii")[4])
  eq("| id PK FK |", on(order, "4G3|\\k\\K", "ascii")[4])
  eq("| id FK    |", on(order, "4G3|\\K\\k\\K", "ascii")[4])
  eq("| id       |", on(order, "4G3|\\K\\k\\K\\k", "ascii")[4])
  -- A word that ends with "FK" is not a mark.
  eq("| a_FK FK |", on({ "+------+", "| a_FK |", "+------+" }, "2G3|\\k", "ascii")[2])
  eq("| user_id    |", on(marked, "5G5|\\k", "ascii")[5])
  eq("│ mã_người FK │", on({ "┌──────────┐", "│ mã_người │", "└──────────┘" }, "2G3|\\k")[2])
  -- Not the title, lines, blank rows, or outside of a box.
  for _, cell in ipairs({ "2G3|", "1G3|", "3G3|", "5G30|" }) do
    eq(order, on(order, cell .. "\\k", "ascii"))
  end
  local blank = { "+---+", "|   |", "+---+" }
  eq(blank, on(blank, "2G3|\\k", "ascii"))
end)

test("line up names, types and keys", function()
  local order = {
    "+----------------+  +---+",
    "| Order          |  | x |",
    "+----------------+  +---+",
    "| id int PK      |",
    "| user_id int FK +->",
    "| note varchar   |",
    "|                |",
    "+----------------+",
  }
  local aligned = {
    "+--------------------+  +---+",
    "| Order              |  | x |",
    "+--------------------+  +---+",
    "| id      int     PK |",
    "| user_id int     FK +->",
    "| note    varchar    |",
    "|                    |",
    "+--------------------+",
  }
  for _, cell in ipairs({ "2G3|", "5G3|" }) do
    eq(aligned, on(order, cell .. "\\=", "ascii"))
  end
  eq(aligned, on(aligned, "5G3|\\=", "ascii"))
  -- Marks stay lined up.
  eq("| note    varchar FK |", on(aligned, "6G3|\\k", "ascii")[6])
  eq("| id      int     PK FK |", on(aligned, "4G3|\\k", "ascii")[4])
  eq("| user_id int           +->", on(aligned, "4G3|\\k5G3|\\k", "ascii")[5])
  -- Types of several words, wide characters, and a box without a title.
  local wide = { "┌──────────────────────────┐", "│ tên varchar(9)  not null │", "│ 名前 text                │", "└──────────────────────────┘" }
  eq({ wide[1], "│ tên  varchar(9) not null │", wide[3], wide[4] }, on(wide, "2G3|\\="))
  local blank = { "+---+", "|   |", "+---+" }
  eq(blank, on(blank, "2G3|\\=", "ascii"))
end)

test("a marked row keeps the lines of its box", function()
  eq(
    {
      "+------+     +------------+     +------+",
      "| User |     | Order      |     | Item |",
      "+------+     +------------+     +------+",
      "| id   |<----+ user_id FK +---->| id   |",
      "+------+     +------------+     +------+",
    },
    edited({
      "+------+     +---------+     +------+",
      "| User |     | Order   |     | Item |",
      "+------+     +---------+     +------+",
      "| id   |<----+ user_id +---->| id   |",
      "+------+     +---------+     +------+",
    }, "4G16|\\k")
  )
end)

test("lines follow a box with a title", function()
  local pair = {
    "+------+     +-------+",
    "| User |     | Order |",
    "+------+     +-------+",
    "| id   +---->| id    |",
    "| name |     | total |",
    "+------+     +-------+",
  }
  local result = on(pair, "2G16|\\m3l<CR>", "ascii")
  eq("| id   +------->| id    |", result[4])
  eq("| User |        | Order |", result[2])
  -- Erasing one leaves the line.
  eq("| id   +---->", on(pair, "2G16|\\d", "ascii")[4])
end)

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
    eval = function(expr)
      return request("nvim_eval", expr)
    end,
    lua = function(code, ...)
      return request("nvim_exec_lua", code, { ... })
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

test("Markdown does not hide the strokes of a slope", function()
  local content = {
    "",
    "a \\* b",
    "",
    "+---+",
    "| ế |\\-",
    "+---+  \\-",
    "         \\",
    "          \\",
    "         +---+",
  }
  -- What nvim-treesitter does, with things that could confuse the parser of queries.
  local query = [[
    ; a comment (
    (inline_link ["[" "(" ")"] @conceal (#set! conceal ""))
    ((backslash_escape) @conceal
      (#offset! @conceal 0 0 0 -1)
      (#set! conceal ""))
    ((hard_line_break "\\" @conceal) (#set! conceal ""))
  ]]
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/queries/markdown_inline", "p")
  vim.fn.writefile(vim.split(query, "\n"), dir .. "/queries/markdown_inline/highlights.scm")
  local c = child(content)
  c.lua(
    [[
      vim.opt.rtp:prepend(...)
      vim.cmd("DrawIt stop")
      vim.bo.filetype = "markdown"
      vim.wait(20)
      vim.treesitter.start(0, "markdown")
      vim.wo.conceallevel = 3
      vim.wo.concealcursor = "nvic"
      vim.cmd.redraw()
    ]],
    dir
  )
  local shown = {}
  for row = 1, #content do
    shown[row] = c.eval(("join(map(range(1, 20), 'screenstring(%d, v:val)'), '')"):format(row)):gsub("%s+$", "")
  end
  c.close()
  -- Other escapes stay hidden.
  content[2] = "a * b"
  eq(content, shown)
end)

test("typed keys: lines follow while a frame moves, and one undo brings it back", function()
  local pair = { "+---+    +---+", "| a +--->| b |", "+---+    +---+" }
  local c = child(pair)
  c.input("2G12|")
  c.input("\\m")
  c.input("2j")
  c.input("1j")
  local moved = { "+---+", "| a |", "+-+-+", "  |      +---+", "  +----->| b |", "         +---+" }
  eq({ "+---+", "| a |", "+-+-+" }, vim.list_slice(c.lines(), 1, 3))
  c.input("<CR>")
  eq(moved, c.lines())
  c.input("u")
  eq(pair, c.lines())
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

-- These depend on what is on the screen.
test("jump by letter", function()
  local content = {
    "+-----+    +---+",
    "| câu |--->| b |",
    "+-----+    +---+",
  }
  for _ = 1, 30 do
    content[#content + 1] = ""
  end
  vim.list_extend(content, { "+---+", "| z |", "+---+" })
  local c = child(content)
  local position = "line('.') .. ':' .. virtcol('.')"
  -- The closest gets "a", and what is at the cursor gets nothing.
  for _, step in ipairs({ { "a", "2:3" }, { "a", "2:8" }, { "s", "2:14" }, { "<Esc>", "2:14" }, { "d", "2:14" } }) do
    c.input("\\\\" .. step[1])
    eq(step[2], c.eval(position))
  end
  eq({}, c.eval("nvim_buf_get_extmarks(0, nvim_get_namespaces()['drawit-jump'], 0, -1, {})"))
  eq(content, c.lines())
  c.close()
end)

test("jump by two letters if there are many boxes", function()
  local content = {}
  for _ = 1, 6 do
    vim.list_extend(content, { ("+-+ "):rep(6), ("|x| "):rep(6), ("+-+ "):rep(6) })
  end
  local c = child(content)
  c.input("\\\\aa")
  eq({ 2, 2 }, c.eval("[line('.'), virtcol('.')]"))
  c.input("\\\\aa")
  eq({ 2, 6 }, c.eval("[line('.'), virtcol('.')]"))
  c.close()
end)

test("connect boxes by letter", function()
  local content = {
    "+-----+  +-----+  +-----+",
    "| abc |  | mid |  | def |",
    "+-----+  +-----+  +-----+",
  }
  local c = child(content)
  c.input("2G3|\\aa")
  eq("| abc +->| mid |  | def |", c.lines()[2])
  eq({ 2, 3 }, c.eval("[line('.'), virtcol('.')]"))
  c.input("u\\la")
  eq("| abc +--+ mid |  | def |", c.lines()[2])
  -- around the box between them
  c.input("u\\as")
  eq({
    content[1],
    content[2],
    "+--+--+  +-----+  +-----+",
    "   |                 ^",
    "   +-----------------+",
  }, c.lines())
  c.input("u\\a<Esc>")
  eq(content, c.lines())
  c.close()
end)

test("connect conditions", function()
  local content = {
    "+-----+",
    "| Bat |",
    "+-----+",
    "",
    "",
    "+----<?>----+   +---+",
    "| In stock? |   | b |",
    "+-----------+   +---+",
  }
  -- An arrow can point at the mark, a line moves it aside.
  for input, expected in pairs({
    ["2G3|\\aa"] = { [3] = "+--+--+", [5] = "   v", [6] = content[6] },
    ["2G3|\\la"] = { [3] = "+--+--+", [5] = "   |", [6] = "+--+-<?>----+   +---+" },
    ["7G3|\\as"] = { [6] = content[6], [7] = "| In stock? +-->| b |" },
  }) do
    local c = child(content)
    c.input(input)
    local result = c.lines()
    c.close()
    for row, line in pairs(expected) do
      eq(line, result[row])
    end
  end
end)

test("the mark of a condition has a color while drawing", function()
  local c = child({ "+--<?>--+  <?>", "| é     |", "+-------+", "", "" })
  c.input("G")
  local function colored()
    c.eval("execute('redraw')")
    local plain, result = c.eval("screenattr(1, 2)"), {}
    for _, col in ipairs({ 3, 4, 5, 6, 7, 12 }) do
      result[#result + 1] = c.eval(("screenattr(1, %d)"):format(col)) ~= plain
    end
    return result
  end
  eq({ false, true, true, true, false, false }, colored())
  c.input(":DrawIt stop<CR>")
  eq({ false, false, false, false, false, false }, colored())
  c.input(":DrawIt<CR>")
  eq({ false, true, true, true, false, false }, colored())
  c.close()
end)

test("connect boxes with a title", function()
  local content = {
    "+------+     +-------+",
    "| User |     | Order |",
    "+------+     +-------+",
    "| id   |     | id    |",
    "| name |     | total |",
    "+------+     +-------+",
  }
  for _, cell in ipairs({ "2G3|", "5G3|" }) do
    local c = child(content)
    -- The other box has a single letter.
    c.input(cell .. "\\aa")
    local result = c.lines()
    eq("| id   +---->| id    |", result[4])
    result[4] = content[4]
    eq(content, result)
    c.input("\\t1 |  | N<CR>")
    eq("+------+ 1  N +-------+", c.lines()[3])
    c.close()
  end
end)

test("connect boxes that are not side by side", function()
  local content = { "+-----+", "| abc |", "+-----+", "", "", "            +-----+", "            | def |", "            +-----+" }
  local c = child(content)
  c.input("2G3|\\aa")
  eq(
    { "+-----+", "| abc |", "+--+--+", "   |", "   |", "   |        +-----+", "   +------->| def |", "            +-----+" },
    c.lines()
  )
  -- from outside of a box, choose both
  local expected = c.lines()
  c.input("u4G0\\aaa")
  eq(expected, c.lines())
  c.close()
end)

-- relations -------------------------------------------------------------------

local related = {
  "+------------+         +---------+",
  "| Order      |         | User    |",
  "+------------+         +---------+",
  "| id PK      |    +-||-+ id PK   |",
  "| user_id FK +->o-+    | name    |",
  "+------------+         +---------+",
}

test("relation from a foreign key to a primary key", function()
  local c = child({
    "+----------+    +---------+",
    "| Order    |    | User    |",
    "+----------+    +---------+",
    "| id PK    |    | id PK   |",
    "| user_id  |    | name    |",
    "+----------+    +---------+",
  })
  -- marks the row, and makes room for the line
  c.input("5G3|\\Ra")
  eq(related, c.lines())
  eq({ 5, 3 }, c.eval("[line('.'), virtcol('.')]"))
  -- again on the same row, and on the line: change what it is
  c.input("\\R<C-u>1..n | 0..1<CR>")
  eq("| id PK      |    +-o|-+ id PK   |", c.lines()[4])
  eq("| user_id FK +->|-+    | name    |", c.lines()[5])
  c.input("5G16|\\R<C-u>1 | 1<CR>")
  eq("| user_id FK +-||-+    | name    |", c.lines()[5])
  c.input("\\R<C-u>1 | 2<CR>")
  eq("| user_id FK +-||-+    | name    |", c.lines()[5])
  c.input("5G3|\\R<C-u><CR>")
  eq(nil, table.concat(c.lines(), "\n"):find("||", 1, true))
  c.close()
end)

test("relation needs a foreign key and a primary key", function()
  local content = { "+----+  +----+", "| A  |  | B  |", "+----+  +----+", "| id |  | id |", "+----+  +----+" }
  for _, cell in ipairs({ "4G3|", "2G3|", "1G1|", "4G7|" }) do
    eq(content, on(content, cell .. "\\R", "ascii"))
  end
  eq(on(content, "4G3|\\K", "ascii"), on(content, "4G3|\\K\\R", "ascii"))
end)

test("more relations to one primary key, and one to the same table", function()
  local c = child({
    "+-------+         +-------+",
    "| User  |         | Order |",
    "+-------+         +-------+",
    "| id PK |         | a FK  |",
    "| name  |         | b FK  |",
    "+-------+         +-------+",
  })
  c.input("4G21|\\Ra5G21|\\Ra")
  eq({
    "+-------+         +-------+",
    "| User  +-||-+    | Order |",
    "+-------+    |    +-------+",
    "| id PK +-||-+-o<-+ a FK  |",
    "| name  |    +-o<-+ b FK  |",
    "+-------+         +-------+",
  }, c.lines())
  c.close()

  c = child({ "+-------+", "| Staff |", "+-------+", "| id PK |", "| name  |", "| boss  |", "+-------+" })
  c.input("6G3|\\Ra")
  local own = {
    "+---------+",
    "| Staff   |",
    "+---------+",
    "| id PK   +-||-+",
    "| name    |    |",
    "| boss FK +->o-+",
    "+---------+",
  }
  eq(own, c.lines())
  c.input("\\m4l<CR>")
  eq(vim.tbl_map(function(line)
    return "    " .. line
  end, own), c.lines())
  c.close()
end)

test("a line gets the symbols of a relation", function()
  local c = child({ "+---+    +---+", "| a +--->| b |", "+---+    +---+" })
  c.input("2G7|\\R1 | N<CR>")
  eq({ "+---+         +---+", "| a +-||---o<-+ b |", "+---+         +---+" }, c.lines())
  c.input("\\t1 | has | N<CR>")
  eq("| a +-||-----o<-+ b |", c.lines()[2])
  eq("+---+ 1  has  N +---+", c.lines()[1])
  c.close()
end)

test("relations follow a moved box and stay at their rows", function()
  eq({
    "+------------+",
    "| Order      |",
    "+------------+         +---------+",
    "| id PK      |         | User    |",
    "| user_id FK +->o-+    +---------+",
    "+------------+    +-||-+ id PK   |",
    "                       | name    |",
    "                       +---------+",
  }, on(related, "2G26|\\m2j<CR>", "ascii"))
  -- Too close for both symbols between the boxes, so it takes the other side.
  eq({
    "   +------------+      +---------+",
    "   | Order      |      | User    |",
    "   +------------+      +---------+",
    "   | id PK      |      | id PK   +-||-+",
    "   | user_id FK +->o-+ | name    |    |",
    "   +------------+    | +---------+    |",
    "                     |                |",
    "                     +----------------+",
  }, on(related, "2G3|\\m3l<CR>", "ascii"))
  eq(related, on(related, "2G3|\\m3l2j<Esc>", "ascii"))
end)

test("the end of a relation moves along its box", function()
  eq({
    "+------------+         +---------+",
    "| Order      |         | User    |",
    "+------------+         +---------+",
    "| id PK      |   +--||-+ id PK   |",
    "| user_id FK |   |     | name    |",
    "+-----------++   |     +---------+",
    "            |    |",
    "            v    |",
    "            o    |",
    "            |    |",
    "            +----+",
  }, on(related, "5G16|\\ej<CR>", "ascii"))
end)

test("symbols are a part of the line for other keys", function()
  eq("| user_id FK |         | name    |", on(related, "5G16|\\x", "ascii")[5])
  eq(related, on(related, "5G3|\\j", "ascii"))
  -- Typing in a box, and rows above and beside the symbols.
  local result = on(related, "5G3|ibuyer_<Esc>", "ascii")
  eq("| buyer_user_id FK +->o-+    | name    |", result[5])
  eq("| id PK            |    +-||-+ id PK   |", result[4])
  result = on(related, "4G27|ouid<Esc>", "ascii")
  eq("| id PK      |    +-||-+ id PK   |", result[4])
  eq("|            |    |    | uid     |", result[5])
  eq("| user_id FK +->o-+    | name    |", result[6])
  -- An upright symbol is not torn apart.
  local upright = { "+---+", "| a |", "+-+-+", "  |", "  -", "  -", "  |", "  |", "  o", "  ^", "  |", "+-+-+", "| b |", "+---+" }
  result = on(upright, "5G5|o<Esc>", "ascii")
  eq({ "  |", "  -", "  -", "  |", "  |", "  |", "  o", "  ^" }, vim.list_slice(result, 4, 11))
  eq({ "+---+", "| b |", "+---+" }, vim.list_slice(on(upright, "9G3|\\x", "ascii"), 12))
end)

test("an arrow to a side is not a symbol", function()
  local content = { "+---+    +----+", "| a +--->|- b |", "+---+    +----+" }
  eq({ "+---+       +----+", "| a +------>|- b |", "+---+       +----+" }, on(content, "2G13|\\m3l<CR>", "ascii"))
  eq({ "- a -o- b", "x || y" }, on({ "- a -o- b", "x || y" }, "1G1|\\j", "ascii"))
end)

-- colors ----------------------------------------------------------------------

-- What is colored: "row:text" for each group, and "row:first+width" for hidden text.
local function colored(c)
  local result = {}
  local marks = c.eval("nvim_buf_get_extmarks(0, nvim_get_namespaces()['drawit-colors'], 0, -1, {'details': v:true})")
  local content = c.lines()
  for _, mark in ipairs(marks) do
    local row, first, details = mark[2] + 1, mark[3], mark[4]
    if details.hl_group then
      local name = details.hl_group:gsub("DrawIt", "")
      result[name] = result[name] or {}
      table.insert(result[name], row .. ":" .. content[row]:sub(first + 1, details.end_col))
    else
      result.hidden = result.hidden or {}
      table.insert(result.hidden, ("%d:%d+%d"):format(row, first, #details.virt_text[1][1]))
    end
  end
  for _, places in pairs(result) do
    table.sort(places)
  end
  return result
end

local pair = {
  "+------+ 1   has   N +-------+",
  "| User +------------>| Order |",
  "+------+             +-------+",
}
local user_sides = { "1:+------+", "2:+", "2:|", "3:+------+" }

test("color of the sides and the background of a box", function()
  local c = child(pair)
  c.input("2G3|\\Cr")
  eq({ Red = user_sides }, colored(c))
  c.input("\\CB")
  eq({ Red = user_sides, BlueFill = { "1:+------+", "2:| User +", "3:+------+" } }, colored(c))
  c.input("\\Cg")
  eq(user_sides, colored(c).Green)
  eq(nil, colored(c).Red)
  -- no color with this letter
  c.input("\\C<Esc>")
  eq(user_sides, colored(c).Green)
  c.input("\\Cx")
  eq({}, colored(c))
  eq(pair, c.lines())
  c.close()
end)

test("color of a box with wide characters and a title", function()
  local c = child({ "┌──────┐", "│ Đơn  │", "├──────┤", "│ 漢字 │", "└──────┘" })
  c.input("2G3|\\CcG")
  eq({ Cyan = { "1:┌──────┐", "2:│", "2:│", "3:├──────┤", "4:│", "4:│", "5:└──────┘" } }, colored(c))
  c.close()
end)

test("color of the text on a line", function()
  local texts = { "1:1", "1:N", "1:has" }
  local c = child(pair)
  -- on the line, and on its text
  c.input("2G12|\\Cy")
  eq({ Yellow = texts }, colored(c))
  c.input("1G15|\\Cp")
  eq({ Purple = texts }, colored(c))
  c.input("2G12|\\t<C-u>1 | owns | N<CR>")
  eq({ "1:1", "1:N", "1:owns" }, colored(c).Purple)
  c.close()
end)

test("colors follow boxes and lines", function()
  local c = child(pair)
  c.input("2G3|\\Cr2G24|\\Cb2G12|\\Co")
  -- more text, which moves the other box
  c.input("2G8|iAccount<Esc>")
  eq({ "1:+-------------+", "2:+", "2:|", "3:+-------------+" }, colored(c).Red)
  eq({ "1:+-------+", "2:|", "2:|", "3:+-------+" }, colored(c).Blue)
  eq({ "1:1", "1:N", "1:has" }, colored(c).Orange)
  -- another place
  c.input("2G35|\\m4j<CR>")
  eq({ "5:+-------+", "6:|", "6:|", "7:+-------+" }, colored(c).Blue)
  eq(3, #colored(c).Orange)
  -- rows above it, and a new row in it
  c.input("ggO<Esc>3G3|onew<Esc>")
  eq({ "2:+-------------+", "3:|", "3:|", "4:|", "4:|", "5:+------+------+" }, colored(c).Red)
  c.close()
end)

test("colors come back with undo, and do not go to another box", function()
  local same = { "+---+   +---+", "| a |   | a |", "+---+   +---+" }
  local c = child(same)
  c.input("2G3|\\Cr\\d")
  eq({}, colored(c))
  c.input("u")
  eq({ Red = { "1:+---+", "2:|", "2:|", "3:+---+" } }, colored(c))
  c.input("2G11|\\d")
  eq(4, #colored(c).Red)
  c.close()
  -- rows as many as from one box to the next
  local column = { "+-+", "| |", "+-+", "+-+", "| |", "+-+" }
  c = child(column)
  c.input("2G2|\\Crgg3O<Esc>")
  eq({ "4:+-+", "5:|", "5:|", "6:+-+" }, colored(c).Red)
  c.close()
end)

test("text on lines can be hidden", function()
  local c = child(pair)
  c.input("2G3|\\T")
  eq({ hidden = { "1:13+3", "1:19+1", "1:9+1" } }, colored(c))
  eq(pair, c.lines())
  c.input("\\T")
  eq({}, colored(c))
  -- shown again to be edited, and when the key is gone
  c.input("2G12|\\T\\t<Esc>")
  eq({}, colored(c))
  c.input("\\T:DrawIt stop<CR>")
  eq({}, colored(c))
  c.close()
  c = child({ "text", "----", "+---+", "| a |", "+---+" })
  c.input("\\T")
  eq({}, colored(c))
  c.close()
end)

test("colors are kept with the file", function()
  local state, file = vim.fn.tempname(), vim.fn.tempname() .. ".md"
  local before = vim.env.XDG_STATE_HOME
  vim.env.XDG_STATE_HOME = state
  local function open()
    local c = child({ "" })
    c.input(":set noswapfile<CR>:silent edit! " .. file .. "<CR>")
    return c
  end
  local ok, err = pcall(function()
    vim.fn.writefile(pair, file)
    local c = open()
    c.input(":DrawIt<CR>2G3|\\Cr2G12|\\Cy")
    local expected = colored(c)
    eq({ "1:1", "1:N", "1:has" }, expected.Yellow)
    c.close()
    -- without DrawIt, and after another program has changed the file
    c = open()
    eq(expected, colored(c))
    c.close()
    vim.fn.writefile(vim.list_extend({ "# Title", "" }, pair), file)
    c = open()
    eq({ "3:+------+", "4:+", "4:|", "5:+------+" }, colored(c).Red)
    eq({ "3:1", "3:N", "3:has" }, colored(c).Yellow)
    -- not saved until the text is
    c.input("ggdd:DrawIt<CR>3G3|\\Cg:edit!<CR>")
    eq(4, #colored(c).Red)
    c.input(":DrawIt<CR>4G3|\\Cx4G12|\\Cx")
    c.close()
    eq({}, vim.fn.glob(state .. "/**/*.json", true, true))
  end)
  vim.env.XDG_STATE_HOME = before
  vim.fn.delete(state, "rf")
  vim.fn.delete(file)
  if not ok then
    error(err, 0)
  end
end)

print(("%d passed, %d failed"):format(passed, failed))
vim.cmd.cquit({ count = failed > 0 and 1 or 0, bang = true })
