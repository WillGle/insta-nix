# Atomic Note

Atomic Note is a small task queue that lives in Waybar. It comes from the
[rofi-hub](https://github.com/WillGle/rofi-hub) flake as
`services.rofi-apps.atomic-note`.

## Quick start

- Left-click the Waybar module to open the menu.
- Right-click the module to add a task.
- Middle-click the module to complete the task shown on the bar.

## Files

| File | Purpose |
|---|---|
| rofi-hub `crates/atomic-note` | Storage, Waybar JSON, Rofi menu, and priority icons |
| `modules/desktop/waybar/assets/config.jsonc` | The `custom/atomic_note` Waybar module |
| `modules/features/rofi-apps/default.nix` | Enables `services.rofi-apps.atomic-note` |

`atomic-note` is installed in the system profile. Do not add a second copy at
`~/.local/bin/atomic-note`. The Waybar module calls the system command so the
menu uses the shared Rofi theme and app theme state.

## Waybar behavior

- The bar shows the first task in display order: highest priority first, then
  file order. **Move to top** pins a task first.
- The number in parentheses is the remaining task count.
- Hover to see every task with its priority icon.
- Left-click opens the Rofi menu.
- Right-click quick-adds a task.
- Middle-click completes the task shown on the bar.
- The module refreshes on signal 5 after each change and polls every 30
  seconds.

Priority colors:

| Priority | Color |
|---|---|
| Critical | error / red |
| High | warning / orange |
| Moderate | accent / blue |
| Low | success / green |
| Empty | subdued / gray |

## Commands

```bash
atomic-note rofi                 # menu (same as no argument)
atomic-note add "!! Fix prod"    # quick add with prefix
atomic-note add "Reply" high     # explicit priority wins
atomic-note done-top             # complete the task on the bar
atomic-note undo                 # restore the last done/clear batch
atomic-note file                 # edit ~/.atomic_tasks
atomic-note list
atomic-note clear
```

`atomic-note render-waybar` is internal. Waybar uses it.

## Quick add

Type the task and press Enter. The prefix sets the priority, so you do not need
a picker.

| Prefix | Priority |
|---|---|
| `!! text` | Critical |
| `! text` | High |
| *(none)* | Moderate |
| `- text` | Low |
| `[critical] text` | Critical (the bracket form also works) |

`add` also accepts `critical`, `high`, `moderate`, `low`, `p0`–`p3`, or `a`–`d`.
The explicit argument overrides the prefix.

## Rofi menu

From top to bottom:

1. Actions: `Add  Alt+a` · `Open  Alt+o` · `Clear  Alt+x`
2. Filter box
3. Status line with counts and key hints
4. Sorted task list

| Key | Action |
|---|---|
| `Enter` | Open the task menu: done, edit, priority, move to top |
| `Alt+d` | Mark done |
| `Alt+e` | Edit text |
| `Alt+↑` | Move to top |
| `Alt+1`…`Alt+4` | Critical / High / Moderate / Low |
| `Alt+z` | Undo the last done or clear |
| `Alt+a` / `Alt+o` / `Alt+x` | Add / open file / clear |
| `Esc` | Close |

## Storage

`~/.atomic_tasks` holds one task per line:

```text
[Critical] Fix prod incident
```

Older short forms `[A]`–`[D]` still work. Completed and cleared tasks go to
`~/.atomic_tasks.done` as `<batch epoch><TAB>line`. `undo` restores the most
recent batch.

## Common tasks

### Add a task quickly

Right-click the Waybar module, type `!! the thing`, and press Enter.

### Complete the task on the bar

Middle-click the module. If you change your mind, open the menu and press
`Alt+z`.

### Work through the list

Left-click the module. Use `Alt+d` to complete a task, `Alt+1`–`Alt+4` to
change priority, and `Alt+↑` to pin a task first.

### Edit the raw file

```bash
atomic-note file
```
