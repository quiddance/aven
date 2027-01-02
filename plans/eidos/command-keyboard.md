# Command bar keyboard submission · QUI-612

Inactive Swift companion to [explicit result submission](command-submission.md).
No new wire format, native route, key binding or browser action. Both entry
points share the regular window owner, bar, presentation, admission guard
and single-use delivery.

## Event contract

- Use a dedicated bar per opening and present every accepted edit, selection
  change and replacement. Clear on dismissal, access loss or disposal.
  Use `setEditorQuery` for committed editor text. Its UTF-8 comparison preserves
  canonical replacements such as changing one precomposed character to a
  base character plus a combining accent. The existing native query entry
  keeps its canonical equality check. Capture the emitting root's window, Space and revision with the command
  session UUID, inner revision and editor generation at dispatch. Never
  restamp a delayed event with the receiving root's current identity.
- `DesktopCommandKeyboard` takes Return or Tab and the original Shift,
  Control, Option/Alt and Command/Windows flags. Map the Rust editor's typed
  Submit to Return. Its generation starts at zero and increments per
  committed edit. The host owns Tab and supplies the same scope. Do not
  submit a key that arrived before the corresponding edit was presented.
- Call `DesktopWindowTransfer.submitKeyboard` synchronously on the owner
  thread. The editor callback must read the current bound native field and
  return nil if event preflight fails. Include the current generation,
  logical draft without offered suffix or preview, focus, marked text or
  composition, and pending Tab completion. Check these at dispatch too.
  Never queue or log the draft, result or callback. A focus loss, editor
  rebind or composition transition must invalidate pending events.
- Return uses the current enabled list row, including the initial selection,
  explicit arrow selection or offered New Document. The frequent strip
  never participates. Plain Tab after native completion handling uses
  AvenCore's provider resolution. The enabled provider can differ from the
  selected navigation row. Admission receives that actual target. No provider
  means no submission. Preserve native focus traversal where appropriate.
- Admission must synchronously verify independent host capabilities and
  invalidate on changes. Editor eligibility, exact UTF-8 draft, bar identity,
  root and command revisions, sidebar, projection stamp, rows and target are
  checked around admission. A refusal does not change provider state.
  Consume the presentation before implicit submission and deliver immediately.
  Nested keyboard or pointer submission is denied through delivery. Refresh
  after consumption, including a declined resolver. No execution is authorized
  by retaining the result.

## Native boundaries and evidence

Source review on 31 December 2026 at Aven `838beac1`. Mac
`AvenUI/CommandBarInput.swift` defers marked text. `CommandBar.swift`
handles newline selectors, plain insertTab and Option-only split for
destinations. Windows `WinUI/CommandBar.h` rejects composing input and
held Enter, uses Alt alone for split and offers completion before provider
Tab. Other Return combinations are ordinary only when routed as submission
by the host. The inactive path declines all Option/Alt-only Return events,
including Mac action and browse cases that can otherwise run directly.
Modified Tab remains native. Eidos Submit modifiers alone do not prove
repeat status, focus, composition or completion. Windows must verify the
original event's repeat flag before forwarding. A host lacking that fact
cannot enable this route. Native key dispatch and IME remain unqualified.

`DesktopCommandBar.swift` shares the existing implicit resolver and
`CommandCatalogRow.providerForTab` with the desktop entry point.
`DesktopCommandTransfer.swift` reuses the displayed projection checks.
Private and split bars and Folio results stay excluded. Synthetic
`DesktopCommandKeyboardTests` and `DesktopCommandSubmissionTests`
exercise the owner without native windows, browser execution or live
profile access.
