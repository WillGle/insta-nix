# Keymaps

One scheme across the stack. Layers nest outward-in; inner layers never
steal outer layers' keys.

| Layer | Modifier | Owns |
|---|---|---|
| Sway | `Super` (`$mod`) | Workspaces, focus, launchers |
| tmux | `prefix` = `Ctrl-Space` | Panes, windows, sessions |
| Apps (nvim, zsh) | plain `Ctrl`/`Alt`, nvim `leader` = `Space` | Editing and shell work |

Motion is `hjkl` at every layer (`Super+hjkl`, `prefix+hjkl`,
`Ctrl+hjkl` in nvim); `Shift+hjkl` resizes at the sway/tmux layer.

## Sway (`Super` = `$mod`)

| Keys | Action |
|---|---|
| `Super+Return` | Terminal (foot) |
| `Super+d` / `Super+equal` / `Super+period` | Launcher / calc / emoji |
| `Super+v` / `Super+n` / `Super+i` / `Super+Escape` | Clipboard / network / screen time / power menu |
| `Super+h/j/k/l`, `Super+arrows` | Focus window |
| `Super+Shift+h/j/k/l` | Resize window |
| `Super+r`, then `hjkl`/arrows | Resize mode |
| `Super+1..5`, `Super+Shift+1..5` | Workspace / move window there |
| `Super+Shift+bar`, `Super+minus` | Split horizontally / vertically (`\|` / `-`) |
| `Super+s`, `Super+Shift+s`, `Super+c` | Screenshot full / region / clipboard |
| `Super+q` / `Super+f` | Close window / toggle floating |
| `Super+Alt+l` | Lock screen |
| `Super+Shift+e` | Exit sway |

## tmux (prefix = `Ctrl-Space`)

| Keys | Action |
|---|---|
| `prefix+\|` / `prefix+-` | Split vertically / horizontally (in current path) |
| `prefix+h/j/k/l` | Focus pane |
| `prefix+H/J/K/L` (repeatable) | Resize pane by 5 |
| `prefix+p` / `prefix+n` / `prefix+Tab` / `prefix+0-9` | Previous / next / last / direct window |
| `prefix+c` / `prefix+x` / `prefix+z` / `prefix+d` | New window / kill pane / zoom / detach (tmux defaults) |
| `prefix+[`, then `v` / `y` / `Enter` | Copy mode, yank to system clipboard |
| `prefix+r` | Reload config |
| `prefix+E` | Edit the Nix source of the tmux config |
| `prefix+Ctrl-s` / `prefix+Ctrl-r` | Save / restore session (resurrect) |
| `prefix+Ctrl-Space` | Send prefix through to the application |

## Neovim (leader = `Space`)

| Keys | Action |
|---|---|
| `Ctrl+h/j/k/l` | Focus window |
| `leader+\|` / `leader+-` | Split vertically / horizontally |
| `Ctrl+arrows` | Resize window |
| `leader+w` | Save file |
| `leader+tt` | Terminal in a split |
| `leader+ff` / `Ctrl+p`, `leader+fg`, `leader+fb`, `leader+fh`, `leader+fo` | fzf-lua: files, live grep, buffers, help, oldfiles |
| `leader+e` | File explorer (oil, floating) |
| `leader+bn` / `leader+bp` / `leader+bd` | Buffer next / previous / delete |
| `leader+gs` / `leader+gd` / `leader+gD` / `leader+gl` | Git status / diff / staged diff / log (fugitive) |
| `leader+y` (operator) | Yank to system clipboard |
| `leader+cp` / `leader+cP` | Copy relative / absolute file path |
| `gd` / `K` / `leader+ca` / `leader+rn` / `leader+d` | LSP: definition, hover, code action, rename, diagnostics |
| `Esc` | Clear search highlight |

## Shell (zsh primary, bash secondary)

| Keys | Action |
|---|---|
| `Right` | Accept the rest of the autosuggestion (`blesh` in bash) |
| `Ctrl+r` | fzf reverse history search |
| `Ctrl+t` | fzf insert file path |
| `Alt+c` | fzf cd into directory |
| `z <name>` | Jump with zoxide |

Deliberately free: `Alt+Tab` and `Super+e` in sway (applications),
plain `Ctrl+hjkl` in tmux (nvim windows), `Ctrl+s` in nvim (used by
tmux resurrect at the outer layer).
