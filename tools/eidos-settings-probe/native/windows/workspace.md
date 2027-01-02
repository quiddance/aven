# WinUI workspace check · QUI-727

This test mounts [the shared workspace](../../src/workspace.rs) with platform
2 using [WinFixture](../../../eidos-find-probe/native/WinFixture.h).
It uses synthetic data and does not launch Aven. Compile
[WorkspaceHost.cpp](WorkspaceHost.cpp) on Mac using the [host steps](README.md),
substituting WorkspaceHost for SettingsHost in the source and executable
names. Use the [component SDK](../../../../plans/eidos/component-check.md)
and matching Eidos headers, backend and Rust archive. In an isolated ARM64
Windows guest, stage the verified app-local Windows App SDK runtime, Aven
icon font and license with the executable. Run with no arguments, hidden
and without activation. Reject activation, a timeout, missing markers,
unexpected output or a nonzero exit. Check for process retirement before
removing the owned stage.

The Work button must expose its label and disclosure hint. Invoking it
emits one collapse request and disables the consumed control. Show and
hide the compact rows by injecting the post-dwell state. Invoke Downloads,
check the flyout rows, then request the Library handoff. The Downloads
selection is followed by Archived Tabs, Spaces and Back. Verify the rail
survives section changes, then invoke the detached entry and tab. Neither
may navigate. Require the deferred dispatcher turn before shutdown.

On 1 January 2027 the hidden guest passed twice with Aven `4508ea02`,
shared Rust view `85582922` and Eidos `b27be025`. The two executable runs
returned exit zero, empty stdout and the expected workspace PASS marker
on stderr. Both disposable stages and the transfer copy were retired.

| Mac-built ARM64 artifact | SHA-256 |
| --- | --- |
| Rust library | `09847797ead1d4e53b12e42bd497798fa70885b99f5e090d85888dd620f8597d` |
| Eidos backend | `5df78c88693d0fc10f078573a035c93abb887ee1cc66aaf76271f5287bbe5c05` |
| WorkspaceHost.exe | `dd4e97e8928988ecab6b26edbff0bd0245244499dcac17d41b16ba3d401898dd` |

The probe checks native control state and automation peer actions. Physical
pointer dwell, keyboard focus, Narrator, visual and motion parity, browser
effects and real downloads remain unverified.

## Downloads in the Library drawer · QUI-861

The 2 January 2027 extension uses the [shared Downloads header](../../src/download_filter.rs)
in the [workspace fixture](../../src/workspace.rs). The earlier guest results
above predate this extension. Use the same hidden invocation and PASS marker.

After the flyout handoff, verify the **Search Downloads** accessible name,
**Search Downloads…** placeholder, **Filter Downloads** tooltip and decorative
filter glyph. Check both day groups and the original five rows. Set the
native TextBox to `Interrupted`, then `Interruptedx`. Require one `edit`
per change, first showing only Interrupted.zip under Today, then **No Matches**
with the suggestion and an additional download icon outside the rail.
Invoke Clear Search, require one `clear` and verify both groups return.
The editor, filter and rail must survive edits. Archived Tabs must have a
fresh empty search field with no Downloads filter, day headings or rows.
Continue the existing Spaces, Back and stale invocation sequence.

No menu is opened. The [AppKit counterpart](../WorkspaceHost.md) uses the
same synthetic responses with a native field editor.

## Archived Tabs · QUI-862

After Downloads, edit the retained archive field to a missing value.
Require the prior result to disappear, the archive glyph and **No Matches**
to appear with **Try another search.**, then Clear and require all three
to disappear. Verify the original result returns before navigating to
Spaces. See [results](../../../../plans/eidos/library-results.md#shared-empty-results--qui-862).

## Restore rows · QUI-864

Check each composed result's restore glyph and detail. The synthetic
enabled and unavailable rows must be discoverable by name and have a
minimum height of 52. Require the title tooltip and the separate
unavailability explanation, then repeat after clearing the search.
See the [shared row](../../../../plans/eidos/library-results.md#composed-restore-rows--qui-864).

## Restore proposal · QUI-866

After Clear, invoke the enabled 東京 row once via its automation peer.
Require one native click, immediate disablement of both eligible rows
and exactly one deferred `restore` marker. Internal stays disabled.
Check the retained editor and rail before continuing to Spaces and Back.

The 2 January 2027 check follows [ArchiveHost.cpp](ArchiveHost.cpp) and the
[synthetic workspace](../../src/workspace.rs). It requests no focus or
activation. No browser tab opens or archive record changes.
