# Edit Pinned Page owner · QUI-775

[DesktopPinnedURLEditor](../../core/Sources/AvenCoreDesktopBridge/DesktopPinnedURLEditor.swift)
is an inactive editor for an ordinary saved pin in an addressed regular
Space, including an inactive Space. A save proposes the Space ID, tab ID and
validated saved address. It never changes the workspace, navigates a page,
replaces the address from the current page or invokes an OS service.

## Opening and authority

The host binds the window, Space, tab and opening generation. Resample
admission, scope and [access](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceAccess.swift)
on the owner thread for each operation. Retire on dismissal, source
withdrawal or document replacement. Use a new generation on rebind.
Mac supplies the store identity, revision, workspace, private status and
profile grants. Advance its revision on workspace or access changes.
Windows uses the live primary or child window, workspace, rows, context
and access revisions and the manager's tab conflict checks.

Require an unambiguous ordinary pin and access to both its Space and its
effective browsing profile. Exclude protected Spaces, Essentials, managed
live items and native Folios. Changed authority, pin eligibility, folder,
profile binding or saved or current address retires the form. The host
must also withdraw admission when its presentation can no longer edit
the row. This preview conservatively retires on unrelated revisions too.

## Draft and result

Use the [name editor](../../core/Sources/AvenCoreDesktopBridge/DesktopNameEditor.swift)
in edit mode without profile choices. Only the initial saved address, or
the current address when there is no saved one, enters the name field.
Use the existing [ticket protocol](profile-editor-owner.md) and keep the
target IDs outside the wire. Never log addresses or failed drafts.

Validate every committed edit, including the initial address. Each current
edit invalidates previous tickets. Try [editPinnedURL](../../core/Sources/AvenCore/WorkspaceCommands.swift)
on a value copy. Mac uses [BrowserEditorInput.pinnedURL](../../core/Sources/AvenCore/BrowserPresentation.swift).
Windows also requires the [manager's web address check](../../core/Sources/AvenCoreDesktopBridge/DesktopSpacesManager.swift),
which excludes credentials and non-web schemes. Invalid input grants no
ticket. The proposal carries the resulting URL's absolute string.

The preview rejects controls and drafts beyond 16,384 UTF-8 bytes or
4096 UTF-16 code units on Windows. The UTF-8 cap applies on both hosts.
This is stricter than the Windows manager bridge's 65,536-byte text limit.
Never truncate. A valid Mac submission closes immediately. Windows can
restore the raw draft only for an exact failed submission with unchanged
authority. A retry requires a new revision and ticket. Retire on success.
Cancel retires the editor on either platform.

Reviewed Aven `e9f755ea` on 1 January 2027 UTC using
[design](../../DESIGN.md), [UI behavior](../../docs/UI_BEHAVIOR.md),
[Mac sidebar](../../platforms/macos/Sources/AvenUI/TabSidebar.swift)
and [Windows Spaces Manager](../../platforms/windows/WinUI/SpacesManager.h).
[Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopPinnedURLEditorTests.swift)
cover address fallback, host validation, access, stale events, dismissal
and retry. Native presentation, persistence and page behavior remain
outside this preview.
