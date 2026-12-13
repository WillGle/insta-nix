# Yazi usage

Yazi is the terminal file manager. It is configured in
`modules/cli/terminal.nix`.

The core keys match Yazi 26.5.6 defaults. The module adds integrations for
zoxide, fzf, fd, and ripgrep.

## Moving around

| Key | Action |
|---|---|
| `k` / `↑` | Move up |
| `j` / `↓` | Move down |
| `h` / `←` | Go to the parent folder |
| `l` / `→` | Enter a folder or open a file |
| `Enter` | Open a file or enter a folder |
| `gg` / `G` | Go to the top / bottom |
| `gh` | Go to your home folder |
| `q` | Quit |
| `~` | Show help |

## Working with files

| Key | Action |
|---|---|
| `Space` | Select the current file |
| `v` | Visual selection mode |
| `y` | Copy |
| `x` | Cut |
| `p` | Paste |
| `d` | Delete (move to trash) |
| `r` | Rename |
| `a` | Create a file; end the name with `/` to create a folder |

## Search and jump

| Key | Action |
|---|---|
| `Z` | Jump with zoxide |
| `z` | Fuzzy find with fzf |
| `s` | Search file names with fd |
| `S` | Search file contents with ripgrep |
| `/` | Find the next match in the current list |
| `f` | Filter the current list |
| `Ctrl+s` | Cancel a search |

## Behavior

- Hidden files are shown by default.
- Files are sorted by modified time, with folders on top.
- Shell integration is enabled for zsh and bash (`yy` wrapper).
- **Enter** on an image, audio, or video file uses `xdg-open` with the MIME
  defaults from `modules/desktop/mime.nix`: Loupe, VLC, and Tauon.
- Yazi normally sends audio and video to `mpv`. `open.prepend_rules` in
  `modules/cli/terminal.nix` overrides that because `mpv` is not installed.

## Previews

- Foot supports Sixel, and Yazi detects terminal image support.
- Images render up to 1000×1000.
- `tasks.image_bound` is 40000×40000, and `tasks.image_alloc` is 2 GiB. These
  limit image dimensions and decode memory, not file size.
- RAW files use the `magick` previewer with libraw.

## Theme

- Yazi uses its default flavor with the accent color from
  `theme.colors.accent`.
- The status bar shows file size (`linemode = size`).
- The accent color is fixed at rebuild time. Changing the wallpaper does not
  update Yazi at runtime.

## Tips

- `f` filters the current list. `Ctrl+s` cancels a search.
- In Foot, mouse scrolling and clicking work out of the box.
