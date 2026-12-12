# Omarchy Clipboard

![Omarchy Clipboard](preview.png)

A local clipboard-history overlay for [Omarchy](https://omarchy.org/). It is
opened with `Super+V` and lets you search, pin, copy, paste, or remove recent
clipboard entries.

## Requirements

- Omarchy 4.5 / 4.6+ with Quickshell plugin support
- Standard Omarchy clipboard tools (`wl-clipboard`, Python 3, Perl, and coreutils)

## Install

```bash
omarchy plugin add https://github.com/htrnguyen-labs/omarchy-clipboard.git --enable --yes
```

Add this to `~/.config/hypr/bindings.lua`:

```lua
hl.unbind("SUPER + V")
o.bind("SUPER + V", "Clipboard manager", "omarchy-shell shell toggle nguyenn.clipboard")
o.bind("SUPER + SHIFT + V", "Clipboard manager", "omarchy-shell shell toggle nguyenn.clipboard")
```

Hyprland reloads the configuration when the file is saved. If the plugin does
not appear immediately, run:

```bash
omarchy-shell shell rescanPlugins
```

## Usage

After installing the plugin and adding the bindings above, it watches the
clipboard while the Omarchy shell is running; the overlay does not need to stay
open. Copy text as usual, press `Super+V`, type a search, select a result, and
press `Enter` to paste it.

| Action | How |
| --- | --- |
| Open or close history | `Super+V` or `Super+Shift+V` |
| Search | Type while the overlay is open |
| Select a result | `Up` / `Down`; `Page Up` / `Page Down` move by six; `Home` / `End` jump to an end |
| Paste selected result | `Enter` after selecting a result, left-click it, or right-click and choose Paste |
| Copy selected result without pasting | `Shift+Enter` or right-click and choose Copy |
| Open selected file entry | `Alt+Enter` or right-click and choose Open file |
| Pin or unpin selected result | `Ctrl+P`, or right-click and choose Pin/Unpin |
| Reorder pinned results | Right-click a pinned result and choose Move up/Move down |
| Remove selected result | `Delete`, hover/select and click Delete, or right-click and choose Delete |
| Clear unpinned history | `Shift+Delete`, then confirm |
| Hide or show the preview pane | `Tab`, or click the preview control |
| Reveal recognized sensitive text | Select it and choose Reveal in the preview |
| Clear search, then close | `Escape` clears a non-empty search; press again to close |

The overlay scales to the screen and stacks the list and preview on narrow or
short displays. It closes after 30 seconds without keyboard or pointer activity;
clicking outside or pressing `Escape` also closes it.
The preview uses about 40% of the wide layout; press `Tab` or use the preview
control to hide it for a compact list-only view.
Row numbers are visual order labels and restart at 1 under each section. Type to
filter results, then press `Enter` to paste the selected item.
Section counts show matching entries; compact type labels distinguish text,
URLs, code, files, images, and masked sensitive text.
Colors follow the active Omarchy theme; hover and keyboard selection switch
highlight immediately so rapid movement does not leave a fading row behind.

### Common workflows

- **Reuse a snippet:** copy it, open the overlay, search/select it, then press
  `Ctrl+P`. Pinned entries stay in the Pinned section and are saved separately
  from recent history.
- **Open a copied file:** copy file(s) in the file manager, select the file
  entry, then press `Alt+Enter`. `Shift+Enter` copies the entry instead.
- **Remove old items safely:** `Delete` removes the selected item. `Shift+Delete`
  asks for confirmation and clears only unpinned history; pinned entries remain.
- **Use images:** live clipboard watching captures PNG. The capture helper also
  recognizes PNG, JPEG, WebP, GIF, BMP, and TIFF when it takes a clipboard
  snapshot.
- **Keep history bounded:** unpinned entries expire after 30 days. Pinned entries
  do not expire. Entries created before expiry timestamps were introduced get
  30 days starting from their first load after this update.

## Features

- Search clipboard history
- Pin entries, separate them from history, and reorder them from the context menu
- Paste, copy, open, or remove an entry
- Store text and image clipboard entries
- Ignore clipboard data marked sensitive by the source application

## Data and privacy

History and pinned entries stay on the local machine. By default, files are
stored under `~/.local/state/omarchy`; if `XDG_STATE_HOME` is set, that path is
used instead:

```text
${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/clipboard-history.json
${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/clipboard-pinned.json
${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/clipboard-images/
```

The plugin does not send clipboard data over the network. Clearing history
removes unpinned entries and keeps pinned entries. Pins are also saved in a
separate file so they can be recovered if the history file is replaced.

The picker keeps up to 300 entries and caps its serialized history at 60 KiB
of characters. Unpinned entries expire after 30 days; pinned entries are kept
until explicitly unpinned or deleted. Each state file is limited to 256 KiB;
clipboard text is capped at 64 KiB, each image at 2 MiB, and the image store at
32 MiB. The plugin skips clipboard data marked sensitive by the source
application. State files use private permissions and atomic writes; unsafe
writable directories are rejected. Orphaned images are removed after history
updates. The picker also masks common API-key, token, and password patterns.
Reveal only changes what is shown; copy and paste still use the original text.
Pattern matching is best-effort and cannot identify every secret format.

## Update

```bash
omarchy plugin update nguyenn.clipboard --yes
```

## Removal

```bash
omarchy plugin remove nguyenn.clipboard --yes
```

Remove the two `Super+V` bindings added during installation. To restore the
built-in clipboard plugin, run:

```bash
omarchy plugin enable omarchy.clipboard
```

## Development

Validate the plugin after making a change:

```bash
make check

# Or run the individual checks:
omarchy plugin validate ~/.config/omarchy/plugins/nguyenn.clipboard
./test_state.py
node test_stream_guard.js
node test_history.js
```

`make check` requires Python 3, Node.js, TypeScript (`tsc`), Pyright, Ruff,
ShellCheck, `qmllint`, and Omarchy's plugin validator.

## License

MIT. The plugin includes Omarchy-derived code; see [LICENSE](LICENSE).
