<div align="center">

<img src="assets/MiriIcon.png" alt="Miri app icon" width="112">

# Miri

**Keyboard-first scrolling window management for macOS**

[Watch the demo](https://dimixar.github.io/miri/assets/repo/demo.html) · [Install](#installation) · [Shortcuts](#essential-shortcuts) · [Documentation](docs/README.md)

</div>

Miri arranges windows in a horizontal strip. Open another window and the strip
extends instead of squeezing every window onto one screen. Move focus left or
right and the view scrolls with you.

![Two columns are visible: window A on the left and windows B and C stacked on the right. Focus right to reveal window D in the next column.](assets/repo/layout.svg)

## Features

- **Intelligent placement.** Open a second browser window and Miri puts it next
  to a fully visible browser window when possible. Windows you deliberately
  separated stay separate. Close a window and Miri tries to keep the others still.
- **Adjustable columns and stacks.** Cycle through widths, stack up to three
  windows in a column, and adjust their heights independently. Choose how much
  the view scrolls when focus changes.
- **Virtual workspaces.** Each remembers its focus and scroll position. Switch
  projects without creating a native macOS Space.
- **Floating and fullscreen.** Take one window out of the strip or fill the
  workspace. Fullscreen can follow the workspace or individual windows.
- **Layout recovery.** Miri can restore your layout across restarts and return
  tiled windows to their original frames on quit.
- **Optional animations.** Animate transitions with still images of your
  windows, or switch instantly without granting Screen Recording access.

## Installation

Miri requires **macOS 26 or newer**. It is designed and tested for a single
MacBook built-in display. External and multi-display setups are untested.

You can [build from source](#development) or download an Apple Silicon disk
image. Downloads are **ad-hoc signed, not notarized by Apple**.

1. Download a `.dmg` from [GitHub Releases](https://github.com/dimixar/miri/releases).
   Nightly builds are marked as prereleases.
2. Quit any running copy of Miri. Open the disk image and drag **Miri.app**
   into **Applications**.
3. Launch **Miri** from Applications. If macOS blocks the first launch, see
   [Opening a downloaded build](docs/troubleshooting.md#opening-a-downloaded-build).

### First launch

Grant **Accessibility** so Miri can focus, move, and resize windows. macOS may
also ask for **Input Monitoring** for shortcuts and wake recovery. **Screen
Recording** is only needed for snapshot animations. If macOS requires a restart,
setup resumes where you left off.

Choose your layout and select **Start using Miri** to begin tiling. To start
Miri automatically, enable **Settings → General → Startup → Launch at login**
in the packaged app.

## Getting started

Open two regular app windows, such as a browser and a text editor. Finder is
ignored by default. Hold **left Option** (`LAlt`) and press `H` or `L` to move
between columns. Add Control to cycle the focused column's width.

To put a reference window above or below your editor, enable two rows in
**Settings → Layout → Stacked columns**. Focus the window you want to move,
then press `LAlt+Shift+H` or `LAlt+Shift+L` toward the editor. New windows still
open in their own columns until you move them into a stack.

### Essential shortcuts

| Shortcut | Action |
| :-- | :-- |
| `LAlt+H` / `LAlt+L` | Focus the column to the left / right |
| `LAlt+J` / `LAlt+K` | Focus down / up; hold at the edge to switch workspaces |
| `LAlt+Shift+H` / `LAlt+Shift+L` | Move a window left / right, joining a stack if there is room |
| `LAlt+Ctrl+H` / `LAlt+Ctrl+L` | Cycle column width backward / forward |
| `LAlt+1` … `LAlt+9` | Focus an existing numbered workspace |
| `LAlt+0` | Return to the previous workspace |
| `LAlt+Shift+F` | Toggle layout fullscreen |
| `LAlt+Ctrl+F` | Toggle floating |

Switching workspaces with `J` or `K` takes a **750 ms hold** by default.
Release and press again to cross another boundary. Numbered shortcuts are immediate.
[All default shortcuts](docs/configuration.md#default-shortcuts)
can be changed or disabled in **Settings → Shortcuts**.

## Customization

<img src="assets/repo/menu-bar.png" alt="The menu bar expands the active workspace into app icons and shows a preview of the last-focused column on other workspaces." width="284">

Open **Settings…** from Miri's menu bar icon. A few useful starting points:

- **Layout → New windows** controls where new and returning windows appear.
  [Intelligent placement](docs/configuration.md#window-placement) uses what's
  visible now, not a minimized window's previous horizontal position.
- **Window Rules** lets you ignore an app, float a particular window, or send
  it to a specific workspace. See the [rule example](docs/configuration.md#window-rules).
- **Workspace Bar** controls the menu bar's icons, colors, and indicators.

Prefer JSON? Choose **Open Config** in the menu bar. Miri reloads valid changes
and keeps the last working settings if an edit fails. See the
[configuration reference](docs/configuration.md) and [default file](miri.config.json).

## Limitations and troubleshooting

- **Paused after unlocking or waking?** Click, scroll, or type in a managed
  window to [resume tracking](docs/troubleshooting.md#miri-appears-paused-after-unlock-or-wake).
- **Missing window?** Choose **Rescan Windows** from the menu bar. Check
  [tiling rules and permissions](docs/troubleshooting.md#window-did-not-tile) or
  [focus after restoring a window](docs/troubleshooting.md#restoring-a-hidden-or-minimized-window).
  Some apps expose incomplete Accessibility data.
- **Native Spaces** are inferred from visible windows. Two Spaces with identical
  window sets can be indistinguishable. Mission Control and native fullscreen
  transitions may need a rescan. Miri also uses some [private macOS APIs](docs/architecture.md#private-and-undocumented-api-scope)
  that can change between releases.

## Development

Use Xcode 26 or newer with the macOS 26 SDK or newer and Swift 6. Quit the
packaged app before running from source: only one instance runs per user.

```bash
git clone https://github.com/dimixar/miri.git
cd miri
swift run miri
```

Running from the repository uses its `miri.config.json` unless an existing
`MIRI_CONFIG` file takes precedence. macOS may grant permissions to the terminal
rather than to `Miri.app`. For an optimized binary, run `swift build -c release`
and launch `.build/release/miri`.

Run the tests and the Accessibility boundary check (requires `rg` from ripgrep):

```bash
swift test
scripts/check-ax-boundary.sh
```

To test the packaged app on Apple Silicon, run `scripts/package-app.sh` and
open `dist/Miri.app` or copy it to Applications. To build just the distribution
disk image, run `scripts/package-macos.sh --version 0.1.0`. This produces
`dist/Miri-0.1.0-arm64-darwin.dmg`.

## Documentation and acknowledgements

[User guides and developer references](docs/README.md) · [MIT license](LICENSE)

Inspired by [Niri](https://github.com/YaLTeR/niri) and the archived
[`maria-rcks/miri`](https://github.com/maria-rcks/miri). Miri is maintained
independently and is no longer a fork.
