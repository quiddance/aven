# Desktop command submission · QUI-590

This opt-in Swift path accepts a result click on the inactive regular-window root.
Neither shipping client calls it. [Selection lookup](command-selection.md) remains
repeatable until submission. No wire changes, UI, C exports or browser execution.

On the owner thread pass the original envelope, current sidebar state and exact
current bar to `DesktopWindowTransfer.submitCommand(_:state:bar:admit:deliver:)`.
Use a dedicated bar per opening. Present or clear synchronously on replacement,
access loss and teardown. Never queue, log or persist events or submission values.

1. The root checks its current window, Space, revision, sidebar and bar identity.
   It only accepts command events. It does not send other events through Find.
   The inner transfer reuses the canonical selection decoder and checks enabled
   membership, typed identity, the complete projection and its stamp including
   access and native search mappings.
2. The owner checks current capabilities for the typed target in `admit`. This
   is a synchronous eligibility check. A refusal leaves the workflow unchanged.
   If admission refreshes or clears the root, the old event fails. The root and
   inner transfer repeat their checks after admission before changing a provider
   or producing any submission. The owner must invalidate on changes outside the
   projection and return false if its independent context has changed.
3. Consume the entire command presentation before calling the existing regular
   explicit-row submission. Frequent indices follow all list rows including
   New Document. A declined bar submission also requires fresh presentation.
   During both callbacks the root rejects nested submission. A successful return
   means the owner received the target, existing kind and value exactly once for
   that revision. It says nothing about later execution. Delivery is immediate,
   with no retained authorization. Provider selection changes the bar session.

Private windows, split submissions, Folio execution and modifier or keyboard
submission remain with their existing owners. No live navigation, account,
profile, file or service operation is verified. The synthetic Folio check covers
the typed exclusion alone. The protected Space test uses local non-Windows
admission. Windows encrypted-storage integration remains separate.

## Provenance

31 December 2026. Aven draft `546c057d`, QUI-569 and QUI-590.
Inspected `DesktopWindowTransfer.swift`, `DesktopCommandTransfer.swift` and
`DesktopCommandBar.swift` in `core/Sources/AvenCoreDesktopBridge`, including
the existing C entry point and explicit-row resolver. AvenCore
`CommandBarSession.submit` changes provider state on provider selection.
The new adapter reuses that resolver. Synthetic verification lives in
`core/Tests/AvenCoreDesktopBridgeTests/DesktopCommandSubmissionTests.swift`.
No visual parity or live client behavior is inferred.
