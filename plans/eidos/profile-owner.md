# Profiles download and browsing-data controls · QUI-692

## Sources and scope

Reviewed on 1 January 2027 at Aven `476af3a951d6`. The
[Settings reference](../../docs/UI_BEHAVIOR.md#settings),
[Mac Profiles pane](../../platforms/macos/Sources/AvenUI/ProfileSettings.swift),
[Windows download controls](../../platforms/windows/WinUI/ProfileDownloadSettings.h)
and [Windows profile header](../../platforms/windows/WinUI/ProfileSettings.h)
describe the selected profile, which may differ from the invoking Space.
[DesktopProfileSettings](../../core/Sources/AvenCoreDesktopBridge/DesktopProfileSettings.swift)
owns page destinations and routing. This is first-party source review.
Browser routing and visible controls are unchanged.

## Host contract

Use one [DesktopProfilePresentation](../../core/Sources/AvenCoreDesktopBridge/DesktopProfilePresentation.swift)
per Settings window. Obtain fresh navigation, admission, profile selection and
engine information before presenting and again on dispatch. Mint a fresh
selection generation on each switch, including a return to the same profile.
Bind engine reads to the requesting selection and advance the engine revision
when its state or capabilities change. Never relabel an earlier result with a
new generation. Omit unavailable or managed actions and refuse admission while
busy. On Windows a managed location blocks both download actions. A managed
prompt blocks the switch. Retire the presentation on dismissal.

Windows checks the live workspace, profile grant and access revision. Mac
supplies a fresh store snapshot with the result of
[AvenStore.isProfileAccessible](../../platforms/macos/Sources/AvenKit/ProtectedBrowsing.swift)
for the exact Settings profile. Advance the store revision on changes including
lock and unlock. A missing profile invalidates the action without fallback.

Only version, window, session, revision, style and supported ask, folder and
pages fields cross into the view. Supply an approved non-sensitive folder
basename or **Choose…**. A missing folder disables that capability. The owner
rejects blank labels, dot entries, controls, separators, colons, the selected
profile identifier and labels over 255 UTF-8 bytes. The host must keep paths,
profile metadata and engine dictionaries private.

The matching version 1 window/session/revision prefix is single-use. Accepted
effects carry the captured selection generation, profile and engine revision.
Pass that revision to the existing download callbacks. Revalidate selection,
authorization and revision on picker completion even after returning to the
original profile.
Page actions can open only the six browsing-data destinations. Clear Data
opens Chromium controls without deleting anything. No picker, page, preference
write or persistence operation runs here.

[DesktopProfilePresentationTests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfilePresentationTests.swift)
covers typed intents, omissions, protected access, selection changes, replay
and invalidation. The [Settings exercise](settings-panes.md) connects synthetic
requests to the shared owner for both styles. Live engine reads, picker completion, browser delivery, visual parity,
accessibility and motion remain unverified under the
[migration gates](../eidos-desktop.md#implementation-and-activation).
