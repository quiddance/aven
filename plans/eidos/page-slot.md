# QUI-650 · Retained page slot

The inactive [regular window receiver](../../platforms/desktop/desktop-view/src/host.rs)
adds an opt-in `mount_window_with_page`. The host registers `space.aven.page`
version 1 before mounting. The [body](../../platforms/desktop/desktop-view/src/lib.rs)
keeps one flexible [native extension](../../platforms/desktop/desktop-view/src/page.rs)
beside the sidebar below the toolbar. Its label is empty. It accepts no input
events. The host owns native references and resolves keys within this window.

The [combined frame](window-frame.md) supplies the page through the accepted
toolbar. Properties are exactly eight bytes, the unsigned little-endian
navigation page key. Zero means hidden and unbound. The slot starts hidden.
Refresh and replacement keep its identity. Only complete accepted navigation
frames publish a positive key. Address-only frames, clear, current rejection
and undecodable envelopes revoke the slot. Decoded stale and foreign outer
frames leave it untouched. A failed snapshot does not flush the native host.
Stop input and confirm a newer clear or retire the host before reuse.

Omit `content.focus_page` for ordinary presentation. Only this mount accepts
that optional field. A request must be a positive UInt64 matching both the
retained visible key and the new validated navigation key. The Space must
stay the same and both editors must be absent in the new frame. Initial presentation,
replacement, hidden pages, explicit null and mismatches reject the request
and its current frame. After complete acceptance the receiver requests focus
once on the retained slot. It never implicitly requests focus on a key change.
The host must apply requests in order and revalidate the current target.

The [Swift owner](../../core/Sources/AvenCoreDesktopBridge/DesktopWindowTransfer.swift)
captures the current root, revision and toolbar page in a short-lived target.
Supply this target only on the next frame closing the editors. A different
owner, changed page, stale revision or still-present editor denies delivery.
The [paired check](../../platforms/desktop/desktop-view/examples/find_exchange.rs)
expects one focus command for that exact slot. A subsequent ordinary
refresh must emit none. This checks issuance. A native callback may run
later. Following the 31 December 2026 UTC Eidos consultation, the
experimental checker and both page probes use [Eidos #55](https://github.com/quiddance/eidos/pull/55)
at `847322c41277e3c894e9f09cf4c874f2057a10b2`.
A changed key, Space switch, returning editor or revocation cancels pending
focus on the wrapper before it can target a replacement child. No other
control loses focus and a normal same-page refresh does not cancel it.
This is independent of the shipping SDK pin.

On 31 December 2026 UTC, reviewed Aven `c7d245e4`, the combined frame contract,
Eidos `677b434` native extension, visibility and focus APIs and the Eidos team's
synthetic slot example. The [headless checks](../../platforms/desktop/desktop-view/tests/host.rs)
inspect creation, property bytes, visibility, input rejection, identity, scoped
focus requests and growth across two synthetic sizes for both host placements.
All 22 desktop tests passed offline with default and all features. Scoped
rustfmt and Clippy with warnings denied passed. The disposable target occupied
184 MiB. Actual focus, clipping, occlusion, native measurements, accessibility,
page attachment and browser behavior remain host verification work.
