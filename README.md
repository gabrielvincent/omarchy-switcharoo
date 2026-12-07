# Switcharoo - Omarchy switcher plugin

A native [Omarchy](https://omarchy.org/) shell plugin for switching between Hyprland windows.
![Switcharoo window switcher](.github/imgs/switcharoo-workspaces-everforest.png)
![Switcharoo window switcher](.github/imgs/switcharoo-workspaces-flexoki-light.png)

## Features

- Most-recently-used window ordering from Hyprland's `focusHistoryID`
- Live previews of every window, in client cards and in the miniature layout of each workspace card
- Vim navigation (`h`, `j`, `k`, `l`) and arrow-key navigation
- Grid navigation with wrapping
- Close the selected client, or every client in the selected workspace, with `q`, `Delete`, or middle-click
- Minimize clients or workspaces and restore them from a dedicated minimized view
- Switch between windows or workspaces
- Current-monitor, current-workspace, and same-class filters
- Omarchy theme colors, spacing, fonts, and corner radius

## Install

```bash
omarchy plugin add https://github.com/gabrielvincent/omarchy-switcharoo.git --enable
```

## Bind Alt+Tab

Omarchy already binds `ALT + TAB` and `ALT + SHIFT + TAB` to immediate window cycling. The plugin ships its replacements in [`switcharoo-bindings.lua`](switcharoo-bindings.lua).

Create `~/.config/hypr/bindings/switcharoo.lua` and paste in:

```lua
-- switcharoo-bindings.lua — bindings to inject into the Hyprland Lua config
-- (~/.config/hypr/customisation.lua or bindings.lua), Hyprland ≥ 0.56.

-- The "Switcharoo switcher" description acts as a sentinel: the plugin checks
-- for it in `hyprctl binds` to detect that the binding is installed.
hl.unbind("ALT + TAB")
o.bind("ALT + TAB", "Switcharoo switcher", hl.dsp.global("omarchy-switcharoo:next"), { repeating = true })

hl.unbind("ALT + SHIFT + TAB")
o.bind("ALT + SHIFT + TAB", "Switcharoo switcher", hl.dsp.global("omarchy-switcharoo:previous"), { repeating = true })

hl.unbind("ALT + GRAVE")
o.bind("ALT + GRAVE", "Switcharoo switcher", hl.dsp.global("omarchy-switcharoo:previous"), { repeating = true })

hl.layer_rule({ match = { namespace = "omarchy-switcharoo" }, no_anim = true })
```

Then add this single line to `~/.config/hypr/bindings.lua`:

```lua
require("./bindings/switcharoo.lua")
```

The bindings map `ALT + TAB` to the plugin's `omarchy-switcharoo:next` global shortcut, and `ALT + SHIFT + TAB` / `ALT + GRAVE` to `omarchy-switcharoo:previous`. They also disable compositor animation for the overlay. The plugin registers those shortcuts while it is loaded; the Lua bindings just dispatch to them.

If the plugin starts without finding the `"Switcharoo switcher"` binding, it shows a notification (clicking it opens this README).

The shortcuts should appear in `hyprctl globalshortcuts`, and the `ALT + TAB` entries should appear in `hyprctl binds`.

## Remove

The plugin manager does not remove custom Hyprland configuration. Before removing the plugin:

1. Remove `require("./bindings/switcharoo.lua")` from `~/.config/hypr/bindings.lua`.
2. Remove the binding file:

   ```bash
   rm ~/.config/hypr/bindings/switcharoo.lua
   ```

3. Disable and remove the plugin:

   ```bash
   omarchy plugin remove io.github.gabrielvincent.switcharoo --yes
   ```

## Configure

Third-party plugin settings live on the plugin entry in `~/.config/omarchy/shell.json`. `omarchy plugin enable` creates the entry; add any settings you want to override:

```json
{
  "id": "io.github.gabrielvincent.switcharoo",
  "commitOnModifierRelease": true,
  "switchMode": "clients",
  "showWorkspace": false,
  "showSpecialWorkspaceBadge": true,
  "dimBackdrop": false,
  "itemsPerRow": 4,
  "maxVisibleRows": 3,
  "filterBy": [],
  "excludeWorkspaces": [],
  "killKey": "q",
  "wrapNavigation": true,
  "livePreviews": true,
  "maxLivePreviews": 24,
  "previewMemoryLimit": 512,
  "previewCardScale": 1.5
}
```

Supported settings:

| Setting | Default | Description |
|---|---:|---|
| `switchMode` | `"clients"` | Switch `clients` or `workspaces`. Workspace mode lists workspaces and activates the selection, previewing each workspace's tiled client layout. Special workspaces are marked with a `special` badge when enabled. |
| `itemsPerRow` | `4` | Maximum cells in each row (1–12). `maxItemsPerRow` is accepted as an alias. |
| `maxVisibleRows` | `3` | Maximum rows before the grid scrolls. |
| `filterBy` | `[]` | Any combination of `current_monitor`, `current_workspace`, and `same_class`; use `[]` for all windows. |
| `excludeWorkspaces` | `[]` | Workspace-name regular expressions to exclude. In client mode, clients on matching workspaces are hidden; in workspace mode, matching workspaces are hidden.|
| `killKey` | `"q"` | One-character key used to close the selected client, or all clients in the selected workspace in workspace mode. |
| `showWorkspace` | `false` | Show the workspace name below each title in client mode and the workspace number/name label on workspace cards in workspace mode. `showWorkspaceNumbers` is accepted as an alias. |
| `showSpecialWorkspaceBadge` | `true` | Show the `special` badge on special workspace cards in workspace mode. |
| `dimBackdrop` | `false` | Dim the desktop behind the switcher. |
| `wrapNavigation` | `true` | Wrap at grid edges. |
| `commitOnModifierRelease` | `true` | Focus selection when Alt is released. |
| `livePreviews` | `true` | Show a live preview of each window, with its app icon as a badge in the corner, instead of the app icon alone. Windows on a special workspace that is not shown (minimised ones, for example) and windows hidden behind a fullscreen window show their icon instead, as does a window in the moment between opening and its first frame. A window that Hyprland keeps out of screen sharing (the `no_screen_share` window rule, which Omarchy sets for Bitwarden and 1Password) is never captured: it shows a greyed-out placeholder with a closed eye, and its app icon in the corner. |
| `maxLivePreviews` | `24` | Show previews only while there are at most this many windows that can be previewed (0–256), counting every window on every workspace, whatever the switcher lists; above it, every card shows icons. |
| `previewMemoryLimit` | `512` | The most memory, in MB, that window captures may hold (16–16384). A captured window keeps two frame buffers of its full size: about 66 MB for a fullscreen 4K window, 17 MB for a fullscreen 1080p one. Only the windows on the cards in view are captured; while the switcher is closed, those on its first page of cards (`itemsPerRow` × `maxVisibleRows`), so that the next open starts with their last frame. Cards are served in order until the limit is reached. Every other capture is released: those windows show their icon, until their card scrolls into view or for as long as they do not fit in the limit. |
| `previewCardScale` | `1.5` | How much larger the cards are while they show previews (1–4; `1` keeps the icon-card size). The factor is reduced when `itemsPerRow` columns or `maxVisibleRows` rows of enlarged cards would not fit the screen. |

A summon payload can temporarily override any setting. For example:

```bash
omarchy-shell shell summon io.github.gabrielvincent.switcharoo \
  '{"itemsPerRow":3,"filterBy":[],"direction":"previous"}'
```

## Controls

| Keys | Action |
|---|---|
| `h` / Left / Shift+Tab | Previous cell |
| `l` / Right / Tab | Next cell |
| `j` / Down | Cell below |
| `k` / Up | Cell above |
| Enter / Space | Focus the selected client or workspace |
| `q` / Delete | Close the selected client, or every client in the selected workspace. If an app refuses to close (for example, it asks whether to save changes), it is left open, the switcher closes, and the app and its dialog are focused. |
| `m` | Minimize the selected client or workspace; in minimized view, restore the selected item without leaving the switcher. Clients go to `special:switcharoo_minimized`; workspaces are parked in dedicated Switcharoo special workspaces. |
| Shift + `m` | Toggle the minimized-only view. Enter / Space restores its selected client or workspace to its original workspace. |
| Escape | Cancel the switcher, or return from minimized view to the normal view. |
| Left click | Focus client |
| Middle click | Close client or workspace clients |

Minimized state is persisted in `$XDG_STATE_HOME/switcharoo-minimized.json` (normally `~/.local/state/switcharoo-minimized.json`). Entries for clients that no longer exist are automatically removed on the next Hyprland snapshot.

## Development

```bash
omarchy plugin validate .
QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -input tests
```

The plugin entry point is [`Switcher.qml`](Switcher.qml); pure configuration, filtering, MRU sorting, and grid-navigation logic lives in [`WindowModel.js`](WindowModel.js).

## License

MIT. [LICENSE](LICENSE).
