# New Folder and assigned New Profile · QUI-774

The inactive [shared name editor](../../platforms/desktop/settings-view/src/profile_editor.rs)
has two openings for an existing Space. The caller binds a fresh session to
the addressed Space and keeps its identity, access checks and operation in
the owner.

| Opening | Heading | Mac subtitle |
| --- | --- | --- |
| `mount_new_folder` | New Folder | Keep related pins together. |
| `mount_assigned_profile` from [Set Profile](space-profile.md) | New Profile | This Space’s tabs will reopen with separate cookies and sign-ins. |

Windows places “This space’s tabs will reopen in the new profile, with separate
cookies and logins.” below the assigned profile field. New Folder has no
Windows caption. Mac uses a document sheet for New Folder and the creation
panel for New Profile. The shared content caps the Mac width at 460 points,
with heights up to 260 and 540 points respectively.

## Input and delivery

Both openings request focus on **Name** and show **Cancel** and **Create**.
They reuse the [name frame and ticket contract](profile-editor.md#presentation-and-actions)
with `mode` restricted to `create`. The opening selects the operation. Frames
with a profile list or extra fields are rejected. The Settings profile editor
retains its own title, actions and validation messages.

The owner validates initial and committed text. Return and Create require
a positive ticket for the current draft. Changed marked text blocks submission.
Cancel and Escape discard the draft. Each revision emits at most one request.
The host must recheck the target, authorization and ticket before acting and
preserve page-unload approval for reassignment.

Mac closes both sheets after submitting. The host retires the opening and
the view rejects a Mac retry frame. A failed guarded Windows submission can
return the draft at a higher revision with `failed` set. The form shows
“The change was not applied. Please try again.” and requests fresh validation.

## Evidence and limits

Reviewed Aven `b1b3c676` on 2 January 2027, including
[SpaceSettings.swift](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift),
[CreationSheet.swift](../../platforms/macos/Sources/AvenUI/CreationSheet.swift),
[SpacesManager.h](../../platforms/windows/WinUI/SpacesManager.h)
and [UI behavior](../../docs/UI_BEHAVIOR.md).
[Synthetic tests](../../platforms/desktop/settings-view/tests/profile_editor.rs)
cover captions, focus requests, draft approval, retry, cancellation, stale
controls and invalid frames. This preview omits artwork, icon selection,
protection, native sheet presentation and persistence. It adds no animation.
Native focus, composition, screen reader behavior and visual parity remain
unverified. The shared editor’s input limitations still apply.
