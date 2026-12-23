-- Turns parsed packages into markdown lines.

local parser = require("odin-doc.parser")

local M = {}

local OPEN = { ["("] = true, ["["] = true, ["{"] = true }
local CLOSE = { [")"] = true, ["]"] = true, ["}"] = true }

--- Split on commas that are not nested in brackets or strings.
local function split_top(s)
  local parts, depth, start, quote = {}, 0, 1, nil
  for i = 1, #s do
    local c = s:sub(i, i)
    if quote then
      if c == quote and s:sub(i - 1, i - 1) ~= "\\" then
        quote = nil
      end
    elseif c == '"' or c == "`" then
      quote = c
    elseif OPEN[c] then
      depth = depth + 1
    elseif CLOSE[c] then
      depth = depth - 1
    elseif c == "," and depth == 0 then
      parts[#parts + 1] = vim.trim(s:sub(start, i - 1))
      start = i + 1
    end
  end
  local last = vim.trim(s:sub(start))
  if last ~= "" then
    parts[#parts + 1] = last
  end
  return parts
end

--- Index of the bracket matching the one at `open_at`.
local function matching(s, open_at)
  local depth, quote = 0, nil
  for i = open_at, #s do
    local c = s:sub(i, i)
    if quote then
      if c == quote then
        quote = nil
      end
    elseif c == '"' or c == "`" then
      quote = c
    elseif OPEN[c] then
      depth = depth + 1
    elseif CLOSE[c] then
      depth = depth - 1
      if depth == 0 then
        return i
      end
    end
  end
end

local BODY_KEYWORDS = { "struct", "enum", "union", "bit_field", "proc" }

--- Pretty print a one-line declaration: one field per line for struct/enum/
--- union/bit_field/proc groups, one parameter per line for long procs.
function M.format_sig(sig)
  -- Aggregate bodies: `Name :: struct #packed {a: int, b: int}`
  for _, kw in ipairs(BODY_KEYWORDS) do
    local s, e = sig:find("::%s*distinct%s+" .. kw .. "[^%w_]")
    if not s then
      s, e = sig:find("::%s*" .. kw .. "[^%w_]")
    end
    if s then
      local open_at
      if kw == "proc" then
        open_at = sig:sub(e, e) == "{" and e or nil -- `proc{a, b}` group, not a procedure
      else
        open_at = sig:find("{", e, true)
      end
      if open_at then
        local close_at = matching(sig, open_at)
        if close_at and close_at == #sig then
          local fields = split_top(sig:sub(open_at + 1, close_at - 1))
          if #fields == 0 then
            return { sig }
          end
          if #sig <= 60 and kw ~= "struct" then
            return { sig }
          end
          local out = { sig:sub(1, open_at) }
          for _, f in ipairs(fields) do
            out[#out + 1] = "\t" .. f .. ","
          end
          out[#out + 1] = "}"
          return out
        end
      end
    end
  end
  -- Long procedure signatures: one parameter per line.
  if #sig > 100 then
    local s, e = sig:find("::%s*proc")
    if s then
      local open_at = sig:find("(", e, true)
      local close_at = open_at and matching(sig, open_at)
      if close_at then
        -- keep grouped parameters (`a, b: int`) on one line
        local params = {}
        local pending = {}
        for _, part in ipairs(split_top(sig:sub(open_at + 1, close_at - 1))) do
          pending[#pending + 1] = part
          if part:find("[:=]") or part:match("^%.%.") then
            params[#params + 1] = table.concat(pending, ", ")
            pending = {}
          end
        end
        if #pending > 0 then
          params[#params + 1] = table.concat(pending, ", ")
        end
        if #params > 1 then
          local out = { sig:sub(1, open_at) }
          for _, p in ipairs(params) do
            out[#out + 1] = "\t" .. p .. ","
          end
          out[#out + 1] = ")" .. sig:sub(close_at + 1)
          return out
        end
      end
    end
  end
  return { sig }
end

local function append(lines, more)
  for _, l in ipairs(more) do
    lines[#lines + 1] = l
  end
end

local function doc_lines(doc)
  local out = {}
  for _, l in ipairs(vim.split(doc, "\n", { plain = true })) do
    -- Odin doc links: [[ text ; url ]] -> [text](url)
    out[#out + 1] = l:gsub("%[%[%s*(.-)%s*;%s*(.-)%s*%]%]", "[%1](%2)")
  end
  return out
end

local function entry_lines(entry, heading)
  local lines = { heading .. " " .. entry.name .. "  `" .. entry.kind .. "`", "", "```odin" }
  append(lines, M.format_sig(entry.sig))
  lines[#lines + 1] = "```"
  if entry.doc ~= "" then
    lines[#lines + 1] = ""
    append(lines, doc_lines(entry.doc))
  end
  lines[#lines + 1] = ""
  return lines
end

--- A single entry (used by the picker preview).
function M.entry(pkg, entry)
  local lines = entry_lines(entry, "#")
  table.insert(lines, 2, "")
  table.insert(lines, 3, ("`%s` · %s.%s"):format(pkg.import, pkg.alias or pkg.name, entry.name))
  return lines
end

local function by_kind(pkg)
  local groups = {}
  for _, e in ipairs(pkg.entries) do
    groups[e.kind] = groups[e.kind] or {}
    table.insert(groups[e.kind], e)
  end
  return groups
end

--- Package overview (used by the picker preview): docs + symbol list.
function M.package_summary(pkg)
  local lines = { ("# package %s"):format(pkg.name), "", ("`import \"%s\"`"):format(pkg.import), "" }
  if pkg.doc ~= "" then
    append(lines, doc_lines(pkg.doc))
  end
  local groups = by_kind(pkg)
  for _, kind in ipairs(parser.KIND_ORDER) do
    if groups[kind] then
      append(lines, { "", "## " .. parser.KIND_TITLE[kind], "" })
      for _, e in ipairs(groups[kind]) do
        lines[#lines + 1] = "- " .. e.name
      end
    end
  end
  return lines
end

--- Full package page.
---@return string[] lines
---@return table anchors list of { lnum, entry } sorted by line
function M.package(pkg)
  local lines = { ("# package %s"):format(pkg.name), "", ("`import \"%s\"`"):format(pkg.import), "" }
  if pkg.doc ~= "" then
    append(lines, doc_lines(pkg.doc))
    lines[#lines + 1] = ""
  end
  local anchors = {}
  local groups = by_kind(pkg)
  -- Index
  for _, kind in ipairs(parser.KIND_ORDER) do
    local list = groups[kind]
    if list then
      local names = {}
      for _, e in ipairs(list) do
        names[#names + 1] = e.name
      end
      lines[#lines + 1] = ("**%s:** %s"):format(parser.KIND_TITLE[kind], table.concat(names, ", "))
      lines[#lines + 1] = ""
    end
  end
  for _, kind in ipairs(parser.KIND_ORDER) do
    local list = groups[kind]
    if list then
      append(lines, { "## " .. parser.KIND_TITLE[kind], "" })
      for _, e in ipairs(list) do
        anchors[#anchors + 1] = { lnum = #lines + 1, entry = e }
        append(lines, entry_lines(e, "###"))
      end
    end
  end
  if pkg.files and #pkg.files > 0 then
    append(lines, { "---", "", "Files in `" .. (pkg.dir or "") .. "`: " .. table.concat(pkg.files, ", ") })
  end
  -- buffer lines cannot contain newlines
  for i, l in ipairs(lines) do
    if l:find("\n", 1, true) then
      lines[i] = l:gsub("\n", " ")
    end
  end
  return lines, anchors
end

return M
