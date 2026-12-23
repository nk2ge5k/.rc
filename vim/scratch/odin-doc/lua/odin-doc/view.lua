-- Documentation buffers (`odin-doc://core:strings`) and their windows.

local config = require("odin-doc.config")
local index = require("odin-doc.index")
local render = require("odin-doc.render")
local resolve = require("odin-doc.resolve")

local M = {}

M.PREFIX = "odin-doc://"

-- buf -> { import, anchors }
local pages = {}

local function page_name(import)
  return M.PREFIX .. import
end

function M.is_doc_buf(buf)
  return pages[buf] ~= nil
end

function M.page(buf)
  return pages[buf or vim.api.nvim_get_current_buf()]
end

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
end

local function map(buf, lhs, fn, desc)
  if not lhs then
    return
  end
  for _, l in ipairs(type(lhs) == "table" and lhs or { lhs }) do
    vim.keymap.set("n", l, fn, { buffer = buf, silent = true, nowait = true, desc = "odin-doc: " .. desc })
  end
end

local function set_mappings(buf)
  local m = config.options.mappings
  if not m then
    return
  end
  map(buf, m.follow, M.follow, "follow symbol under cursor")
  map(buf, m.source, M.goto_source, "go to source")
  map(buf, m.outline, function()
    local page = pages[buf]
    require("odin-doc.picker").pick({ package = page and page.import })
  end, "symbols in this package")
  map(buf, m.search, function()
    require("odin-doc.picker").pick()
  end, "search all docs")
  map(buf, m.close, M.close, "close")
end

--- Fill a buffer named odin-doc://<import>. Called from BufReadCmd.
function M.load_buffer(buf, name)
  local import = name:sub(#M.PREFIX + 1)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].buflisted = false
  vim.bo[buf].tabstop = 4
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      pages[buf] = nil
    end,
  })

  local function fill(data)
    local pkg = data.by_import[import]
    if not pkg then
      set_lines(buf, { "# odin-doc", "", "Unknown package `" .. import .. "`." })
      pages[buf] = { import = import, anchors = {} }
    else
      local lines, anchors = render.package(pkg)
      set_lines(buf, lines)
      pages[buf] = { import = import, anchors = anchors }
    end
    vim.bo[buf].filetype = "markdown"
    vim.b[buf].odin_doc = import
    set_mappings(buf)
  end

  local data = index.peek()
  if data then
    fill(data)
  else
    set_lines(buf, { "Building the Odin documentation index…" })
    index.get(function(d)
      if vim.api.nvim_buf_is_valid(buf) then
        fill(d)
      end
    end)
  end
end

local function find_doc_window()
  if M.is_doc_buf(vim.api.nvim_get_current_buf()) then
    return vim.api.nvim_get_current_win()
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if M.is_doc_buf(vim.api.nvim_win_get_buf(win)) then
      return win
    end
  end
end

local function open_window(buf)
  local how = config.options.open
  if how == "current" then
    return vim.api.nvim_get_current_win()
  elseif how == "float" then
    local f = config.options.float
    local width = math.floor(vim.o.columns * f.width)
    local height = math.floor((vim.o.lines - vim.o.cmdheight) * f.height)
    return vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      width = width,
      height = height,
      row = math.floor((vim.o.lines - height) / 2) - 1,
      col = math.floor((vim.o.columns - width) / 2),
      border = f.border,
      style = "minimal",
    })
  elseif how == "vsplit" then
    vim.cmd("vsplit")
  elseif how == "tab" then
    vim.cmd("tab split")
  else
    vim.cmd("split")
  end
  return vim.api.nvim_get_current_win()
end

local function set_window_options(win)
  for opt, val in pairs({ wrap = true, linebreak = true, number = false, relativenumber = false, signcolumn = "no" }) do
    vim.api.nvim_set_option_value(opt, val, { win = win, scope = "local" })
  end
end

