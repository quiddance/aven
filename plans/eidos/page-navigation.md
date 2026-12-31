# Page navigation owner · QUI-576

[DesktopPageNavigation](../../core/Sources/AvenCoreDesktopBridge/DesktopPageNavigation.swift)
is an inactive binding for one live window on the browser executor. Native
placement, editors, shortcut dispatch and page operations remain unchanged.
There is no C export, engine call or browser route.

## Host obligations

Read the current selected page on every presentation and resolution. Return
nil and clear controls for missing, locked, closing, destroyed, inaccessible
or foreign pages. Retire on failure or teardown. The session initializer
checks the window's actual Space, selected tab and profile against the bound
BrowserSession. Windows private windows instead supply their own live
selection. Never bind a private page to a regular session.

Mint independent opaque identities for page instance and document, including
same-address navigation. Change the epoch on every capability, selection,
admission, access, history-entry or load transition, even on a round trip.
The host retains these identities and any exact retry entry. Never derive
them from addresses. Set admission false during blocked interactions.
Use the native reload classification after engine checks. Windows can reject
blank or unsafe pending entries, reload a saved retry, or retry a specific
retained first entry. A crashed page with a stale loading bit cannot Stop.

Supply an opener only after live host checks. History takes precedence.
AvenCore independently checks the session opener, including profile, window,
Space and pinning. Pinning the child retires this fallback. A pinned opener
is allowed. A return target still requires native unload confirmation and
another validation before close. No target authorizes delayed execution.

## Version 1

Encode the presentation with JSONEncoder. See the [shared synthetic
frames](../../platforms/desktop/nav-view/tests/fixtures/navigation-v1.jsonl).
The only fields are version 1, uppercase window and token UUIDs, Back and
Forward availability (`back`, `forward`), Stop presentation (`loading`)
and availability of that third control (`enabled`). Preserve Stop independently
of admission. A fresh presentation always gets a fresh token.

Accept exact ASCII `1|WINDOW|TOKEN|back`, substituting `forward`, `reload`
or `stop` as appropriate. A matching enabled action consumes its token before
a fresh read, including on failed revalidation. Refresh after dispatch.
Drop stale callbacks. The token is independent of widget lifetime.

## Sources and qualification

Reviewed 31 December 2026 at Aven `b64a0881` with fixture `d4ff30b6`.
[BrowserPresentation](../../core/Sources/AvenCore/BrowserPresentation.swift),
[BrowserCommands](../../core/Sources/AvenCore/BrowserCommands.swift) and
[BrowserSession](../../core/Sources/AvenCore/BrowserSession.swift) supply
menu availability, workspace command policy and opener identity.

- [Mac header](../../platforms/macos/Sources/AvenUI/AvenView.swift) reads
  Reload/Stop again at click time. [AvenStore](../../platforms/macos/Sources/AvenKit/AvenStore.swift)
  checks access and opener visibility and confirms unload. The header lacks
  an explicit empty-page Reload disable. The binding suppresses a missing
  page and rejects a changed action instead of switching its meaning.
- [Windows publication](../../platforms/windows/chromium/window.cc) uses
  [Chromium selection and reload checks](../../platforms/desktop/chromium/desktop.cc).
  [WinUI](../../platforms/windows/WinUI/AvenView.h) can disable the control
  separately from its loading glyph. [Private Windows tabs](../../platforms/windows/chromium/pinned_private_page.h)
  use only controller history and gate loading by readiness. Mac uses a session
  even in private mode. The synthetic session test exercises a recorded opener
  there without assuming production private flows create one.

Resolve these presentation and dispatch differences under QUI-539 before
activation. Native accessibility, focus, private workflows, engine lifetimes
and unload behavior remain unverified. Run
`swift test --filter DesktopPageNavigationTests` for the
[synthetic tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopPageNavigationTests.swift).
