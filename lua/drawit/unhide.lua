-- Keeps the "\" of sloped lines visible in Markdown. There "\-" is an escaped
-- character and a "\" at the end of a row is a line break, so the queries of
-- nvim-treesitter hide it. 'conceallevel' is no way out, because LazyVim and
-- render-markdown.nvim set it. So these queries get a condition here.
local Canvas = require("drawit.canvas")
local glyphs = require("drawit.glyphs")

local api = vim.api
local M = {}

local LANGUAGE, QUERY, PREDICATE = "markdown_inline", "highlights", "drawit-not-stroke?"

-- Whether a character can be the next part of a sloped line.
local function is_part(char)
  if char == "\\" or char == "X" or char == "_" or glyphs.heads[char] then
    return true
  end
  local arms = glyphs.arms(char)
  return arms[1] + arms[2] + arms[3] + arms[4] > 0
end

---Whether a "\" is a part of a slope: that comes from the row above, or goes on in
---the row below.
---@param buf integer
---@param row integer from 0
---@param byte integer from 0
---@return boolean
function M.is_stroke(buf, row, byte)
  local function get(r)
    return r >= 0 and api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ""
  end
  local col = #Canvas.parse(get(row):sub(1, byte)) + 1
  return is_part(Canvas.parse(get(row - 1))[col - 1]) or is_part(Canvas.parse(get(row + 1))[col + 1])
end

---Adds the condition to the patterns that hide a "\".
---@param source string a query
---@return string source
---@return integer count of changed patterns
function M.patch(source)
  local result, count = {}, 0
  local depth, first, i = 0, 1, 1
  while i <= #source do
    local char = source:sub(i, i)
    if char == ";" then
      i = source:find("\n", i, true) or #source
    elseif char == '"' then
      i = i + 1
      while i <= #source and source:sub(i, i) ~= '"' do
        i = i + (source:sub(i, i) == "\\" and 2 or 1)
      end
    elseif char == "(" or char == "[" then
      depth = depth + 1
    elseif char == ")" or char == "]" then
      depth = depth - 1
      if depth == 0 then
        local pattern = source:sub(first, i)
        local hides = pattern:find("#set!%s+conceal") or pattern:find("#set!%s+@[%w_.]+%s+conceal")
        local capture = pattern:match("@[%w_.]+")
        if char == ")" and hides and capture and (pattern:find("%(backslash_escape") or pattern:find("%(hard_line_break")) then
          pattern = ("%s (#%s %s))"):format(pattern:sub(1, -2), PREDICATE, capture)
          count = count + 1
        end
        result[#result + 1] = pattern
        first = i + 1
      end
    end
    i = i + 1
  end
  result[#result + 1] = source:sub(first)
  return table.concat(result), count
end

local patched

---Changes the queries that are there now. Call it again after others may have been
---added, such as by a plugin that was loaded late.
function M.setup()
  local query = vim.treesitter.query
  local files = query.get_files(LANGUAGE, QUERY)
  local key = table.concat(files, "\n")
  if key == patched then
    return
  end
  patched = key

  local sources = {}
  for _, name in ipairs(files) do
    local file = io.open(name)
    if file then
      sources[#sources + 1] = file:read("*a")
      file:close()
    end
  end
  local source, count = M.patch(table.concat(sources, "\n"))
  if count == 0 then
    return
  end
  query.add_predicate(PREDICATE, function(match, _, buf, predicate)
    local node = match[predicate[2]]
    node = type(node) == "table" and node[1] or node
    if not node or type(buf) ~= "number" then
      return true
    end
    local row, byte = node:start()
    return not M.is_stroke(buf, row, byte)
  end, { force = true })
  -- Without the parser, or with a query for another version of it, nothing changes.
  if not pcall(query.set, LANGUAGE, QUERY, source) then
    return
  end
  for buf in pairs(vim.treesitter.highlighter.active) do
    if api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype:find("markdown") then
      vim.treesitter.stop(buf)
      vim.treesitter.start(buf)
    end
  end
end

return M
