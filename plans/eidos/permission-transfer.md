# QUI-582 · Synthetic permission choices

The inactive [Swift adapter](../../core/Sources/AvenCoreDesktopBridge/DesktopPermissionTransfer.swift)
binds one independently identified window to the [QUI-581 owner](permission-owner.md).
The host must read the request and its display strings atomically. A change
to requesting principal, embedded origin, permissions or document requires
a new request generation. Keep native identities and authorization in the
owner. Only synthetic strings were exercised here.

## Version 1

Pass each update with two positive UInt64 values outside the JSON. Capture
both at emission and preserve them through any queued delivery. The host
must retain the complete Swift stamp, including its per-transfer UUID.
The UUID stays out of the payload and prevents same-counter opens and
dismissals across windows and remounts.

- Revision increases on every update, even with identical labels. A fresh
  UUID token also invalidates older replies.
- Opening lifetime identifies the current visible group of choices. It
  changes on replacement or reopening after a clear. Publish a clear on
  close. A submitted choice consumes its revision. A rejected choice can
  retry with a fresh revision and token in the same still-visible opening.
  Zero bytes clear through the supplied lifetime. Discard the mount on
  terminal invalidation. Never reuse a retired transfer.
- The host uses the desired presentation flag to coordinate actual
  presentation. Explicit quiet open and dismissal are host operations.
  Refresh after opening and on native shown, capability and timing changes.
  Until the owner confirms visibility the choice payload stays empty.

A visible update carries JSON with integer `version` 1, canonical UUID
strings `window` and `token`, owner-provided `origin`, `message`, `allow`
and `block` strings, and Boolean `canDecide`. Omit absent `embedding`
and `once` strings. The temporary choice caption must agree with the
owner's grouped capability. Display text must be nonblank without control
characters except LF within message and embedding detail, preserving
[Windows grouped and delegated requests](../../platforms/windows/chromium/window.cc#L22516).
The UTF-8 frame limit is 1 MiB.

The only choice payloads are exact UTF-8 `1|WINDOW|TOKEN|allow`,
`1|WINDOW|TOKEN|allow-once` and `1|WINDOW|TOKEN|block`. Matching bytes
alone never authorize a reply. The current stamp, owner eligibility,
actual visibility, labels and native decision gate must still agree.
After synchronous close the existing owner rechecks the live request
before returning a target for immediate use. Host dismissal alone tolerates
the native decision delay expiring before or during close. All other
ownership checks remain in effect. No actions run here.

## Evidence and limits

Reviewed 31 December 2026 against Aven `0cb29716` and the Mac and Windows
owners recorded in QUI-581. [Shared synthetic frames](../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl)
use revisions 1–4 and lifetimes 1, 1, 2, 3. [Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopPermissionTransferTests.swift)
compare decoded fields after substituting fixture UUIDs for fresh choice
tokens. No real origins, grants, browser UI or production transport were
used. Native dismissal timing, asynchronous close and Lorica coordination
(QUI-550/551) remain separate qualification work.
