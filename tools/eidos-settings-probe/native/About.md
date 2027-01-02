# AppKit About version check · QUI-600

[AboutHost](AboutHost.swift) mounts the [synthetic factory](../src/lib.rs) with platform 1 in a windowless 560 × 500 AppKit root. It accepts no arguments. Starting blank, it sends ASCII `1` (release and engine versions), ASCII `2` (Development and Interface Preview), then zero bytes (clear). Both presentations must have exactly three visible, enabled, selectable, read-only, centered 13-point fields with the expected version, engine and copyright text. Only the engine uses the secondary label color. No button or intent may appear. Replacement and clear must detach old labels, and closing must reject another snapshot.

The check inspects local controls. It does not select text, read or write the clipboard, exercise assistive software, display a window or test surrounding branding, links, distribution names or product routing.

## Host build

Build the [combined archive](../README.md) on Apple Silicon with [Eidos #38](https://github.com/quiddance/eidos/tree/a05d7fe4ac248bbb7b75df258b34cb55c494c232) at `../eidos`. Set `lib` to that verified ARM64 macOS archive. Run in zsh from the repository root with a fresh output slot.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$PWD/.local/about-host"
test "$(git -C ../eidos rev-parse HEAD)" = a05d7fe4ac248bbb7b75df258b34cb55c494c232
test -z "$(git -C ../eidos status --porcelain)"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -Xfrontend -import-module -Xfrontend EidosBridge -emit-library -static -emit-module -module-name EidosHost -emit-module-path "$out/EidosHost.swiftmodule" ${sources:#*/main.swift} -o "$out/libEidosHost.a"
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -swift-version 5 -package-name aven -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -import-objc-header "$probe/AboutProbe.h" "$probe/AboutHost.swift" "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/AboutHost"
codesign --force --sign - "$out/AboutHost"; codesign --verify --strict "$out/AboutHost"; otool -L "$out/AboutHost"; shasum -a256 "$out/AboutHost"
```

Run only in a stopped, disposable `aven-test` guest started with `--no-graphics --no-clipboard --no-audio`. Transfer only the executable through a read-only share, verify its SHA-256 and signature in private guest staging, and run it twice with independent disposable homes and temporary directories. Require each process to exit successfully and print `PASS About AppKit selectable versions, secondary engine, replacement and clear`. Retire the staging after process exit and stop the owned guest.

## Evidence · 31 December 2026

The [About requirements](../../../docs/UI_BEHAVIOR.md#about-app-updates-and-release-notes) and [shared version view](../../../platforms/desktop/about-view/src/version.rs) at Aven `a78305b6` supplied the behavior. The [download probe](DownloadHost.swift) supplied the windowless host pattern. Factory `21fd426a` produced archive SHA-256 `444ac4734c3dc94caa22b26d6b78f770cde19ce27a7a7dc02a8d4131eddf0414`. Probe `332a429f` produced signed executable SHA-256 `94b2d0f1d6758811ea99b42b63d7d739da5c250279e4fa8c746ae35ecf1ffa7a`.

Both runs passed on macOS 26.6.2. Guest staging was removed and the guest stopped. Host build scratch of 96,872 KiB was retired after verification. Available space in KiB changed from 13,120,388 to 13,124,148 in the guest and from 23,812,600 to 23,067,676 on the shared host. Concurrent activity affects host totals.
