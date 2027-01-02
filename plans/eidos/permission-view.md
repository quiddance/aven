# QUI-582 · Site permission panel

[PermissionView](../../platforms/desktop/permission-view/src/lib.rs) mounts a
synthetic prompt in a single window. No application, permission service,
profile, engine or OS permission API is connected.

## Presentation and lifetime

Only the trusted [Swift owner](permission-owner.md) supplies a visible
presentation. Supply the window UUID at mount. Apply a complete v1 UTF-8
JSON object up to 1 MiB with canonical uppercase window and fresh token
UUIDs, origin, optional embedding line, message, allow and block titles,
optional once title and a boolean `canDecide`. See the exact
[fixtures](../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl).
Omit absent keys. Text must be nonblank. Reject control characters except LF in the
embedding and message fields. The [Windows owner](../../platforms/windows/chromium/window.cc)
uses line breaks for delegated embedding details and grouped requests.
Swift owns origin formatting, message wording, timing and availability.
Never feed page-supplied JSON to this view or log frames.

Each delivery carries a strictly increasing positive revision and a positive
opening number out of band. Increase the opening on replacement or reopening.
A malformed or stale update removes all controls. Retry with a new revision.
A zero-length delivery ends that opening. A new revision replaces the nodes
because a native click only identifies a node. This prevents an old click
from reaching a refreshed decision. The view remembers used tokens until drop.

An enabled choice consumes the active revision before synchronous delivery of
the revision, opening and ASCII `1|WINDOW|TOKEN|ACTION`. Actions are `allow`,
`allow-once` and `block`. A dropped or stale reply cannot reactivate that revision. Swift can still
publish a newer revision and fresh token in the same opening, including a
refresh already in flight when the user clicked.
Only Swift can revalidate a choice against the live request and close.
Dismissal, quiet admission, showing the panel, focus and teardown remain
host responsibilities. Clear the view on dismissal and drop it on teardown.

## Implementation evidence and limits

Reviewed Aven at `20f9fbc4` on 31 December 2026. The
[Mac panel](../../platforms/macos/Sources/AvenUI/PermissionBubble.swift)
places Block, optional Allow This Time and Allow in a trailing row.
[WinUI](../../platforms/windows/WinUI/PageActions.h) stacks stretched buttons
in reverse order. Both follow the origin, optional embedding line and
request. The component uses standard text and buttons from
[Eidos #29](https://github.com/quiddance/eidos/tree/6c0430434494c4ecaf0d569187dc5382a9f8a38e/crates/eidos).
The Mac origin uses semibold text and a heading role on macOS 26 and
later. The Windows origin remains ordinary text. Native wrapping, geometry,
button emphasis, colors, keyboard focus through replacement, motion and
assistive behavior still need qualification before activation.

[Eight headless tests](../../platforms/desktop/permission-view/tests/controls.rs)
use the shared synthetic fixtures from `1aba4907` to check text and hierarchy,
both button orders, disabled actions, scoped replies, stale nodes during
updates, recovery after a dropped reply, multiline text, teardown, malformed
data, replay and independent windows.
Run from the crate directory with the pinned Eidos checkout beside Aven.

```sh
cargo fmt --check
cargo test --offline --locked
cargo clippy --offline --locked --all-targets -- -D warnings
cargo check --offline --locked --all-targets --target aarch64-pc-windows-msvc
cargo build --offline --locked --target aarch64-pc-windows-msvc
```

These checks passed on the Mac host. The Windows check compiled the library
and checked test sources. Neither native prompt was launched.

## Isolated native checks · QUI-583

On 31 December 2026, [AppKit](../../tools/eidos-settings-probe/native/Permission.md)
at `734a6a2a` and [WinUI](../../tools/eidos-settings-probe/native/windows/permission.md)
at `7b3e3af8` each passed twice in isolated ARM64 guests. Both used
[the same four synthetic frames](../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl),
the [named factory](../../tools/eidos-settings-probe/src/lib.rs) at `8efe0b13`
and Eidos #29. Both verified native choice order, availability, multiline
text, detached controls and exact scoped decision bytes. The last decision
kept its original token and arrived after the controls cleared.

The Mac guest ran macOS 26.6.2 and reported the origin heading on the field
and its cell. AppKit also checked the delayed callback count before and after
each update. WinUI used separate active and retired surfaces to exercise
detached enabled buttons. These isolated controls never reached a browser,
permission service or real requester. Live prompt timing, asynchronous
dismissal, visible layout, keyboard navigation, screen reader output,
animation and visual comparisons with main remain open.
