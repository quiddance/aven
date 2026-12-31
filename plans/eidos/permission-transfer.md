# QUI-582 · Synthetic permission choices

The inactive [Swift adapter](../../core/Sources/AvenCoreDesktopBridge/DesktopPermissionTransfer.swift)
binds one independently identified window to the [QUI-581 owner](permission-owner.md).
The host must read the request and its display strings atomically. A change
to requesting principal, embedded origin, permissions or document requires
a new request generation. Keep native identities and authorization in the
owner. Only synthetic strings were exercised here.

## Version 1

Pass each update with two positive UInt64 values outside the JSON. Capture
both at emission and preserve them through any queued delivery.

- Revision increases on every update, even with identical labels. A fresh
  UUID token also invalidates older replies.
- Opening lifetime identifies the current visible group of choices. It
  changes on replacement or reopening after a clear or submitted choice.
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
characters. The UTF-8 frame limit is 1 MiB.

The only choice payloads are exact UTF-8 `1|WINDOW|TOKEN|allow`,
`1|WINDOW|TOKEN|allow-once` and `1|WINDOW|TOKEN|block`. Matching bytes
alone never authorize a reply. The current stamp, owner eligibility,
actual visibility, labels and native decision gate must still agree.
After synchronous close the existing owner rechecks the live request
before returning a target for immediate use. No actions run here.

## Evidence and limits

Reviewed 31 December 2026 against Aven `887894ff` and the Mac and Windows
owners recorded in QUI-581. [Shared synthetic frames](../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl)
use revisions 1, 2, 3 and lifetimes 1, 1, 2. [Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopPermissionTransferTests.swift)
compare decoded fields after substituting fixture UUIDs for fresh choice
tokens. No real origins, grants, browser UI or production transport were
used. Native dismissal timing, asynchronous close and Lorica coordination
(QUI-550/551) remain separate qualification work.
