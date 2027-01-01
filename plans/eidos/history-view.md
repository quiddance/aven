# Shared History sheet · QUI-753

[HistoryView](../../platforms/desktop/library-view/src/history.rs) is an
inactive shared presentation for macOS and Windows. For each authorized sheet
opening, mount it once with a new session and a local action sink. The host
owns the selected regular profile, lookup, page offset, date formatting,
access checks and dismissal. Keep that scope fixed until the sheet closes.
The view has no store, browser connection, search field or query.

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
A missing, malformed, mismatched or replayed delivery removes all controls.
Drop the view when the sheet closes.

## Layout and requests

The header and footer stay outside the scrollable list. A fresh presentation
rebuilds the viewport and controls. Visits show a single-line title, secondary
address and trailing date. Each row has one accessible name combining those
three fields in order. Status text replaces visits during loading, failure and
empty results. The decorative loading indicator animates only when the host
reports reduced motion off. The view requests no focus or transitions.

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
stale controls. Native presentation, scrolling, keyboard focus, speech and
appearance on each host remain unverified. Search and live integration are
separate work.
