-- :Telescope odin_doc            all symbols and packages
-- :Telescope odin_doc packages   packages only
return require("telescope").register_extension({
  exports = {
    odin_doc = function(opts)
      require("odin-doc").pick({ telescope = opts, default_text = opts and opts.default_text })
    end,
    packages = function(opts)
      require("odin-doc").pick_packages({ telescope = opts })
    end,
  },
})
