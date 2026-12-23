if vim.g.loaded_odin_doc then
  return
end
vim.g.loaded_odin_doc = true

local function od()
  return require("odin-doc")
end

vim.api.nvim_create_user_command("OdinDoc", function(args)
  od().open(args.args)
end, {
  nargs = "?",
  complete = function(arglead)
    return od().complete(arglead)
  end,
  desc = "Search or open Odin documentation",
})

vim.api.nvim_create_user_command("OdinDocPackage", function(args)
  if args.args ~= "" then
    od().open(args.args)
  else
    od().pick_packages()
  end
end, {
  nargs = "?",
  complete = function(arglead)
    return vim.tbl_filter(function(s)
      return not s:find(".", 1, true)
    end, od().complete(arglead))
  end,
  desc = "Pick an Odin package and open its documentation",
})

vim.api.nvim_create_user_command("OdinDocRebuild", function()
  od().rebuild()
end, { desc = "Rebuild the Odin documentation index" })

vim.api.nvim_create_autocmd("BufReadCmd", {
  group = vim.api.nvim_create_augroup("odin-doc", { clear = true }),
  pattern = "odin-doc://*",
  callback = function(ev)
    require("odin-doc.view").load_buffer(ev.buf, ev.match)
  end,
})
