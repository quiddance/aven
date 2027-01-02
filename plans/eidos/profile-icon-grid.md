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
