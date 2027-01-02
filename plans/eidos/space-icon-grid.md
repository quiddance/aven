# Regular New Space icon presets · QUI-790

The inactive [New Space form](space-creation.md) can opt into the existing
[preset grid](profile-icon-grid.md) with
`ProfileEditor::mount_new_space_with_icons`. The opening requires both
`profiles` and `icons`. The latter contains a zero-based `selected` index
in the [Aven catalog](../../platforms/desktop/settings-view/src/space_presets.rs).
A new Space always has a known preset. The owner supplies Circle by default.
[Windows Use Default](profile-icon-grid.md#windows-use-default--qui-793)
selects Circle at index 0. Both negative Profile choices are invalid
here. The original New Space form still rejects icon data.

**Choose Space icon** begins collapsed between Name and Profile. Mac displays
Icon, the selected symbol and its name. Windows displays Choose Space icon.
Both buttons show a chevron. AppKit exposes Expanded or Collapsed as the
accessibility value. WinUI puts the same state in AutomationProperties.HelpText. On Mac the host must preflight all presets and both
chevrons and keep those templates registered for the entire presentation.

- Expand to reveal the current selection in the six-column grid. A tile
  changes the Space icon and leaves the grid open. Collapsing it preserves
  the draft and immediately retires that opening’s tiles.
- Changing the profile, including switching to New Profile…, keeps the
  Space icon. Toggling the grid leaves both text fields and the profile
  choice in place. Name keeps its initial focus request.
- The owner validates the revision, committed Space name, live profile
  index, committed inline name and Space preset together. Only the current
  ticket can submit. [Return and Escape](editor-keys.md) keep the existing
  validation and composition rules. Cancel discards the draft. A failed
  submission can publish a fresh revision with the retained values. The
  disclosure starts collapsed again. No new animation or write is added.

## Evidence and limits

Reviewed 2 January 2027 UTC at Aven `a8b877ab` and Eidos `85be1059`.
[SpaceSettings.swift](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift)
supplies the Mac button contents and accessibility value.
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h) supplies
the Windows Expander title and position. The shared
[editor](../../platforms/desktop/settings-view/src/profile_editor.rs)
uses an Eidos content button and conditionally mounts the
[grid](../../platforms/desktop/settings-view/src/profile_editor/preset_grid.rs).
The [synthetic checks](../../platforms/desktop/settings-view/tests/profile_editor/icons.rs)
cover both layouts, missing artwork, profile changes, collapse and reopen
in a single batch, stale events, submission and retry.

The preview does not implement WinUI Expander semantics or its animation.
The [shared grid](profile-icon-grid.md) now uses native toggles and a named Icons viewport with centered reveal. The paired captures cover the viewport alone. Native keyboard
and screen reader behavior, focus traversal and visual parity remain
unverified. Emoji controls, separate inline profile artwork,
private creation and VPN options remain native.
