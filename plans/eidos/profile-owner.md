# Profile preferences · QUI-692 and QUI-693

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
Bind engine reads to the requesting selection and advance each revision
when its state or capabilities change. Never relabel an earlier result with a
new generation. Omit unavailable or managed actions and refuse admission while
busy. On Windows a managed location blocks both download actions. A managed
prompt blocks the switch. Retire the presentation on dismissal.

Windows checks the live workspace, profile grant and access revision. Mac
supplies a fresh store snapshot with the result of
[AvenStore.isProfileAccessible](../../platforms/macos/Sources/AvenKit/ProtectedBrowsing.swift)
for the exact Settings profile. Advance the store revision on changes including
lock and unlock. A missing profile invalidates the action without fallback.

For the search engine menu, provide approved display names and unique provider identities.
Keep a stable identity for each provider and change it on replacement even
when the displayed name stays the same. Never send a keyword or URL in place
of a display name. The view receives only display names and the selected
index. The [engine](../../platforms/desktop/chromium/desktop.cc) maintains
independent native search and download revisions. Bind each observation
to the same selection generation, validate both revisions on dispatch and
pass the matching revision to its callback. The owner checks the ordered
identities again before dispatch and
rejects reselection. The Manage request uses the existing Search Settings
destination. Omit each unavailable capability. A missing provider menu does
not prevent an independently available suggestions switch.

Only the scoped frame and [supported fields](profile-controls.md) cross
into the view. Supply an approved non-sensitive folder
basename or **Choose…**. A missing folder disables that capability. The owner
rejects dot entries, separators and colons in folder names. All labels reject
blanks, controls, UUIDs and text over 255 UTF-8 bytes. The host must keep paths,
profile metadata and engine dictionaries private.

The matching version 1 window/session/revision prefix is single-use. Accepted
effects carry the captured selection generation, profile and corresponding
search or download revision. Revalidate selection,
authorization and revision on picker completion even after returning to the
original profile.

The optional custom command bar list is separate from that engine menu.
Only a host admitting the list for a unique, accessible selected profile
may supply the saved names and query templates to the view. Never log
templates or substitute them for engine display names. Resolve the
requested row against the same ordered providers and selection generation.
The typed request carries the selected target and provider identity.
Presenting the prompt and rechecking access before removal are host
responsibilities outside this preview.

The local Add Provider validator receives committed text for both fields.
Discard the previous proposal on every edit for the current revision.
The owner checks name uniqueness and query-template validity with
AvenCore and verifies the next presentation would still fit. A positive
token identifies one approved proposal for that revision. Zero disables
Add. A missing response means the owner cannot validate the request.
Recheck access, selection, the ordered saved providers and their exact
addresses before returning the proposal. Never send draft text in the
action or persist it as part of validation.

### Provider draft refresh · QUI-752

Reviewed Aven `1c4ce937` on 2 January 2027. The
[Mac editor](../../platforms/macos/Sources/AvenUI/SearchProviderSettings.swift)
keeps both fields in local state. The
[Windows editor](../../platforms/windows/WinUI/SettingsWindow.h)
revalidates on refresh and clears both fields after a successful Add.

In the inactive shared pane, `resumeProviderDraft` names the immediately
preceding published revision. The view may keep its local fields only
when that revision is still displayed in the same window and session.
The owner checks the navigation scope, host style, selected profile,
selection generation, protected access revision and provider capability.
Changes to other preferences do not reset the editor. Each refresh
invalidates the old Add token. Validate the retained fields again against
the new saved providers. Frames carry no unsaved name or address.

On a failed save, refresh normally. On a successful save or explicit
discard, pass `resetProviderDraft: true` to `present`. The 128 KiB Add
preflight uses this reset frame. If the optional resume field alone would
exceed the limit, publish the same revision without it and clear the
draft. The saved list and its actions remain available.

Even a late validation observes a lock or withdrawn admission. With
access intact, an old edit leaves the current Add token unchanged.
Dismissal retires the pane. Missing
capability, loss of access, selection changes and failed publication
break continuity, including during the wait for a save result. The Mac
host must report a lock or retire the pane even if it unlocks before
the next refresh.

### Other actions

The browsing-data links can request only their six destinations. Clear Data
opens Chromium controls without deleting anything. No picker, page, preference
write or persistence operation runs here.

[DesktopProfilePresentationTests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfilePresentationTests.swift)
covers typed intents, omissions, protected access, selection changes, replay
and invalidation. The [Settings exercise](settings-panes.md) connects synthetic
requests to the shared owner for both styles. Live engine reads, picker completion, browser delivery, visual parity,
accessibility and motion remain unverified under the
[migration gates](../eidos-desktop.md#implementation-and-activation).
