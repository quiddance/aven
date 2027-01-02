# QUI-584 · Selected-profile download rows

[DesktopDownloadRows](../../core/Sources/AvenCoreDesktopBridge/DesktopDownloadRows.swift)
is an inactive owner for synthetic, regular-window rows. It neither
observes a download manager nor reads files or performs actions.

## Owner contract

Read one current window selection and its transfers synchronously on the
owner thread. Return nil when the target is stale or inaccessible. The
[shared Library scope](../../core/Sources/AvenCoreDesktopBridge/DesktopLibraryArchive.swift)
checks the selected Space, tab profile, private flag and protection state.
A selection needs a fresh presentation UUID on replacement, including
away and back. Change the access revision on admission changes and the
item generation on native transfer replacement. Retire on teardown.

Version 1 sends a window UUID, new frame token and ordered rows. The host
passes a positive revision and selection lifetime separately and preserves
them on callback. A clear has zero bytes and retires that lifetime. An
accessible empty selection has a JSON frame with no rows. Drop the mount
on terminal failure. A visible row retains its opaque ID across progress
and order changes. Removal, replacement or lifetime change breaks reuse.
For compact rows, a change in Open permission or the exact file evidence
also breaks reuse, even if the name is unchanged. See the
[continuity checks](recent-downloads.md#file-identity--qui-854).

Only a display basename, status, running flag, optional progress fraction
and visible control descriptions accompany the ID in legacy frames.
The [compact detail](recent-downloads.md#age-and-site-detail--qui-853)
can also include a formatted age and explicitly approved DNS site. Running without a
fraction means unknown progress. The owner rejects unsafe path separators,
colons, controls and blank text, and clears on payloads over 1 MiB.
Pass a localized display type for Mac completed files. Do not supply paths,
addresses or raw MIME strings in display fields. Profile, access revision,
native record key, generation, path, MIME and source stay off the wire.

Row actions use `1|WINDOW|TOKEN|ROW|ACTION`, with canonical
UUIDs and a named action included in the projection. Legacy playback uses
pause, resume or cancel. [Opt-in Library menus](download-view.md#library-actions--qui-848)
use a `menu.` prefix. The [direct Reveal control](download-view.md#direct-download-actions--qui-850)
uses `reveal` and requires current, matching file evidence.
[Compact Open](recent-downloads.md#open-completed-files--qui-852)
uses `open` only when independent `recentOpen` permission was granted.
It defaults to false. Recheck the exact file, current presentation,
access and transfer generation before returning a proposal.
A recognized choice consumes the frame before another synchronous read.
The selected scope, row identity, running state, title and relevant live
capability must still match. Byte progress alone may change. A returned
target requires immediate native authorization. No ABI or dispatch exists.

## Original playback evidence and limits

Reviewed 31 December 2026 against Aven `d00acba1`, the
[UI behavior](../../docs/UI_BEHAVIOR.md#library-downloads-and-media),
[design principles](../../DESIGN.md), [record progress](../../core/Sources/AvenCore/DownloadRecords.swift)
and [shared presentation](../../core/Sources/AvenCore/MediaAndCapture.swift#L45).

- Mac uses the expanded [Library row](../../platforms/macos/Sources/AvenUI/DownloadViews.swift#L302)
  in supplied order. The view gates playback on hover. Cancel belongs
  to the menu, outside these controls. For an interrupted resumable record
  the action is Resume while the paused-only label still says Pause.
  A paused record can show Resume without the capability. Resolution
  requires CanResume at both reads, matching the
  [engine guard](../../platforms/macos/chromium/embedder/aven_engine.mm#L4685).
  Completed status omits the time and source host. No compact mode,
  grouping, file actions, search or pagination is qualified.
- Windows models the [pinned regular list](../../platforms/windows/chromium/pinned_downloads.h#L122).
  Supply only admitted native items after transient, temporary, save
  package and GUID filtering. Blocked items are excluded. Running items
  precede others by descending start time. Ties preserve input order
  here. Chromium does not specify an order for ties. Count all active
  transfers before the 12-row limit. Supply native PercentComplete and
  externally removed state. [WinUI](../../platforms/windows/WinUI/DownloadViews.h#L1213)
  uses separate buttons and names, unknown-size text and a first-row
  transfer count. The native manager remains authoritative.
- No blocked row yields a control, even with inconsistent capabilities.
  All tests use synthetic inputs. No private surfaces, files, live engine
  interaction or visual parity were tested.

[Tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopDownloadRowsTests.swift)
compare the [two shared frames](../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl)
after substituting deterministic fixture tokens and handles. Windows
and Mac use separate mounts in that order. The Mac running byte-count
formatter is localized and exercised separately from these fixed strings.

## Regular Library filter proposals · QUI-855

Only an admitted, selected-profile, non-media Library page may carry a
[filter](../../core/Sources/AvenCoreDesktopBridge/DesktopDownloadFilter.swift).
Use its exact [DownloadFilter](../../core/Sources/AvenCore/MediaAndCapture.swift)
and repository query revision. Supply the type classification for a
type-filtered result. Never reuse a pending query or infer a type from
the display name. The owner checks row membership and authorizes the
ordered destination list against the active workspace. It sends display
names and checked indices. Neither the query nor profile identifiers
travel in the filter payload.

Filter and row actions share one frame. The filter form is
`1|WINDOW|TOKEN|filter|ACTION`. Use `reset`, `profile.N`, `status.N` or
`kind.N`. Zero is the all choice in each group. Recheck the presentation,
access, revision, exact query bytes, filter and ordered destinations
before applying a proposal. Reset uses the existing shared method and
keeps the query. Selecting another authorized profile requires a new
scoped result. All Profiles stays inside current admission. A combined
cross-profile result and live repository dispatch remain outstanding.
See the [row tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopDownloadRowsTests.swift)
and [filter menu](download-view.md#library-filters--qui-855).
