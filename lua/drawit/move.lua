-- Moving a block of cells while what is below and beside it stays in place.
local Canvas = require("drawit.canvas")
local dirs = require("drawit.draw").dirs
local glyphs = require("drawit.glyphs")
local jump = require("drawit.jump")
local keyloop = require("drawit.keyloop")
local lines = require("drawit.lines")
local notify = require("drawit.notify")
local reroute = require("drawit.reroute")
local slopes = require("drawit.slopes")

local api, fn = vim.api, vim.fn
local M = {}

---@class drawit.Drag
---@field block string[][] what is being moved
---@field home? string[][] how the block looks where it came from
---@field opaque boolean whether blanks in the block hide what is below them
---@field base table<integer, string> lines as they are without the block
---@field before table<integer, string> lines as they were before the move
---@field count integer number of lines before the move
---@field row integer
---@field col integer
---@field from integer[]

---Puts rows of cells on the canvas.
function M.stamp(canvas, block, row, col, opaque)
  for i, cells in ipairs(block) do
    for j, char in ipairs(cells) do
      if char ~= "" and (opaque or char ~= " ") then
        canvas:set(row + i - 1, col + j - 1, char)
      end
    end
  end
end

local function line(row)
  return api.nvim_buf_get_lines(0, row - 1, row, false)[1]
end

