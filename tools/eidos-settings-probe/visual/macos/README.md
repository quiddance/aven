# Profiles header comparison · macOS · QUI-764

Capture the full header viewport at 560 × 112 and 460 × 112 points, light and
dark. Each pair uses two fresh mounts, first Work (index 0, two Spaces), then
Personal (index 1, no Spaces). Both reference profiles use the default icon. The Eidos picker shows text only.
The window
owns focus. Neither menu opens. These frames cover only the resting header.

## Reference and candidate

Reviewed on 1 January 2027 using Aven's own Mac sources at
430a586276f1b90307ed8b6689ffbeac2e9a637b. The pinned snapshot stays fixed
when main moves. The [linker](build.py) generates a temporary SwiftUI view
from [ProfileSettings.swift](../../../../platforms/macos/Sources/AvenUI/ProfileSettings.swift).
It keeps lines 1–9, 11–14, 31–34 and 145–176, including the header's original
horizontal inset and the complete profileControls declaration. The helper
adds imports, a distinct type name, an initializer for the selection, closing
braces and a trap for removal. The SHA-256 of the controls including their
final newline is b3af939bc71d05eb25068f3286b450541d2040d46504b4f71686616558fd9f2f.

The reference links the actual SettingsGroup and settingsSurface from
[SettingsWindow.swift](../../../../platforms/macos/Sources/AvenUI/SettingsWindow.swift)
and [SpaceIcon](../../../../platforms/macos/Sources/AvenUI/SpaceSettings.swift).
It inherits the Settings tint and bordered button style. AvenStore gets a
synthetic mirror, disposable state directory and isolated pasteboard. The
engine and download monitor stay off.

The mounted executable uses [ProfileCapture.h](../ProfileCapture.h) with
platform 1, the viewport size in points and one ASCII index per fresh root.
Both roots get the same top-leading viewport and window background. The
candidate supplies its own header insets, controls and surface. There is no
image adjustment, alignment correction, crop or mask.

## Link on the host

Use the [Find reference build](../../../eidos-find-probe/visual/macos/README.md)
with a clean checkout of the pinned snapshot, its matching SwiftPM debug
objects and release Custos archive. Use the Apple EidosHost and
[Settings probe](../../README.md) archive built from the reviewed candidate
and clean sibling Eidos b27be02597a8a21a4121d8069963acea2cf392b8.
Take the three digests below from the reviewed build receipt. The script
checks the reference source and object inventory, SDK header, Swift module
and static libraries. It cannot prove object provenance by itself.

    python3 -B tools/eidos-settings-probe/visual/macos/build.py \
      --reference-root "$MAIN_CHECKOUT" --reference "$REFERENCE_SCRATCH" \
      --host "$HOST" --archive "$ARCHIVE" --host-sha256 "$HOST_SHA" \
      --module-sha256 "$MODULE_SHA" --archive-sha256 "$ARCHIVE_SHA"

The bounded output slot is .local/visual-profile-mac. The script acquires
the shared operation lock and refuses to replace either executable. Retain
the printed source revisions and executable digests.

## Capture in the disposable guest

Use the [hidden Mac guest](../../../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop)
with isolated home, preferences and temporary storage. Disable graphics,
audio and clipboard sharing. Stage the verified executables alongside the
reference Aven_AvenKit.bundle, AvenIcons.ttf and LICENSE. Only a VirtualMac
with en-US locale may enter the collector. Use fresh destinations in a
private evidence directory outside the checkouts. Run these commands only
inside the guest.

    ./ProfileReference --guest-required "$EVIDENCE/required.json"
    ./ProfileReference --guest-capture "$EVIDENCE/main" main-1
    ./ProfileMounted --guest-capture "$EVIDENCE/candidate" mounted-1
    ./ProfileMounted --guest-capture "$EVIDENCE/candidate-repeat" mounted-2
    ./ProfileReference --guest-capture "$EVIDENCE/main-repeat" main-2

[Frames.swift](Frames.swift) records straight-alpha sRGB RGBA8 from
cacheDisplay after a 250 ms settling interval. Require eight frames per run.
Verify the environment, executable hashes and frame contents. Independently
pin the first reference manifest SHA-256 before comparing all four sets
on the host with [desktop_snapshots.py](../../../desktop_snapshots.py).

    cd "$EVIDENCE"
    python3 "$TOOL" paired required.json main candidate \
      --main-repeat main-repeat --candidate-repeat candidate-repeat \
      --main-revision "$MAIN" --candidate-revision "$CANDIDATE" \
      --baseline-sha256 "$PIN" > paired-report.json

Inspect both repeat comparisons before attributing any difference to the
candidate. An incomplete capture, missing input or unstable repeat cannot
establish parity. This procedure does not verify full Settings layout,
keyboard interaction, VoiceOver or live profile changes.
