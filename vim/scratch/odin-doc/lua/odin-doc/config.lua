local M = {}

M.defaults = {
  -- Odin compiler executable.
  odin = "odin",
  -- Collections to index: { name = path }. nil means base/core/vendor from `odin root`.
  -- Add your own, e.g. { mylib = "~/src/mylib" }, they are merged with the defaults.
  collections = nil,
  -- Directory names that are never descended into.
  skip_dirs = { "tests", "test", "example", "examples", "tools", "tablegen", "generated" },
  -- How doc pages are opened: "split", "vsplit", "tab", "float" or "current".
  open = "split",
  float = { width = 0.8, height = 0.85, border = "rounded" },
  -- Parallel `odin doc` processes while building the index (nil = CPU count, capped at 16).
  jobs = nil,
  cache_dir = vim.fn.stdpath("cache") .. "/odin-doc",
  -- Buffer-local keymaps in doc pages; set to false to disable all of them.
  mappings = {
    follow = { "<CR>", "K" },
    source = "gs",
    outline = "gO",
    search = "gS",
    close = "q",
  },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  if opts and opts.mappings == false then
    M.options.mappings = false
  end
end

return M
