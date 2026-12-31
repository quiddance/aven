# Scoped sidebar actions · QUI-561

The [Swift binding](../../core/Sources/AvenCoreDesktopBridge/DesktopSidebarIntents.swift) and [Rust controls](sidebar-view.md) are inactive. They share a byte contract. No production host, C export or command execution is added.

## Synchronous delivery

1. Keep one binding per mounted regular window on the workspace owner thread. Supply current window-local loaded tabs and temporary selection to `present`. Every call retires the previous presentation. Pass the returned UUID string and [transfer bytes](sidebar-transfer.md) together to `SidebarView::apply`. Never mix deliveries.
2. On failed reads, lock, scope loss, rejected delivery or teardown, retire the binding, clear the view with `None` and discard presentation data. Refresh on any change to the scoped inputs. Never queue, log or persist these messages.
3. For each click, pass [Intent::wire](../../platforms/desktop/sidebar-view/src/lib.rs) immediately to `resolve` with current local inputs. Version 1 uses ASCII `1|window|space|presentation|action`, uppercase hyphenated UUIDs and one exact suffix from `tab|id`, `pane|splitID|tabID`, `folder|id` or `new`. No terminator. A presentation can serve repeated clicks until invalidated.
4. Resolution compares the token, protected access revision, workspace revision, window row revision and local inputs. Even unrelated revision changes require refresh. A fresh [scoped projection](scoped-sidebar.md) must contain the requested visible target, including the exact split and pane pair. Failure returns no target. A match returns select-tab, toggle-folder or the New Tab browser command. A future host must use its usual command checks in the same window and turn. Never treat a result as authorization for later execution.

## Evidence

Source review on 31 December 2026 used the QUI-561 request, Aven `752ea523`, [workspace revisions and actions](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift), [browser commands](../../core/Sources/AvenCore/BrowserCommands.swift), [sidebar behavior](../../docs/UI_BEHAVIOR.md#essentials-pinned-sections-and-tab-rows) and [Eidos 75139a99](https://github.com/quiddance/eidos/tree/75139a99879b82c9dc2425cd019a1764b37e2025/crates/eidos).

[Headless controls](../../platforms/desktop/sidebar-view/tests/controls.rs) and [Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopSidebarIntentTests.swift) share [synthetic actions](../../platforms/desktop/sidebar-view/tests/fixtures/actions-v1.txt). Swift substitutes the live fixture window and presentation UUID. Checks cover stale nodes, hidden pins, split membership changes, window closure, Space switch and return, and lock followed by regrant. The last uses macOS synthetic protection. Windows SDK-backed protection, native integration and live input remain unverified.
