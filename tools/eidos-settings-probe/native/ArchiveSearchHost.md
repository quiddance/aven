# QUI-666 · Archive search in AppKit

[ArchiveSearchHost.swift](ArchiveSearchHost.swift) adds a guest-only
focus exercise alongside the unchanged [windowless rows check](Archive.md).
It uses [the synthetic factory](../src/archive_search.rs) with a 480 × 600
root and [fixed data](../tests/fixtures/archive-v1.jsonl). No profile,
restore service or live archive is involved.

## Expected journey

1. Start with a neutral pane as first responder. Apply `initial` and
   require the three named rows with the middle one unavailable. Opening
   the empty search field must leave the pane focused.
2. Focus the native field and commit 東京. Require `edit:1`. Attempt
   the disconnected original row. Select the second character and send
   `match` and `refresh`. Both must keep the same field, field editor,
   query and UTF-16 selection with one matching result.
3. Append x and require `edit:2`. Attempt the stale match and check
   **No Archived Tabs** on both `empty` and `empty-again`, matching
   the Mac empty heading in Aven `f7c1719f` LibraryView.swift.
4. Move focus to the pane before activating **Clear Search**. Require
   `clear:3` and focus on the same empty field without a compensating
   focus call. Apply `reset` and recheck all three rows. Retired buttons
   must remain detached with no action or target.
5. Only the fresh first row may produce the in-memory `restore:3`
   marker. Apply `close`, check detachment, try the stale button and
   reject further snapshots after host closure.

## Execution and limits

Use the Mac host build procedure in [Archive.md](Archive.md) with the
matching Eidos #61 checkout (`ce3c7a2b74a62684559bd1bfd017007b98723668`), `ArchiveSearchProbe.h`, `ArchiveSearchHost.swift`
and an arm64 archive exporting `aven_archive_search_probe_create`.
Sign on the host. Stage only the verified executable and run
`./ArchiveSearchHost --guest-archive` in the disposable Aqua guest
started with `--no-graphics --no-clipboard --no-audio`. Use separate
temporary homes and verify exit zero and `PASS AppKit Archive search`
on each launch. Retire the transfers and stop the owned guest.

Reviewed 1 January 2027 against Aven `3ff61fe3` (ArchiveHost.swift,
PageSlotHost.swift, CommandHost.swift and the shared library-view
search implementation), the QUI-666 factory protocol and Eidos
`d3d5f3b38a009711ffdf2fec6dcfb950bcfa9108`. This is a synthetic
committed-text and target-action exercise. Physical typing, IME
composition, VoiceOver and production routing require separate checks.

## Results · 1 January 2027

Both launches of Aven `da4bcdb1` passed on macOS 26.6.2 in one hidden
session with separate homes. The field retained its selected character,
Clear Search restored focus, and the original and replacement rows lost
their targets on removal. The guest copy was retired and the guest
stopped. The 44 Rust host tests passed. This covers the Mac heading
and button actions only with synthetic data. No real restore ran.

| Artifact | SHA-256 |
| --- | --- |
| ArchiveSearchHost.swift | `4f5391c203d23f7535bb3a033525b040c6671afc6ea0e4df9fc1a01f7e4acd21` |
| libaven_settings_probe.a | `af9a467c0b9b5916bf04f248caa5e148909d375019c9232fdca4327eb802a963` |
| Signed executable | `be5dd900ea4bd2c75ef6b65e0f8b2f1a5ea389ff18908185262423d7e666fa63` |
