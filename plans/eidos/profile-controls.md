# Profile downloads and browsing data · QUI-691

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
| folder | Download location button with a basename or Choose… | `folder\|choose` |
| ask | Ask where to save each download, boolean | `ask\|0` or `ask\|1` |
| pages | Only true exposes all six Browsing data links | `page\|privacy`, `page\|cookies`, `page\|passwords`, `page\|payments`, `page\|notifications`, `page\|clearData` |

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
uses Downloads. [Windows ProfileSettings](../../platforms/windows/WinUI/ProfileSettings.h)
gives the Open buttons the corresponding page names. Both styles use one
Eidos action per row and the existing preference binding.

[Headless tests](../../platforms/desktop/settings-view/tests/profiles.rs)
with Eidos `d3d5f3b` cover both styles, all seven subsets, scoped requests,
reveal and stale input. Apple tests check decorative template requests.
The [catalog](../../assets/icons/catalog.json) includes lock.fill, lock.shield,
key.fill, creditcard.fill, bell.fill, trash and arrow.right. The Mac host
must register them to replace Eidos link and forward fallbacks. The isolated [Mac exercise](settings-panes.md) checked visible controls,
selection and action delivery with registered Aven icons. Native Windows
rendering, visual parity, speech, managed and pending states, profile selection,
native dialogs and browser effects remain unverified.
