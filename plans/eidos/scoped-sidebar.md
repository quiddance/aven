# Window-scoped sidebar access · QUI-556

The inactive [Swift adapter](../../core/Sources/AvenCoreDesktopBridge/DesktopScopedSidebar.swift) reads [sidebar rows](sidebar-rows.md) for one regular window. No native route or C entry point changes.

## Call contract

1. On the workspace owner thread, collect organization selection and loaded tab IDs for the specific window and Space. Tag these observations with their runtime window ID and Space ID. Use the primary window's actual ID for primary reads. Restoration IDs and private windows are outside this API.
2. Request the snapshot for the destination window. A mismatched observations owner, missing child, changed Space, inaccessible Space or nested workspace visit produces no snapshot. Discard previous rows immediately on failure, lock, window retirement or context change. The returned value cannot revoke copies held by a caller. Never persist or log titles or paths.
3. Recollect observations when load or selection changes. The bridge uses the window's current active tab. [AvenCore](../../core/Sources/AvenCore/SidebarSnapshot.swift) scopes organization selection to the Space and applies the existing open-pin and hierarchy rules. Loaded IDs cannot make an inaccessible Space available. A genuinely empty Space still supplies structural rows.

## Verification and provenance

Reviewed on 31 December 2026 against Aven draft `116b689f`, the QUI-556 request, [workspace visitation and registration](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift), [regular windows](../../core/Sources/AvenCoreDesktopBridge/DesktopRegularWindow.swift), [Space grants](../../core/Sources/AvenCore/ProtectedSpaceAccess.swift) and [desktop authentication](../../core/Sources/AvenCoreDesktopBridge/DesktopSpaceProtection.swift). The existing workspace visitor already scopes the presented snapshot to one window and guards against nested access. A locked Space can still appear in that presentation with redacted contents, so the adapter separately requires the existing access grant.

Run the focused package tests with the repository's pinned Custos sibling and Swift 6.3 or newer.

```sh
swift test --scratch-path .local/swift-build --filter 'DesktopScopedSidebarTests|DesktopSidebarSelectionTests|SidebarSnapshotTests'
```

[Integration tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopScopedSidebarTests.swift) use disposable synthetic workspaces. They cover independent selection and pin visibility, a changed Space, closed and unknown windows, reentrancy and lock, grant and relock. The grant fixture uses the non-Windows bridge path. Windows SDK-backed authentication, real page loading, host delivery, rendering, accessibility and unchanged browser E2Es still require [qualification](../eidos-desktop.md#implementation-and-activation).
