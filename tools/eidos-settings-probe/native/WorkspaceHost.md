# AppKit workspace check · QUI-861

[WorkspaceHost.swift](WorkspaceHost.swift) mounts the [shared workspace](../src/workspace.rs)
with synthetic data. It exercises the regular Downloads header in the same
drawer as Archived Tabs and Spaces. The [Windows probe](windows/workspace.md)
uses the same fixture and a flyout handoff.

Use the [Mac download host link steps](Download.md#host-build) with
`WorkspaceHost.swift`, `WorkspaceProbe.h` and a separate WorkspaceHost output.
Verify the archive exports `aven_workspace_probe_create`. Stage the signed
executable, Aven_AvenKit.bundle, AvenIcons.ttf and its license in a disposable
Mac guest with isolated home and temporary storage, audio and clipboard
sharing disabled. Only run `./WorkspaceHost --guest-workspace` inside the
hidden guest. Require exit zero and `PASS AppKit workspace`.

After disclosure and the simulated Recent Downloads dwell, enter Downloads.
Require the blank **Search Downloads…** field and wide **Filter Downloads**
button with the 14-point template. The two day groups contain the original
synthetic rows. Enter `Interrupted`, then append `x`. Each edit sends one
`edit` marker. The first shows only Interrupted.zip under Today. The second
shows **No Matches**, the suggestion and the bold 48-point download icon.
Clear Search sends one `clear` and restores both groups. Verify the same
editor and filter throughout, then reject the detached Clear Search control.

Navigate to Archived Tabs, then Spaces and Back. Check the Downloads header
and results retire while the rail survives section changes. Reopening
Downloads must create fresh controls. Verify their removal on the direct
switch to Spaces and finish the existing tab and stale-target checks.

The 2 January 2027 fixture uses the existing [Library field](../../../platforms/desktop/library-view/src/field.rs)
and [shared Downloads results](../../../platforms/desktop/download-view/src/results.rs).
This verifies native editor and target-action behavior with fixed responses.
It does not open menus, run a real repository search, launch a browser,
access downloads or exercise physical pointer timing.

## Archived Tabs · QUI-862

After leaving Downloads, edit the archive field to a missing value.
Require the previous title to disappear and both **No Archived Tabs**
and its restoration hint to appear with the bold 48-point archivebox.
Clear restores the original result and removes both labels and the
decorative template. Require the same editor across these changes.
Continue with Spaces and Back. See [results](../../../plans/eidos/library-results.md#shared-empty-results--qui-862).

## Restore rows · QUI-864

Register the regular 16-point arrow.uturn.backward and bold 48-point
archivebox. Check the title, origin and age in the same enabled button,
its Restore Tab help and its decorative restore template. Verify that
the unavailable sibling is visible and disabled. See the [shared row](../../../plans/eidos/library-results.md#composed-restore-rows--qui-864).

## Restore proposal · QUI-866

After Clear, use AppKit target-action on the disabled Internal row and
then the enabled 東京 row. Require exactly one `restore` marker. Check
that all three result buttons remain visible and disabled. Retry them,
switch to Spaces and reject the detached buttons again.

The 2 January 2027 check follows [ArchiveHost.swift](ArchiveHost.swift)
and the [synthetic workspace](../src/workspace.rs). The marker confirms
proposal delivery only. No browser tab opens or archive record changes.
