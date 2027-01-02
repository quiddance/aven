# Web Quick View actions · QUI-798

The inactive [shared rail](../../platforms/desktop/settings-view/src/quick_view.rs)
uses the Aven icon catalog and Eidos buttons for Close Quick View,
Maximize Quick View and, where available on Mac, Open in Split.
The [owner](../../core/Sources/AvenCoreDesktopBridge/DesktopQuickViewActions.swift)
uses a regular selected tab’s registered web preview. It consults AvenCore
for the destination and split decision. A Mac session can highlight Close
with its dismissal hint. Windows can show a disabled Maximize button
when the host supports promotion but cannot transfer the page.

## Handoff

Supply a single current observation of the owning window, Space, tab,
registration, page, permissions and document. Admit only an unlocked,
visible preview without an outstanding prompt, close or promotion.
Rotate the document token on every commit and the generation on
readmission. Retire both the owner and the mounted rail on invalidation.
Each opening has its own session. Only labels, capabilities and delivery
metadata reach the view. The first click removes every action.
Recheck against live state before using the resulting proposal. None of
these checks executes a command or changes selection.

On Windows, returning to tab A after opening preview B can restore A
without registering A again. [WorkspaceBridge](../../core/Sources/AvenCoreDesktopBridge/WorkspaceBridge.swift)
checks the exact child, owner, window, page and closing state. It rejects
ambiguous registrations. The caller also checks selection and admission.

## Limits and verification

QUI-802 uses [Eidos #63](https://github.com/quiddance/eidos/pull/63) at
`cf2ad929` to hide inactive actions from assistive technology during
transitions. The preview also disables them. An active Windows rail keeps
disabled Maximize exposed. On Mac the confirmation uses the accent at
35% opacity with a six-point radius. Reviewed Aven `a0e4d3a8` against
the native sources below on 2 January 2027 UTC. Tests inspect the shared
commands. Compact Windows placement, Mac materials, actual tint, glyphs,
focus and screen reader behavior still need native comparison. The host retains presentation, dismissal shortcuts, page transfer,
motion and reduced motion. No private, media or download preview is activated.

First-party sources on 2 January 2027 UTC were Aven main `1e654a7d`,
[QuickView.swift](../../platforms/macos/Sources/AvenUI/QuickView.swift),
[QuickView.h](../../platforms/windows/WinUI/QuickView.h) and
[Windows page ownership](../../platforms/desktop/chromium/desktop.cc).
At `96c3601e`, [Swift](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopQuickViewActionsTests.swift)
checks retained sessions and revocation. [Rust](../../platforms/desktop/settings-view/tests/quick_view.rs)
checks layout, accessible details, disabled controls and stale callbacks.
The [Swift fixture](../../tools/eidos-settings-check/main.swift) and
[Rust fixture](../../platforms/desktop/settings-view/examples/search_exchange.rs)
exercise five proposals across both platforms, including background
registration checks in the separate Swift tests. No native appearance
comparison or actual transfer is claimed.
