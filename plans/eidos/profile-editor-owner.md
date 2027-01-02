# Profile name editor · QUI-758

This inactive Settings preview handles the name in New Profile and Edit Profile.
It proposes a change without saving it. An [optional mode](profile-icon-owner.md)
also validates a preset choice. Native presentation,
persistence, profile selection after a save and focus return remain with the
existing clients.

## Host contract

Create one [DesktopProfileEditor](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileEditor.swift)
for each dialog. Pass the current Profiles navigation scope, admission and
[profile selection](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileAccess.swift)
on opening. Sample them again for each edit, refresh and action. Both modes
require an accessible selection for this preview. Give every selection a
fresh generation, even when returning to the same profile.

Windows reads the live workspace and protection revision. Mac must provide
the same store identity, its current workspace and revision, and access for
the selected profile. Advance the revision on lock and unlock as well as
workspace changes. A changed scope, owner revision, profile, generation or
grant invalidates the dialog permanently. Retire the view and owner together
when authority ends or the host closes the dialog. Check `isCurrent` after
validation, including a nil result. On denial, drop the view immediately.
A clear at the current revision is ignored by design.

The first frame contains an empty name for creation or the raw existing
name for editing. The only other fields are version 1, session UUID, positive
revision, style, mode and failure flag. Each fresh frame replaces the field
and invalidates previous tickets. Frames are limited to 64 KiB. The field
accepts up to 16,384 UTF-8 bytes without control characters. Windows also
limits it to 4,096 UTF-16 units.

Validate the initial value and every committed edit synchronously against
the displayed revision. Keep marked text in the input method. Even invalid
edits must reach the owner to revoke the last ticket. The owner tries the
shared workspace command on a copy. It keeps the existing icon or supplies
the native default, Person on Mac and no explicit icon on Windows. A blank
trimmed name or invalid icon cannot earn a ticket.

Only the latest valid ticket can submit. Save and Cancel carry the session
and revision. Save adds the ticket. Neither sends a name or profile ID.
Cancel ends the session. Save returns a typed proposal with the trimmed
name and suspends actions. Retire on success. For a recoverable failure
under unchanged authority, return the accepted action bytes as `failedSave`.
Only a match for the pending session, revision and ticket restores the exact
submitted text at a new revision. Validate it again. A delayed failure for
a previous attempt cannot reopen a later submission.

## Basis and verification

First-party source review on 1 January 2027 at Aven bdc34b08 covered the
[Mac editor](../../platforms/macos/Sources/AvenUI/ProfileEditor.swift),
[Windows dialog](../../platforms/windows/WinUI/ProfileSettings.h),
[Windows profile draft](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileSettings.swift),
[shared workspace commands](../../core/Sources/AvenCore/WorkspaceCommands.swift)
and [Settings behavior](../../docs/UI_BEHAVIOR.md#settings).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfileEditorTests.swift)
cover synthetic edits, payloads, bounds, retry, cancellation, access changes
and replay. These checks do not establish native focus, composition,
appearance or persistence.
