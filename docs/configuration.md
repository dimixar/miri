# Configuration

Choose **Settings…** in the menu bar to edit preferences, or **Open Config**
to edit JSON. For a starting point, see the [example](#example) or the
[complete defaults](../miri.config.json).

[Layout](#layout) · [Window placement](#window-placement) · [Animation](#animation) · [Default shortcuts](#default-shortcuts) · [Window rules](#window-rules) · [Recovery](#recovery-and-persistence) · [Menu bar](#menu-bar)

## Which file is active?

At startup Miri uses the first existing file in this order:

1. The file named by `MIRI_CONFIG`, if set.
2. `miri.config.json` in the current working directory. Running `swift run miri`
   from the repository normally selects the checked-in file.
3. `$XDG_CONFIG_HOME/miri/config.json` **if `XDG_CONFIG_HOME` is set**,
   otherwise `~/.config/miri/config.json`. These are alternatives, not two checks.

If no file exists, Miri uses built-in defaults. With no selected file, Settings
saves to `~/.config/miri/config.json`. To use a custom path, create the file
there before launching Miri and make sure the app sees the environment variable.

A malformed file stops the search. Miri reports the error and uses built-in
defaults at startup or keeps the last working settings during a reload. Fix the
selected file and save it again; valid edits reload automatically. Unknown keys
at the root or inside `rules` are rejected. The legacy `center_focused_column`
key is accepted only for [focus alignment migration](#layout).

**Launch at login** is a native macOS preference, not a JSON config key.
Manage it under Settings → General → Startup in the packaged `Miri.app` after
onboarding. Changes apply immediately; Revert/Cancel affect only the config draft.
Miri reads the current login-item status from macOS rather than re-registering
at startup, so disabling it in System Settings stays respected.

## Example

A complete file requires `default_width_ratio` and `rules`. Other settings can
be omitted. The `rules` array replaces the built-in list: use `[]` for no rules,
or keep the Finder rule below to leave Finder unmanaged.

This setup gives each column half the screen, allows two rows per column and
keeps intelligent placement enabled. It does not stack new windows automatically.

```json
{
  "default_width_ratio": 0.5,
  "rows_per_column": 2,
  "new_window_position": "intelligent",
  "rules": [
    { "bundle_id": "com.apple.finder", "behavior": "ignore" }
  ]
}
```

## Layout

- `default_width_ratio`: default column width as a fraction of the viewport,
  clamped to `0.2...2.0`. The built-in default is `0.67`.
- `preset_width_ratios`: ratios used by width cycling commands.
- `rows_per_column`: maximum rows per column, `1...3`, default `1`. A single
  window fills the height; new windows always create a separate column. Lowering
  capacity splits excess rows into adjacent columns and preserves focus.
- `height_preset_ratios`: sorted, unique fractions between `0` and `1`, default
  `[0.25, 1/3, 0.5, 2/3, 0.75]`. Height cycling stops at the end rather than
  wrapping; siblings redistribute proportionally. Stable WindowServer readback
  learns app-imposed minimum heights. If minimum heights cannot fit, excess rows
  become separate columns instead of overlapping. Minimums are learned per run.
- `workspace_boundary_hold_ms`: duration for relative workspace navigation and
  row-edge transfers, clamped to `10...2000`, default `750`. Settings → Layout
  exposes it in `10` ms steps alongside stacking capacity and height presets.
- `focus_alignment`: `default`, `centered`, or `centered_smart`. Default moves
  only enough to fully reveal the focused window. Centered always centers it.
  Centered smart always centers a workspace's only tiled window. With multiple
  windows, changing focus to a fully visible window preserves the current view,
  even when a smaller neighbor is offscreen. Visibility is checked before
  applying smart alignment. For a partially visible or offscreen target, it
  minimally reveals a focused window below half width. At half width or wider,
  it fits the smallest eligible immediate neighbor alongside the focus,
  or centers the focus if neither neighbor fits. Equal-width neighbors favor the
  existing view, then the least scrolling, then the left neighbor. An already
  visible selected pair stays stationary; otherwise the focus stays as close to
  center as the pair allows. Width changes reevaluate smart alignment.
  Widths are measured within the usable viewport;
  fitting does not resize or reorder windows. Legacy `left` and `smart` values are
  migrated to `default`; legacy `center` is migrated to `centered`. The obsolete
  `center_focused_column` key is removed during migration. Loading a legacy
  value atomically rewrites the active config with its normalized replacement.
  Strict centering can leave empty space at the display edge when the first or
  last column is narrower than the viewport.
- `new_window_position`: controls [window placement](#window-placement) for new
  and returning columns. Defaults to `intelligent`.
- `drag_scroll_speed_percent`: speed of edge scrolling while dragging a tiled
  window, clamped to `25...500`. Defaults to `100` (120–720 points per second,
  increasing as the pointer approaches the edge). `50` halves the speed; `200`
  doubles it. Settings → Layout → Window dragging exposes the same control.
  Apply or Save takes effect without restarting; the edge zone and dwell delay
  remain unchanged.
- `manual_floating_outline_enabled`: show a click-through Liquid Glass rim
  tinted with the adaptive system accent around manually floated windows.
  Defaults to `true`; Settings → Layout → Floating windows can disable it.
  Applying the setting hides or restores existing outlines without restarting
  or changing floating state. Rule-floated and ignored windows are never outlined.
- `manual_floating_outline_thickness`: outline thickness in logical points,
  clamped to `1...10`, default `2`. Settings → Layout → Floating windows exposes
  the same range in 1pt increments; Apply or Save updates existing outlines.
  Corner radii follow each window's macOS 26+ WindowServer metadata, including
  square corners, without screen capture. Radii refresh on resize and once per
  second while visible. Unavailable or asymmetric metadata uses a 10pt radius
  fallback; custom-drawn silhouettes are not inferred from screenshots.
- `minimum_workspace_count`: number of empty-or-occupied numbered workspaces
  Miri always keeps available, clamped to `1...9`. Moving a column or applying
  a window rule to a higher workspace creates every numbered slot through that
  destination. Empty interior slots are retained so occupied workspaces never
  change numbers; unused trailing dynamic workspaces may be removed.
- `workspace_auto_back_and_forth`: when true, focusing the active workspace
  jumps back to the previous workspace. It defaults to `false`; the dedicated
  `focus_previous_workspace` command provides explicit back-and-forth behavior.
- `inner_gap` / `outer_gap`: layout gaps in physical pixels. `inner_gap`
  applies between adjacent columns and stacked rows; `outer_gap` independently
  insets the usable display viewport. Values are converted using the display's backing
  scale and final frame edges are aligned to physical pixels.
- `parked_sliver_width`: number of pixels left visible in each axis when real
  windows are parked beyond the lower-left or lower-right display corner
  during snapshot animation or hidden-workspace staging. At `0`, Miri moves
  the window without resizing it and checks WindowServer readback. It parks
  against a physical side edge with a one-point anchor so macOS is less likely
  to push the window back on screen. Nonzero values use the configured corner
  overlap, accounting for WindowServer shadows.
- `layout_fullscreen_mode`: `per_workspace` (default) or `per_window`.
- `fullscreen_vertical_navigation`: `switch_workspaces` (default) or
  `focus_windows_first`. Applies only to per-window layout fullscreen.
- `width_resize_mode` (**Settings → Layout → Resize behavior**) is separate from
  window placement. `default` (Standard) uses normal focus alignment after a
  width change. `intelligent` grows the focused column toward the side with more
  room and keeps that direction for repeated increases. When shrinking from full
  width, the first and last columns keep their outer edge; middle columns follow
  the last horizontal direction. Miri adjusts the view to keep the result visible
  when it fits. This applies to single-column presets and nudges, not batch resizing.

### Window placement

Choose **Settings → Layout → New windows**, or set `new_window_position`:

| Value | Where the new column goes |
| :-- | :-- |
| `intelligent` (default) | Next to a fully visible window from the same app, otherwise beside the focused column |
| `before_active` | Immediately to the left of the active column |
| `after_active` | Immediately to the right of the active column |
| `end` | After the last column, even if it is offscreen |

Intelligent placement prefers the focused matching window, then the most
recently focused fully visible match. It avoids splitting adjacent groups when
possible and never rearranges existing windows to group an app. If neither a
match nor the focused column is fully visible, insertion falls back to
`after_active`. [Window rules](#window-rules) can override this choice. An
existing explicit setting stays in effect when you upgrade.

For example, with **Browser · Editor · Chat** fully visible and Editor focused,
opening another browser window gives **Browser · Browser · Editor · Chat** in
strip order. The screen may scroll to show the new window. If the first browser
were offscreen, it would not draw the new one away from Editor.

Closing a column leaves the remaining windows in place where possible. A gap at
an edge fills from that side first. Restoring a minimized or hidden column keeps
its width but uses the **current** view rather than its old horizontal position.
A returning row can rejoin its original stack if there is room. For details see
[intelligent strip placement](window-discovery-and-reconciliation.md#intelligent-strip-placement).

## Animation

Snapshot mode uses asynchronous ScreenCaptureKit screenshots and requires Screen
Recording permission. Without access, the effective strategy is `off`. The
application requires macOS 26 or newer even when animations are disabled; there
is no older-OS capture fallback. No new configuration keys are needed for the
ScreenCaptureKit backend. See [Snapshot animation](snapshot-animation.md).

- `animation_strategy`: `snapshot` or `off`. `off` applies the final layout
  without animation under the normal layout lock, waiting for an existing
  snapshot session to finish if necessary. Nonzero animation-duration settings
  do not override it.
- `snapshot_animation_speed`: `1` to `100`; drives snapshot movement speed.
- `animation_fps`: manual snapshot runner frame rate, clamped to `1...120`.
  This controls layer movement, not screenshot capture frequency.
- `animation_pixel_threshold`: distance under which a snapshot layer snaps to
  its target.
- `animation_duration_ms`, `keyboard_animation_ms`,
  `move_column_animation_ms`, `width_animation_ms`, and `animation_curve` are
  accepted only for compatibility with older config files and are ignored.

## Shortcuts

### Default shortcuts

`LAlt` means **left Option** with the default shortcut backend. Edit these
bindings under **Settings → Shortcuts**. The [default JSON](../miri.config.json)
lists the corresponding action names.

| Shortcut | Action |
| :-- | :-- |
| `LAlt+1` … `LAlt+9` | Focus an existing numbered workspace |
| `LAlt+0` | Return to the previous workspace |
| `LAlt+H` / `LAlt+L` | Focus the column to the left / right |
| `LAlt+J` / `LAlt+K` | Focus down / up; hold at the edge to switch workspaces |
| `LAlt+[` / `LAlt+]` or `LAlt+Home` / `LAlt+End` | Focus the first / last column |
| `LAlt+Shift+1` … `LAlt+Shift+9` | Move the whole column to a numbered workspace |
| `LAlt+Shift+H` / `LAlt+Shift+L` | Move the focused window left / right into an adjacent or new column |
| `LAlt+Shift+J` / `LAlt+Shift+K` | Move a row down / up; hold at the edge to transfer that window to another workspace |
| `LAlt+Shift+[` / `LAlt+Shift+]` or `LAlt+Shift+Home` / `LAlt+Shift+End` | Move the column to the first / last position |
| `LAlt+Shift+F` | Toggle [layout fullscreen](#layout-fullscreen) |
| `LAlt+Ctrl+F` | Toggle [floating](#floating-windows) |
| `LAlt+Ctrl+J` / `LAlt+Ctrl+K` | Select a smaller / larger row height preset without wrapping |
| `LAlt+Ctrl+H` / `LAlt+Ctrl+L` | Cycle the focused column's width preset backward / forward |
| `LAlt+Ctrl+-` / `LAlt+Ctrl+=` | Nudge the focused column narrower / wider |
| `LAlt+Ctrl+Shift+H` / `LAlt+Ctrl+Shift+L` | Cycle width presets for all tiled columns backward / forward |
| `LAlt+Ctrl+Shift+-` / `LAlt+Ctrl+Shift+=` | Nudge all tiled columns narrower / wider |

### Shortcut backends

`keyboard_shortcut_backend` controls how global shortcuts are captured:

- `event_tap`: full compatibility. miri uses a CG event tap, supports
  side-specific `lalt`/`ralt`, supports excluded shortcuts, and can consume
  matching keys. The tap receives every `keyDown`, so this route has more
  per-keystroke wakeups.
- `registered_hot_keys`: lower typing overhead. miri registers configured
  shortcuts with macOS using Carbon `RegisterEventHotKey`, so it wakes only for
  those shortcuts. This route cannot distinguish left vs right Option/Alt,
  treats `lalt` and `ralt` as generic `alt`, and does not support `fn`/Globe
  bindings.

After lock, login-session changes, or sleep, miri temporarily uses a listen-only
CG event tap to detect a qualifying interaction with a managed window even when
`registered_hot_keys` is selected. Input Monitoring permission may be required
for pointer/key recovery through that tap. A configured Carbon hot key can also
release recovery without relying on the temporary tap, provided a relevant
managed window is focused.

`keybindings` is merged with built-in defaults by action name. Set an action to
`[]` to disable it. `excluded_keybindings` always wins when using `event_tap`.

### Moving between rows and workspaces

`row_down` / `row_up` default to `lalt+j` / `lalt+k`: focus the next/previous
row, or hold at the bottom/top boundary to switch workspace. Repeats that started
within a stack cannot arm a boundary crossing; release and press again at the edge.
Horizontal column focus chooses the row with the closest vertical center, using
the actual row heights. Exact ties keep the destination's remembered row.
In per-workspace fullscreen, these shortcuts always use held next/previous
workspace navigation, regardless of the hidden row position. Per-window fullscreen
uses the same default, with an option to focus available rows first. Fullscreen
workspace crossings preserve the destination's remembered focus; see
[layout fullscreen](#layout-fullscreen).
`move_window_down` / `move_window_up` use Shift with those keys: reorder the
focused row, or hold at the boundary to move only that window to a new column in
the next/previous workspace. Moving down beyond the last workspace creates the
next workspace only after the hold commits. Numbered workspace commands remain immediate.

`move_window_left` / `move_window_right` default to `lalt+shift+h` /
`lalt+shift+l`. They join an adjacent column if it has capacity. Otherwise they
create a standalone column beyond it. At the strip edge, a stacked window
detaches; an already standalone edge window stays put. Joining adopts the
destination width, and detaching restores the window's standalone preference.
`cycle_height_preset_backward` / `cycle_height_preset_forward` default to
`lalt+ctrl+j` / `lalt+ctrl+k`.

Relative workspace commands show a readable glass/accent pill at the relevant
screen edge. It grows into a fixed outline during the hold. Cancellation shrinks
it for 150ms, then fades for 150ms; completion keeps the final size while fading
for 200ms. Each press commits at most one transition. Key/modifier release,
conflicting input, focus/context changes, session suspension, and input
reconfiguration cancel pending holds without moving windows.

Legacy `workspace_down` / `workspace_up` still switch whole workspaces, and
`move_column_down` / `move_column_up` still transfer whole columns, now with
the relative-workspace hold safeguard. Explicit old bindings suppress conflicting
inherited row/window defaults. To adopt the new workflow, clear the old binding
and assign it to the corresponding row/window action in Settings → Shortcuts.

### Layout fullscreen

`toggle_workspace_fullscreen` defaults to `lalt+shift+f` and is editable under
Settings → Shortcuts → Layout fullscreen. Settings → Layout → Layout fullscreen
selects the behavior. Both modes fill the usable workspace viewport with the
focused tiled window while preserving normal widths, row heights and placement.
They are separate from native macOS fullscreen and do not create a macOS Space.
Layout fullscreen state is not saved across restarts. Existing configurations
keep per-workspace behavior. The action name remains `toggle_workspace_fullscreen`
for both modes, so changing behavior does not require rebinding the shortcut.

- **Per workspace** (`per_workspace`, default): the override belongs to the
  workspace. Column focus navigation, resizing and drag-layout gestures are
  disabled while enabled. External focus changes apply the override to the newly
  focused tiled window. Vertical focus shortcuts use held workspace navigation,
  preserving each workspace's remembered focus. Unmanaged focus suspends the
  override until a tiled window regains focus.
- **Per window** (`per_window`): the override is remembered separately for each
  live window until toggled off. Horizontal keyboard navigation, Cmd-Tab,
  Cmd-grave and Dock/window activation can focus another window. A normal window
  restores normal tiling; returning to a fullscreen window restores its fullscreen
  presentation. Floating or unmanaged focus leaves the last focused tiled
  window's fullscreen presentation unchanged. Resizing and drag-layout
  gestures remain disabled while a fullscreen window is presented.

In per-window mode, an additional **Vertical navigation while fullscreen**
dropdown appears. Its selection is retained when you switch back to per-workspace
mode, where the dropdown is hidden:

- **Switch workspaces** (`switch_workspaces`, default): up/down uses the existing
  held workspace navigation even when the column contains another row.
- **Focus windows first** (`focus_windows_first`): up/down focuses an available
  row in that direction and applies that window's own fullscreen state. At the
  top/bottom edge, or in a single-window column, it falls back to held workspace
  navigation while preserving the destination's remembered focus.

To try per-window fullscreen with row navigation first, set
`layout_fullscreen_mode` to `per_window` and `fullscreen_vertical_navigation`
to `focus_windows_first`. Here is a complete example:

```json
{
  "default_width_ratio": 0.67,
  "rows_per_column": 2,
  "layout_fullscreen_mode": "per_window",
  "fullscreen_vertical_navigation": "focus_windows_first",
  "rules": [
    { "bundle_id": "com.apple.finder", "behavior": "ignore" }
  ]
}
```

These settings apply through the normal config reload without restarting Miri.
A window's designation survives rescans, title changes, hiding/minimization, and
native fullscreen entry/exit for that same live window. Closing the window or
explicitly floating it clears its designation.

The workspace fullscreen indicator is reused in per-window mode. It appears when
that workspace's focused window is fullscreen, and remains on an inactive
workspace if that was its focused window when you left. A remembered fullscreen
flag on an unfocused peer does not show the indicator.

### Floating windows

`toggle_window_floating` defaults to `lalt+ctrl+f` and is editable under
Settings → Shortcuts → Floating windows. It toggles the actual focused managed
window, including a floating window, without changing app rules or its peers.
Both explicit floating and explicit tiling override behavior rules for that live
window. Overrides survive rescans, title changes, hiding/minimization, and session
recovery, but are not restored across Miri restarts. Retiling restores the saved
workspace, adjacent position, and width when possible; after a move to a different
native Space it uses the current workspace instead. Ignored windows, dialogs,
and native-fullscreen windows are not toggled.

Floating a fullscreen window exits its layout fullscreen mode without focusing
a different column. In per-window mode, other windows keep their own fullscreen
designations. The floating override clears when the window closes or Miri restarts.

### Keybinding compatibility

Existing explicit shortcuts are preserved. If an older config still explicitly
assigns `lalt+ctrl+f` to fullscreen and does not configure the floating command,
the inherited floating binding is left empty rather than stealing that shortcut.
Change the bindings in Settings to adopt the new defaults, or set either command
to `[]` to disable it.

Supported modifier names include `cmd`, `win`, `windows`, `super`, `meta`,
`ctrl`, `shift`, `alt`, `option`, side-specific `lalt`/`ralt`, and `fn`/`globe`.
Common aliases are supported for arrows, navigation keys, page keys, function
keys, and punctuation.

## Window Rules

Under **Settings → Window Rules**, add a rule for a particular app or title.
Each rule needs at least one of `bundle_id`, `app_name`, or `title_contains` to
match. All supplied conditions must match. Bundle IDs and app names are exact;
title comparisons ignore case and diacritics.

Order matters. The first matching rule determines `workspace` and `open_position`.
For `behavior` and `width_ratio`, Miri takes the first matching rule that sets
that field. Put specific rules before broader ones.

- `behavior: "ignore"`: leave matching windows alone.
- `behavior: "float"`: keep matching windows visible but untiled.
- `behavior: "tile"`: force matching windows into the tiled model.
- `title_exact_match: true`: make `title_contains` match the whole title.
- `width_ratio`: override the default column width.
- `workspace`: open on a specific Miri workspace.
- `open_position`: `intelligent`, `before_active`, `after_active`, or `end`.
  Overrides `new_window_position` for matching windows; omit it to use the global setting.

For example, this complete file keeps Finder unmanaged and opens Terminal
windows at the end of workspace 2 at half width. Other apps use the global
placement setting.

```json
{
  "default_width_ratio": 0.67,
  "new_window_position": "intelligent",
  "rules": [
    { "bundle_id": "com.apple.finder", "behavior": "ignore" },
    {
      "bundle_id": "com.apple.Terminal",
      "workspace": 2,
      "open_position": "end",
      "width_ratio": 0.5
    }
  ]
}
```

## Recovery And Persistence

Session lock/sleep recovery is automatic rather than configurable. Layout work
pauses while the session is unavailable. When windows are known, recovery waits
for asynchronously validated interaction with a relevant managed window; an
empty runtime model recovers automatically. Both paths wait for AX quiescence
and a current full rescan. See the
[session availability flow](architecture.md#session-availability-flow) and
[recovery troubleshooting](troubleshooting.md#miri-appears-paused-after-unlock-or-wake).

- `window_reconciliation_interval_ms`: long safety timer for missed
  notifications, clamped to `5000...300000`.
- `likely_fullscreen_transition_grace_ms`: grace window for native fullscreen
  transitions.
- `fullscreen_space_change_guard_ms`: guard window for fullscreen Space changes.
- `logical_space_autosave_interval_minutes`: autosave interval for inferred
  macOS Space contexts.
- `restore_on_exit`: restore managed tiled windows on normal exit and via a
  cleanup watcher after abrupt termination. Normal restoration runs per PID
  behind a global deadline; incomplete restoration keeps the current watcher
  snapshot for a post-exit retry. Floating windows retain their frame while
  Miri-owned compositor levels and transforms are normalized.
- `persist_layout`: persist layout and logical Space state.
- `state_path`: override the path for `layout.json`; `logical-spaces.json` is
  stored next to it.
- `debug_logging`: enable [diagnostic logs](troubleshooting.md#debug-logs).
  Logs may include window titles. Disable logging after troubleshooting.

### App rescans

- `ax_created_placeholder_probe_cooldown_ms`: per-app cooldown for short
  placeholder-window probes after an already-tracked app emits a tiny
  `AXCreated` placeholder. `0` disables this rate limit.
- `active_rescan_enabled`: reliability mode for apps that miss useful
  Accessibility window events. When enabled and a listed bundle is present in
  the tiled layout, miri runs targeted per-PID rescans once per second and on
  user input until that bundle is gone. It is enabled by default for better
  stale-window recovery. This is only a mitigation for broken app Accessibility
  behavior; apps that miss lifecycle events or report stale AX frames can still
  behave unpredictably while tiled.
- `active_rescan_bundle_ids`: bundle IDs that trigger active rescans. The
  default list includes `notion.id`. Disable active rescans to reduce idle CPU
  and battery use; if a disabled app still causes stale-window trouble, prefer
  adding that app to window rules with `behavior: "ignore"` so miri does not
  tile it.

## Menu Bar

New visible system notifications mark their source app with an underline in
the same adaptive system color as the workspace text. Underlines sit beneath
the icons and numbers, inside their workspace outlines.
Stacked columns share one underline, and workspace numbers are underlined when
any app in that workspace needs attention, including hidden columns and
remembered fullscreen windows. Focusing an app clears its attention across all
workspaces; other apps' marks remain. Switching workspaces alone does not clear
them. Notifications from the frontmost app do not create a mark.

Detection uses Accessibility events from Notification Center, not continuous
polling or its database. Native notifications remain untouched. Existing
banners are ignored when monitoring starts, and attention is kept only in
memory and cleared on lock, sleep or quit. Notifications hidden by macOS and
sources that cannot be identified unambiguously are not marked.

- `workspace_bar_use_custom_colors`: use the saved highlight and
  delimiter/border colors instead of the current macOS system accent color.
  Defaults to `false`. In system-color mode, low-contrast accents are lightened
  in dark appearance and darkened in light appearance. Text always uses
  adaptive system label colors.
- `workspace_bar_highlight_color`: custom focused-window accent, as a named
  color or `#RRGGBB`. Used only when `workspace_bar_use_custom_colors` is true.
- `workspace_bar_visible_icon_count`: visible columns in the active workspace,
  clamped to `1...6`. Stacked app icons appear vertically in their column, with
  the focused row highlighted. Overflow counts hidden windows, not columns.
  Inactive workspaces preview their last-focused column; native/workspace
  fullscreen previews keep the last-focused app icon.
- `workspace_bar_overflow_style`: `plus_count`, `dots_count`, `chevron`, or
  `none`.
- `workspace_bar_show_fullscreen`: show remembered fullscreen apps in the bar.
- `workspace_bar_active_style`: `braces`, `filled_pointer`, `filled_dot`,
  `square_brackets`, `angle_brackets`, `outline`, or `filled_outline`.
- `workspace_bar_center_style`: `delimiter`, `border`, or `filled_border`.
- `workspace_bar_delimiter_color`: custom delimiter and workspace-border
  accent, as a named color or `#RRGGBB`. Used only when
  `workspace_bar_use_custom_colors` is true.
- `workspace_bar_center_border_outset`: `0...5`.
- `workspace_bar_center_border_thickness`: `1...3`.
