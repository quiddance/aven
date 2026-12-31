# Windows archive controls · QUI-610

[ArchiveHost.cpp](ArchiveHost.cpp) mounts one synthetic 480 × 600 DIP
[archive view](../../../../plans/eidos/library-intents.md) with Windows
platform 2 and session AAAAAAAA-BBBB-CCCC-DDDD-000000000001. The
[WinUI fixture](../../../eidos-find-probe/native/WinFixture.h) keeps the
window hidden and rejects activation.

1. Require an initially empty root. Send ASCII `1`. Check the title,
   detail, AutomationProperties.Name, order and enabled state of all three
   rows. The middle entry is unavailable.
2. Invoke the first button's automation peer once. Require one click and
   immediately check that no restore button remains enabled. Send `2`
   before the deferred callback. Check that restoration keeps all three
   buttons disabled and preserves their identities. Require one intent
   with the original session, revision 1 and record ending in 004.
3. Send `3` and require only “No Matches”. Clear with zero bytes and
   verify the message and buttons are absent through another dispatcher turn.

No Swift coordinator, real archive, profile or browser runs. The intent
is checked and discarded. Native keyboard, pointer and Narrator behavior,
visible layout, all-profile archives and actual tab restoration remain
outside this check.

## Reproduction

Follow the [host cross-build](README.md#cross-build) on macOS with
`.local/archive-win`, `ArchiveHost.cpp`, `ArchiveHost.exe` and the archive
exporting [aven_archive_probe_create](../ArchiveProbe.h). Use the verified
53 app-local runtime files, Aven font and license in a disposable Windows
ARM64 guest directory. Launch hidden without arguments, console or
activation. Require exit 0, empty stdout and this stderr marker.

```text
PASS: WinUI archive rows, single restore, busy, empty and clear
```

## Evidence · 31 December 2026

The [shared factory](../../src/lib.rs) and [synthetic frames](../../tests/fixtures/archive-v1.jsonl)
at Aven `3019af71e8cfb487851505bc954e0b3a06f2daf5` supplied the sequence.
The Mac cross-built `39d91ceb0a46a4c2cb06b22500cf26a0e43f9bec` with
Eidos #39 `8c2ce745cb25b685e86217a3e2dfe5d936819929`. Both hidden
Windows ARM64 guest runs passed. Each emitted the marker, exited 0 with
empty stdout and retired its verified temporary copy. The host transfer
was retired after both runs.

| Artifact | SHA-256 |
| --- | --- |
| ArchiveHost.cpp | `cc659404e901d7f968a7d596cc2c6f5af2775e5c5ea99be6eebd03d34e836dc4` |
| WinFixture.h | `7dae7a64336867aaf45ad0b0c7ef4b38925a7bf5ae04fab62977a5b7103c6de5` |
| aven_settings_probe.lib | `789389e19ae953792a17affb3d68f6a20ad0b517b622f9c7d101cd7ee5de28b4` |
| ArchiveHost.exe | `e762021455ef5980f2a34a5658ffeb041e539a7613965b210a599591a4608eb9` |
