# Miri documentation

New to Miri? [Install the app](../README.md#installation) and [try the essential shortcuts](../README.md#getting-started).

## User guides

| I want to… | Start here |
| :-- | :-- |
| Find the file Miri is using | [Configuration paths](configuration.md#which-file-is-active) · [Example config](configuration.md#example) · [All defaults](../miri.config.json) |
| Change where windows appear | [Window placement](configuration.md#window-placement) · [App and title rules](configuration.md#window-rules) |
| Adjust widths, stacking, and centering | [Layout settings](configuration.md#layout) · [Moving between rows and workspaces](configuration.md#moving-between-rows-and-workspaces) |
| Change a key combination | [Default shortcuts](configuration.md#default-shortcuts) · [Shortcut backends](configuration.md#shortcut-backends) |
| Work outside the normal strip | [Layout fullscreen](configuration.md#layout-fullscreen) · [Floating windows](configuration.md#floating-windows) |
| Customize appearance | [Animations](configuration.md#animation) · [Menu bar](configuration.md#menu-bar) |
| Keep my layout across restarts | [Recovery and persistence](configuration.md#recovery-and-persistence) |

## Troubleshooting

- [Opening a downloaded build](troubleshooting.md#opening-a-downloaded-build) and [granting permissions](troubleshooting.md#permissions)
- [A window did not tile](troubleshooting.md#window-did-not-tile) or [returned in an unexpected position](troubleshooting.md#restoring-a-hidden-or-minimized-window)
- [Miri appears paused after unlock or wake](troubleshooting.md#miri-appears-paused-after-unlock-or-wake)
- [Collecting debug logs safely](troubleshooting.md#debug-logs) · [All troubleshooting topics](troubleshooting.md)

## Developer references

- [Build, test, and package Miri](../README.md#development)
- [Architecture](architecture.md): component ownership, event flow, [strip placement and focus](architecture.md#strip-placement-and-focus), session recovery, and macOS API use.
- [Window discovery and reconciliation](window-discovery-and-reconciliation.md): startup, app events, [manual placement checks](window-discovery-and-reconciliation.md#manual-macos-checks), and debug signals.
- [Snapshot animation](snapshot-animation.md): capture, presentation, retargeting, and failure handling.

## Historical notes and research

These documents record earlier investigations, proposals, and branch snapshots.
Use the guides above for current behavior and defaults.

- [macOS window management investigation](macos-window-management-investigation.md)
- [Niri behavior notes](niri-mvp-behavior-notes.md)
- [Pre-login startup window discovery feasibility](pre-login-startup-window-discovery-feasibility.md)
- [Feature branch change log](feature-local-branch-changes.md)
- [Animation revamp branch changes](animation-revamp-branch-changes.md) and [pull request draft](pull-request-draft.md)
- [Intelligent width resize report](intelligent-width-resize-report.md)
- [Refactoring summary](miri-refactoring-summary.md)
