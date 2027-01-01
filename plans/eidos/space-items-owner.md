# New Profile and New Folder in a Space · QUI-774

[DesktopSpaceItemEditor](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceItemEditor.swift)
is one inactive owner for two name forms. The trusted host fixes the
operation and addressed Space, including an inactive Space. Use a fresh
editor session when [Set Profile](space-profile-owner.md) proposes New
Profile… or the Space actions request New Folder. The editor never changes
the active Space, saves a profile, creates a folder on disk or reopens tabs.

## Authority

Use the same [window and target checks](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceAccess.swift)
as Set Profile. The host supplies the live window, addressed Space and
generation on its owner thread before every operation. Replace the
generation on document or source replacement, even when returning to the
same target. Retire on dismissal, access loss or replacement. Resample the
store identity, workspace revision and grants on Mac, advancing the revision
for workspace and access changes. Windows checks the primary or live child
window and its workspace, row, context and protection revisions.

Both previews require a regular window, one unambiguous Space and its
accessible, unchanged regular profile. Private windows and protected
Spaces, including unlocked ones, stay native. Neither form receives the
workspace, target IDs, other profile names or page data.

## Draft and proposal

Use the [profile name protocol](profile-editor-owner.md) in create mode
without a profile list. The trusted mount selects the operation. The
[shared editor](../../core/Sources/AvenCoreDesktopBridge/DesktopNameEditor.swift)
starts with an empty name and validates the latest committed draft. Each
current edit invalidates the previous ticket. Names allow up to 16,384
UTF-8 bytes without control characters, with an additional 4096 UTF-16
code unit limit on Windows. Frames are capped at 64 KiB.

* Assigned Profile calls [addProfile](../../core/Sources/AvenCore/WorkspaceCommands.swift)
  with the addressed Space on a workspace copy. The proposal includes the
  trimmed name and the default profile icon, `person.crop.circle.fill` on
  Mac and nil on Windows. Actual assignment and unload checks remain native.
* New Folder calls [addFolder](../../core/Sources/AvenCore/WorkspaceCommands.swift)
  on the copy and returns the [root folder](../../core/Sources/AvenCore/FolderTree.swift)
  name. Nested and live folders remain outside the preview.

A valid save consumes its ticket. Mac closes immediately. Windows can
present the exact failed submission again with the raw name, a new
revision and no reusable ticket. Retire on success. Cancel retires either form.

Reviewed Aven `b1b3c676` on 1 January 2027 UTC using
[design](../../DESIGN.md), [UI behavior](../../docs/UI_BEHAVIOR.md),
[Mac Space settings](../../platforms/macos/Sources/AvenUI/SpaceSettings.swift),
[Windows Spaces Manager](../../platforms/windows/WinUI/SpacesManager.h) and
[manager operations](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSpaceItemEditorTests.swift)
cover both forms, stale actions, authority, cancellation and retry.
Native presentation and persistence are outside these checks.
