# Shared profile preset grid · QUI-789

[New and Edit Profile](profile-editor.md) can opt into the
[preset grid](../../platforms/desktop/settings-view/src/profile_editor/preset_grid.rs)
with `ProfileEditor::mount_with_icons`. The caller supplies a template
availability check, a validator for revision, committed name and preset
index, and the existing action receiver. Other openings retain their exact
wire contract and reject icon data.

Each opt-in frame requires an `icons` object containing only `selected`.
Indices start at zero in [catalog order](../../platforms/desktop/settings-view/src/space_presets.rs).
An index of −1 leaves every tile unselected and tells the owner to keep
the original or default icon, including custom artwork. Missing, null,
positional and out-of-range selections retire that frame. A Mac frame
requires the host to confirm every catalog key through the current template
registry before rendering. The host must retain those registrations for the
opening. If unavailable, retain the native editor.

- The editor still requests name focus. The six-column grid has named
  buttons with matching tooltips. Windows gives it one Tab stop and moves
  focus with arrows, Home and End. Mac keeps normal button navigation. Activating a tile selects it without submitting. Selecting
  the same tile again keeps the current choice.
- A changed preset or committed name immediately revokes the old save
  ticket and validates the pair. Save and field Return use the same
  [composition and key checks](editor-keys.md). Cancel discards the draft.
  Only the ticket crosses the existing save channel. A retry needs a
  higher revision carrying both values from the owner.
- Mac shows the Icon caption and decorative 16-point template images.
  The tiles are 34 points tall with 6-point gaps in a 194-point viewport.
  Windows uses 17-unit regular Aven font glyphs, 34-unit tiles, 5-unit
  gaps, a 190-unit viewport and a 10-unit trailing gutter. Eidos supplies
  selection feedback. There is no new animation or persistence.

## Windows Use Default · QUI-793

The shared grid adds a leading **Use Default** button 10 units below the
Windows viewport in both opt-in editors. It uses the same validation path
as the tiles and leaves the form open. A Profile clears the selection
and passes −2 to the [owner](profile-icon-owner.md). A
[New Space](space-icon-grid.md) selects Circle. Collapsing the disclosure
retires the button with the tiles. A marked edit still blocks submission.
Cancel discards the reset and a failed save retains it. The standalone
visual collector continues to mount the viewport alone on Windows.

Reviewed on 2 January 2027 UTC at Aven `2f754f3f`. The
[WinUI picker](../../platforms/windows/WinUI/IconPicker.h) calls Choose
without a scroll request. [ProfileSettings](../../platforms/windows/WinUI/ProfileSettings.h)
supplies an empty fallback and [SpacesManager](../../platforms/windows/WinUI/SpacesManager.h)
supplies `circle.fill`. The paired [Swift](../../tools/eidos-settings-check/main.swift)
and [Rust](../../platforms/desktop/settings-view/examples/search_exchange.rs)
fixtures check Home, reset, retry and cancellation using synthetic drafts.

## Evidence and limits

Reviewed 2 January 2027 UTC at Aven `9cfd3942`, catalog generation
`41ee1345` and Eidos `85be1059`. First-party sources include
[ProfileEditor](../../platforms/macos/Sources/AvenUI/ProfileEditor.swift),
[SpaceIconPicker](../../platforms/macos/Sources/AvenUI/SpaceIconPicker.swift),
[ProfileSettings](../../platforms/windows/WinUI/ProfileSettings.h),
[IconPicker](../../platforms/windows/WinUI/IconPicker.h) and the
[Aven artwork catalog](../../assets/icons/catalog.json). The
[synthetic tests](../../platforms/desktop/settings-view/tests/profile_editor/icons.rs)
check the grid command and direct children, initial selection, template
preflight, stale nodes, retry, composition and same-batch validation.

On opening and retry, the selected tile requests a single reveal in the
inner grid viewport. Eidos #62 `Element::scroll_into_view` scrolls just
enough to show the tile without moving focus. The native pickers aim to
center it. No reveal is requested for −1, −2 or for subsequent tile clicks.
The native scroll region name Icons remains unavailable here. The Windows
grid stops horizontal navigation at row boundaries, while WinUI’s native
picker can cross to the adjacent row. Eidos selection uses selectable
buttons and Windows item status. Native toggle semantics, screen reader
announcements, scrolling, artwork, selection borders and keyboard behavior
need host verification. Emoji entry and the Mac identity
preview remain outside this preset-only opening.

