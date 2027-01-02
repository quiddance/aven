# Sidebar rows · QUI-555

[SidebarSnapshot](../../core/Sources/AvenCore/SidebarSnapshot.swift) projects the regular sidebar of one validated, accessible Space. AvenCoreDesktopBridge and the other Swift package targets can consume the same immutable values. This draft adds no browser route, persisted state, C ABI or Eidos dependency.

## Inputs and identity

The caller supplies the window's current Space, open tab IDs and temporary organization selection. It must enforce access before projecting and discard snapshots on lock. Titles and folder paths are private display data. Keep them out of logs.

- Standalone Essentials come first. [SidebarRows](../../core/Sources/AvenCore/SidebarProjection.swift) supplies pin and folder order, the divider, New Tab and regular rows. The internal end-of-pins marker has no visible row. Empty Spaces retain the divider and New Tab.
- Row keys combine Space ID, item kind and model identity. Reordering, renaming or moving a tab between sections keeps its key. A [split](../../core/Sources/AvenCore/SplitLayout.swift) occupies its anchor's position and uses the split ID even when the anchor changes. Each ordered pane carries its own tab ID and active and organization selection flags.
- [TabSelection](../../core/Sources/AvenCore/TabSelection.swift) filters a copy of the temporary selection to this Space's tabs. The model's selected tab supplies active state independently. A hidden selected pin creates no substitute active row. Existing click and range policies remain with their current owners.
- Space collapse hides the pin section. In a collapsed folder, only paths to open pins remain visible. Folder rows carry effective disclosure, name and [full path](../../core/Sources/AvenCore/FolderTree.swift). Depth counts ancestors without a platform indentation cap.

## Basis and checks

Reviewed 31 December 2026 against Aven draft `93ddcefc`, [sidebar behavior](../../docs/UI_BEHAVIOR.md#essentials-pinned-sections-and-tab-rows), [nested folders](../../docs/UI_BEHAVIOR.md#nested-pinned-folders), [Mac rows](../../platforms/macos/Sources/AvenUI/TabSidebar.swift) and [desktop bridge rows](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift). The Mac view also supplies transient disclosure during transitions. The bridge currently emits a representative regular tab per split. Keep those native contracts until adapter qualification.

[Pure tests](../../core/Tests/AvenCoreTests/SidebarSnapshotTests.swift) exercise synthetic window selection, empty and collapsed Spaces, nested and flat pins, hierarchy changes and split identity. Run the Swift test filter `SidebarSnapshotTests|FolderDisclosureTests|NestedFolderTests|TabSelectionTests|PinnedOrderTests`. The snapshot represents settled data. Adapter delivery, transient state, input handling, platform styling, accessibility, motion and both live browsers remain unverified under the [activation gates](../eidos-desktop.md#implementation-and-activation).
