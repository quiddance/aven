# Recent Tabs hold · QUI-623

[DesktopTabSwitcher](../../core/Sources/AvenCoreDesktopBridge/DesktopTabSwitcher.swift)
is an inactive shared owner. There is no native export, shortcut change,
preview capture or new selection or close operation.

Create one instance per modifier hold on the owning loop. Pass the regular
workspace and exact window ID, or the private window and its generation.
Supply that window's previous tab and loaded IDs. Pass the initial direction.
A nil result means there are no eligible choices or access failed. Regular
windows use their own selected Space and tab in the protected presentation.
Private windows read only the parent's switcher preferences and access stamp
after checking profile access. All private choices come from the private session.

For Mac regular windows supply a synchronous, read-only `ownership` lookup
keyed by window ID. As in macOS AvenKit RegularWindows.presentation, pass
the detached window's live windowTabIDs as `.detached`, or the union of
other windows' detached IDs as `.regular(elsewhere:)`. Return nil if the
window or its membership cannot be verified. The owner requires this
projection before ranking and again on refresh and finish. Neither loaded
pages nor saved restoration state establishes ownership. Avoid retaining
the window from the lookup.

- Present the current `choices` IDs, index and preferences. Keep the object
  itself as the event's identity. Resolve labels and previews separately from
  the same accessible window. Never transfer or cache a raw workspace.
- Call `refresh` after updates, optionally stepping forward (`false`) or
  backward (`true`). After the native close owner confirms success, pass
  `removingClosed` even for a pin still in the workspace. New arrivals do
  not fill gaps. A superseded event cannot act on the newer choices.
- Cancel on escape, dismissal, focus loss, replacement or access loss.
  On release or click call `finish` with fresh admission and the original
  choices. It consumes that presentation before returning a still-eligible
  tab ID for immediate native selection. Recheck native writer and page
  eligibility independently. A missing target never redirects to a neighbor.
  Hosts must discard the UI when the hold ends and cancel across intervening
  context changes, even if the same values later return.

## Provenance and limits

Reviewed 2026-12-31 at Aven 69019f21. The written [Recent Tabs behavior](../../docs/UI_BEHAVIOR.md)
and macOS AvenStore's cycleRecentTabs, finishRecentTabs and finishClosing
supply the hold, first step and confirmed removal rules. Core's
[RecentTabs](../../core/Sources/AvenCore/BrowserCommands.swift) supplies
ordering, limits, stepping, pruning and choice. The Windows mode follows
[DesktopRecentTabs](../../core/Sources/AvenCoreDesktopBridge/DesktopRecentTabs.swift)
in excluding local Folios before ranking. The existing Windows route still
uses its own recency behavior. Mac mode treats local Folios as open.
[DesktopTabSwitcherTests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopTabSwitcherTests.swift)
use synthetic workspaces on macOS with both platform modes. Windows encrypted
storage, real input, accessibility, gallery and browser integration remain
unverified.