## Paired viewport comparison · QUI-792

On 2 January 2027 UTC the isolated guests each captured eight states
twice per build against Aven main `1e654a7d`. Both candidates used
Eidos `85be1059` and the same shared preset component. Each picker
revealed Circle and Person at two widths in light and dark appearances.
The checks require a fully visible selection. They preserve each native
scroll offset, including the difference between centering and minimal reveal.

| Collector | Candidate | Exact repeats per build | Exact main matches per run | Changed pixels per frame |
| --- | --- | --- | --- | --- |
| [AppKit](../../tools/eidos-settings-probe/visual/macos/README.md) | `9965172c` | 8/8 | 0/8 | 51,235–62,787 |
| [WinUI](../../tools/eidos-settings-probe/visual/windows/README.md) | `649950e8` | 8/8 | 0/8 | 53,268–63,598 |

The first Mac run stopped when SwiftUI exposed no buttons to the
in-process accessibility inspector. The completed reference run verified
the selected stroke in the original bitmap against the actual scroll clip.
Two Windows transport interruptions preceded a clean four-run capture.
The guest copies and Windows transfer retired. The strict
[comparator](../../tools/desktop_snapshots.py) reported the same eight
differences on each repeat. No pixels were excluded or accepted as a new
baseline. The Windows native tiles have a visible frame and checked
accent missing from the Eidos rows. Eidos was asked to handle the tile
treatment. Retain native routing until visual and interaction gaps close.

| Artifact | SHA-256 |
| --- | --- |
| Mac reference | `4977e1d3c6cd38828674f27d2fd1521dec9d96a785d72a866c7edf0365fa147c` |
| Mac candidate | `4a02374b86db4b16103200d47663595a8d5bf05694c977f7d7d8f464e239e436` |
| Windows paired executable | `2d9c51980ca423e9014b63a78b73f37f563c861348f4233e1c15f29d80a38a21` |

The captures exclude the footer, dialog, live workspace and motion.
QUI-793 tests the Windows reset through the shared owner and view.
Native reset interaction and rendering still need separate verification.

## Custom profile icons · QUI-794

The inactive Profile editor can opt into `mount_with_emoji`. Use
`DesktopProfileEditor(..., emoji: true)` for that opening. The existing
`icons` object then requires an additional string named `emoji`.
Older openings continue to reject that key. The standalone grid and
New Space picker keep their previous contracts.

- A preset requires empty text. A custom draft uses −1 and the committed
  text. Explicit Windows reset uses −2 with empty text. Windows can start
  with −1 and empty text when the profile has no explicit icon.
- The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileEditor.swift)
  normalizes committed Mac input to the first Swift Character. Windows
  keeps up to 64 UTF-16 units and 128 UTF-8 bytes and trims the proposed
  icon for validation. Control scalars or unsupported stored icons keep
  the opening on its native path. Joiners and combining marks are allowed.
- Both fields share validation and composition checks. Choosing a preset
  retires the previous Emoji field so delayed edits and Return cannot
  override the choice. Selecting Home on retry clears the restored text.
  Save still sends only the ticket for the current draft.

First-party basis on 2 January 2027 UTC at main `1e654a7d` includes
[EmojiField](../../platforms/macos/Sources/AvenUI/EmojiField.swift),
[SpaceIconPicker](../../platforms/macos/Sources/AvenUI/SpaceIconPicker.swift),
[Windows IconPicker](../../platforms/windows/WinUI/IconPicker.h) and
[DesktopProfileSettings](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileSettings.swift).
At `cef15677`, 26 Rust editor and 23 Swift profile and Space checks passed.
The paired [editor](../../platforms/desktop/settings-view/examples/search_exchange.rs)
and [owner](../../tools/eidos-settings-check/main.swift) checked a joined
emoji followed by another character, failed save, preset replacement and
cancellation on both layouts.

The Windows layout requests selection of the existing text on new focus.
The 27th editor case checks the emitted selection request, replacement,
repeated focus and composition. Native focus delivery, the system chooser
and text alignment remain open. Eidos was asked to check native display correction when appending
a character normalizes back to the existing value. Keep native routing
until composition, editing, focus and visual comparisons pass in guests.
