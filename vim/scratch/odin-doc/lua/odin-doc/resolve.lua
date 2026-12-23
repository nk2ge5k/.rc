-- Resolve identifiers such as `strings.Builder`, `json`, `core:fmt` or `len`
-- to a package and optional entry.

local M = {}

local PRIORITY = { core = 1, base = 2, vendor = 3 }

local function rank(pkg)
  return (PRIORITY[pkg.collection] or 4) * 1000 + #pkg.import
end

--- Best package for a short name.
function M.best(list, ctx)
  if not list or #list == 0 then
    return nil
  end
  if ctx and ctx.pkg then
    for _, p in ipairs(list) do
      if p == ctx.pkg then
        return p
      end
    end
  end
  local best = list[1]
  for _, p in ipairs(list) do
    if rank(p) < rank(best) then
      best = p
    end
  end
  return best
end

local function package_for(data, q, ctx)
  local imp = ctx and ctx.aliases and ctx.aliases[q]
  if imp and data.by_import[imp] then
    return data.by_import[imp]
  end
  return M.best(data.by_name[q], ctx)
end

local GLOBAL = { "base:builtin", "base:runtime", "base:intrinsics" }

--- Resolve an unqualified name.
local function resolve_single(data, n, ctx)
  if ctx and ctx.pkg and ctx.pkg.by_name[n] then
    return ctx.pkg, n
  end
  local pkg = package_for(data, n, ctx)
  if pkg then
    return pkg, nil
  end
  for _, imp in ipairs(GLOBAL) do
    local p = data.by_import[imp]
    if p and p.by_name[n] then
      return p, n
    end
  end
end

--- Resolve a query.
---@param data table index
---@param word string
---@param ctx? { pkg?: table, aliases?: table<string,string> }
---@return table|nil pkg
---@return string|nil entry name
function M.resolve(data, word, ctx)
  word = vim.trim(word or ""):gsub("^[%.:]+", ""):gsub("[%.:*]+$", "")
  if word == "" then
    return nil
  end
  -- Import path, optionally with a symbol: core:strings, core:strings.Builder
  local imp, sym = word:match("^([%w_]+:[%w_/%-]+)%.?([%w_]*)$")
  if imp then
    local pkg = data.by_import[imp]
    if pkg then
      return pkg, (sym ~= "" and pkg.by_name[sym]) and sym or nil
    end
    return nil
  end
  local parts = vim.split(word, ".", { plain = true })
  if #parts >= 2 then
    local pkg = package_for(data, parts[1], ctx)
    if pkg then
      if pkg.by_name[parts[2]] then
        return pkg, parts[2]
      end
    end
    -- `b.buf`: a value's field; try the last part, then the first
    local p, n = resolve_single(data, parts[#parts], ctx)
    if p and n then
      return p, n
    end
    if pkg then
      return pkg, nil
    end
    return resolve_single(data, parts[1], ctx)
  end
  return resolve_single(data, word, ctx)
end

--- The dotted identifier under the cursor, e.g. `strings.Builder`.
function M.word_at_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local function is_word(c)
    return c ~= "" and c:match("[%w_%.:/%-]") ~= nil
  end
  if not is_word(line:sub(col, col)) then
    return nil
  end
  local s, e = col, col
  while s > 1 and is_word(line:sub(s - 1, s - 1)) do
    s = s - 1
  end
  while e < #line and is_word(line:sub(e + 1, e + 1)) do
    e = e + 1
  end
  local word = line:sub(s, e)
  -- keep `/`, `-` and `:` only as part of an import path like core:encoding/json
  if not word:match("^[%w_]+:[%w_]") then
    local before = line:sub(s, col):match("([%w_%.]*)$")
    local after = line:sub(col + 1, e):match("^([%w_%.]*)")
    word = before .. after
  end
  return word
end

--- Import aliases declared in an Odin source buffer.
function M.buffer_aliases(buf)
  local aliases = {}
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if not line:match("^%s*foreign") then
      local alias, path = line:match('^%s*import%s+([%w_]+)%s+"([^"]+)"')
      if not alias then
        path = line:match('^%s*import%s+"([^"]+)"')
        alias = path and path:match("([^:/]+)$")
      end
      if alias and path then
        aliases[alias] = path
      end
    end
  end
  return aliases
end

return M
