-- odin-doc.nvim: search and read Odin package documentation.

local config = require("odin-doc.config")

local M = {}

--- Optional; only needed to change defaults (see :help odin-doc-config).
function M.setup(opts)
  config.setup(opts)
  require("odin-doc.index").clear()
end

--- Fuzzy search all symbols and packages.
---@param opts? { default_text?: string, package?: string, packages_only?: boolean, telescope?: table }
function M.pick(opts)
  require("odin-doc.picker").pick(opts)
end

--- Search packages only.
function M.pick_packages(opts)
  M.pick(vim.tbl_extend("force", opts or {}, { packages_only = true }))
end

--- Open docs for a query: `strings.Builder`, `core:encoding/json`, `fmt`, `len`.
function M.open(query)
  if not query or vim.trim(query) == "" then
    return M.pick()
  end
  require("odin-doc.view").open_query(query)
end

--- Open docs for the identifier under the cursor. In Odin buffers the file's
--- import aliases and its own package are taken into account.
function M.open_cursor()
  local resolve = require("odin-doc.resolve")
  local view = require("odin-doc.view")
  if view.page() then
    return view.follow()
  end
  local word = resolve.word_at_cursor()
  if not word or word == "" then
    return M.pick()
  end
  local ctx = { aliases = resolve.buffer_aliases(0) }
  local data = require("odin-doc.index").peek()
  if data then
    local dir = vim.fs.normalize(vim.fn.expand("%:p:h"))
    for _, pkg in ipairs(data.packages) do
      if pkg.dir == dir then
        ctx.pkg = pkg
        break
      end
    end
  end
  view.open_query(word, ctx)
end

--- Rebuild the index (e.g. after updating Odin).
function M.rebuild()
  local index = require("odin-doc.index")
  index.clear()
  index.build()
end

--- Command-line completion for :OdinDoc.
function M.complete(arglead)
  local data = require("odin-doc.index").peek()
  if not data then
    return {}
  end
  local out = {}
  local q, rest = arglead:match("^(.-)%.([%w_]*)$")
  if q then
    local pkgs = data.by_import[q] and { data.by_import[q] } or data.by_name[q] or {}
    for _, pkg in ipairs(pkgs) do
      for _, e in ipairs(pkg.entries) do
        if vim.startswith(e.name, rest) then
          out[#out + 1] = q .. "." .. e.name
        end
      end
    end
  else
    local seen = {}
    for _, pkg in ipairs(data.packages) do
      for _, n in ipairs({ pkg.alias, pkg.import }) do
        if not seen[n] and vim.startswith(n, arglead) then
          seen[n] = true
          out[#out + 1] = n
        end
      end
    end
    local builtin = data.by_import["base:builtin"]
    for _, e in ipairs(builtin and builtin.entries or {}) do
      if not seen[e.name] and vim.startswith(e.name, arglead) then
        seen[e.name] = true
        out[#out + 1] = e.name
      end
    end
  end
  table.sort(out)
  return out
end

return M
