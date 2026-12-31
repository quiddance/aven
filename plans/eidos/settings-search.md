# Settings search and Back · QUI-572

[DesktopSettingsSearch](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsSearch.swift)
models the Windows header for one inactive [navigation owner](settings-navigation.md).
No window, command, ABI or [v1 sidebar transfer](settings-view.md) route changes.

## Delivery

1. Keep one search and navigation owner per Settings presentation. Drop both
   on close. Supply the latest scope, host and native admission result on
   the owning loop. The host still handles modal, picker, composition, focus
   and window guards. Refresh navigation on changes to availability, profile
   or admission context, even if the resulting values look identical.
2. Map the native capabilities used in `SettingsHeader::Suggest` to the
   corresponding feature flags. The Windows site transparency capability
   supplies the Web transparency gate. Supply `sidebarPosition` and
   `fullURL` only for controls offered by the same General pane. Workspace
   data needs either browser import or workspace export.
   No saved values, editor contents, paths, profile names, URLs or dynamic
   provider titles enter the index. Never log queries or suggestion payloads.
3. On text changes except suggestion selection, call `suggest`. Keep the
   field text in the native control. Nil closes the list. An empty result
   keeps it open with an inert **No matching settings** row. Space and tab
   delimit substring terms. The matcher folds ASCII A–Z, matching
   C-locale Windows case conversion for this English catalog. Internal
   spaces and tabs remain significant for the whole-query prefix test. Every term must match a static
   label or its aliases. Complete label prefixes precede the remaining matches,
   retaining sidebar and then control order within each partition.
4. Capture the results object and selected index together. Bare Enter passes
   nil for the index. Consume synchronously with fresh admission and capability
   inputs. Drop stale, denied or invalid events. Discard suggestions when the
   owner changes or admission fails. Selection and Back clear search. Escape
   clears an open list or a focused field with text. An unhandled Escape
   continues through native dismissal policy.
5. Apply the returned focus and scroll effects in order. For a deferred
   heading, use `canReveal` before and after layout. Only visit visible
   static headings, clamp to the native scroll range and preserve an absent
   heading's top position. Never search inside editors or lists.
6. [Navigation](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsNavigation.swift)
   keeps at most 64 prior sections across accepted sidebar, command and
   search selections. Same-section visits exit detail without adding history.
   Back returns to the Site Transparency launcher before popping sections.
   A return never pushes the section being left. Use `backTarget` for
   availability. Refresh drops removed sections and coalesces any adjacent
   duplicates left behind. The existing v1 Back control still handles detail only.

## Sources and qualification

Reviewed Aven `0491dd58` on 31 December 2026 against the
[Windows header behavior](../../docs/UI_BEHAVIOR.md#windows-settings-header-and-search--15-december-2026),
[header](../../platforms/windows/WinUI/SettingsHeader.h),
[capabilities and section selection](../../platforms/windows/WinUI/SettingsWindow.h),
[labels](../../platforms/windows/WinUI/SettingsParity.h),
[launcher](../../platforms/windows/WinUI/SiteTransparencySettings.h),
[shared Settings location](../../core/Sources/AvenCore/SettingsPresentation.swift)
and [Mac Settings](../../platforms/macos/Sources/AvenUI/SettingsWindow.swift).
Command-bar Settings routing and pane-local filters serve different requests.

Mac has no equivalent global header history. Its existing search fields
filter Shortcuts and Site Transparency locally. The portable index uses
the static Account label when available and preserves each platform's
icon section title. Qualify Mac headings, aliases, availability, focus,
accessibility and any expanded behavior under QUI-539. Also check Unicode
case folding against Windows `towlower` and coordinate deferred layout with
sidebar refresh. Every v1 refresh invalidates the prior scope, including
pending reveals. Apply immediate focus effects synchronously. Drop the
deferred request if the scope changes before or during layout, even when
the section remains selected.

For the inactive Windows header, use the [search transfer](settings-search-transfer.md)
for header events and [Back and suggestion controls](settings-header.md)
alongside the sidebar. Keep the editor, composition, native list and
focus in WinUI. On an accepted selection, update the sidebar from the
current scope before checking the pending reveal. A profile, admission
or capability refresh still invalidates the old scope. Neither client
routes live input through this model.

[In-memory tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsSearchTests.swift)
use static controls and synthetic capabilities. Run the following with
the pinned Custos sibling and Swift 6.3.

```sh
swift test --filter 'DesktopSettingsSearchTests|DesktopSettingsNavigationTests|DesktopSettingsTransferTests|SettingsCapabilityTests'
```

## Pinned General windows · QUI-643

Reviewed on 1 January 2027 at Aven b63ed372. The existing Windows
[header](../../platforms/windows/WinUI/SettingsHeader.h) indexes the
combined title even when [General](../../platforms/windows/WinUI/SettingsWindow.h)
mounts only one control. The shared search indexes **Sidebar** with
“position” for the picker alone, **Address bar** with “full URL” for
the switch alone, **Sidebar and address bar** with both aliases for the
pair and nothing when neither is available. The Mac on-demand catalog
keeps the combined title. A feature change invalidates pending selection
and layout. The [owner checks](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSettingsSearchTests.swift)
cover the four cases and a capability change. Native routes are unchanged.