local function arms_text(char, arms)
  if arms[1] + arms[2] + arms[3] + arms[4] == 0 then
    return " "
  end
  return glyphs.render(arms, #char == 1 and "ascii" or "single")
end

-- Whether a cell is joined to the next one in a direction.
local function joined(canvas, row, col, dir)
  local d = dirs[dir]
  local next_arms = glyphs.arms(canvas:get(row + d.row, col + d.col))
  return glyphs.arms(canvas:get(row, col))[d.index] > 0 and next_arms[dirs[d.opposite].index] > 0
end

-- Separates a frame from the lines outside it. Returns the frame without the
-- arms that reach out, and the cells that stay because a neighbouring frame
-- shares that side.
local function detach(canvas, r)
  local block, stay = {}, {}
  local function outward(row, col)
    local out = {}
    out.up = row == r.row0 and joined(canvas, row, col, "up") or nil
    out.down = row == r.row1 and joined(canvas, row, col, "down") or nil
    out.left = col == r.col0 and joined(canvas, row, col, "left") or nil
    out.right = col == r.col1 and joined(canvas, row, col, "right") or nil
    return out
  end

  for row = r.row0, r.row1 do
    local cells = {}
    for col = r.col0, r.col1 do
      local char = canvas:real(row, col)
      local out = outward(row, col)
      if next(out) then
        local arms = vim.deepcopy(glyphs.arms(char))
        for dir in pairs(dirs) do
          if out[dir] or not joined(canvas, row, col, dir) then
            arms[dirs[dir].index] = 0
          end
        end
        char = arms_text(char, arms)
      end
      cells[#cells + 1] = char
    end
    block[#block + 1] = cells
  end

  for dir, side in pairs({
    up = { r.row0, r.col0, r.row0, r.col1 },
    down = { r.row1, r.col0, r.row1, r.col1 },
    left = { r.row0, r.col0, r.row1, r.col0 },
    right = { r.row0, r.col1, r.row1, r.col1 },
  }) do
    if outward(side[1], side[2])[dir] and outward(side[3], side[4])[dir] then
      for row = side[1], side[3] do
        for col = side[2], side[4] do
          local char = canvas:get(row, col)
          local arms = vim.deepcopy(glyphs.arms(char))
          arms[dirs[dirs[dir].opposite].index] = 0
          local text = arms_text(char, arms)
          if dir == "down" and canvas:is_condition(row, col) then
            -- This is the mark of the box below.
            block[#block][col - r.col0 + 1] = char
            text = canvas:real(row, col)
          end
          stay[#stay + 1] = { row, col, text }
        end
      end
    end
  end
  return block, stay
end

---Lifts a block off the buffer. Call M.to() to put it down.
---@param r { row0: integer, col0: integer, row1: integer, col1: integer }
---@param opts { opaque: boolean, frame?: boolean, members?: table<string, boolean> }
---  `members` are the cells that are moved, if not all in the region
---@return drawit.Drag
function M.lift(r, opts)
  local canvas = Canvas.new()
  local block, before, base = {}, {}, {}
  for row = r.row0, r.row1 do
    before[row] = line(row) or ""
    local cells = {}
    for col = r.col0, r.col1 do
      cells[#cells + 1] = canvas:real(row, col)
    end
    block[#block + 1] = cells
  end

  local detached, stay
  if opts.frame then
    detached, stay = detach(canvas, r)
  end
  for row = r.row0, r.row1 do
    for col = r.col0, r.col1 do
      if not opts.members or opts.members[slopes.key(row, col)] then
        canvas:set(row, col, " ")
      else
        -- This is skipped when the block is put down.
        for _, cells in ipairs({ block, detached }) do
          cells[row - r.row0 + 1][col - r.col0 + 1] = ""
        end
      end
    end
  end
  for _, cell in ipairs(stay or {}) do
    canvas:set(cell[1], cell[2], cell[3])
  end
  local count = api.nvim_buf_line_count(0)
  canvas:commit()
  for row = r.row0, r.row1 do
    base[row] = line(row)
  end
  return {
    block = detached or block,
    home = detached and block,
    opaque = opts.opaque,
    base = base,
    before = before,
    count = count,
    row = r.row0,
    col = r.col0,
    from = { r.row0, r.col0 },
  }
end

---Moves a lifted block, adding lines at the end of the buffer if needed.
---@param drag drawit.Drag
---@param row integer
---@param col integer
function M.to(drag, row, col)
  pcall(vim.cmd.undojoin)
  local height = #drag.block
  for r = drag.row, drag.row + height - 1 do
    api.nvim_buf_set_lines(0, r - 1, r, false, { drag.base[r] })
  end
  local missing = row + height - 1 - api.nvim_buf_line_count(0)
  if missing > 0 then
    api.nvim_buf_set_lines(0, -1, -1, false, fn["repeat"]({ "" }, missing))
  end
  for r = row, row + height - 1 do
    drag.base[r] = drag.base[r] or line(r)
    drag.before[r] = drag.before[r] or line(r)
  end
  local canvas = Canvas.new()
  local at_home = row == drag.from[1] and col == drag.from[2]
  M.stamp(canvas, at_home and drag.home or drag.block, row, col, drag.opaque)
  canvas:commit()
  drag.row, drag.col = row, col
end

---Puts everything back as it was before the block was lifted.
---@param drag drawit.Drag
function M.cancel(drag)
  pcall(vim.cmd.undojoin)
  for row, text in pairs(drag.before) do
    if row <= drag.count then
      api.nvim_buf_set_lines(0, row - 1, row, false, { text })
    end
  end
  api.nvim_buf_set_lines(0, drag.count, -1, false, {})
end

-- The cells of a frame that is not a rectangle, such as a diamond: all that cannot
-- be reached from outside without crossing its lines.
local function members_of(canvas, r, area)
  local function is_outline(row, col)
    if not lines.is_line(canvas, row, col) then
      return false
    end
    for dr = -1, 1 do
      for dc = -1, 1 do
        if area[slopes.key(row + dr, col + dc)] then
          return true
        end
      end
    end
    return false
  end
  local outside, stack = {}, { { r.row0 - 1, r.col0 - 1 } }
  while #stack > 0 do
    local row, col = unpack(table.remove(stack))
    local within = row >= r.row0 - 1 and row <= r.row1 + 1 and col >= r.col0 - 1 and col <= r.col1 + 1
    if within and not outside[slopes.key(row, col)] and not is_outline(row, col) then
      outside[slopes.key(row, col)] = true
      for _, d in pairs(dirs) do
        stack[#stack + 1] = { row + d.row, col + d.col }
      end
    end
  end
  local members, all = {}, true
  for row = r.row0, r.row1 do
    for col = r.col0, r.col1 do
      members[slopes.key(row, col)] = not outside[slopes.key(row, col)] or nil
      all = all and not outside[slopes.key(row, col)]
    end
  end
  return not all and members or nil
end

-- The area a cell lies in, if lines close it off on all sides.
local function enclosure(canvas, row, col)
  local count = api.nvim_buf_line_count(0)
  local r = { row0 = row, col0 = col, row1 = row, col1 = col }
  local seen, stack, size = {}, { { row, col } }, 0
  while #stack > 0 do
    local y, x = unpack(table.remove(stack))
    local key = y .. ":" .. x
    if not seen[key] and not (y >= 1 and lines.is_line(canvas, y, x)) then
      seen[key] = true
      if y < 1 or y > count or x < 1 or x > #canvas:row(y) then
        return nil
      end
      size = size + 1
      r.row0, r.row1 = math.min(r.row0, y), math.max(r.row1, y)
      r.col0, r.col1 = math.min(r.col0, x), math.max(r.col1, x)
      for _, d in pairs(dirs) do
        stack[#stack + 1] = { y + d.row, x + d.col }
      end
    end
  end
  return { row0 = r.row0 - 1, col0 = r.col0 - 1, row1 = r.row1 + 1, col1 = r.col1 + 1 }, size, seen
end

-- The whole box if a frame is only a part of it, such as the title.
local function whole(canvas, frame)
  for _, box in ipairs(frame and jump.boxes(canvas) or {}) do
    if
      box.dividers
      and box.col0 == frame.col0
      and box.col1 == frame.col1
      and box.row0 <= frame.row0
      and box.row1 >= frame.row1
    then
      return box
    end
  end
  return frame
end

---The smallest frame around the cursor, or the one the cursor is on.
---@param canvas drawit.Canvas
---@return table? frame
---@return table<string, boolean>? members its cells, if it is not a rectangle
function M.frame(canvas)
  local row, col = Canvas.cursor()
  local best, best_size, best_area
  if not lines.is_line(canvas, row, col) then
    best, best_size, best_area = enclosure(canvas, row, col)
    if best then
      return whole(canvas, best), members_of(canvas, best, best_area)
    end
    return nil
  end
  for dr = -1, 1 do
    for dc = -1, 1 do
      local y, x = row + dr, col + dc
      if y >= 1 and x >= 1 and not lines.is_line(canvas, y, x) then
        local frame, size, area = enclosure(canvas, y, x)
        if frame and (not best or size < best_size) then
          best, best_size, best_area = frame, size, area
        end
      end
    end
  end
  if best then
    return whole(canvas, best), members_of(canvas, best, best_area)
  end
end

---Moves the frame at the cursor, or a selection, with the keyboard.
---@param region drawit.Region?
---@return string? problem
function M.interactive(region)
  local cursor_row, cursor_col = Canvas.cursor()
  local r = region
    and {
      row0 = math.min(region.row0, region.row1),
      row1 = math.max(region.row0, region.row1),
      col0 = math.min(region.col0, region.col1),
      col1 = math.max(region.col0, region.col1),
    }
  if r and r.col1 == math.huge then
    local canvas = Canvas.new()
    r.col1 = 1
    for row = r.row0, r.row1 do
      r.col1 = math.max(r.col1, #canvas:row(row))
    end
  end
  local original = reroute.snapshot()
  local canvas = Canvas.new()
  local closed, members = {}, nil
  if not r then
    closed = slopes.close_sides(canvas)
    r, members = M.frame(canvas)
  end
  if not r then
    return "there is no closed frame around the cursor, select what to move instead"
  end

  canvas = Canvas.new()
  for _, cell in ipairs(closed) do
    if cell[1] >= r.row0 and cell[1] <= r.row1 and cell[2] >= r.col0 and cell[2] <= r.col1 then
      canvas:set(cell[1], cell[2], cell[3])
    end
  end
  local frames = { { box = r, members = members } }
  if region then
    frames = {}
    for _, box in ipairs(jump.boxes(canvas)) do
      if box.row0 >= r.row0 and box.row1 <= r.row1 and box.col0 >= r.col0 and box.col1 <= r.col1 then
        frames[#frames + 1] = { box = box }
      end
    end
  end
  -- Slopes first: a flat one starts like a straight line.
  local sloped = slopes.take(canvas, frames, { region = region and r })
  canvas:commit()
  local links = reroute.take(r, members)
  if members then
    canvas = Canvas.new()
    vim.list_extend(sloped, slopes.take(canvas, frames, { straight = true }))
    canvas:commit()
  end
  local drag = M.lift(r, { opaque = not region, frame = not region, members = members })
  M.to(drag, r.row0, r.col0)
  local plain = reroute.snapshot()
  -- Draws the lines to where the block is now.
  local function follow(final)
    if #links == 0 and #sloped == 0 then
      return
    end
    plain = reroute.snapshot()
    pcall(vim.cmd.undojoin)
    if drag.row == r.row0 and drag.col == r.col0 then
      reroute.restore(original)
    else
      local problem, row, col = reroute.put(links, drag.row - r.row0, drag.col - r.col0, final)
      if final then
        cursor_row, cursor_col = cursor_row + row, cursor_col + col
      end
      return slopes.put(sloped, drag.row - r.row0 + row, drag.col - r.col0 + col) or problem
    end
  end
  follow(false)
  Canvas.set_cursor(cursor_row, cursor_col)
  notify.state("move: hjkl, Enter = done, Esc = cancel")

  local done = keyloop.run(function(dir, count)
    local step = dirs[dir]
    local row = math.max(1, drag.row + count * step.row)
    local col = math.max(1, drag.col + count * step.col)
    pcall(vim.cmd.undojoin)
    reroute.restore(plain)
    M.to(drag, row, col)
    plain = reroute.snapshot()
    if keyloop.is_idle() then
      follow(false)
    end
    Canvas.set_cursor(cursor_row + row - r.row0, cursor_col + col - r.col0)
  end)

  local problem
  if done then
    pcall(vim.cmd.undojoin)
    reroute.restore(plain)
    problem = follow(true)
    Canvas.set_cursor(cursor_row + drag.row - r.row0, cursor_col + drag.col - r.col0)
  else
    M.cancel(drag)
    reroute.restore(original)
    Canvas.set_cursor(cursor_row, cursor_col)
  end
  notify.state(done and "moved" or "move cancelled")
  return problem
end

return M
