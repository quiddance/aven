# QUI-659 · Committed command edits

Reviewed 31 December 2026 UTC at Aven `69bed463` against the
[command bar behavior](../../docs/UI_BEHAVIOR.md#command-bar),
[design principles](../../DESIGN.md), [keyboard admission](command-keyboard.md),
[editor lifecycle](command-editor.md) and the existing
[Rust editor events](../../platforms/desktop/command-view/src/editor.rs).
The current Rust editor emits the displayed revision and advances its
generation for each committed edit. Marked text stays in the field.

The inactive [window owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
accepts a fresh local UUID as `commandEditor` on presentation. Keep it
constant for that field and opening across result refreshes. Rebinding
starts a new transfer. Omitting it preserves existing host behavior.

Capture the issuing root reference, window, Space, root revision and editor
identity when routing the event. Use the emitted session, result revision
and generation. Never stamp delayed input with newer evidence. Call
`commitEdit` synchronously on the owner thread. Supply the committed string
in memory only. The editor callback must independently read the bound field,
its identity, logical draft, generation, actual focus and composition state.
Return nil on host refusal or if a different field owns the keyboard.
Keep the raw input callback local and synchronous. Treat result frames
as sensitive because visible row titles can include the query.
Invalidate the opening on access loss, a lost edit or a field replacement.

The owner checks scope before and after sampling. Nested edits and submissions
are refused. The [bar](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandBar.swift)
requires an accessible regular context and uses byte-exact draft replacement.
The [transfer](../../core/Sources/AvenCoreDesktopBridge/DesktopCommandTransfer.swift)
accepts consecutive generations starting at one. Multiple edits may use one
displayed result revision. Each accepted edit retires the current row and
keyboard actions even for identical bytes. Refresh from the latest lookup
and return results with the generation captured for that lookup. Close
terminal openings immediately. When a provider is selected with Tab,
the owner resets the query. Bind a new editor ID and seed the new
opening with the empty draft. The old field cannot issue another edit.

The [paired checker](../../tools/eidos-command-check/main.swift) reads the
existing marker and supplies the known synthetic draft and editor facts
locally. [Owner tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopCommandKeyboardTests.swift)
cover wrong identities, replay, reentrancy, field state, byte distinctions,
retirement and continuing edits. Scoped lint and formatting passed. Swift
and paired execution belong to the shared verification build. Native focus,
composition and keyboard routing remain unverified. No live route changed.

## Dismissal while results are pending

Only an editor-bound presentation adds `content.commands.generation`, the
unsigned generation for the issued result, initially zero. The editor ID
stays local. Changing it creates a fresh session. The editor's backdrop
uses `2|SESSION|OPENING|REVISION|GENERATION` with the last displayed command
revision and current committed generation. After typing and before refresh,
the owner checks an opaque marker for the current lookup and live access
instead of requiring retired rows. A delayed pre-edit dismissal cannot close
the newer draft. After refresh, ordinary row projection validation applies
again. Openings without an editor retain [v1 dismissal](command-dismiss.md).

## Opening and refresh checks

The 31 December review of Aven `160e1b7d` found two admission gaps. A split
bar could present an editor that would reject every edit. Also a direct
query replacement could be attributed to the previous editor generation.
Editor-bound presentation now checks regular bar eligibility and an opaque
lookup identity on the initial frame, on refresh and at dispatch. Only a
checked edit advances the binding to a replacement lookup. An external
replacement requires a new opening initialized with the current draft.
Split presentations without an editor keep their existing row path.
