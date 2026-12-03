return {
  {
    "catppuccin/nvim",
    lazy = false,
    name = "catppuccin",
    -- you can do it like this with a config function
    config = function()
      require("catppuccin").setup({
        transparent_background = true,
        custom_highlights = function(colors)
          local blend = require("catppuccin.utils.colors").blend
          local function tint(c, a) return blend(c, colors.base, a) end
          return {
            DiffAdd = { bg = tint(colors.green, 0.14) },
            DiffDelete = { bg = tint(colors.red, 0.10), fg = tint(colors.red, 0.30) },
            DiffChange = { bg = tint(colors.blue, 0.08) },
            DiffText = { bg = tint(colors.blue, 0.22) },
            DiffviewDiffAddAsDelete = { bg = tint(colors.red, 0.10) },
            DiffviewDiffDelete = { bg = colors.none, fg = tint(colors.overlay0, 0.45) },
            LineNr = { fg = colors.yellow },
            CursorLineNr = { fg = colors.lavender, style = { "bold" } },
            TabLineSel = { bg = colors.pink },
            CursorLine = { bg = colors.crust },
          }
        end,
      })
    end,
  },
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = "catppuccin",
    },
  },
}
