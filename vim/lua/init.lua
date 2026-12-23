local home_dir = os.getenv("HOME")
package.path = home_dir .. "/.rc/vim/lua/?.lua;" .. package.path

local lazypath = vim.fn.stdpath('data') .. '/lazy/lazy.nvim'

if not vim.uv.fs_stat(lazypath) then
  vim.fn.system({
    'git', 'clone', '--filter=blob:none', '--branch=stable',
    'https://github.com/folke/lazy.nvim.git', lazypath })
end

vim.opt.rtp:prepend(lazypath)

require('lazy').setup({
  spec  = { import = 'custom/plugins' },
  change_detection = { notify = false },
})

require("custom.c")

-- matchadd-based comment annotation highlights (works with treesitter)
vim.api.nvim_create_autocmd({"BufWinEnter"}, {
  callback = function()
    vim.fn.matchadd("@comment.attodo",    "@todo")
    vim.fn.matchadd("@comment.atnote",    "@note")
    vim.fn.matchadd("@comment.atnote",    "@question")
    vim.fn.matchadd("@comment.aterror",   "@fix")
    vim.fn.matchadd("@comment.aterror",   "@leak")
    vim.fn.matchadd("@comment.aterror",   "@slow")
    vim.fn.matchadd("@comment.important", "@important")
    vim.fn.matchadd("@comment.hack",      "@hack")
    vim.fn.matchadd("@comment.nocheckin", "@nocheckin")
  end,
})

-- :Tabcd <dir> - open a new tab with its tab-local working directory set to <dir>
vim.api.nvim_create_user_command('Tabcd', function(opts)
  local dir = vim.fn.fnamemodify(vim.fn.expand(opts.args), ':p')
  if vim.fn.isdirectory(dir) == 0 then
    vim.notify('Tabcd: not a directory: ' .. dir, vim.log.levels.ERROR)
    return
  end
  vim.cmd('tabnew')
  vim.cmd('tcd ' .. vim.fn.fnameescape(dir))
end, { nargs = 1, complete = 'dir', desc = 'Open new tab with tcd to directory' })

vim.keymap.set('n', '<C-q>', function()
  local mc_ns = vim.api.nvim_create_namespace('nvim.multicursor')
  vim.api.nvim_buf_clear_namespace(0, mc_ns, 0, -1)
end)
