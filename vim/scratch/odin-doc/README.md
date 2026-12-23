# odin-doc.nvim

Search and read the [Odin](https://odin-lang.org) package documentation inside Neovim.

- Reads docs from your own Odin install via `odin doc`: offline, and matching your compiler version.
- Indexes `base`, `core` and `vendor`, including `builtin`/`intrinsics`, `runtime` and platform-specific packages such as `sys/windows` and `sys/darwin`. You can add your own collections.
- Fuzzy search with Telescope (falls back to `vim.ui.select`) with a live preview.
- Package pages are markdown buffers with pretty-printed signatures. You can follow `pkg.Name` links and jump to the source.

Requires Neovim 0.10+ and `odin` in `PATH`.

## Install (lazy.nvim)

```lua
{
  dir = "~/scratch/ai/odin-doc", -- or the repo once published
  cmd = { "OdinDoc", "OdinDocPackage", "OdinDocRebuild" },
  keys = {
    { "<leader>od", "<cmd>OdinDoc<cr>", desc = "Odin docs" },
    { "<leader>ok", function() require("odin-doc").open_cursor() end, ft = "odin", desc = "Odin docs under cursor" },
  },
  opts = {}, -- see :help odin-doc-config
}
```

The first search builds the index in the background (10–30 s), and later searches use the cache.

## Usage

| | |
|---|---|
| `:OdinDoc` | search all symbols and packages |
| `:OdinDoc strings.Builder` | open a symbol (`<Tab>` completes) |
| `:OdinDoc core:encoding/json` / `:OdinDoc json` | open a package |
| `:OdinDocPackage` | search packages |
| `:OdinDocRebuild` | rebuild the index |

In a doc page: `<CR>`/`K` follow the symbol under the cursor, `gs` goes to the source, `gO` searches this package, `gS` searches everything, and `q` closes the page.

See `:help odin-doc`.
