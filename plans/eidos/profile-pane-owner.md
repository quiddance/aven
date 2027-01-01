# Profiles pane · QUI-760

[DesktopProfilePane](../../core/Sources/AvenCoreDesktopBridge/DesktopProfilePane.swift)
combines the [picker](profile-picker-owner.md) and
[preferences](profile-owner.md) in one inactive Settings preview. The existing
owners still validate their own data and return typed requests. This preview
does not open dialogs, assign Spaces or save preferences.

## Refresh and actions

Create one pane for a Settings window. Supply fresh Profiles navigation,
admission, selection and engine observations. On Mac include the accessible
profile IDs from the same store sample. On Windows the live workspace controls
access. The pane derives the header from the body’s selection and source.

Apply both frames together. Each has its own session and the same window,
platform and positive revision. If either frame fails, clear both. Failed
attempts advance both revision counters together. Keep the existing per-frame
size limits and never mix parts from separate refreshes.

Before forwarding an action or validating a provider, check that both frames
still describe the current presentation. A changed roster invalidates a
preferences action. A changed engine invalidates a menu action. A matching
action consumes the pair even if its suffix is malformed. A delayed action
cannot consume a newer pair while its authority remains current.

After a selection request, use the returned profile and generation for the
whole pane. Fetch the newly selected profile’s engine observations before
publishing again. Other Settings pickers remain independent.

## Provider editor

The view may retain unsaved fields only when the body explicitly names the
preceding revision. Revalidate them after a refresh. An unchanged editor can
resume after a management request, an unrelated preference refresh or a
failed save. Every consumed frame discards its validation ticket. Reset the
draft after successful saving or explicit discard. A selection change, loss
of access or dismissal clears the handoff, including when a late validation
observes denial between presentations.

## Evidence

First-party review on 1 January 2027 at Aven 1b9f27c5 covered the
[Settings behavior](../../docs/UI_BEHAVIOR.md#settings),
[header](../../core/Sources/AvenCoreDesktopBridge/DesktopProfilePicker.swift)
and [preferences](../../core/Sources/AvenCoreDesktopBridge/DesktopProfilePresentation.swift).
[Pane tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopProfilePaneTests.swift)
cover paired revisions, cross-checks, action consumption, protected access,
provider revalidation and selection changes. Native behavior and live writes
remain outside these synthetic checks.
