{ pkgs, ... }:
{
  home.packages = with pkgs; [
    # LSP servers and the Wayland clipboard provider for "+ registers.
    bash-language-server
    lua-language-server
    marksman
    nil
    wl-clipboard
  ];

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    vimAlias = true;
    withRuby = true;
    withPython3 = true;

    plugins = with pkgs.vimPlugins; [
      blink-cmp
      fzf-lua
      indent-blankline-nvim
      mini-nvim
      nvim-autopairs
      nvim-lspconfig
      oil-nvim
      vim-fugitive
      vim-sleuth
    ];

    initLua = builtins.readFile ./init.lua;
  };
}
