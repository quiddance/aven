# Links settings owner · QUI-689

On 1 January 2027 the implementation review used Aven revision `69f97690ee57`,
[UI behavior](../../docs/UI_BEHAVIOR.md#settings), [design](../../DESIGN.md) and
the [migration plan](../eidos-desktop.md). The Mac
[Settings pane](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift)
reads the store's shortcut display and preferences. Windows binds
[Glance and pinned links](../../platforms/windows/WinUI/LinksSettings.h)
and [hover and Shift-click](../../platforms/windows/WinUI/SettingsWindow.h)
through separate callbacks. The existing
[Links bridge](../../core/Sources/AvenCoreDesktopBridge/DesktopLinksSettings.swift)
checks expected values and clears the default Space when external routing changes.
These are first-party source observations. No live browser behavior was tested here.

## Shared contract

[DesktopLinksPresentation](../../core/Sources/AvenCoreDesktopBridge/DesktopLinksPresentation.swift)
uses one projection and one action decoder for both clients. Bind it to a single
Settings navigation owner and store identity or weak desktop workspace. Pass
current admission, supported actions and optional global shortcut label each time.
On Mac also provide the current navigation scope, store identity, revision and
preferences. Refresh navigation when the admission context changes, even when
the visible values match. Retire the presentation before closing or replacing it.

Each presentation reserves a revision, including a clear. Version 1 JSON carries
window and session UUIDs, revision, style and only supported fields. A missing
shortcut allows fallback copy. A supplied label must belong to a supported global
toggle, contain non-whitespace, exclude control characters and fit 128 UTF-8 bytes.

Send `1|window|session|revision|field|value` with the exact issued identifiers.
A matching prefix consumes the frame even on rejection. Toggles accept only a
changed 0 or 1, Open Glance accepts 1, hover uses QuickViewHoverModifier raw
values and archive uses canonical decimal hours validated by BrowserPreferences.
Windows supplies `canEnableGlobal` on every read. When that is false and the shortcut is off, the owner sends `globalDisabled` and refuses attempts to enable it. Disabling an existing registration remains available. The shortcut is display-only. Re-read the owner and compare its revision, access,
scope and visible values before returning a typed effect.

Future hosts must apply an accepted effect immediately through the original
owner, preserving expected-value checks, external routing reset and failure
feedback. Refresh from authoritative state after an attempt. No effect is
executed here. The host opts into Website Profiles and Traffic Control separately.
For QUI-737 the [Links view](links-view.md) can request either destination.
A host offering only the original preference set receives neither action.
Admission, the navigation snapshot and current capabilities must still match
at dispatch. Only the typed request leaves this owner.

[DesktopLinksPresentationTests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopLinksPresentationTests.swift)
covers both input paths, restricted capabilities, malformed requests, replay,
admission, navigation, workspace access and lifetime. Actual callback delivery,
registration, persistence, focus, accessibility, motion and unchanged browser
journeys remain unverified under the migration gates.
