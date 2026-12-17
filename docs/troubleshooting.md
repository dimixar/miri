# Troubleshooting

[Opening Miri](#opening-a-downloaded-build) · [Permissions](#permissions) · [Wake recovery](#miri-appears-paused-after-unlock-or-wake) · [Missing windows](#window-did-not-tile) · [Restored windows](#restoring-a-hidden-or-minimized-window) · [Debug logs](#debug-logs)

## Opening a downloaded build

Release builds are ad-hoc signed, not notarized by Apple. Drag **Miri.app**
into **Applications** before launching it. If macOS blocks an unverified
app, check that you downloaded it from [Miri's releases](https://github.com/dimixar/miri/releases).
Only if you trust that build, try **System Settings → Privacy & Security → Open
Anyway** after the blocked launch.

If the download is quarantined, the following alternative removes the quarantine
attribute from that installed copy of Miri only. Do not use it to bypass a
malware warning or open an unexpected download.

```bash
xattr -dr com.apple.quarantine /Applications/Miri.app
open /Applications/Miri.app
```

If a replacement build appears not to start, check the menu bar and quit any
previous instance, including one running from a terminal. Only one copy of Miri
can run per user.

## System And Build Requirements

miri requires macOS 26 or newer, including when animations are disabled. Source
builds require Xcode 26 or newer with a macOS SDK that includes
`SCScreenshotConfiguration` and `SCScreenshotManager.captureScreenshot`. If those
symbols are missing at compile time, check `xcodebuild -version` and
`xcrun --show-sdk-path` to confirm the selected toolchain.

## Permissions

miri needs Accessibility permission to focus, move, and resize app windows.
First-run onboarding requests it, checks its status automatically, and keeps
window management stopped until the final **Start using Miri** action. If access
is removed after onboarding, miri remains available in the menu bar but pauses
window management; use **Grant Accessibility Access…** and the follow-up restart
action.

The `event_tap` shortcut backend may also require Input Monitoring permission.
The temporary event tap that validates managed-window interaction after an
unlock, login, or wake may need the same permission even with the
`registered_hot_keys` backend. Configured Carbon hot keys remain an alternate
recovery path when a managed window is focused. Snapshot animation needs Screen
Recording permission because it captures window images. Onboarding explains
this use, persists its current step across the required restart, and continues
at the animation permission screen. **Settings → Animations** provides the same
request/restart controls later; animations fall back to immediate window
updates until access is ready.

If miri is run from Terminal, iTerm, kitty, or another shell app, macOS may grant
permissions to that terminal app rather than to a packaged `Miri.app`.

## Debug Logs

Enable **Settings → Advanced → Debug logging** or set `"debug_logging": true`
in the [active config](configuration.md#which-file-is-active). Reproduce the
issue, note the time and affected app, then disable logging. Miri replaces the
log once it grows past 8 MiB, so save the relevant lines promptly.

**Review logs before sharing.** They can contain app names and window titles,
including document names and browser tabs. Redact private information and share
only the lines around the incident.

The file is `$XDG_CONFIG_HOME/miri/debug.log` if that variable is set for Miri,
otherwise `~/.config/miri/debug.log`. `MIRI_CONFIG` does not move the log.
Set `log` once in your terminal for the commands below. If you launched Miri
from Finder, its environment may differ from your shell's; use Miri's path.

```bash
log="${XDG_CONFIG_HOME:-$HOME/.config}/miri/debug.log"
tail -n 300 "$log"
grep -E 'window discovered|reconciliation (deferred|admitted)|snapshot|layout request=' "$log"
```

## An Unresponsive App Does Not Move

Accessibility operations are synchronous calls into the application that owns
a window, but miri executes interactive AX IPC on independent per-process lanes
rather than on its event loop. Each call remains bounded to 250 ms, composite
reads have a whole-operation budget, and full-scan barriers have an outer
deadline. A timeout opens a shared adaptive circuit for that PID, so repeated key presses do not
accumulate more calls while healthy applications continue to move and focus.
Frame and focus requests are coalesced; after recovery, only the latest requested
state is retried. Lifecycle generations also discard reads made stale by a
concurrent hide, minimize, fullscreen, destruction, termination, or Space
change.

With debug logging enabled, check:

```bash
grep -E 'ax operation=.*disposition=' "$log"
```

A discovery timeout preserves known window state instead of treating the app's
temporarily unavailable `AXWindows` response as proof that its windows closed.
Bounded application reads yield after each window and rotate their cursor across
partial scans; a bounded settling period lets a large responsive app make
incremental discovery progress without retrying a permanently hung PID forever.
Input-triggered active rescans are debounced and run at background priority, so
they do not preempt focus/layout work.

## Miri Appears Paused After Unlock Or Wake

This can be expected briefly. miri deliberately remains paused after the
desktop session becomes available until input targets a relevant window, if
windows are already known. Click or scroll an on-screen managed window, type
while one is focused, or invoke a configured Miri Carbon hot key while a managed
window is focused. Input on the lock/login UI does not count.

If the runtime window model is empty, recovery starts automatically instead.
Floating, fullscreen, minimized, and Space-buffered windows count as known
state; saved layout metadata alone does not. See the
[session availability flow](architecture.md#session-availability-flow) for retry
and discovery-settling behavior.

`SessionController` owns the lock/sleep/console flags, recovery generation, and
recovery event tap. Those fields are main-actor isolated and externally
read-only; the coordinator pauses and resumes other components only after the
controller reports a typed state or recovery event. Recovery remains in a
separate coordinator phase until old AX lanes quiesce and one current full
reconciliation finishes, so queued commands cannot run against the pre-lock
model.

Check the recovery sequence:

```bash
grep -E 'session state|layout tracking|session recovery|malformed ax-windows' "$log"
```

Expected lines include:

- `layout tracking paused for unavailable session`
- `session AX operations quiesced generation=...`
- `layout tracking awaiting managed-window interaction`
- `session recovery requested reason=...`
- `layout tracking resumed reason=...`

If the first two appear but no recovery request follows a valid click, scroll,
or key press, verify Input Monitoring permission for the process actually
running miri. With `registered_hot_keys`, a configured Miri shortcut can test
the independent Carbon recovery path.

## Window Did Not Tile

Check for the app in the log:

```bash
grep -E 'App Name|bundle.id|AXCreated|window discovered|app launch settling' "$log"
```

Common causes:

- The app emitted a placeholder `AXCreated` before the real window was ready.
- The window is minimized, hidden, fullscreen, or has an unknown subrole.
- A rule matched the app or title with `behavior: "ignore"` or `"float"`.
- macOS has not granted Accessibility permission to the process running miri.
- The app does not expose a settable AX position or size.

Look for `raw ax window source=...` and compare `manageable`, `known`, role,
subrole, frame, minimized, and fullscreenOS fields.

For an application launched while miri is already running, the log should show
`app launch settling started`, followed by an initial reconciliation and
targeted scans once per second for 30 seconds. Scanning deliberately continues
after the first accepted window so secondary windows and late title, role, or
rule metadata changes are still discovered. `app launch settling finished
reason=deadline` confirms the bounded scan period ended normally.

If a previously accepted window disappears from only one launch-settling scan,
miri logs `preserving launch-settling window` and waits through a short grace
period before treating the absence as authoritative. This avoids layout churn
from one transiently incomplete Accessibility enumeration.

## Restoring a hidden or minimized window

**The window returned in a different position.** With [intelligent placement](configuration.md#window-placement),
Miri keeps the column's width but chooses its position from the windows fully
visible **when it returns**. A partially visible window from the same app does
not count. A row can rejoin a surviving stack. Restoring a window is different
from restoring a saved layout at startup.

**The app is active but the window is still offscreen, or the wrong window has
focus.** Select the intended window in the app's **Window** menu if available.
If it still does not appear, choose **Rescan Windows** in Miri's menu bar. Check
**Settings → Layout → New windows** and the app's **Window Rules** for a fixed
position, workspace, or an ignore rule. An existing `after_active` setting does
not change automatically on upgrade.

If this recurs, enable [debug logs](#debug-logs) and reproduce it once. Note
whether you restored from the Dock, switched apps, or unhid the whole app.

```bash
grep -E 'restore focus probe|full scan preserved strip|circuitOpen|retryAfter|focus adopted' "$log" | tail -n 60
```

- `restore focus probe` means Miri asked the frontmost app which window actually
  has focus. A successful read alone does not mean the window was adopted.
- `circuitOpen` or a positive `retryAfter` means Miri is limiting calls to an
  unresponsive app. `full scan preserved strip` means an unchanged scan left the
  layout alone while waiting for the frontmost app.
- `focus adopted` identifies the workspace and column selected when focus changed.
  A background scan finding a window is not a request to give it focus.

See [focus tracking](window-discovery-and-reconciliation.md#focus-tracking-fallback)
for the event sequence. You don't need to delete saved layouts to troubleshoot
an individual restore.

## Window Stayed In Layout After Closing

Useful log lines:

- `AXUIElementDestroyed`
- `NSWorkspaceDidTerminate`
- `removing missing window`
- `reconciliation deferred` / `reconciliation admitted`
- `layout request=... workspace=...`

Some apps do not emit useful destroy events for their real windows. miri uses
per-PID reconciliation and a CoreGraphics fallback to remove tracked windows
whose CG window ID no longer exists.

## Problematic App Accessibility Behavior

Some apps expose incomplete or contradictory Accessibility state. Notion is a
known example: it may miss close, minimize, hide, show, focused-window, or
main-window notifications, and it can report stale AX frames for multiple
distinct windows. Active rescans are enabled by default for configured bundles
such as `notion.id`; they rescan the app once per second and on user input while
one of its windows is tiled.

Telegram has also been observed returning an `AXApplication` element from an
`AXWindows` query during screen locking. miri now rejects that enumeration as
unreliable and preserves its existing window/layout state. The corresponding
log line is `ignoring malformed root-only ax-windows response`. A malformed
mixed response logs `accepted windows from malformed mixed ax-windows response`
and preserves known windows missing from that response.

Active rescans are only a recovery aid. They can remove stale windows sooner,
but they cannot make an app's Accessibility frame data correct. If a problematic
app still behaves unpredictably while tiled, especially during rapid focus
movement or multiple window changes, add a window rule with
`behavior: "ignore"` for that app.

## Window Content Does Not Reflow Until Focused

Miri controls the outer macOS window frame through Accessibility; it does not
control an application's internal rendering. Some browsers and embedded web
views defer responsive-layout or redraw work while they are in the background.
Their outer frame can already be correctly tiled while the old, wider content
layout remains clipped until the application receives focus. Miri intentionally
does not activate every resized background application merely to force a redraw,
because doing so would steal focus. If focusing the window immediately fixes
only its content while its outer frame was already correct, this is application
rendering behavior rather than failed window placement.

## Fullscreen Focus Or Vertical Navigation Is Unexpected

Check **Settings → Layout → Layout fullscreen → Fullscreen behavior**:

- **Per workspace** is the default. Horizontal keyboard focus is blocked while
  fullscreen is enabled, and vertical focus shortcuts use held workspace
  navigation even if the column has other windows.
- **Per window** allows horizontal focus changes and remembers fullscreen for
  each window. Focusing a normal window restores normal tiling; returning to a
  fullscreen window restores its fullscreen presentation. Dock and Command-based
  focus changes follow the same rule.

**Vertical navigation while fullscreen** appears only in per-window mode. Its
default, **Switch workspaces**, preserves the existing held navigation.
**Focus windows first** tries the row above or below before falling back to a
workspace hold. At the top/bottom edge or in a single-window column, a workspace
hold is expected; release and press again if the current keypress began inside
the stack. Resize and drag-layout controls remain disabled while fullscreen is
presented.

In per-window mode, a workspace's fullscreen indicator follows its focused
window. It remains on an inactive workspace if that window was fullscreen when
you left. A fullscreen designation on an unfocused peer does not show the
indicator. Layout fullscreen is temporary runtime state and resets when Miri
restarts. Native macOS fullscreen, reported as `fullscreenOS` in raw window
logs, is separate and can move the window into another macOS Space.

See [layout fullscreen settings](configuration.md#layout-fullscreen).

## Same-App Window Focus Does Not Move The Layout

miri normally adopts window focus from `AXFocusedWindowChanged` or
`AXMainWindowChanged`. Because some apps miss those notifications when switching
between their own windows, miri also probes the frontmost AX focused window after
mouse-button presses, Command+Backtick, and Command+Tab.

Enable debug logging and check for:

```bash
grep -E 'AXFocusedWindowChanged|AXMainWindowChanged|focused-window-probe|ax observer registration failed|focus adopted' "$log"
```

- `focus adopted reason=focused-window-probe:mouse-down` confirms mouse fallback.
- `focus adopted reason=focused-window-probe:command-window-switch` confirms a
  Command-based switch fallback.
- `reconciliation deferred ... source=accessibility reason=layout-active` means
  AX work, including a focused-window probe, arrived while layout was active.
  A later `reconciliation admitted ... reason=focused-window-probe:...` confirms
  that the queued probe was admitted after layout settled.
- `ax focus adoption ignored reason=non-frontmost` confirms that an app-local
  focus notification from a background application was intentionally rejected.
- `activation settle ignored reason=stale-app` confirms that another app became
  frontmost before a delayed activation callback ran.
- `ax observer registration failed` identifies an app for which notification
  registration itself failed.

A fresh read can admit a new or returning tile before the next full scan. An
ignored window or a stale read does not trigger adoption. Ordinary same-app
probes may avoid a redundant projection,
but `NSWorkspaceDidActivate` and its settle probe intentionally re-project an
already-active logical column so Cmd-Tab reveals a parked or stale projection.

## Quit Or Crash Restoration

Normal quit closes new AX admission, quiesces old PID lanes, and restores tiled
frames independently with a three-second global deadline. Useful log lines are:

```bash
grep -E 'termination restoration|termination preparation' "$log"
```

A successful normal restore removes the temporary exit snapshot and watcher. If
one PID fails or the deadline expires, miri leaves them available so the watcher
can retry after the parent exits. Abrupt termination uses the current versioned
snapshot directly. Cleanup preserves floating-window geometry and restores AX
frames only for tiled windows.

## High CPU Or Battery Usage

First check whether debug logging is enabled. Debug logging is intentionally
verbose and can create extra I/O.

Then check for repeated work:

```bash
grep -E 'source=scan|reconciliation (deferred|admitted)|layout request=|snapshot tick' "$log"
```

Things to look for:

- Frequent `source=scan` while idle.
- Repeated full rescans without app, Space, or config changes.
- Repeated `AXCreated` placeholder windows from one app.
- Menu bar redraws without status changes.
- Snapshot ticks continuing after `settled=true`.

Layout lines distinguish an animation-capable request from actual presentation:

```text
layout request=... workspace=... animationRequested=true animationStrategy=off animationActive=false
```

This is an immediate layout. `animationRequested` records the caller's intent;
`animationActive` records whether the request selects the snapshot path, not
whether capture has succeeded or the frame runner has started. Check
`snapshot captured` and `snapshot tick` for actual presentation progress.

`window_reconciliation_interval_ms` controls the long safety rescan interval.
The normal path should be event-driven and targeted per PID.

## Animation Looks Wrong

Useful log lines:

- `snapshot request`
- `snapshot start`
- `snapshot capture batch`
- `snapshot capture error`
- `snapshot missing image`
- `snapshot captured`
- `snapshot retarget`
- `snapshot target`
- `snapshot tick`
- `snapshot no-op`

Check:

- `animation_strategy` is `snapshot`.
- `snapshot_animation_speed` is within `1...100`.
- `animation_fps` is not too low.
- `animation_pixel_threshold` is not too high.
- Screen Recording permission is granted.

If motion starts late, check `durationMS` in `snapshot capture batch`. It measures
shareable-content lookup and screenshot capture, not animation duration or AX
parking. Capture runs asynchronously with at most three window requests in
flight. Commands received during capture or parking are coalesced; they do not
start additional overlapping layout batches. Increasing `animation_fps` does
not speed up screenshot acquisition.

`snapshot capture error` includes the failure reason. Check Screen Recording
access for the running app or terminal; permission and capture errors do not
mean a window closed. `snapshot missing image` instead means a window ID or a
matching ScreenCaptureKit window/owner entry is missing and queues targeted
reconciliation. An initial batch with no images falls back to final AX placement;
partial success animates only captured windows.

Window images are still snapshots, not live video: content can remain frozen
while layers move. Desktop-independent capture includes covered and offscreen
windows, but minimized or otherwise unavailable content may not provide a fresh
image. Miri's private parking behavior still needs validation when investigating
app-specific or OS-specific capture problems.

Large `dtRaw` values in `snapshot tick` indicate main-thread stalls. The runner
caps per-frame movement, but repeated stalls can still make animation feel less
smooth. See [Snapshot animation](snapshot-animation.md) for the full pipeline.

## Resetting State

Persistent state is stored under `$XDG_STATE_HOME/miri/` or
`~/.local/state/miri/` by default:

- `layout.json`
- `logical-spaces.json`

Set `state_path` to move `layout.json`; `logical-spaces.json` is stored next to
it.

When investigating a state bug, quit miri first, then move these files aside so
they can be restored later if needed.
