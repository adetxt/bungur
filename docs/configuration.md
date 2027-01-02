# Configuration

The common settings are also on the settings page: <kbd>⌘,</kbd> on a Mac, <kbd>Ctrl</kbd>+<kbd>,</kbd> on Linux.

## Settings file

Settings are lines of `key = value`. These files are read in order, and later ones win:

1. `~/.config/ghostty/config`
2. `~/Library/Application Support/com.adetxt.angelly/config`
3. `~/Library/Application Support/com.adetxt.bungur/config`

On Linux the last one is `~/.local/share/com.adetxt.bungur/config`. Only the last one is
ever written. `bungur --check-config` prints settings that could not be used, and `bungur --list-themes` prints the
theme names.

Supported keys:

`abnormal-command-exit-runtime`, `adjust-cell-height`, `adjust-cell-width`, `adjust-cursor-height`,
`adjust-cursor-thickness`, `adjust-font-baseline`, `adjust-overline-position`, `adjust-overline-thickness`,
`adjust-strikethrough-position`, `adjust-strikethrough-thickness`, `adjust-underline-position`,
`adjust-underline-thickness`, `auto-update`, `background`, `background-blur`, `background-blur-radius`,
`background-opacity`, `bell-audio-path`, `bell-audio-volume`, `bell-features`, `bold-color`,
`clipboard-paste-protection`, `clipboard-read`, `clipboard-trim-trailing-spaces`, `clipboard-write`, `command`,
`command-palette-entry`, `config-file`, `confirm-close-surface`, `copy-on-select`, `cursor-click-to-move`,
`cursor-opacity`, `cursor-style`, `cursor-style-blink`, `desktop-notifications`, `env`, `faint-opacity`,
`focus-follows-mouse`, `font-family`, `font-family-bold`, `font-family-bold-italic`, `font-family-italic`,
`font-feature`, `font-size`, `foreground`, `fullscreen`, `grapheme-width-method`, `initial-command`,
`initial-window`, `keybind`, `link`, `link-osc8`, `link-previews`, `link-url`, `macos-applescript`,
`macos-auto-secure-input`, `macos-dock-drop-behavior`, `macos-non-native-fullscreen`, `macos-option-as-alt`,
`macos-secure-input-indication`, `macos-shortcuts`, `macos-titlebar-style`, `maximize`, `minimum-contrast`,
`mouse-hide-while-typing`, `mouse-scroll-multiplier`, `mouse-shift-capture`, `notify-on-command-finish`,
`notify-on-command-finish-after`, `palette`, `quick-terminal-animation-duration`, `quick-terminal-autohide`,
`quick-terminal-position`, `quick-terminal-screen`, `quick-terminal-size`, `quick-terminal-space-behavior`,
`quit-after-last-window-closed`, `resize-overlay`, `resize-overlay-duration`, `resize-overlay-position`,
`right-click-action`, `scroll-to-bottom`, `scrollback-limit`, `scrollback-limit-bytes`,
`scrollback-limit-lines`, `selection-clear-on-copy`, `selection-clear-on-typing`, `selection-word-chars`,
`shell-integration`, `shell-integration-features`, `sidebar-animation`, `split-divider-color`, `split-preserve-zoom`,
`tab-inherit-working-directory`, `theme`, `title`, `unfocused-split-fill`, `unfocused-split-opacity`,
`wait-after-command`, `window-colorspace`, `window-decoration`, `window-height`, `window-inherit-font-size`,
`window-inherit-working-directory`, `window-new-tab-position`, `window-padding-balance`, `window-padding-x`,
`window-padding-y`, `window-save-state`, `window-step-resize`, `window-theme`, `window-width`,
`working-directory`.

`window-padding-x` and `window-padding-y` take one value, or two as in `4,8` for the two sides.

The bus under the tabs drives only in the window in use, and stands still with Reduce Motion or Low Power Mode on.
`sidebar-animation = false` removes it.

Icons that the chosen font lacks come from JetBrains Mono Nerd Font in `assets/fonts`, cut down to its icons with
`tools/icon-font.py`.

A terminal that drops down from the top of the screen, from any app:

```
keybind = global:ctrl+grave_accent=toggle_quick_terminal
```

## Keys

Press ⇧⌘P for every command and its key. The most used are:

| Key | Does |
|---|---|
| ⌘T, ⌘W, ⌘1 to ⌘9 | new tab, close, go to tab |
| ⌘D, ⇧⌘D, ⌘[ and ⌘] | split right, split down, move between splits |
| ⇧⌘↩ | zoom the split |
| ⌃⌘S | show or hide the sidebar; hidden, tabs move to the top |
| ⌘F, ⌘G | find, find next |
| ⇧⌘O | git worktrees: open, create, remove |
| ⇧⌘T | reopen the last closed window |
| ⌘, and ⇧⌘, | open the settings page, read the settings files again |

Right-click a tab, a group or a terminal for its menu. Drag tabs to reorder them or move them into a group.
Drop files on a terminal to type their paths there.
In Finder, a folder's Services menu has "New Bungur Tab Here" and "New Bungur Window Here".

On Linux the keys use Ctrl+Shift, as in ⌃⇧T for a new tab. The quick terminal is for macOS only. In-app update installation works on macOS apps and Linux AppImages; `.deb` and other Linux installs notify and link to the release page. Update options (`auto-update`: `off`, `check`, or `download`) live under Settings → General.
Keys that work in other apps (`global:`) need a desktop with the GlobalShortcuts portal, such as GNOME 48 or KDE Plasma.
On GNOME, Bungur's windows use X11 because GNOME draws no title bar for Wayland apps like it. Maximizing and switching
windows by key work on X11 only.

## Scripting

- AppleScript: `tell application "Bungur" to new tab`. The dictionary is `native/Bungur.sdef`.
- Shortcuts: the actions are listed under Bungur. `macos-shortcuts` sets whether they ask first.
- `bungur msg new_tab`, or `bungur msg '{"cmd":"split","terminal":"terminal-3","direction":"right"}'`: one JSON answer a
  line. It is always on in Linux; on macOS start Bungur with `BUNGUR_IPC=1`.

## Shells

bash, zsh, fish, nushell and elvish report their folder, prompts and commands to Bungur by themselves
(`shell-integration`). Elvish needs `use bungur` in its `rc.elv`. Other shells started by hand can load the files in
`$BUNGUR_SHELL_DIR`.
