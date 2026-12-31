# Desktop command selection · QUI-569

The inactive [desktop root](desktop-view.md) can return a current command click to its [Swift presentation owner](command-transfer.md). The result is a typed `DesktopCommandRows.Target` for immediate inspection. It performs no submission, navigation, persistence or browser routing. It never applies the clicked selection or changes focus. A fresh projection can reconcile an existing preview through the normal session logic. The existing browser owner retains all execution policy.

For a regular-window result click, the [submission adapter](command-submission.md)
rechecks the original event and consumes a current presentation. Keep lookup
separate from execution. The host must admit the action before submission.

## Synchronous contract

1. Open a dedicated `DesktopCommandTransfer` for the current bar and bind its unique UUID to the result mount. Keep the opening, window and Space together. Retire the transfer before replacing or dropping that route, including access loss. Never attach an old transfer to a new mount.
2. On the owner thread pass the original `CommandEvent` to `DesktopView::command_selection`. Rust checks the originating route, current revision and enabled membership before emitting optional bytes. Discard absence. Never reconstruct or retag a callback.
3. Pass the bytes directly to that transfer’s `resolve`. The Swift owner checks the opening, revision, group, handle and enabled state. It compares all newly projected rows, including order, typed identity, text and selection, with its last successful presentation. It also checks window row, workspace and protection revisions and the native search mapping. An unchanged search title can hide a changed destination. A failed freshness check invalidates the retained presentation until refresh.
4. Treat any missing target as a rejection. Resolution is a read of current eligibility, not single-use authorization. Do not queue or replay events. A later execution adapter must independently recheck the browser context, including Folio generation and native search or split eligibility. Never log or persist transfers, handles or resolved targets.

The [two synthetic examples](../../platforms/desktop/desktop-view/tests/fixtures/command-selection-v1.jsonl) show the complete v1 compact JSON object. Fields are sorted by name. `handle` and `revision` are positive UInt64 integers, `kind` is `result` or `frequent`, `session` is the uppercase UUID and `version` is 1. No titles, query text, indices or URLs cross this return path. The 160-byte input bound covers the longest canonical event. Swift decodes and reencodes with Foundation to reject duplicate or unknown keys, alternate number forms and extra bytes.

## Verification and provenance

Reviewed 31 December 2026 against Aven drafts `c840e8d7` and `229e8eb6`, QUI-569, [command bar behavior](../../docs/UI_BEHAVIOR.md#command-bar), [shared row enumeration](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandBar.swift), [sidebar lifetime checks](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarIntents.swift) and [Find intent decoding](../../core/Sources/AvenCoreDesktopBridge/DesktopFindIntents.swift). The [Rust encoder](../../platforms/desktop/desktop-view/src/lib.rs) uses the existing Serde JSON dependency. The [Swift resolver](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandTransfer.swift) retains only the current projection and its validation state in memory.

[Rust composition tests](../../platforms/desktop/desktop-view/tests/composition.rs) compare real headless click outputs with the fixture and reject superseded events. [Swift transfer tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopCommandTransferTests.swift) replace only the synthetic session UUID, check both groups, recover the original hidden address locally and reject malformed, disabled, changed and retired selections. Use the [desktop composition checks and Eidos pin](desktop-view.md#evidence-and-limits) plus the pinned Custos sibling.

```sh
swift test --scratch-path .local/swift-build --filter 'DesktopCommandTransferTests|DesktopCommandRowsTests|DesktopCommandRankingTests|DesktopCommandCatalogTests|CommandSplitReturnTests|CommandDecorationTests'
```

Windows ARM64 Rust checks do not exercise Foundation on Windows. Native host delivery and browser integration remain unverified.
