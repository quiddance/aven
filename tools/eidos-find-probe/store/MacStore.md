# Find controls and the Mac store · QUI-511

[MacFindStore.swift](MacFindStore.swift) binds one experimental Eidos surface
to the [Mac store](../../../platforms/macos/Sources/AvenKit/AvenStore.swift)
at Aven `212064e7`. The store runs without an engine in a temporary workspace
with a separate pasteboard. Two [test pages](../../../platforms/macos/Tests/AvenUITests/QuickViewTestPage.swift)
record calls. The host explicitly projects presentation, query availability
and synthetic page counts after each step. Like [PageFindBar](../../../platforms/macos/Sources/AvenUI/PageFindBar.swift)
it writes committed edits to the store and delegates navigation to store
commands. Close calls the store's dismissal method.

The fixture checks an empty open, a field edit, a count refresh, Return,
Shift+Return, both direction buttons and clearing. It queues Next before
a replacement and again before switching tabs. Delivery must retain the
original query revision and opening generation. Neither stale click may
reach a page. The second tab must start the retained search, receive a
stop and focus request on Close, and restart on reopen with the same field.

## Reproduce on Apple silicon

Use clean sibling Eidos `b25384ab0e3d75af01814d74b1f19e0de76962c7`.
Follow the [geometry build](../geometry/README.md#build-on-apple-silicon)
for the matching AvenUI and Custos inputs and build EidosHost from this
sibling. Use a bounded target directory and the combined archive.

```sh
cargo build --manifest-path tools/eidos-find-probe/combined/Cargo.toml \
  --target aarch64-apple-darwin --locked --offline --lib \
  --features aven-find-probe/apple-submit-selection
```

Under the shared build lock, adapt the geometry reference link as follows.

- Omit AvenUI from the object list. Keep its Clang maps, the other SwiftPM
  modules, QuickViewTestPage and Custos. Use a fresh output slot.
- Replace both geometry sources with MacFindStore.swift, geometry/FindTemplates.swift
  and platforms/macos/Sources/AvenUI/AvenIcon.swift. Define
  `AVEN_FIND_APPLE_TEMPLATES` and include the matching EidosHost module.
- Link libEidosHost.a, libaven_combined_probe.a, AppKit and CoreText.
  Verify `codesign --verify --strict MacFindStore`. The initial link warned
  that the reused Custos SQLite object targeted macOS 26.5 while linking for 14.

Stage the executable and matching Aven_AvenKit.bundle together. Verify
digests across transfer. Only in an isolated unlocked [hidden Mac guest](../../../docs/CHROMIUM_UPDATES.md#run-smoke-tests-off-your-desktop)
with disposable home and temporary directories, run
`./MacFindStore --guest-store`. Require exit zero and three PASS lines.

## Open difference

The [SwiftUI trace](../selection/input-reference.md) starts with a nonempty
query and records three restarts before each directional Return request.
This pilot starts empty and expects one start for the edit and only one
directional request per submit. It does not synthesize duplicate assignments.
[Chromium Find](../../../platforms/macos/chromium/embedder/aven_engine.mm#L2861-L2878)
distinguishes restarts from advancing. Compare actual match progression
before inferring equivalence. This fixture cannot verify renderer behavior,
live asynchronous observations, page focus transfer or production integration.

## Isolated verification

On 31 December 2026 the hidden guest passed all three groups with
[the common #17 archive](../combined/Windows.md#combined-selection-build-and-paired-snapshots--qui-511).
The signed executable had SHA-256
`6f246a46b5c9b423bc215499f9042a0be04fea59b67f5beee67f98d1c32da37b`.
The recording pages received one start and four directional calls.
Neither stale action reached a page. The retained search, Close, focus
request, reopen and teardown checks all passed. The
[Windows bridge check](Windows.md) exercises the shared action resolver
with the same Find factory and feature selection.
