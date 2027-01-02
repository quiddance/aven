# Composition in shared desktop editors · QUI-785

The [shared editor](../../platforms/desktop/settings-view/src/profile_editor.rs)
uses the same submission check for [profile creation and editing](profile-editor.md),
[New Space](space-creation.md), [New Folder and New Profile from a Space](space-items.md)
and [Edit Pinned Page](pinned-url.md).

On Mac and Windows, active input method composition in a visible field
disables the primary action and prevents Return from submitting either field.
This applies before the first character changes and while marked text matches
the last committed value. Ending composition alone sends no action. An
unchanged commit keeps the existing validation decision. A changed commit
goes through the usual draft validation. Cancel remains available.

New Space checks both Name and the inline Profile name while **New Profile…**
is selected. Choosing an existing profile removes the inline field and its
composition observer. Returning to **New Profile…** restores the last committed
draft with a fresh observer. A notification from the old field cannot end the
new field’s composition.

After composition ends, the existing pinned address rules still apply.
Mac disables Save for blank input but allows Return to show the validation
message. Windows allows either attempt. The primary field retains the initial
focus request. The change adds no shortcuts, focus changes or animation.

## Evidence and limits

Reviewed Aven `619beda6` on 2 January 2027, including the Mac
[Profile editor](../../platforms/macos/Sources/AvenUI/ProfileEditor.swift),
[Space settings](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift)
and [pinned page form](../../platforms/macos/Sources/AvenUI/TabSidebar.swift),
and Windows [Profile settings](../../platforms/windows/WinUI/ProfileSettings.h)
and [Spaces Manager](../../platforms/windows/WinUI/SpacesManager.h).
Eidos `c665fe3` supplies the input observer in
`crates/eidos/src/composition.rs`.
[Synthetic tests](../../platforms/desktop/settings-view/tests/profile_editor.rs)
cover both layouts, unchanged composition, cross-field Return, stale input,
focus requests, blank addresses and cancellation. This depends on native
hosts reporting composition. Physical input methods, native focus traversal
and screen reader behavior remain unverified.
