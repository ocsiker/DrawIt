-- Moving an end of a line along the sides of its box.
local Canvas = require("drawit.canvas")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local keyloop = require("drawit.keyloop")
local lines = require("drawit.lines")
local links = require("drawit.links")
local notify = require("drawit.notify")
local reroute = require("drawit.reroute")
local symbols = require("drawit.symbols")

local api = vim.api
local M = {}

local NOT_POSSIBLE = "only a line with straight parts that leads to a box can be moved"

-- Whether a line can start at a door: no corner, no other line, room in front.
local function is_open(canvas, door)
  local d = dirs[door.dir]
  local arms = glyphs.arms(canvas:get(door.row, door.col))
  local vertical, horizontal = arms[1] + arms[3] > 0, arms[2] + arms[4] > 0
  local sideways = d.row == 0
  local row, col = door.row + d.row, door.col + d.col
  return vertical == sideways and horizontal ~= sideways and row >= 1 and col >= 1 and canvas:get(row, col) == " "
end

-- The next place from a door in a direction: along its side and around the
-- corner, or straight to the opposite side. Returns nil if there is none.
local function next_door(box, door, dir)
  local d, out = dirs[dir], dirs[door.dir]
  if dir == door.dir then
    return nil
  end
  local result = { row = door.row, col = door.col, dir = door.dir }
  if dir == out.opposite then
    result.dir = dir
  else
    result.row, result.col = door.row + d.row, door.col + d.col
    if
      d.col ~= 0 and result.col > box.col0 and result.col < box.col1
      or d.row ~= 0 and result.row > box.row0 and result.row < box.row1
    then
      return result
    end
    -- Around the corner, to the closest cell on that side.
    result.dir = dir
    result.row, result.col = door.row - out.row, door.col - out.col
  end
  if dir == "up" or dir == "down" then
    result.row = dir == "up" and box.row0 or box.row1
  else
    result.col = dir == "left" and box.col0 or box.col1
  end
  return result
end

local function step(canvas, box, door, dir)
  local next = next_door(box, door, dir)
  local crossed = next and next.dir == dirs[door.dir].opposite
  while next and not is_open(canvas, next) do
    if crossed then
      -- The closest open place on the opposite side.
      local d = dirs[next.dir]
      for away = 1, math.max(box.row1 - box.row0, box.col1 - box.col0) do
        for _, sign in ipairs({ -1, 1 }) do
          local row = next.row + (d.row == 0 and sign * away or 0)
          local col = next.col + (d.col == 0 and sign * away or 0)
          local other = { row = row, col = col, dir = next.dir }
          local on_side = d.row == 0 and row > box.row0 and row < box.row1
            or d.col == 0 and col > box.col0 and col < box.col1
          if on_side and is_open(canvas, other) then
            return other
          end
        end
      end
      return nil
    end
    next = next_door(box, next, dir)
  end
  return next
end

-- The same line seen from the other box.
local function turn_around(link)
  link.box, link.to = link.to, link.box
  link.symbols = { near = link.symbols.far, far = link.symbols.near }
  link.door, link.to_door = link.to_door, link.door
  link.heads = { near = link.heads.far, far = link.heads.near }
  link.words = { near = link.words.far, middle = link.words.middle, far = link.words.near }
end

-- Everything in a line that has a row.
local function shift_rows(link, count)
  for _, box in ipairs({ link.box, link.to ~= link.box and link.to or nil }) do
    box.row0, box.row1 = box.row0 + count, box.row1 + count
  end
  for _, cell in ipairs({ link.door, link.to_door or link.point, link.to_door and link.point }) do
    cell.row = cell.row + count
  end
  for _, cell in ipairs(link.cells) do
    cell[1] = cell[1] + count
  end
end

local function front(door)
  return door.row + dirs[door.dir].row, door.col + dirs[door.dir].col
end

---Moves the end of a line that is closer to the cursor with the keyboard. If the
---cursor is not on a line, takes the one that was just drawn, or lets the user
---choose one by letter.
---@param state drawit.State
---@return string? problem
function M.interactive(state)
  local cursor_row, cursor_col = Canvas.cursor()
  local original = reroute.snapshot()
  local tick = api.nvim_buf_get_changedtick(0)
  -- Everything is one change, but not one with what was changed before.
  local function join()
    if api.nvim_buf_get_changedtick(0) ~= tick then
      pcall(vim.cmd.undojoin)
    end
  end
  local link = reroute.take_line({ cursor_row, cursor_col })
  if not link then
    local canvas = Canvas.new()
    if
      lines.is_line(canvas, cursor_row, cursor_col)
      and not links.box_at(jump.boxes(canvas), cursor_row, cursor_col)
    then
      return NOT_POSSIBLE
    end
    local latest = state.connected
    local cell, problem
    if latest and latest.tick == api.nvim_buf_get_changedtick(0) then
      cell = latest.cell
    else
      cell, problem = jump.choose_line()
      if not cell then
        return problem
      end
    end
    link = reroute.take_line(cell)
    if not link then
      return NOT_POSSIBLE
    end
  end

  link.fixed = true
  local plain = reroute.snapshot()
  local canvas = Canvas.new()
  local moved = false
  -- Rows added at the top, for a line that goes above a box on the first row.
  local added = 0
  local function show(final)
    join()
    if not moved then
      reroute.restore(original)
      Canvas.set_cursor(front(link.door))
      return
    end
    reroute.restore(plain)
    local problem, down, right, stuck = reroute.put({ link }, 0, 0, final)
    while final and added > 0 and vim.trim(api.nvim_buf_get_lines(0, 0, 1, false)[1]) == "" do
      api.nvim_buf_set_lines(0, 0, 1, false, {})
      added, down = added - 1, down - 1
    end
    if final and stuck > 0 then
      reroute.restore(original)
      Canvas.set_cursor(cursor_row, cursor_col)
      return "there is no way for the line to that place"
    end
    local row, col = front(link.door)
    Canvas.set_cursor(row + down, col + right)
    return problem
  end
  show(false)
  notify.state("move end: hjkl, Tab = other end, Enter = done, Esc = cancel")

  local done = keyloop.run(function(dir, count)
    for _ = 1, count do
      local door = step(canvas, link.box, link.door, dir)
      if not door and dir == "up" and link.door.dir ~= "up" and link.box.row0 == 1 then
        -- The symbol of a relation needs more of them.
        added = next(link.symbols) and symbols.LENGTH + 1 or 2
        shift_rows(link, added)
        for _ = 1, added do
          table.insert(plain, 1, "")
        end
        join()
        reroute.restore(plain)
        canvas = Canvas.new()
        door = step(canvas, link.box, link.door, dir)
      end
      if not door then
        break
      end
      link.door, moved = door, true
    end
    if keyloop.is_idle() then
      show(false)
    end
  end, {
    ["\t"] = function()
      if link.to then
        turn_around(link)
        Canvas.set_cursor(front(link.door))
      end
    end,
  })

  if not done then
    join()
    reroute.restore(original)
    Canvas.set_cursor(cursor_row, cursor_col)
    notify.state("move cancelled")
    return nil
  end
  local problem = show(true)
  notify.state("moved")
  return problem
end

return M
