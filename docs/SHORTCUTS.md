# Aven keyboard shortcuts

This table describes Aven’s current default bindings. Some initial defaults were informed by legacy the reference browser resource inspection as well as public behavior documentation; the provenance note records that history. Further work uses the behavioral outline and permitted source boundaries, not the removed extracts. ⌘ is Command, ⌥ Option, ⌃ Control, and ⇧ Shift.

| Action | Default |
|---|---|
| New tab / edit current location | ⌘T / ⌘L |
| Close tab, or close the window when no tab is selected or after the last open tab / reopen last closed tab | ⌘W / ⇧⌘T |
| Close window with its tabs preserved | ⇧⌘W |
| New Window / New Private Window | ⌘N / ⇧⌘N |
| New folder | Assign in Settings |
| Pin or unpin current tab | ⌘D |
| Clear unpinned tabs, keeping audible pages | ⇧⌘K |
| Next / previous sidebar tab | ⌥⌘↓ / ⌥⌘↑; aliases ⌃⌘→ / ⌃⌘← |
| Sidebar tabs 1–8 / last | ⌘1…⌘8 / ⌘9 |
| Recent tab switcher | ⌃Tab; reverse ⇧⌃Tab or ⌃` |
| Next / previous space | ⌥⌘→ / ⌥⌘← |
| Add / remove split | ⇧⌃= / ⇧⌃- |
| Toggle sidebar | ⌘S |
| Toggle Library / Downloads | ⇧⌘L / ⇧⌘J |
| History / page source | ⌘Y / ⌥⌘U |
| Back / forward | ⌘[ / ⌘]; aliases ⌘← / ⌘→ |
| Reload / force reload / stop | ⌘R / ⇧⌘R / ⌘. |
| Find / next / previous match | ⌘F / ⌘G / ⇧⌘G |
| Zoom in / out / actual size | ⌘+ or ⌘= / ⌘- / ⌘0 |
| Print / save page | ⌘P / ⇧⌘S |
| Developer Tools / console / inspect | ⌥⌘I (also ⌘F12) / ⌥⌘J / ⌥⌘C |
| Copy URL / Markdown link / quote | ⇧⌘C / ⇧⌥⌘C / ⇧⌃⌘C |
| Paste as new tab | ⌥⌘V |
| Browser settings | ⌘, |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Cut / copy / paste / select all | ⌘X / ⌘C / ⌘V / ⌘A |
| Paste and match style | ⇧⌘V |
| Hide Aven / hide other apps / quit | ⌘H / ⌥⌘H / ⌘Q |
| Minimize / full screen | ⌘M / ⌃⌘F |

The recent switcher freezes its ordering while held. Release the controlling modifier to select, press Escape to cancel, or ⌃W to close its highlighted tab. It includes tabs across spaces. Sidebar order is Essentials, top-level pins, children of expanded folders, then regular tabs; collapsed children remain available in the recent switcher. Repeating ⌘T or ⌘L dismisses the open command bar. Enter/⇧Enter advances/reverses Find results and Escape closes Find. Normal editing shortcuts continue through the native responder chain in web pages and SwiftUI text fields.

## Customization boundary

`BrowserCommand` in `AvenKit/Shortcuts.swift` supplies stable action IDs, titles, defaults, and aliases. `AvenStore.setShortcut(_:binding:)` changes one command; passing `nil` disables it. `resetShortcut(_:)` restores one default and `resetAllShortcuts()` restores all defaults. Invalid combinations and conflicts throw without changing saved state. A custom binding replaces all aliases for that action. Menus and shortcut tooltips observe changes immediately.

Workspace JSON persists optional `shortcutOverrides`; an absent command inherits its defaults, while a present entry with no binding disables it. Older workspaces load unchanged. Invalid shortcut preferences cannot prevent valid tabs from loading. Known custom assignments take priority over new defaults after an upgrade; unknown action IDs are preserved and ignored.

Native Settings uses this customization API, and ⌘, opens Aven Settings. Bindable commands without a default key remain available for assignment. Unsupported browser features have no placeholder bindings. The table is an Aven configuration reference, not a claim that every binding has been independently observed in the reference browser.

The owner requested these close behaviors and categorized shortcut settings on 9 November 2026. Settings lists Close Tab in Tabs & Pins and Close Window in Windows & App. Both actions support recording, disabling, and resetting. Closing the last open tab accounts for other Spaces and leaves unloaded pins saved. The 11 November 2026 refinement closes an unselected window even when mirrored tabs exist elsewhere or the command bar is open. Closing the final regular window keeps Aven running. The Settings list can be searched by category, action, or binding. Aven implements this behavior in `AvenStore`, `AvenWindowController`, and `ShortcutSettings`.

## Verification

The framework suite covers default conflicts, normalization, persistence, disable/reset, invalid preferences, sidebar and space navigation, recent-switcher selection, archive restoration, Find routing, and unload-aware clearing. Native smoke checks exercise menu/default agreement and live remapping, actual renderer Find/zoom/reload, and an undocked Developer Tools window. Print/save use Chromium's native dialogs and are not opened by automated fixtures.

On 7 November 2026, Chromium 158.0.8127.18 with bridge ABI 7 passed 44 framework tests, 23 update-tool tests, all source/signing gates, and 34 browser checks in both the candidate and saved copy. An earlier Find fixture timeout initially remained unexplained. A later diagnostic run during the background update observed a valid match 2 of 3, exposing an overly strict requirement for initial match 1. Chromium's pinned `TextFinder::FindInternal` starts from the current selection. The fixture now accepts any valid initial ordinal and verifies forward/backward movement relative to it. The background refinement subsequently passed 46 framework tests and 35 browser checks with this corrected fixture.

An unlocked manual pass verified ⌘F with a real query, ⌘A editing in the Find field, ⌘G/⇧⌘G moving between 1 and 2 of 3 matches, Escape dismissal, ⌘T plain-search recognition and repeat-to-dismiss, ⌘L address prefill and repeat-to-dismiss, ⌘S sidebar toggling, ⇧⌘J Downloads toggling, and Ctrl+Tab switching across spaces and back. ⌘P opened the native Print dialog and ⇧⌘S opened Save Page; both were cancelled without printing or writing a file. Appearance of the recent switcher while Control remains held and actual print/save completion were not checked.


Native Settings (⌘,) now provides searchable recording, conflict reporting, disabling, and reset controls. Glance defaults to ⌥⌘N; its Links setting can register the same customized binding globally. ⌥1…⌥9 select Spaces by order. New Document is available as a bindable command and uses the current profile’s configured document service.
