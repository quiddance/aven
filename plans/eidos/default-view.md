# QUI-648 · Default browser in General

On 31 December 2026 UTC, I checked Aven revision `e676c24b` against
[SettingsWindow.swift](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift),
[GeneralSettings.h](../../platforms/windows/WinUI/GeneralSettings.h),
[DefaultBrowserStatus.h](../../platforms/windows/WinUI/DefaultBrowserStatus.h)
and [UI behavior](../../docs/UI_BEHAVIOR.md). Both clients offer Make Default…
with the accessible name Make Aven the default browser. Windows also reports
the current HTTP and HTTPS associations and announces completed checks politely.
The native clients remain active and unchanged.

The inactive [shared control](../../platforms/desktop/settings-view/src/default_browser.rs)
renders the owner’s v1 status and availability. macOS requires an enabled action
and has no status line. On Windows, checking, unavailable, neither, HTTP only,
HTTPS only and both are independent of action availability. Changed results
request polite announcements. An enabled activation emits one scoped
`default|open` request. The owner retains all permission checks, OS calls,
error reporting and subsequent refreshes.

[General](../../platforms/desktop/settings-view/src/general.rs) optionally mounts
this group between Startup and Sidebar with a distinct session. The button
can wrap below its explanation. Heading reveal uses the existing scroll
without requesting focus. Partial, malformed or stale revisions revoke the pane.
No new keyboard shortcuts or motion are defined.

With Eidos `48b8fda`, 40 synthetic Rust tests passed on macOS using
`cargo test --locked --offline --tests` in the Settings view crate.
[Control tests](../../platforms/desktop/settings-view/tests/default_browser.rs)
cover status text, action bytes, disabled and stale clicks, malformed input,
session conflicts, atomic updates, reveal and absence of Windows announcements
on macOS. Clippy passed with warnings denied for the library and new test.
The disposable Cargo target occupied 134 MiB after checks. Windows notification
delivery, native layout, keyboard and accessibility behavior, system dialogs
and real association changes remain unverified in this view slice.
