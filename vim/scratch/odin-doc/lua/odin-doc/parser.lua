-- Parsers for Odin documentation.
--
-- parse(text) understands the plain-text output of `odin doc <dir>` (one or
-- more packages). parse_source(text) is a fallback for the doc-only
-- pseudo-packages (base:builtin, base:intrinsics) that the compiler refuses
-- to document, reading top-level `name :: ...` declarations and the comment
-- right above them.

local M = {}

local SECTIONS = {
  ["constants"] = "const",
  ["variables"] = "var",
  ["types"] = "type",
  ["procedures"] = "proc",
  ["proc_group"] = "group",
  ["files:"] = "files",
  ["fullpath:"] = "fullpath",
}

M.KIND_ORDER = { "const", "var", "type", "proc", "group" }
M.KIND_TITLE = {
  const = "Constants",
  var = "Variables",
  type = "Types",
  proc = "Procedures",
  group = "Procedure groups",
}

-- Docs are stored as one string (cheaper to cache and load than line lists).
local function trim_blank(lines)
  while #lines > 0 and lines[#lines]:match("^%s*$") do
    table.remove(lines)
  end
  while #lines > 0 and lines[1]:match("^%s*$") do
    table.remove(lines, 1)
  end
  return table.concat(lines, "\n")
end

local function parse_entry_line(content, kind)
  local e = { kind = kind }
  local file, offset
  content = content:gsub("%s*/%*%s*[%w_]+:(.-)!(%d+)%s*%*/%s*$", function(f, o)
    file, offset = f, tonumber(o)
    return ""
  end)
  content = content:gsub("%s+{%.%.%.}$", ""):gsub("%s+$", "")
  e.sig = content
  e.name = content:match("^([%w_]+)") or content
  e.file = file
  e.offset = offset
  e.doc = {}
  return e
end

local function finish(pkg)
  if not pkg then
    return
  end
  pkg.doc = trim_blank(pkg.doc)
  -- `odin doc` sometimes lists the same declaration twice
  local seen, entries = {}, {}
  for _, e in ipairs(pkg.entries) do
    e.doc = trim_blank(e.doc)
    local key = e.kind .. "\0" .. e.sig
    if not seen[key] then
      seen[key] = true
      entries[#entries + 1] = e
    end
  end
  pkg.entries = entries
end

--- Parse `odin doc` text output.
---@param text string
---@return table[] packages { name, dir, doc[], files[], entries[] }
function M.parse(text)
  local pkgs = {}
  local pkg, entry, state
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local name = line:match("^package%s+([%w_]+)%s*$")
    if name then
      finish(pkg)
      pkg = { name = name, doc = {}, files = {}, entries = {} }
      pkgs[#pkgs + 1] = pkg
      entry, state = nil, "pkgdoc"
    elseif pkg then
      local tabs = #line:match("^\t*")
      local content = line:sub(tabs + 1)
      local section = tabs == 1 and SECTIONS[content]
      if section then
        state, entry = section, nil
      elseif state == "pkgdoc" then
        pkg.doc[#pkg.doc + 1] = tabs >= 1 and line:sub(2) or line
      elseif state == "fullpath" then
        if tabs == 2 and content ~= "" then
          pkg.dir = content
        end
      elseif state == "files" then
        if tabs == 2 and content ~= "" then
          pkg.files[#pkg.files + 1] = content
        end
      elseif state then
        if tabs == 2 and content ~= "" then
          entry = parse_entry_line(content, state)
          pkg.entries[#pkg.entries + 1] = entry
        elseif entry and (tabs >= 3 or content == "") then
          entry.doc[#entry.doc + 1] = tabs >= 3 and line:sub(4) or ""
        end
      end
    end
  end
  finish(pkg)
  return pkgs
end

local function guess_kind(rhs)
  if rhs:match("^proc%s*{") then
    return "group"
  elseif rhs:match("^#?[%w_]*%s*proc") or rhs:match("^#force_inline") then
    return "proc"
  elseif rhs:match("^struct") or rhs:match("^union") or rhs:match("^enum") or rhs:match("^distinct")
    or rhs:match("^bit_") or rhs:match("^#type") or rhs:match("^%[") or rhs:match("^%^")
  then
    return "type"
  end
  return "const"
end

--- Parse a doc-only Odin source file (builtin.odin / intrinsics.odin).
---@param text string
---@param file string file name relative to the package dir
---@return table package
function M.parse_source(text, file)
  local lines = vim.split(text, "\n", { plain = true })
  local pkg = { doc = {}, files = { file }, entries = {} }
  local comment = {}
  local in_block = false
  local line_comment = false
  local depth = 0
  for lnum, line in ipairs(lines) do
    if in_block then
      if line:find("%*/") then
        in_block = false
        local before = line:match("^(.-)%*/")
        if before and before:match("%S") then
          comment[#comment + 1] = before
        end
      else
        comment[#comment + 1] = line:gsub("^\t", "")
      end
    elseif depth > 0 then
      local _, o = line:gsub("[{(]", "")
      local _, c = line:gsub("[})]", "")
      depth = depth + o - c
    elseif line:match("^/%*") then
      comment, in_block, line_comment = {}, not line:find("%*/"), false
    elseif line:match("^//") then
      if not line_comment then
        comment, line_comment = {}, true
      end
      local c = line:gsub("^//%s?", "")
      if not c:match("^%s*%+") then
        comment[#comment + 1] = c
      end
    elseif line:match("^package%s") then
      pkg.name = line:match("^package%s+([%w_]+)")
      pkg.doc, comment = comment, {}
    else
      local name, rhs = line:match("^([%w_]+)%s*::%s*(.-)%s*$")
      if name then
        -- a lone short `// Procedures` style line labels a group, it is not documentation
        if line_comment and #comment == 1 and #comment[1] < 40 and not comment[1]:find("[%.:`]") then
          comment = {}
        end
        local sig = (name .. " :: " .. rhs):gsub("%s*%-%-%-$", ""):gsub("%s*//.*$", "")
        pkg.entries[#pkg.entries + 1] = {
          name = name,
          kind = guess_kind(rhs),
          sig = sig,
          doc = trim_blank(comment),
          file = file,
          line = lnum,
        }
        local _, o = line:gsub("[{(]", "")
        local _, c = line:gsub("[})]", "")
        depth = math.max(0, o - c)
      end
      -- anything else (including a blank line) detaches the pending comment
      comment, line_comment = {}, false
    end
  end
  pkg.doc = trim_blank(pkg.doc)
  return pkg
end

return M
