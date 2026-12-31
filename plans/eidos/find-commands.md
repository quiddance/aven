# Retained Find commands · QUI-621

The inactive [desktop adapter](../../core/Sources/AvenCoreDesktopBridge/DesktopFindIntents.swift)
accepts the Find intent already resolved by AvenCore. Follow the
[scoped delivery contract](find-intents.md) on the window's owning loop.

- Resolve with the actual open state. After accepting a new field snapshot,
  call `bind` with the opening intent. Find requests field focus. Next and
  Previous start in their requested direction without continuing an old
  request or requesting focus. The original bind still opens Find.
- For a mounted field capture the source, generation, query revision and
  document at command time. Drain edits and check native eligibility,
  current document and marked text again before calling `perform`.
  A rejected command returns nil without affecting the field or renderer.
  A missing edit blocks commands until a newer accepted query or a fresh
  mount. Retire before replacing the document or root.
- Apply effects in order. Repeated Find keeps the same field on both
  platforms. macOS restarts the search and Windows retains the request.
  The host owns mount success, focus and renderer delivery. The resolved
  intent carries no identity or replay token. Deliver each native command
  synchronously once, without restamping queued input.

## Evidence

Reviewed 2026-12-31 at Aven d24e3d3f. [BrowserCommands](../../core/Sources/AvenCore/BrowserCommands.swift)
supplies direction, continuation and focus. [FindSession](../../core/Sources/AvenCore/FindSession.swift)
owns search and refocus policy. [DesktopFindIntentsTests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopFindIntentsTests.swift)
exercise workspace resolution, effect ordering, request lifetime and stale
or ineligible commands with synthetic data. No live shortcut routing, IME,
native focus, browser or renderer behavior was exercised here.
