# Shared History sheet · QUI-753

[HistoryView](../../platforms/desktop/library-view/src/history.rs) is an
inactive shared presentation for macOS and Windows. For each authorized sheet
opening, mount it once with a new session and a local action sink. The host
owns the selected regular profile, lookup, page offset, date formatting,
access checks and dismissal. Keep that scope fixed until the sheet closes.
The plain mount has no editor. Neither mount has a store or browser
connection.

## Presentation

Apply a fresh positive revision and a JSON object of at most 2 MiB.
The following fields are required. Extra fields and explicit nulls are invalid.

| Field | Value |
| --- | --- |
| `version` | Integer 1 |
| `session` | Canonical uppercase UUID matching the opening |
| `revision` | Unsigned 64-bit integer matching the delivery |
| `profile` | Approved display name up to 255 UTF-8 bytes, empty only while unavailable |
| `state` | `loading`, `failed`, `unavailable` or `ready` |
| `rows` | At most 100 ordered visit objects |
| `earlier`, `clear`, `newer`, `older` | Booleans supplied by the owner |

Each visit has exactly `title`, `address` and `visited` strings of at most
4,096, 16,384 and 255 UTF-8 bytes respectively. All display strings must
be nonblank and free of control characters except for the unavailable
profile's empty name. The owner supplies the display title, approved
[HistoryMatch](../../core/Sources/AvenCore/HistoryMatch.swift) URL and
formatted date. Never log or persist these frames. Keep profile identifiers,
lookup terms and the extra visit used to detect another page with the owner.

Only ready pages can contain visits. Older requires 100 displayed visits and
the owner's explicit flag. Loading and failure can retain Newer and the two
history commands. Unavailable requires all flags false and no visits. Its
heading is **History**, with **Profile unavailable** and only **Done**.
A missing, malformed or mismatched delivery removes all controls. A replay
also clears the plain presentation. Drop the view when the sheet closes.

## Optional search · QUI-754

Use `HistoryView::mount_with_search(ui, session, edit, emit)` for a searchable
sheet. Every frame, including unavailable, must also carry `generation`, an
unsigned 64-bit integer starting at zero. Omit it for the plain mount. The
first authorized page requests focus for **Search history** between the
heading and results. The [Library field](library-field.md) keeps the same
editor and text across page, status and result changes without refocusing.
Delete the contents to clear. There is no separate clear button.

Each changed committed edit immediately removes the results and footer
and disables prior actions, including Done and Escape. The local callback
receives the session, next generation and committed text. Never serialize
the query in the frame or action wire. Marked edits do not advance the
generation. The owner verifies access and live input, resets paging and
starts the lookup. It can accept consecutive edits before sending a fresh
page. Apply results after the callback returns. Supply a loading page to
restore Done and Escape while the lookup runs.

A well-formed delayed page from an older generation or previously applied
revision of the same generation is ignored. A future generation, invalid
current delivery or dismissal retires the whole opening. Refusing an edit
or showing unavailable instead retires the editor and forgets the draft.
A refusal leaves the generation at the last accepted edit, initially zero.

After either kind of access loss, the owner can still send a strictly newer
unavailable page at that generation. Each such page binds Done and Escape
to its own revision and revokes the previous dismissal controls. No visit,
profile detail or editor can return. Open a new session to search again.

## Layout and requests

The header and footer stay outside the scrollable list. A fresh presentation
rebuilds the viewport and controls. Visits show a single-line title, secondary
address and trailing date. Each row has one accessible name combining those
three fields in order. Status text replaces visits during loading, failure and
empty results. The decorative loading indicator animates only when the host
reports reduced motion off. The sheet requests no transitions.

Every action consumes the entire revision before emitting ASCII
`1|SESSION|REVISION|ACTION`. Refresh after any refusal. Done and Escape
request `done`. **Earlier History** sends `earlier` and **Clear Recent
History…** sends `clear`. Omit each unavailable action. **Newer** and
**Older** send `newer` and `older` and are disabled at their limits.
Selecting a visit sends `open|INDEX` with its zero-based decimal position.
The owner must recheck the opening, revision, profile and permissions before
resolving the index or asking for destructive confirmation. The view neither
opens destinations nor deletes visits.

## Basis and limits

Reviewed Aven `9239b240` on 2 January 2027. The macOS
[ProfileHistorySheet](../../platforms/macos/Sources/AvenUI/ProfileHistorySheet.swift)
and [History behavior](../../docs/UI_BEHAVIOR.md#aven-profile-history-on-macos)
supply wording, layout, navigation and paging behavior. Both proposed hosts
use the same component. [Headless tests](../../platforms/desktop/library-view/tests/history.rs)
cover valid and invalid states, limits, action scoping, shortcut dispatch and
stale controls. The QUI-754 tests cover one
focus request, preedit, committed deletion, consecutive edits, delayed pages
and retirement.

## Native checks

QUI-757 on 1 January 2027 UTC used the same synthetic [sequence](../../tools/eidos-settings-probe/src/history.rs)
and Eidos `b27be025` on both hosts. Each run starts with one visit, enters
`x`, receives loading and empty results, clears the query, invokes the
restored row, loses access, receives a second unavailable snapshot and closes
with Done. The fixture accepts
only the expected edit generations, row index and action revisions.
No browser, user store, real navigation or deletion participates.

- [AppKit](../../tools/eidos-settings-probe/native/HistoryHost.swift) at `74f2694a` passed twice
  in a hidden Mac guest. The key window retained the same editor and first
  responder until access loss. Detached visit buttons could no longer act.
- [WinUI](../../tools/eidos-settings-probe/native/windows/HistoryHost.cpp) at `90781478` passed
  twice in the Windows ARM64 guest. Programmatic TextBox changes preserved
  field identity. Automation peers invoked the visit and Done. Clear,
  Newer and Older were present while authorized and gone on access loss.
  The window stayed hidden.

Both ARM64 probes were built on the Mac. Run the Mac probe only in the test
guest with `--guest-history`. The Windows probe uses the hidden host fixture.
These checks leave Windows focus and keyboard input, native composition,
scrolling, speech, motion, pixel comparison and live integration open.
