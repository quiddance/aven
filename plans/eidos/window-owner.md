# Inactive Swift window owner · QUI-575

[DesktopWindowTransfer](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift) binds a regular workspace window to one root for its lifetime. The caller serializes all interaction on the owner thread. Use a new transfer for a new root. No client route uses it.

Each synchronous send consumes a window revision. A complete [window frame](window-frame.md) embeds the [sidebar](sidebar-intents.md) and [command](command-selection.md) encoders’ bytes unchanged. Refresh with the same live command bar while open. Omit it on dismissal and supply a new bar for a new opening or context. Only successful sends with current workspace and access revisions enable delivery. A rejected send invalidates admission. Stop input, discard queued intents, retire Find and successfully send a higher explicit clear or close the root before reuse.

The host supplies the current document identity and [Find owner](find-intents.md). Retire it before replacement. Seed each new generation with its session query and bind to the transfer’s root only after successful delivery. Commit authoritative replacements with the owner’s replace method after acceptance. Echo the latest ingested edit revision for count updates. A close retires that generation. Drain events in order and recheck eligibility before dispatching deferred navigation.

Version 1 expects the compact, key-sorted Rust event envelope. The Swift reader checks exact re-encoding and live window, Space and revision before passing the payload to its component resolver. Targets and effects still require owner admission before execution. No payload is logged or stored.

## Evidence

Reviewed 31 December 2026 using Aven `b64a0881`, the contracts above, the [Rust host](../../platforms/desktop/desktop-view/src/host.rs) and [Eidos #26 embedding limits](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos/src/embedding.rs). [Focused Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopRootFrameTests.swift) compare two synthetic presentations and a clear with [shared frames](../../platforms/desktop/desktop-view/tests/fixtures/window-v1.jsonl), substituting runtime window, sidebar token and session identities and normalizing JSON key order. They resolve [returned events](../../platforms/desktop/desktop-view/tests/fixtures/window-events-v1.jsonl) and exercise failed delivery, access changes, stale actions, edit and close. These checks do not establish native routing, focus or browser behavior.
