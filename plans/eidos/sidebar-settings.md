# General sidebar and address bar preferences · QUI-643

Inactive shared owner, reviewed 1 January 2027 against Aven `b63ed372`.
No routing, rendering, persistence or browser operation changes.

## Authority and delivery

Use one `DesktopSidebarSettings` per admitted regular Settings presentation,
on its owner's serialized executor. Require the current General pane and
`DesktopSettingsNavigation` scope on both reads. Refresh navigation even for
same-valued ownership changes. On dismissal or replacement retire the frame,
discard the binding and create a new session for the next presentation.

- Mac supplies a fresh `MacSnapshot` on presentation and dispatch. Bind the
  store's UUID at initialization. Advance its revision even if a change is
  undone. Read the live store's sidebar position and full URL preference.
  Both are present. The host remains responsible for issuing fresh evidence.
- Windows binds the original workspace weakly. Pass independent support for
  each readable and writable control. Read the scoped workspace outside a
  visitor and compare both workspace and protected access revisions. A missing
  position means left and missing preferences use AvenCore defaults. Omit
  unsupported controls entirely and send no frame when neither is available.

The v1 JSON frame includes `version`, `window`, `session`, increasing positive
`revision`, optional `position` (`left` or `right`) and optional Boolean `fullURL`.
No address or store identifier crosses this boundary. The only accepted ASCII
events are `1|WINDOW|SESSION|REVISION|position|left`, the corresponding
`right` choice, or the same prefix followed by `fullURL|0` or `fullURL|1`.
UUIDs are canonical uppercase and the revision is canonical decimal.

An exact current prefix consumes the frame before any effect, even for a
malformed suffix, unsupported control, no-op or failed revalidation. Foreign
or stale prefixes cannot consume a newer frame. Failed presentations clear
the previous binding. Apply at most one returned effect synchronously to
the original native setter. Re-read after success or failure. Never queue
the effect or optimistically substitute requested values.

## Source and verification

- Mac `AvenUI/SettingsWindow.swift` General picker and preference binding
  call `AvenStore.setSidebarPosition` and `updatePreferences` in AvenKit.
- Windows `WinUI/SettingsWindow.h` gates the pinned controls independently
  and uses `Apply` with `kSidebarRight` and `kShowFullURL`. The shared reads
  follow `WorkspaceBridge.swift` and `DesktopBrowserPreferences.swift`.
- `DesktopSidebarSettings.swift` adapts the scoped source checks of
  `DesktopTabSwitcherSettings` and request delivery of `DesktopStartupSettings`.
  `DesktopSidebarSettingsTests` uses synthetic values and disposable workspace
  files only. Native controls, callbacks, save failures, window propagation
  and accessibility still need integration evidence before activation.
