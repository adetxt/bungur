# Development

Shells, terminal emulation and drawing come from the official Blood packages `pty`, `vt` and `ui.terminal`. The last two
are in `vendor/`, changed where Bungur needs them to act differently. Everything else is in `src/`, except for what only
the system's own languages can reach: `native/mac.m` (Objective-C: menus, services, AppleScript, secure input),
`native/Shortcuts.swift` (Shortcuts actions), `native/linux.c` (C: the desktop's file dialogs and system-wide keys, X11
windows) and `native/drops.c` (C: files dropped on a window in Linux).

## Check a change

```sh
blood check && blood lint && blood test
```

`blood guide` explains the language, and `AGENTS.md` holds the short version for coding agents.

## Build

Building needs a Mac with an Apple chip and macOS 15, [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28)
and Clang 16 or later. The Shortcuts actions also need Xcode; without it the app is built without them.

| Command | Makes |
|---|---|
| `tools/bundle.sh` | `build/Bungur.app`, for Macs with an Apple chip |
| `tools/bundle.sh --intel` | `build/intel/Bungur.app`, for Intel Macs |
| `tools/release.sh` | `dist/Bungur-VERSION-apple.dmg` and `-intel.dmg` from both apps; `--notarize` signs them with your Developer ID and has Apple check them |
| `tools/package-linux.sh --deb --appimage` | Linux packages in `dist/linux`, run on Linux or with `packaging/linux/Dockerfile` |

## Look at it without a window

```sh
build/bungur --shot /tmp/a.png --act new_split:right --act @key:super+shift+p --keys split
```

`--act` takes an action name, `@key:CHORD`, `@click:x,y`, `@double:x,y`, `@right:x,y`, `@drag:x,y,x,y`, `@drop:x,y,PATH`, `@mods:1` for a held
Command key or `@wait:MS`. `--offline` keeps any run from using the network.

## Release

1. Set `version` in `package.blood` and push the change.
2. Push a tag with the same number: `git tag v0.1.0 && git push origin v0.1.0`.

`.github/workflows/release.yml` tests, builds both Mac apps and the Linux packages for ARM and Intel/AMD, and puts them on
the GitHub release. To build without releasing, press "Run workflow" on the Actions page; the files are attached to the run.

The Mac apps are signed and notarized when the repository has the five secrets that the workflow lists. Notarized releases
also get `bungur.rb`, the file for a Homebrew tap. Without the secrets, the release notes tell people how to open the app.

Installed Mac apps and Linux AppImages update themselves from the latest release. They look for `-apple.dmg`,
`-intel.dmg`, `-x86_64.AppImage`, or `-aarch64.AppImage`, plus `SHA256SUMS.txt` and `SHA256SUMS.txt.sig`, so those
names must stay (the individual DMG `.sha256` files also stay for v0.1.0 clients).

To sign releases, set the repository secret `BUNGUR_RELEASE_SIGNING_KEY` to the standard base64 encoding of the raw
32-byte Ed25519 signing seed. The `publish` job runs `tools/sign-sums.py` to produce `SHA256SUMS.txt.sig`, which
Bungur verifies against the embedded public key in `src/update.blood`. If a release has no valid `.sig`, Bungur
refuses to auto-install and falls back to notify-and-link.

## Website

`site/` is plain HTML, CSS and JavaScript, without a build step, published on Cloudflare Pages at https://bungur.pages.dev. Its bus is `src/street.blood` in JavaScript.

`.github/workflows/deploy-site.yml` publishes it automatically when a push to `main` changes `site/` or the workflow itself. You can also run "Deploy website" by hand on the Actions page, choosing the `main` branch.

It needs two secrets in the repository's Settings, under Secrets and variables, Actions:

- `CLOUDFLARE_API_TOKEN`: in Cloudflare, open My Profile, API Tokens, and create a custom token with the **Account > Cloudflare Pages > Edit** permission for the account that hosts the website.
- `CLOUDFLARE_ACCOUNT_ID`: copy the account ID from the Cloudflare dashboard, for example from the Workers & Pages overview page.

If you set up the website again, add the secrets and then run the workflow by hand for the first deploy. If either secret is missing, the workflow stops and names it.

To publish it yourself instead, for example when the workflow can't run, use:

```sh
npx wrangler pages deploy site --project-name=bungur --branch=main
```

## Source map

| File | Holds |
|---|---|
| `main.blood` | command line, start, picture mode |
| `events.blood` | keys, pointer, shell output, the main loop |
| `app.blood`, `carry.blood` | windows and shells; what each action does |
| `menus.blood`, `commands.blood` | the menu bar and right-click menus, the command palette |
| `draw.blood`, `window.blood` | what a window shows, and its state |
| `model.blood`, `splits.blood` | tabs, groups and split layout |
| `config.blood`, `actions.blood`, `setup.blood` | settings, key bindings, paths and shell start-up |
| `street.blood` | the bus in the sidebar |
| `chrome.blood`, `pages.blood`, `panels.blood`, `term.blood` | title bar and sidebar, settings page, panels, menus of a terminal |
| `pane.blood` | words, links, colours and command times inside a terminal |
| `quota.blood`, `pulls.blood`, `status.blood`, `update.blood` | usage meters, pull requests, git status, updates |
| `work.blood`, `tools.blood`, `shared.blood` | background jobs, running tools, what every window shares |
| `reach.blood`, `socket.blood`, `mac.blood` | scripting, the control socket, macOS features |
| `freedesktop.blood` | the same on Linux |
| `typing.blood`, `faces.blood`, `launch.blood` | keys as programs expect them, fonts for other characters, how shells start |
| `trees.blood` | the worktree panel |
| `store.blood`, `git.blood`, `conns.blood`, `line.blood` | saved windows, git, shell processes, text fields |
