-- Neovim config for the zsh/tmux/sway workspace. Colors come from the
-- generated "matugen" colorscheme (theme module); do not set one here.
vim.loader.enable()

vim.g.mapleader = " "
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

local opt = vim.opt
opt.ignorecase = true
opt.smartcase = true
opt.smartindent = true
opt.splitbelow = true
opt.splitright = true
opt.swapfile = false
opt.undofile = true
opt.expandtab = true
opt.shiftwidth = 2
opt.tabstop = 2
opt.cursorline = true
opt.number = true
opt.relativenumber = true
opt.signcolumn = "yes"
opt.scrolloff = 3
opt.mouse = "a"
opt.clipboard = "unnamedplus"
opt.termguicolors = true
opt.updatetime = 250

local map = vim.keymap.set

-- Save / clear search highlight (no insert-mode escape remap: keeps
-- Vietnamese input sequences like "jk" intact; <C-s> would fight the
-- terminal flow-control key and the tmux resurrect binding).
map("n", "<Leader>w", "<Cmd>w<CR>")
map("n", "<Esc>", "<Cmd>noh<CR>")

-- Window navigation (tmux keeps plain Ctrl with apps; prefix is C-Space)
map("n", "<C-h>", "<C-w>h")
map("n", "<C-j>", "<C-w>j")
map("n", "<C-k>", "<C-w>k")
map("n", "<C-l>", "<C-w>l")

-- Splits mirror tmux prefix+| / prefix+- and sway Mod+| / Mod+-
map("n", "<Leader>|", "<Cmd>vsplit<CR>")
map("n", "<Leader>-", "<Cmd>split<CR>")

-- Resize with Ctrl+arrows (sway/tmux use Shift+hjkl at their layers)
map("n", "<C-Up>", "<Cmd>resize +2<CR>")
map("n", "<C-Down>", "<Cmd>resize -2<CR>")
map("n", "<C-Left>", "<Cmd>vertical resize -2<CR>")
map("n", "<C-Right>", "<Cmd>vertical resize +2<CR>")

-- Stay in visual mode when indenting; move lines with Alt
map("v", "<", "<gv")
map("v", ">", ">gv")
map("v", "<A-j>", ":m '>+1<CR>gv=gv")
map("v", "<A-k>", ":m '<-2<CR>gv=gv")

-- Clipboard: <Leader>y is the yank operator; paths copy under <Leader>c
-- (a <Leader>yF sequence would stall on the operator's timeout).
map({ "n", "x" }, "<Leader>y", '"+y')
map("n", "<Leader>cp", "<Cmd>let @+ = expand('%:.')<CR>")
map("n", "<Leader>cP", "<Cmd>let @+ = expand('%:p:~')<CR>")

-- Buffers
map("n", "<Leader>bn", "<Cmd>bnext<CR>")
map("n", "<Leader>bp", "<Cmd>bprev<CR>")
map("n", "<Leader>bd", function()
  require("mini.bufremove").delete()
end)

-- Terminal in a split
map("n", "<Leader>tt", "<Cmd>split<CR><Cmd>terminal<CR>")

-- File explorer (oil)
map("n", "<Leader>e", function()
  require("oil").toggle_float()
end)

-- Fuzzy finding (fzf-lua)
map("n", "<Leader>ff", "<Cmd>FzfLua files<CR>")
map("n", "<C-p>", "<Cmd>FzfLua files<CR>")
map("n", "<Leader>fg", "<Cmd>FzfLua live_grep<CR>")
map("n", "<Leader>fb", "<Cmd>FzfLua buffers<CR>")
map("n", "<Leader>fh", "<Cmd>FzfLua help_tags<CR>")
map("n", "<Leader>fo", "<Cmd>FzfLua oldfiles<CR>")

-- Git (fugitive)
map("n", "<Leader>gs", "<Cmd>Git<CR>")
map("n", "<Leader>gd", "<Cmd>Git diff<CR>")
map("n", "<Leader>gD", "<Cmd>Git diff --staged<CR>")
map("n", "<Leader>gl", "<Cmd>Git log<CR>")

-- Plugins (packaged by Nix; set up here)
require("oil").setup({
  columns = { "icon" },
  view_options = { show_hidden = true },
  float = { padding = 2, max_width = 0.9, max_height = 0.9 },
})

require("fzf-lua").setup({})

require("ibl").setup({
  indent = { char = "▏" },
  scope = { enabled = false },
})

require("nvim-autopairs").setup({})

require("mini.ai").setup()
require("mini.surround").setup()
require("mini.diff").setup()
require("mini.statusline").setup()

require("blink.cmp").setup({
  keymap = { preset = "default" },
  appearance = { nerd_font_variant = "mono" },
  completion = { documentation = { auto_show = true } },
  sources = { default = { "lsp", "path", "buffer" } },
  fuzzy = { implementation = "prefer_rust_with_warning" },
})

-- LSP: servers are installed as packages by the Nix module.
-- LSP
vim.lsp.enable({ "nil_ls", "lua_ls", "bashls", "marksman" })
vim.diagnostic.config({
  virtual_text = true,
  underline = true,
  severity_sort = true,
})

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(ev)
    local bufmap = function(mode, lhs, rhs)
      map(mode, lhs, rhs, { buffer = ev.buf })
    end
    bufmap("n", "gd", vim.lsp.buf.definition)
    bufmap("n", "K", vim.lsp.buf.hover)
    bufmap("n", "<Leader>ca", vim.lsp.buf.code_action)
    bufmap("n", "<Leader>rn", vim.lsp.buf.rename)
    bufmap("n", "<Leader>d", vim.diagnostic.open_float)
  end,
})
