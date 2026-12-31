# Desktop command rows · QUI-560

The inactive [Swift projection](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandBar.swift) uses the same row enumeration as the desktop C visitor. No new C entry point, submission API, browser route or renderer is enabled.

Call `projectedRows(includeFrequent:)` on the owning thread of a dedicated command bar session. This is a refresh of that session’s displayed rows, just like a visit. Keep the strip option consistent for the life of a presentation. The list includes the session’s selection, including disabled rows when selected. Frequent sites are separate and never selected. Use the full row ID for diffing within a live lookup. It combines a session-local lookup scope with the typed target, so an inserted result can change positions without changing the selected suggestion’s identity. The target alone does not authorize an action.

Refresh after query, selection, reply or model changes. A missing snapshot means discard the rows. Reopen after a context change, lock or window retirement. An empty list is valid. Previously returned values cannot be revoked. Keep them in memory only and never log IDs, search text, titles or addresses.

## Verification and provenance

Reviewed 31 December 2026 against Aven draft `16901056`, QUI-560, [command bar behavior](../../docs/UI_BEHAVIOR.md#command-bar), [session selection and lookup ownership](../../core/Sources/AvenCore/CommandBarSession.swift) and [window revisions](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift). The existing session reconciles previews after a reorder and rejects replaced requests. The bridge supplies the existing enabled state and displayed text. Legacy IDs include strip positions and omit some destination identities, so the projection reads typed targets from the same displayed results.

[Non-UI tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopCommandRowsTests.swift) compare catalog rows with the C visitor, exercise late history after suggestions and reversed requests, and check preview removal, retired windows, session, split, profile and strip isolation. Use the pinned Custos sibling and Swift 6.3 or newer.

```sh
swift test --scratch-path .local/swift-build --filter 'DesktopCommandRowsTests|DesktopCommandRankingTests|DesktopCommandCatalogTests|CommandSplitReturnTests|CommandDecorationTests'
```

Live integration, platform rendering, accessibility and browser tests remain outside this [inactive slice](../eidos-desktop.md#implementation-and-activation).
