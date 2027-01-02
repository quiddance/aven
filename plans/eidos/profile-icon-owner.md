# Settings profile icon owner · QUI-789

[DesktopProfileEditor](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileEditor.swift)
accepts `icons: true` for a regular Settings New Profile or Edit Profile
opening. The default is the [name-only contract](profile-editor-owner.md).
Other name forms keep their existing frames. No live workspace is changed.

The opt-in frame adds only `"icons":{"selected":0}`, where the example
selects Circle. A nonnegative value indexes the ordered
[SpaceSymbols presets](../../core/Sources/AvenCore/SpaceIconPresets.swift)
from zero. Open on the original preset when editing. With no original icon,
Mac defaults to Person and Windows has no explicit icon. Custom icons and
the Windows implicit default use `-1`. The frame never carries the original
icon text. Choosing `-1` restores the opening value or platform default,
even after selecting another preset.

[Windows Use Default](profile-icon-grid.md#windows-use-default--qui-793)
passes `-2` for an explicit reset. It proposes a nil profile icon even
when the original was custom. Retry preserves `-2` with the raw name.
Mac, Space and name-only openings reject this value.

Send the raw name and `preset` together on initial validation, on committed
name changes and on every preset change. A missing or invalid index in this
mode, an unsolicited index in name-only mode, or an invalid name revokes
the last ticket for that revision. The existing
[form owner](../../core/Sources/AvenCoreDesktopBridge/DesktopNameEditor.swift)
checks authority and revision, bounds the retry frame and retains the choice
alongside the text. The profile owner runs the existing
[workspace command](../../core/Sources/AvenCore/WorkspaceCommands.swift)
on a copy. Save still carries just the ticket after the session and revision.
Only the exact failed submission can reopen both drafts under unchanged
authority. A new ticket is required.

## Basis and limits

First-party review on 2 January 2027 at Aven `9049ddb7` covered the
[Mac editor](../../platforms/macos/Sources/AvenUI/ProfileEditor.swift),
[Windows picker](../../platforms/windows/WinUI/ProfileSettings.h),
[Windows draft](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileSettings.swift)
and [UI behavior](../../docs/UI_BEHAVIOR.md). The
[owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfileEditorTests.swift)
exercise preset bounds, platform defaults, retained custom icons, stale
tickets, failed submissions and access loss. Custom icon entry, native
presentation and persistence remain outside this preview.
