<div align="center">

<img src="assets/icon.png" width="128" height="128" alt="">

# Bungur

A small terminal for Mac and Linux, with a tab sidebar, splits and git worktrees.<br>
Written in [Blood](https://github.com/anomalyco/blood). The Mac app is 6.4 MB.

[Website](https://bungur.pages.dev) · [Install](#install) · [Configuration](docs/configuration.md) · [Development](docs/development.md)

[![Licence: MIT](https://img.shields.io/badge/licence-MIT-dc1f3a)](LICENSE)
![Mac and Linux](https://img.shields.io/badge/runs_on-Mac_%7C_Linux-1f1a1b)
[![Release build](https://github.com/adetxt/bungur/actions/workflows/release.yml/badge.svg)](https://github.com/adetxt/bungur/actions/workflows/release.yml)

<picture>
  <source media="(prefers-color-scheme: light)" srcset="site/shots/main-light-2480.webp">
  <img src="site/shots/main-dark-2480.webp" alt="Bungur with a tab group in the sidebar and two terminals side by side">
</picture>

</div>

> [!NOTE]
> Bungur is young: version 0.2.2, written in a language that is itself pre-alpha. The Linux version has been tested in
> containers, not yet on a daily desktop.

## Features

- Tabs in a sidebar, which you can drag, colour and put in groups that fold. Hide the sidebar and they move to the top.
- Splits that you can resize, zoom and even out with keys.
- Files that you drop on a terminal, such as images for Claude Code, arrive there as paths.
- A panel that creates, opens and removes git worktrees, and never force-removes one.
- The branch, its changed lines and its pull request in the title bar. Click the PR number to dock a sidebar on the right for that tab. Switching back restores its PR view and expanded file. Drag the sidebar’s left edge to resize it. Bungur remembers the width and keeps the terminal active. Review the description, line counts and up to 100 changed files. With GitHub CLI, you can also read comments, commits and checks. In Files changed, click a file to preview up to 200 lines of its patch. Open the full diff on GitHub for larger changes or unavailable previews.
- What is left of your Claude and Codex subscriptions, read with the logins those tools already keep. You can turn it off.
- 821 themes, a settings page, and a command palette with every action.
- Your Ghostty settings file is read as it is.
- On a Mac: a quick terminal that drops down over any app, AppleScript, Shortcuts and Finder services.
- An ASCII bus that drives under your tabs. You can turn that off too.

## Install

Download the file for your computer from the [latest release](https://github.com/adetxt/bungur/releases/latest):

| Your computer | File |
|---|---|
| Mac with an Apple chip, macOS 15 or later | `Bungur-VERSION-apple.dmg` |
| Mac with an Intel chip, macOS 15 or later | `Bungur-VERSION-intel.dmg` |
| Debian 13, Ubuntu 24.04 or later | `bungur_VERSION_amd64.deb` or `bungur_VERSION_arm64.deb` |
| Other Linux with glibc 2.38 or later | `Bungur-x86_64.AppImage` or `Bungur-aarch64.AppImage` |

The Mac app is not notarized by Apple yet, so macOS blocks it the first time. Try to open it once, then go to System Settings,
Privacy & Security, and choose Open Anyway.

### From source, on a Mac

You need an Apple chip, macOS 15, Clang 16 and [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28).

```sh
git clone https://github.com/adetxt/bungur
cd bungur
tools/bundle.sh
open build/Bungur.app
```

### From source, for Linux

Docker brings the tools. The packages appear in `dist/linux`.

```sh
git clone https://github.com/adetxt/bungur
cd bungur
docker build -t bungur-linux packaging/linux
docker run --rm -v "$PWD":/src -w /src bungur-linux tools/package-linux.sh --deb --appimage
```

## Use

| | Mac | Linux |
|---|---|---|
| Command palette | <kbd>⇧⌘P</kbd> | <kbd>Ctrl+Shift+P</kbd> |
| New tab | <kbd>⌘T</kbd> | <kbd>Ctrl+Shift+T</kbd> |
| Split right, split down | <kbd>⌘D</kbd>, <kbd>⇧⌘D</kbd> | <kbd>Ctrl+Shift+O</kbd>, <kbd>Ctrl+Shift+E</kbd> |
| Move between splits | <kbd>⌥⌘</kbd> and an arrow | <kbd>Ctrl+Alt</kbd> and an arrow |
| Zoom the split | <kbd>⇧⌘↩</kbd> | <kbd>Ctrl+Shift+Enter</kbd> |
| Find | <kbd>⌘F</kbd> | <kbd>Ctrl+Shift+F</kbd> |
| Settings | <kbd>⌘,</kbd> | <kbd>Ctrl+,</kbd> |

The palette shows the key of every other action.

## Configure

Settings are lines of `key = value`, in `~/Library/Application Support/com.adetxt.bungur/config` on a Mac and
`~/.local/share/com.adetxt.bungur/config` on Linux:

```
theme = light:Bungur Light,dark:Bungur Dark
font-size = 13
keybind = super+shift+x=new_split:right
keybind = global:ctrl+grave_accent=toggle_quick_terminal
```

[docs/configuration.md](docs/configuration.md) lists every setting, and how to script Bungur.

## Known limits

- The quick terminal is for the Mac only. In-app auto-updates work on macOS apps and Linux AppImages; `.deb` and source installs notify and link to the release page.
- On GNOME, windows use X11, because GNOME draws no title bar for Wayland apps like this one.
- On Wayland, keys cannot maximize or switch windows.

## Contribute

Bug reports and pull requests are welcome. Run `blood check && blood lint && blood test` before you send a change;
[docs/development.md](docs/development.md) explains the build and where things are.

## Licence and credits

Bungur is under the [MIT licence](LICENSE). It contains work by others:

- [Blood](https://github.com/anomalyco/blood)'s `vt` and `ui.terminal` packages, changed, in `vendor/` (MIT)
- colour themes from [iTerm2-Color-Schemes](https://github.com/mbadolato/iTerm2-Color-Schemes) ([MIT](assets/THEMES-LICENSE.txt))
- icons from JetBrains Mono Nerd Font ([OFL](assets/fonts/ICONS-LICENSE.txt))
- on the website, the fonts Departure Mono and Spline Sans Mono ([OFL](site/fonts))

It replaces [Angelly](https://github.com/adetxt/angelly), a terminal by the same author. Bungur contains no Ghostty code and is not affiliated with Blood, Ghostty, Anthropic or OpenAI.
