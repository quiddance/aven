# New Space name form · QUI-770

Use [ProfileEditor::mount_new_space](../../platforms/desktop/settings-view/src/profile_editor.rs)
for a new regular Space with a preselected, accessible regular profile
and symbol. The caller supplies a fresh session and separate Space owner
callbacks for each opening. The owner keeps the profile and symbol private.
The existing [profile editor](profile-editor.md) shares its field, validation,
submission and cancellation handling with this inactive form.

## Presentation

The heading reads **New Space**. Both styles request initial focus on
**Name** and show **Cancel** and **Create**. Mac adds “A place for your tabs,
pins, and folders.” and a visible Name caption. Windows uses the name as
the field placeholder and accessible label. An invalid draft disables
Create. The Windows profile editor's optional icon guidance and saving
message do not apply here. The Mac card is capped at 460 by 620 points.
The form scrolls between a fixed heading and footer. It adds no motion.

Use the same v1 [frame and action contract](profile-editor.md#presentation-and-actions)
with `mode` restricted to `create`. The target belongs to the opening.
The view rejects edit frames before validation. It validates the initial
draft and committed changes with the Space owner. A positive ticket for
the current text enables Create and Return. Cancel or Escape discards
the draft. A failed submission can return a higher revision with the
draft and platform-specific failure message. Each revision can emit
only one request. The owner must recheck access and the ticket before
proposing any creation.

## Evidence and limits

Reviewed Aven `9d481cfe` on 2 January 2027, including
[SpaceSettings.swift](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift),
[CreationSheet.swift](../../platforms/macos/Sources/AvenUI/CreationSheet.swift),
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h) and
[UI behavior](../../docs/UI_BEHAVIOR.md). The
[synthetic checks](../../platforms/desktop/settings-view/tests/profile_editor.rs)
cover focus requests, title and actions, validation, changed marked text,
retry, cancellation, stale controls and edit refusal on both styles.

This slice omits profile selection and inline creation, icon selection,
private Spaces, VPN controls and moving tabs. Native focus, assistive
technology, dialog integration and the composition limitations described
in the profile editor notes remain unverified. No live Space is created.
