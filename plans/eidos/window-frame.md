# Inactive window transport · QUI-574

[The Rust adapter](../../platforms/desktop/desktop-view/src/host.rs) mounts [desktop composition](desktop-view.md) in a fresh Eidos root. Call `mount_window` once with the regular window UUID obtained from the owner. Keep that root on its owner thread. The [Swift owner](window-owner.md) supplies frames and validates returned actions. The named factory is confined to the synthetic probe. No browser route, credential or durable state is introduced.

## Version 1 input

Send a complete UTF-8 JSON object over `eidos_ui_snapshot`. The required fields are `version` (1), `window` (the independently bound uppercase UUID), `revision` (a strictly increasing positive UInt64 assigned at production) and `content`. Explicit null content revokes the entire presentation. Missing content is malformed. See the [synthetic producer and tests](../../platforms/desktop/desktop-view/tests/host.rs).

An open frame supplies an object as content with the following fields.

| Field | Owner contract |
| --- | --- |
| `space` | Current Space UUID. |
| `sidebar_token`, `sidebar` | The current [presentation token](sidebar-intents.md) and the unchanged [sidebar object](sidebar-transfer.md) from that same read. |
| `find` | Optional object with positive `document` identity and `state` in the [existing Find format](find-component.md#shared-transport). Supply a visible panel, positive `generation` and `query_revision`. Start every new opening, Space or document with a higher generation and explicit `replace_query`, including an empty string to clear. A count update must echo the current edit revision without replacing text. An authoritative replacement within a generation advances the query revision. |
| `commands` | Optional object with `opening`, `session`, `revision` and `state`. Use the desktop revision of the first frame of this opening for `opening` and hold it constant. Start with a fresh transfer UUID on each new opening or context replacement. Supply the owner’s session and increasing command revision separately from the [unchanged command object](command-transfer.md) in `state`. Refresh this transfer for every complete frame containing commands. |

Omit or set either optional component to null to close it. Never reassign an earlier payload to a new opening. The adapter passes raw nested bytes to component decoders, preserving duplicate keys for rejection. Sidebar and command validation runs before any mount changes and again through the existing component APIs. This favors consistency over throughput during qualification.

## Rejection and revocation

A rejected frame does not establish a new presentation. In particular, a failed native snapshot is **not a clear**. The host does not flush failed snapshots. Stop routing input and discard pending intents on rejection or loss of access. Deliver explicit null content at a higher revision and confirm success before reuse, or close the root if delivery is unsafe or unsuccessful. Retire all associated Swift bindings. Never expose a previous presentation while attempting recovery.

## Events

Each Eidos host intent carries a JSON object containing `version`, `window`, `space`, the emitting desktop `revision`, `kind` and a UTF-8 string `payload`. Decode the outer envelope and forward the string’s exact UTF-8 bytes. For `sidebar` use the existing scoped binding, for `commands` use [selection resolution](command-selection.md), and for `find` use [Find intent delivery](find-intents.md) with the matching root and current document. Preserve order and revalidate the source before any effect. Never queue across replacements, log payloads, or persist query or display data. A failed edit send retains the shared Find transport’s navigation guard and error reporting.

## Evidence

Reviewed 31 December 2026 against Aven `e12f6107`, the component contracts above, [Eidos #26 snapshot and intent delivery](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/crates/eidos/src/embedding.rs) and the owner’s failed-snapshot flush requirement. The [desktop-view checks](desktop-view.md#evidence-and-limits) include byte-only ABI delivery to two synthetic roots, output envelopes, retained edits, duplicate and stale rejection, replacement and revocation. The separate Find and combined probes retain the [older pin](find-component.md#shared-transport). Windows ARM64 compilation does not qualify native application behavior. Host recovery, focus, accessibility, visual parity and browser execution remain unverified.

## Native probes · QUI-575

On 31 December 2026, isolated [AppKit](../../tools/eidos-settings-probe/Desktop.md) and [WinUI](../../tools/eidos-settings-probe/native/windows/desktop.md) hosts passed twice each with the same synthetic frames and all six event fixtures. The initial Windows probe used five distinct event fixtures. The revised Windows probe at `7fa41267` added the refreshed tab and checked all six in order, including the stale Find Next action after revocation. Two independent roots exercised control retention, updates, stale input rejection and retirement. The [Swift owner checks](window-owner.md#evidence) consume those fixtures separately. Neither native host connected a live workspace or Chromium page. Keep the browser route inactive pending QUI-536 and the existing acceptance checks.
