# Profile History owner · QUI-753

## Scope and evidence

Reviewed on 2 January 2027 at Aven revision `9239b240`. The
[macOS sheet](../../platforms/macos/Sources/AvenUI/ProfileHistorySheet.swift)
and [profile data adapter](../../platforms/macos/Sources/AvenKit/ProfileData.swift)
supply the behavior in [Profile History](../../docs/UI_BEHAVIOR.md#aven-profile-history-on-macos).
The [history store](../../core/Sources/AvenCore/ProfileHistory.swift)
owns matching and retention on Mac. Its destination filter lives in
[HistoryMatch](../../core/Sources/AvenCore/HistoryMatch.swift) so imports,
recording, store reads and both desktop clients use one policy. The inactive
[desktop presentation](../../core/Sources/AvenCoreDesktopBridge/DesktopHistoryPresentation.swift)
uses the shared navigation policy for both desktop styles. This synthetic path does
not read a history database or change the browser's History command.

## Host contract

Create one owner per sheet opening. Bind the regular browser window, the
selected tab's profile or the Space profile when there is no override,
and a fresh generation. Change generation on a switch or re-opening, even
when returning to the same profile. Sample the live window workspace,
private mode, storage availability, Earlier History capability and lookup
together at publication and dispatch. Supply only approved profile names,
history destinations and localized display dates. Access checks need the
authoritative workspace including protected Space assignments. Report lost
access immediately and retire on dismissal. Remove stale content on failed
publication or freshness checks.

Keep committed search text in the host and editor. Reset the offset to zero
when search text or history revision changes. Tag each asynchronous page
with its originating scope, exact query bytes, offset and history revision.
Never retag an old result. The host owns the debounce, cancellation and
read. Loading hides old results until the lookup matches. A matching failure
shows the error and a successful empty page shows the empty state. Private,
protected, missing and unavailable profiles show no details and allow only
Done. Denied admission or a foreign scope invalidates the presentation.

The store strips sensitive query fields and fragments and suppresses
the original title when it sanitizes a destination. The sheet requires
an already approved address at display and dispatch, including the
lookahead row. It rejects a page containing a file URL or a destination
the store would change. This leaves other history sources unchanged.

The owner accepts up to 101 visits and displays the first 100 in source
order. Only the extra visit enables Older. Newer moves back 100 from a
positive page offset. A row opens by canonical zero-based index. The owner
rechecks the page including the hidden visit before returning a typed
request. A matching session and revision can be consumed once. Clear asks
for confirmation only. The host must recheck access on confirmation.
Neither actions nor frames send the query or profile identifier.

## Limits and verification

The frame cap is 2 MiB of encoded JSON. Nonblank, control-free display
strings use UTF-8 byte limits of 255 for profile and date, 4096 for title
and 16,384 for address. The query limit is 8192 UTF-8 bytes. Invalid
inputs fail closed. The
[Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopHistoryPresentationTests.swift)
cover privacy, exact lookup matching, replay, paging, limits and typed
requests. Live adapters, persistence, browser navigation, visual parity
and native interaction remain outside this owner check.
