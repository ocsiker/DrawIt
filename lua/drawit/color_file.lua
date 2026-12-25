-- Keeps the colors of a file in 'stdpath("state")', since plain text has no place for
-- them. What is written are places and digests of the text, not the text itself.
local fn, uv = vim.fn, vim.uv
local M = {}

local VERSION = 1

---The directory with one file for every file that has colors.
---@return string
function M.dir()
  return vim.fs.joinpath(fn.stdpath("state"), "drawit")
end

-- nil if the buffer is not a file.
local function path_of(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or vim.bo[buf].buftype ~= "" then
    return nil
  end
  name = uv.fs_realpath(name) or name
  return vim.fs.joinpath(M.dir(), fn.sha256(name) .. ".json")
end

---@param buf integer
---@return drawit.Drawing?
function M.read(buf)
  local path = path_of(buf)
  local file = path and io.open(path, "r")
  if not file then
    return nil
  end
  local content = file:read("*a")
  file:close()
  local ok, data = pcall(vim.json.decode, content)
  if not ok or type(data) ~= "table" or data.version ~= VERSION then
    return nil
  end
  local drawing = { boxes = {}, lines = {}, lost = { boxes = {}, lines = {} }, next_id = data.next_id }
  for _, saved in ipairs(data.boxes) do
    saved.box = { row0 = saved.row, col0 = saved.col, row1 = saved.row1, col1 = saved.col1 }
    table.insert(drawing.boxes, saved)
  end
  drawing.lines = data.lines
  return drawing
end

---Writes the colors of a buffer, or removes the file if there are none.
---@param buf integer
---@param drawing drawit.Drawing
---@return string? problem
function M.write(buf, drawing)
  local path = path_of(buf)
  if not path then
    return nil
  end
  local data = { version = VERSION, next_id = drawing.next_id, boxes = {}, lines = {} }
  local ends = {}
  for _, line in ipairs(drawing.lines) do
    if line.style then
      ends[line.from], ends[line.to] = true, true
      table.insert(data.lines, {
        row = line.row,
        col = line.col,
        text = line.text,
        from = line.from,
        to = line.to,
        style = line.style,
      })
    end
  end
  for _, item in ipairs(drawing.boxes) do
    -- A line is found again by the boxes at its ends.
    if item.style or ends[item.id] then
      table.insert(data.boxes, {
        id = item.id,
        row = item.row,
        col = item.col,
        row1 = item.box.row1,
        col1 = item.box.col1,
        text = item.text,
        style = item.style,
      })
    end
  end
  if #data.boxes == 0 and #data.lines == 0 then
    os.remove(path)
    return nil
  end
  if not pcall(fn.mkdir, M.dir(), "p") then
    return "cannot save the colors in " .. M.dir()
  end
  -- Another Neovim never sees a file that is only half written.
  local temporary = ("%s.%d"):format(path, uv.os_getpid())
  local file = io.open(temporary, "w")
  if not file then
    return "cannot save the colors in " .. M.dir()
  end
  file:write(vim.json.encode(data))
  file:close()
  if not os.rename(temporary, path) then
    os.remove(temporary)
    return "cannot save the colors in " .. M.dir()
  end
end

return M
