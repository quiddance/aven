# Profile search, downloads and browsing data · QUI-691 and QUI-693

Mount [ProfileControls](../../platforms/desktop/settings-view/src/profiles.rs)
with the window and Settings session supplied independently by the owner.
The owner must bind every revision to its selected profile. Replace the
revision whenever selection or availability changes. Clear with a fresh
revision and no frame. The view never opens a chooser, visits a page,
writes preferences or clears data.

Send a v1 JSON object with `version` 1, `window`, `session`, a fresh positive
`revision`, `style` of `mac` or `windows` and at least one of the following
keys. Omit unavailable keys. Explicit null, unknown keys, empty control
sets, malformed values, wrong scope or replay retire the presentation.

| Key | Presentation | Intent suffix |
| --- | --- | --- |
| engines and selected | Search engine menu with display names and a zero-based selected index | `engine\|index` |
| customProviders | Saved command bar providers in profile order, each with `name` and `queryURL` | `removeProvider\|index` |
| manage | Only true exposes Search Settings… | `manage\|open` |
| suggestions | Include search engine suggestions, boolean | `suggestions\|0` or `suggestions\|1` |
| folder | Download location button with a basename or Choose… | `folder\|choose` |
| ask | Ask where to save each download, boolean | `ask\|0` or `ask\|1` |
| pages | Only true exposes all six Browsing data links | `page\|privacy`, `page\|cookies`, `page\|passwords`, `page\|payments`, `page\|notifications`, `page\|clearData` |

The [Settings menu](../../platforms/desktop/settings-view/src/preferences.rs)
uses the same Eidos choice control for fixed preferences and search engines.
The engine menu accepts 1 to 256 nonblank names of at most 255 UTF-8 bytes
each, without controls. Names can repeat. The owner maps the selected index
to an opaque provider identity. Send both menu fields together or omit both.
The Profiles frame is limited to 128 KiB. These bounds apply to the draft
exchange and still need verification against real custom provider lists.

QUI-749 adds a separate list of up to 256 custom providers. An absent
key hides the section. An empty list still shows the heading and Tab
guidance. A row shows a nonblank name up to 255 UTF-8 bytes and its
saved query template up to 16 KiB. The overall frame limit still applies.
The shared Remove button also serves Website Profiles. It requests
confirmation for one zero-based row and never sends a URL in an event.
See the [owner contract](profile-owner.md) for the privacy boundary.

On 1 January 2027 we used Aven `598be8f0` and Eidos `b27be025`.
The [Mac group](../../platforms/macos/Sources/AvenUI/SearchProviderSettings.swift)
and [Windows list](../../platforms/windows/WinUI/SettingsWindow.h)
supply the behavior and wording. The paired exercise requests removal
of the second provider, rejects replay and shows the same row on refresh.
The native confirmation, narrow layouts, duplicate-name
accessibility and Mac dividers remain open.

### Provider entry · QUI-750

`SettingsPanes::mount_with_provider_validation` enables the shared form
when the custom list is present. The original mount keeps the rows only.
Enter a provider name and query template. Committed edits pass both raw
fields to the local validator, even when invalid. Do not log them.
The owner checks the selected profile using [AvenCore](../../core/Sources/AvenCore/SearchProvider.swift).
Duplicate names take priority over a malformed template. On Windows,
feedback requests a polite announcement. Add Provider is enabled only
when the approved values match both visible fields. Clicking sends
`addProvider|token`. An accepted request proposes a new provider without
saving it or running a search.

The paired exercise at Aven `a7a90f7e` on 1 January 2027 uses the same
native sources and Eidos revision as QUI-749. It tests duplicate names,
an invalid address, replacement, normalization of `%s`, editor identity,
one-shot submission and replay. The pinned toolkit uses the accessible
field names as placeholders and cannot distinguish marked text equal to
committed text. Verify both after the Eidos input update.

### Provider draft refresh · QUI-752

An unrelated Profiles refresh can include `resumeProviderDraft` with the
previous Profiles revision. The owner supplies it only for the same
accessible profile and editor, including a failed Add that can be corrected.
Omit it after successful Add, profile reselection or access loss. The field
requires `customProviders` and a positive unsigned 64-bit integer below the
incoming revision. Invalid fields retire the presentation.

Only an exact match with the preceding editor in the same window, session
and platform style can restore text. Without that editor a valid frame
still displays normally. A clear, pane change, invalid delivery, lost
provider list or unavailable validation discards the handoff. The view
keeps only the last committed pair, including partial drafts. A name over
255 UTF-8 bytes, an address over 16 KiB or a control character in either
field discards the pair. Marked text and approval tokens never transfer.
New fields revalidate the restored text before enabling Add. Focus and
selection are not restored.

The [pane tests](../../platforms/desktop/settings-view/tests/controls.rs)
cover revision and style changes, stale events, draft bounds, validation
and clearing. This follows the Windows profile refresh behavior in
[SettingsWindow.h](../../platforms/windows/WinUI/SettingsWindow.h)
and the Mac [provider editor](../../platforms/macos/Sources/AvenUI/SearchProviderSettings.swift)
at Aven `1c4ce937`, reviewed on 2 January 2027.

Folder text must be nonblank and at most 255 UTF-8 bytes. Reject dot,
double dot, controls, slash, backslash and colon. Supply no full paths.
The owner revalidates the single emitted `1|WINDOW|SESSION|revision|` plus
suffix before acting. Even the last link requests only the existing
Chromium page. Refresh after acceptance or refusal. Reveal can scroll to
the first visible heading once without requesting focus.

## Evidence and limits

Reviewed Aven `476af3a9` on 1 January 2027. [Mac ProfileSettings](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift)
groups the download controls under Tabs and downloads, with decorated
full-row links under Browsing data. [Windows download settings](../../platforms/windows/WinUI/ProfileDownloadSettings.h)
uses Downloads. QUI-693 follows the Search group in the Mac pane and
[Windows search settings](../../platforms/windows/WinUI/ProfileSearchSettings.h)
at Aven `04fe9be8` on the same date. [Windows ProfileSettings](../../platforms/windows/WinUI/ProfileSettings.h)
gives the Open buttons the corresponding page names. Both styles use one
Eidos action per row and the existing preference binding.

[Headless tests](../../platforms/desktop/settings-view/tests/profiles.rs)
with Eidos `d3d5f3b` cover both styles, all seven download and browsing-data subsets, search controls, scoped requests,
reveal and stale input. Apple tests check decorative template requests.
The [catalog](../../assets/icons/catalog.json) includes lock.fill, lock.shield,
key.fill, creditcard.fill, bell.fill, trash and arrow.right. The Mac host
must register them to replace Eidos link and forward fallbacks. The isolated [Mac exercise](settings-panes.md) checked visible controls,
selection and action delivery with registered Aven icons. Native Windows
rendering, visual parity, speech, managed and pending states, profile selection,
native dialogs and browser effects remain unverified.
