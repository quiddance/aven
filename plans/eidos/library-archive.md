# Selected-profile Library archive · QUI-566

[DesktopLibraryArchive](../../core/Sources/AvenCoreDesktopBridge/DesktopLibraryArchive.swift)
is an inactive Swift adapter for one regular window and one selected profile.
No UI, persistence or exported bridge route changes. The native Library
also supports a broader view. [Mac](../../platforms/macos/Sources/AvenUI/LibraryView.swift#L158)
searches the presented archive and [Windows](../../platforms/desktop/chromium/desktop.cc#L3737)
passes no profile filter to the desktop visitor. Preserve that capability
when qualifying the full Library.

## Owner contract

- Read synchronously on the workspace owner loop. Supply the runtime window,
  selected Space and effective selected-tab profile, falling back to the
  Space profile only without a selection. Supply a fresh presentation ID
  on every reopening and query replacement. Private windows, protected Spaces
  and protected profiles are outside this slice, including after a grant.
  Never substitute the primary window for a retired child.
- Clear rows on unavailable scope, failed reads, dismissal or retirement.
  A successful empty list means there are no matches. Scope records before
  matching. Shared search checks the display title and URL in reverse
  insertion order. Duplicate addresses remain distinct. Ambiguous record
  IDs invalidate the read. Invalid records, local files, source wrappers,
  URL credentials and native Folio destinations are outside the projection. Unsupported desktop
  destinations cannot restore. The view gets only record identity, display
  title, host, closure time and availability. Never log or persist these
  values, query text or request data.
- Pass the displayed snapshot, selected record ID and live scope and query
  to `libraryArchiveRestore`. A fresh projection must still contain the
  enabled row. Owner revisions cover changes hidden from display, including
  another path at the same host. The result identifies only the record,
  profile and originating window. Discard it after any asynchronous work
  and revalidate immediately before the existing owner transaction. The
  native owner must independently check presentation lifetime and eligibility.

## Sources and verification

Reviewed Aven `229e8eb6` on 31 December 2026 for QUI-566. The adapter uses
[archive matching](../../core/Sources/AvenCore/SidebarProjection.swift#L204),
[effective profiles](../../core/Sources/AvenCore/WebsiteProfile.swift),
[Space restrictions](../../core/Sources/AvenCore/SpaceProtection.swift),
[owner snapshots and row revisions](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift)
and the [existing desktop restore policy](../../core/Sources/AvenCoreDesktopBridge/DesktopArchive.swift).
Only the visibility of the latter helper changed. The original desktop
transaction still owns profile validation, destination choice and restoration.

Run `swift test --filter DesktopLibraryArchiveTests` with Swift 6.3 and
the repository's pinned Custos sibling. [Synthetic tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopLibraryArchiveTests.swift)
cover in-memory projections and a disposable workspace with a registered
child window. A same-host path change leaves the row identical but retires
its selection. Changing access or closing the child also retires the selection.
These tests leave native window presentation, real profile loading and browser journeys
to [integration and activation](../eidos-desktop.md#implementation-and-activation).
