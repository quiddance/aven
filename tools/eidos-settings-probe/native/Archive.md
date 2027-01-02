# Selected-profile archive · AppKit check · QUI-610

[ArchiveHost](ArchiveHost.swift) exercises the [in-memory factory](../src/lib.rs) at 480 × 600 without a window. It sends the [fixture](../tests/fixtures/archive-v1.jsonl) indices as ASCII bytes in order. All observed intents stay in process. The check requires the following behavior.

1. The root starts blank. Frame 1 shows three ordered actions with exact titles, detail text and accessibility names, including 東京, the unavailable Internal entry and the Archived Tab fallback. Clicking the disabled row leaves the valid choice available. Choosing a valid row disables every action immediately.
2. Frame 2 keeps the same native buttons while restoring. Every action remains disabled.
3. Frame 3 detaches all buttons, including targets and actions. Only **No Archived Tabs** remains. Repeated and stale clicks cannot add an intent.
4. A zero-byte clear removes the message. The main loop then delivers exactly one pending revision-1 intent with the expected session and record. Closing rejects further frames.

Each invocation runs independent roots with the first and last row as the winning choice. These synthetic control actions do not restore a tab or exercise live storage, profile admission, real time formatting, keyboard focus, visual parity or VoiceOver.

## Host build

Use Xcode on Apple Silicon with [Eidos #62](https://github.com/quiddance/eidos/tree/85be105919e6dbd590ebceedea246ba84f9fe7ea) at `../eidos`. Set `lib` to the verified ARM64 Mac [combined archive](../README.md) containing `aven_archive_probe_create`. In zsh from the Aven root use a fresh owned slot.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$PWD/.local/archive-host"
test "$(git -C ../eidos rev-parse HEAD)" = 85be105919e6dbd590ebceedea246ba84f9fe7ea
test -z "$(git -C ../eidos status --porcelain)"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -Xfrontend -import-module -Xfrontend EidosBridge -emit-library -static -emit-module -module-name EidosHost -emit-module-path "$out/EidosHost.swiftmodule" ${sources:#*/main.swift} -o "$out/libEidosHost.a"
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -swift-version 5 -package-name aven -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -import-objc-header "$probe/ArchiveProbe.h" "$probe/ArchiveHost.swift" "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/ArchiveHost"
codesign --force --sign - "$out/ArchiveHost"; codesign --verify --strict "$out/ArchiveHost"; otool -L "$out/ArchiveHost"; shasum -a256 "$out/ArchiveHost"
```

Run only in a disposable Aqua guest started from stopped with `--no-graphics --no-clipboard --no-audio`. Stage just the signed executable through a read-only share and verify the digest and signature again. Run `./ArchiveHost` twice with separate temporary homes and temp directories. Require status zero and the PASS message twice. Retire guest staging after exit and stop the owned VM.

## Evidence · 31 December 2026

The [selected-profile contract](../../../plans/eidos/library-archive.md), [Mac Library](../../../platforms/macos/Sources/AvenUI/LibraryView.swift) and [archive view](../../../platforms/desktop/library-view/src/lib.rs) at Aven `1066d6b9` supply the behavior. The [windowless About probe](AboutHost.swift) supplied the harness pattern.

| Input | SHA-256 |
| --- | --- |
| Synthetic fixture | `2ed3ff8ca05edbb3a7025443260673da50450b137b829610b16570c5400ec768` |
| Combined archive with QUI-610 factory | `64833005b337ecbb757cbe704f406b9181079ae2b598dd2813cbe9937f8351fc` |
| Signed probe at `d6126296` | `d9762a91efb73221be60911583001bb276c7941c059810bd33e4ac4dfa79b29f` |

Both macOS 26.6.2 runs returned `PASS Archive AppKit rows, single-use restore intents, empty state and clear`. Swift lint and format checks passed. The guest stopped after staging removal. The 165,044 KiB local build slot was retired. Available space in KiB changed from 13,050,964 to 13,020,784 in the guest and from 19,102,108 to 16,470,480 on the shared host. Other concurrent work affects host totals.
