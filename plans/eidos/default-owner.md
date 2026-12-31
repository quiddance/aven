# Default browser in General · QUI-648

The inactive [General owner](../../core/Sources/AvenCoreDesktopBridge/DesktopGeneralSettings.swift)
accepts an optional observation alongside the existing [three groups](general-owner.md).
Supply it at presentation and again for every attempted edit. Omit it when
the action is absent, including a missing Windows callback. Presence is
fixed when mounting [the view](default-view.md). If the callback appears
or disappears, retire the old owner and remount with fresh sessions that
match the new capabilities. A present but
temporarily disabled Windows action has `canOpen` false. The Windows owner
supplies the latest status independently of availability. A status change
requires a fresh frame, including when a check finishes asynchronously.

The fourth payload shares the window and revision and has its own session.
It contains exactly `version` (1), `window`, `session`, `revision`, `canOpen`
and `status`. Mac always sends true and `macOS`. Windows sends `checking`,
`unavailable`, `neither`, `http`, `https` or `both`. No handler path or
system identifier crosses the boundary. A platform mismatch rejects the
entire presentation.

Only `1|WINDOW|SESSION|REVISION|default|open` can return the Mac make-default
or Windows open-Default-Apps effect. The original owner remains responsible
for any immediate OS interaction. Changed observations invalidate all
groups. A malformed action addressing a mounted session consumes the
presentation. A foreign session, absent group or old revision cannot
consume a replacement. The required sidebar group shares the pane's
navigation, source, access and workspace stamps. Its current-state check
revalidates these before returning the effect.

## Provenance

Reviewed 31 December 2026 UTC at Aven `e676c24b`. The
[Mac Settings button](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift)
delegates confirmation to the store. The
[Windows group](../../platforms/windows/WinUI/GeneralSettings.h)
checks for its callback and displays [HTTP and HTTPS status](../../platforms/windows/WinUI/DefaultBrowserStatus.h).
[General tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopGeneralSettingsTests.swift)
use synthetic observations and a disposable workspace. No OS registration,
confirmation dialog, live settings read or app routing is exercised.
