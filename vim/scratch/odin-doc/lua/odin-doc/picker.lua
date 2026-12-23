-- Search pickers: Telescope when available, vim.ui.select otherwise.

local index = require("odin-doc.index")
local render = require("odin-doc.render")

local M = {}

local KIND_HL = {
  package = "Include",
  const = "Constant",
  var = "Identifier",
  type = "Type",
  proc = "Function",
  group = "Function",
}

local function short_sig(e)
  return (e.sig:gsub("^[%w_]+%s*::%s*", ""):gsub("^[%w_]+%s*:%s*", ""))
end

--- Items to search.
---@param opts { package?: string, packages_only?: boolean }
local function items(data, opts)
  local out = {}
  -- Equal fuzzy scores keep list order: put base, then core, then shallow paths first.
  local pkgs = vim.list_slice(data.packages)
  local prio = { base = 1, core = 2, vendor = 3 }
  local function key(p)
    local _, depth = p.import:gsub("/", "")
    return (prio[p.collection] or 4) * 100 + depth
  end
  table.sort(pkgs, function(a, b)
    local ka, kb = key(a), key(b)
    if ka ~= kb then
      return ka < kb
    end
    return a.import < b.import
  end)
  if opts.package then
    pkgs = { data.by_import[opts.package] }
  end
  for _, pkg in ipairs(pkgs) do
    if not opts.package then
      out[#out + 1] = {
        pkg = pkg,
        name = pkg.import,
        short = pkg.alias,
        kind = "package",
        detail = pkg.doc:match("^[^\n]*"),
        ordinal = pkg.import,
      }
    end
    if not opts.packages_only then
      for _, e in ipairs(pkg.entries) do
        local qualified = opts.package and e.name or (pkg.alias .. "." .. e.name)
        out[#out + 1] = {
          pkg = pkg,
          entry = e,
          name = qualified,
          short = e.name,
          kind = e.kind,
          detail = short_sig(e),
          ordinal = qualified,
        }
      end
    end
  end
  return out
end

local function preview_lines(item)
  if item.entry then
    return render.entry(item.pkg, item.entry)
  end
  return render.package_summary(item.pkg)
end

local function select(item)
  -- on the item's own page this just moves the cursor (see view.open)
  require("odin-doc.view").open(item.pkg, item.entry and item.entry.name)
end

local function telescope_pick(list, opts)
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  local previewers = require("telescope.previewers")
  local entry_display = require("telescope.pickers.entry_display")
  local putils = require("telescope.previewers.utils")

  local width = 20
  for _, it in ipairs(list) do
    width = math.max(width, #it.name)
  end
  width = math.min(width, 48)

  local displayer = entry_display.create({
    separator = " ",
    items = { { width = width }, { width = 7 }, { remaining = true } },
  })

  local title = opts.package and ("Odin docs: " .. opts.package)
    or (opts.packages_only and "Odin packages" or "Odin docs")

  pickers
    .new(opts.telescope or {}, {
      prompt_title = title,
      default_text = opts.default_text,
      finder = finders.new_table({
        results = list,
        entry_maker = function(it)
          return {
            index = it.rank,
            value = it,
            ordinal = it.ordinal,
            display = function()
              return displayer({
                it.name,
                { it.kind, KIND_HL[it.kind] or "Comment" },
                { it.detail, "Comment" },
              })
            end,
          }
        end,
      }),
      sorter = conf.generic_sorter(opts.telescope or {}),
      -- Telescope's default prefers the shorter string (wasm.x over strings.x).
      -- Prefer an exact name, then a shorter symbol name, then list order.
      tiebreak = function(current, existing, prompt)
        local p = vim.trim(prompt or ""):lower():match("([^.]*)$")
        local a, b = current.value.short:lower(), existing.value.short:lower()
        if (a == p) ~= (b == p) then
          return a == p
        end
        if #a ~= #b then
          return #a < #b
        end
        return current.index < existing.index
      end,
      previewer = previewers.new_buffer_previewer({
        title = "Documentation",
        define_preview = function(self, entry)
          local buf = self.state.bufnr
          vim.api.nvim_buf_set_lines(buf, 0, -1, false, preview_lines(entry.value))
          vim.bo[buf].tabstop = 4
          putils.highlighter(buf, "markdown")
          vim.api.nvim_set_option_value("wrap", true, { win = self.state.winid })
          vim.api.nvim_set_option_value("linebreak", true, { win = self.state.winid })
        end,
      }),
      attach_mappings = function(prompt_bufnr)
        actions.select_default:replace(function()
          local entry = action_state.get_selected_entry()
          actions.close(prompt_bufnr)
          if entry then
            select(entry.value)
          end
        end)
        return true
      end,
    })
    :find()
end

local function ui_select_pick(list, opts)
  if opts.default_text and opts.default_text ~= "" then
    local needle = opts.default_text:lower()
    list = vim.tbl_filter(function(it)
      return it.ordinal:lower():find(needle, 1, true) ~= nil
    end, list)
    local want = needle:match("([^.]*)$")
    table.sort(list, function(a, b)
      local ea, eb = a.short:lower() == want, b.short:lower() == want
      if ea ~= eb then
        return ea
      end
      if #a.short ~= #b.short then
        return #a.short < #b.short
      end
      return a.rank < b.rank
    end)
  end
  vim.ui.select(list, {
    prompt = "Odin docs",
    format_item = function(it)
      return ("%s  [%s]  %s"):format(it.name, it.kind, it.detail)
    end,
  }, function(choice)
    if choice then
      select(choice)
    end
  end)
end

--- Open the documentation picker.
---@param opts? { default_text?: string, package?: string, packages_only?: boolean, telescope?: table }
function M.pick(opts)
  opts = opts or {}
  index.get(function(data)
    local list = items(data, opts)
    for i, it in ipairs(list) do
      it.rank = i
    end
    if #list == 0 then
      vim.notify("odin-doc: nothing to search", vim.log.levels.WARN)
      return
    end
    if pcall(require, "telescope") then
      telescope_pick(list, opts)
    else
      ui_select_pick(list, opts)
    end
  end)
end

return M