--- Open the page of `pkg`, with the cursor on `entry_name` if given.
function M.open(pkg, entry_name)
  local name = page_name(pkg.import)
  local buf = vim.fn.bufadd(name)
  if not vim.api.nvim_buf_is_loaded(buf) then
    vim.fn.bufload(buf) -- triggers BufReadCmd -> load_buffer
  end
  local win = find_doc_window()
  if win then
    vim.api.nvim_set_current_win(win)
    vim.cmd("normal! m'") -- so <C-o> goes back
    vim.api.nvim_win_set_buf(win, buf)
  else
    win = open_window(buf)
    vim.api.nvim_win_set_buf(win, buf)
  end
  set_window_options(win)

  local lnum = 1
  local page = pages[buf]
  if entry_name and page then
    for _, a in ipairs(page.anchors) do
      if a.entry.name == entry_name then
        lnum = a.lnum
        break
      end
    end
  end
  vim.api.nvim_win_set_cursor(win, { lnum, 0 })
  vim.cmd("normal! zt")
end

--- Resolve `query` and open it; falls back to the picker pre-filled with it.
function M.open_query(query, ctx)
  index.get(function(data)
    local pkg, entry = resolve.resolve(data, query, ctx)
    if pkg then
      M.open(pkg, entry)
    else
      require("odin-doc.picker").pick({ default_text = query })
    end
  end)
end

--- Entry whose section contains the cursor.
function M.entry_at_cursor()
  local page = M.page()
  if not page then
    return nil
  end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local found
  for _, a in ipairs(page.anchors) do
    if a.lnum > lnum then
      break
    end
    found = a.entry
  end
  return found, page
end

function M.follow()
  local word = resolve.word_at_cursor()
  if not word or word == "" then
    return
  end
  local data = index.peek()
  local page = M.page()
  local ctx = { pkg = data and page and data.by_import[page.import] }
  M.open_query(word, ctx)
end

local function find_decl_line(path, name)
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local lnum = 0
  for line in f:lines() do
    lnum = lnum + 1
    local n = line:match("^%s*([%w_]+)%s*:")
    if n == name and (line:match("^%s*[%w_]+%s*::") or line:match("^%s*[%w_]+%s*:[^:]")) then
      f:close()
      return lnum
    end
  end
  f:close()
end

--- Jump to the declaration of the entry under the cursor.
function M.goto_source()
  local entry, page = M.entry_at_cursor()
  local data = index.peek()
  local pkg = data and page and data.by_import[page.import]
  if not pkg then
    return
  end
  if not entry then
    if pkg.files and pkg.files[1] then
      M.close_float()
      vim.cmd("normal! m'")
      vim.cmd.edit(vim.fn.fnameescape(pkg.dir .. "/" .. pkg.files[1]))
    end
    return
  end
  local path, lnum, offset
  if entry.file then
    path = pkg.dir .. "/" .. entry.file
    offset, lnum = entry.offset, entry.line
  end
  if not path or not (offset or lnum) then
    for _, f in ipairs(pkg.files or {}) do
      local l = find_decl_line(pkg.dir .. "/" .. f, entry.name)
      if l then
        path, lnum = pkg.dir .. "/" .. f, l
        break
      end
    end
  end
  if not path then
    vim.notify("odin-doc: declaration of " .. entry.name .. " not found", vim.log.levels.WARN)
    return
  end
  M.close_float()
  vim.cmd("normal! m'")
  vim.cmd.edit(vim.fn.fnameescape(path))
  if offset then
    vim.cmd("goto " .. (offset + 1))
    vim.cmd("normal! ^")
  else
    vim.api.nvim_win_set_cursor(0, { lnum, 0 })
  end
  vim.cmd("normal! zz")
end

function M.close_float()
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_config(win).relative ~= "" then
    vim.api.nvim_win_close(win, false)
  end
end

function M.close()
  local win = vim.api.nvim_get_current_win()
  if #vim.api.nvim_tabpage_list_wins(0) > 1 then
    vim.api.nvim_win_close(win, false)
  else
    local alt = vim.fn.bufnr("#")
    if alt > 0 and vim.api.nvim_buf_is_loaded(alt) and not M.is_doc_buf(alt) then
      vim.api.nvim_win_set_buf(win, alt)
    else
      vim.cmd("enew")
    end
  end
end

return M
