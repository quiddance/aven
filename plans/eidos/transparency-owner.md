# QUI-654 · General transparency owner

On 31 December 2026 UTC, reviewed Aven `5fb07e88` and the
[documented behavior](../../docs/UI_BEHAVIOR.md#general-and-site-transparency).
[Mac Settings](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift)
edits the current store and navigates within General. The
[Windows summary](../../platforms/windows/WinUI/SiteTransparencySettings.h)
requires the style callbacks and disables both controls on read failure.
[ChangePinnedSiteStyles](../../platforms/windows/chromium/window.cc)
checks the live foreground owner and service, saves, reads back and refreshes
styles. The [browser preference setter](../../core/Sources/AvenCoreDesktopBridge/DesktopBrowserPreferences.swift)
uses the shared browser preference update.

The inactive [General owner](../../core/Sources/AvenCoreDesktopBridge/DesktopGeneralSettings.swift)
accepts optional `transparency` alongside optional `defaultBrowser`. Omit the
group when unsupported. When requested, the v1 object carries the window,
distinct session, common revision and two booleans, `enabled` and `readable`.
An unreadable Windows summary displays off. A current group request consumes
the entire pane even if denied or a write throws. Foreign requests leave
the pane live. Refresh all evidence immediately before dispatch.

- On Mac, supply `.macOS(enabled:)` from the same live observation as
  `Facts`, including the same source and revision. Apply `.macTransparency`
  synchronously through that store. No second workspace is opened.
- On Windows, the navigation capability requires the complete callback set.
  For `.windows(readable:)`, sample the live service on both calls. Admission
  must include the pinned owner, thread, foreground and lifetime checks. The
  shared workspace supplies the actual preference. Only an opposite
  `transparency|0` or `transparency|1` action can write. On
  `.windowsTransparencyApplied` the host must notify the live style service
  as for `PreferencesChanged(false)`. Report save errors, refresh effective
  values and never claim success after a failed readback.
- On either platform `sites|open` invokes the existing scoped
  [navigation action](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsNavigation.swift).
  The launcher remains available with the switch off. After
  `.siteTransparencyOpened`, render the new detail scope.

[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopGeneralSettingsTests.swift)
cover optional groups, changed evidence, disabled controls, replay, scoped
navigation and persistence in a disposable workspace. Scoped lint and
format checks passed. Swift execution belongs to the shared verification
build. Native effects, error presentation and detail rendering remain
unverified. No shipping route changed.
