return {
  dir = vim.g.vim_dir .. "/scratch/odin-doc",
  cmd = { "OdinDoc", "OdinDocPackage", "OdinDocRebuild" },
  keys = {
    { "<leader>od", "<cmd>OdinDoc<cr>", desc = "Odin docs" },
    { "<leader>ok", function() require("odin-doc").open_cursor() end, ft = "odin", desc = "Odin docs under cursor" },
  },
  opts = {},
}
