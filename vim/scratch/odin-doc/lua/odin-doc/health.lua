local M = {}

function M.check()
  local health = vim.health
  local config = require("odin-doc.config")
  health.start("odin-doc")
  local odin = config.options.odin
  if vim.fn.executable(odin) == 1 then
    local v = vim.system({ odin, "version" }, { text = true }):wait()
    health.ok(vim.trim(v.stdout or odin))
    local r = vim.system({ odin, "root" }, { text = true }):wait()
    health.ok("root: " .. vim.trim(r.stdout or ""))
  else
    health.error(("`%s` not found in PATH"):format(odin), { "Set `odin` in require('odin-doc').setup()" })
    return
  end
  local index = require("odin-doc.index")
  local data = index.peek()
  if data then
    health.ok(("index: %d packages, %d symbols (%s)"):format(#data.packages, data.nsymbols, index.cache_file()))
  else
    health.warn("index not built yet", { "Run :OdinDocRebuild or :OdinDoc" })
  end
  if pcall(require, "telescope") then
    health.ok("telescope.nvim found")
  else
    health.info("telescope.nvim not found, using vim.ui.select")
  end
end

return M
