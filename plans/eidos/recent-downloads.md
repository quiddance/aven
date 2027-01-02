# Recent Downloads · QUI-700, QUI-701 and QUI-704

Reviewed Aven `531cc3be` and Eidos `b27be025` on 1 January 2027.
[Mac footer](../../platforms/macos/Sources/AvenUI/AvenView.swift),
[compact rows](../../platforms/macos/Sources/AvenUI/DownloadViews.swift),
[Mac index](../../platforms/macos/Sources/AvenKit/DownloadIndex.swift),
[Windows popup](../../platforms/windows/WinUI/DownloadViews.h) and
[Windows ordering](../../platforms/windows/chromium/pinned_downloads.h)
are Aven sources. The inactive preview reuses the [download controls](download-view.md).

## Contract

Keep a [presentation](../../core/Sources/AvenCoreDesktopBridge/DesktopRecentDownloads.swift)
for each mounted regular footer. Bind events to this instance on the owning
loop. Schedule the [pending timer](../../core/Sources/AvenCoreDesktopBridge/DesktopDownloadHover.swift)
only when its token changes. Entering the button schedules opening after 240 ms.
Leaving both regions schedules dismissal after 180 ms. Crossing between them
preserves the rows. Ignore stale timers. A Windows download drag at dismissal
restarts that delay. Reduced motion suppresses the 180 ms transition and
preserves dwell. Reset immediately when Library takes over or the footer disappears.

Only read the live, admitted selection. Mac supplies at most five recent
records in index display order. Reject larger Mac deliveries on refresh and
dispatch. Windows supplies every admitted transfer before ordering and limiting
to twelve. This check covers one regular profile. Other accessible profiles
in the Mac index and Windows private windows still need qualification.

Use [DownloadView::mount_recent](../../platforms/desktop/download-view/src/lib.rs)
once. Forward updates including revision and lifetime. No update keeps the
current rows. Only a valid empty list displays “No recent downloads”. A clear
removes the message and actions. Discard a rejected view and retire its owner.
Disconnect popup callbacks before a new opening. Retire the owner on footer
destruction. Each action consumes one scoped delivery. Recheck the transfer
before any actual native effect.

## Evidence

The [Swift peer](../../tools/eidos-download-check/main.swift) and
[Rust peer](../../platforms/desktop/download-view/examples/recent_downloads_exchange.rs)
exercise dwell, crossing, pause, queued resume, dismissal, empty reopening and
access loss without touching any files. The Mac peer also checks the
[compact Reveal button](download-view.md#direct-download-actions--qui-850)
with synthetic file evidence. The template must be available before the
host supplies a row with this control. The [hover tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopDownloadHoverTests.swift)
cover timing inputs. [Selection tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopDownloadRowsTests.swift)
cover oversized Mac input and stale actions. [Row tests](../../platforms/desktop/download-view/tests/controls.rs)
cover both configurations. These checks use simulated events. Live focus,
Escape, hit testing, native motion, artwork, file verification, completed-row
age and host text, opening Finder, drag, menus and paired visuals remain open.

## Open completed files · QUI-852

Reviewed Aven main `40c5a02f` on 2 January 2027 UTC. The Mac compact
[activation path](../../platforms/macos/Sources/AvenUI/DownloadViews.swift)
opens an eligible file on one click. The Windows
[popup](../../platforms/windows/WinUI/DownloadViews.h) exposes an Open
button named for that file, with a matching tooltip. Library selection
and double-click behavior are separate.

In the inactive shared preview, the existing title and status form one
plain Eidos button only when the [owner](download-owner.md) supplies
`openName`. Mac uses the file name and redacted detail. Windows uses
Open followed by the file name. Pointer entry alone does nothing.
Playback and Reveal retain their own targets. The first valid activation
consumes the whole frame. A later click cannot act on a new file.

The owner requires a completed, unblocked file, present at a validated
absolute path with a file identity, and an explicit current Open grant
for the selected profile. The Windows Library action mask cannot grant
popup Open. Refresh replaces the target even for a change to another
transfer. Focus continuity remains open. Do not refocus unconditionally.
Neither the Swift nor the Rust peer opens a file. Both layouts exercise
the one-use proposal after the previous Reveal exchange. Native keyboard,
pointer, focus, drag, accessibility and paired rendering need verification.

## Age and site detail · QUI-853

Reviewed Aven main `40c5a02f` on 2 January 2027 UTC. The Mac compact
[time label](../../platforms/macos/Sources/AvenUI/DownloadViews.swift)
and Windows [minute timer](../../platforms/windows/WinUI/DownloadViews.h)
use [DownloadPresentation.age](../../core/Sources/AvenCore/DownloadRecords.swift).
The [desktop age export](../../core/Sources/AvenCoreDesktopBridge/DesktopDownloads.swift)
and preview use the same date bounds and formatter.

For an admitted, completed file with current identity and presence
evidence, the host may supply a clock sample. Refresh each minute while
visible and immediately on an admission or display permission change.
The [row owner](../../core/Sources/AvenCoreDesktopBridge/DesktopDownloadRows.swift)
includes a site only when explicitly approved, valid under the shared
[DNS syntax check](../../core/Sources/AvenCore/LocalEngineProfiles.swift)
and byte-identical to the source host of a credential-free HTTP or HTTPS
URL. Invalid or absent approval leaves age alone. Omit age and site on an
invalid clock. Neither label grants an action.

Both layouts reuse the existing secondary text line and keep the original
Open name. The deterministic exchange checks Just now followed by a middle
dot and example.test. It sends no URL or timestamp. Tests cover replacement,
malformed fields and revoked approval. The preview has no live timer.
Native truncation and Windows accessibility item status remain unverified.

## File identity · QUI-854

Reviewed the [row owner](../../core/Sources/AvenCoreDesktopBridge/DesktopDownloadRows.swift)
at Aven `5de59412` on 2 January 2027 UTC. The compact Open target
must not transfer focus to a different file with the same name.
Retire its opaque row ID if the file evidence changes byte for byte,
Open becomes unavailable or a fresh authorization check fails. Regranting
permission starts a new identity. A change to age or byte progress alone
preserves the row ID. The host must resample Mac hover on a new identity.

[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopDownloadRowsTests.swift)
cover both hosts, including Unicode-equivalent spellings, replacement
under the original transfer key, regrant and stable siblings. The draft
SDK still replaces the Open button on refresh. Native keyboard focus
continuity remains a separate check.
