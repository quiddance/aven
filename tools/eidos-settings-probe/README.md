# Named desktop host checks · QUI-573, QUI-575 and QUI-579

This standalone test links [Settings controls](../../plans/eidos/settings-view.md) with the existing [combined probe](../eidos-find-probe/combined/README.md). Folio owns the only default factory. Both Lorica factories and the Find factories remain in the same Rust archive. There is no shipping build change. Never link this test archive alongside a production Eidos runtime.

Use the same archive for the [regular window](Desktop.md) and
[toolbar](native/Toolbar.md) hosts. The [WinUI toolbar probe](native/windows/toolbar.md)
uses the same six synthetic frames as AppKit. Build the Rust archive and
native backends from Eidos #27 together. Earlier results tied to #26 apply
only to the recorded binaries.

## Settings protocol

Supply the known synthetic window and transfer session independently as canonical UUID bytes to [aven_settings_probe_create](native/SettingsProbe.h). Each input lives through the call. Reject null and give each returned Eidos UI to exactly one host on its owning UI thread. Close it once. The factory has no fallback owner.

Each delivery is a positive, strictly increasing little-endian UInt64 revision followed by the unmodified Swift transfer bytes. An empty body explicitly clears controls. Reject an old revision without replacing a newer valid frame. An invalid current frame consumes its revision. Hosts only flush accepted snapshots, so retire the transfer and explicitly clear at a newer revision or close on a delivery failure. Never treat a failed delivery as proof of a visible clear.

[The factory](src/lib.rs) registers one snapshot handler and emits unchanged Settings intent bytes. Validate each delivered intent with the current Swift owner even after an accepted click. Retire it on teardown. Neither a queued event nor a retained control establishes current authority.

## Build on the Mac host

Run from the Aven worktree root in zsh with the pinned clean Eidos sibling `76758d57c160b808f49555ef01517ccea76ea052`, matching Custos sibling `b0ffc57d7b1a659e912b1fc13515b89aa83adf62`, Xcode Swift, both ARM64 Rust targets and the locked offline dependencies. The crate applies the existing local Eidos patch at the workspace root. Require one Eidos and one Lorica UI `80230623`. Use an isolated candidate slot.

```zsh
(
set -e
export CARGO_TARGET_DIR="$PWD/.local/settings-target"
cd tools/eidos-settings-probe
cargo fmt --check
cargo tree --offline --locked -i eidos
cargo tree --offline --locked -i lorica-ui
cargo clippy --offline --locked --all-targets -- -D warnings
cargo test --offline --locked
for target in aarch64-apple-darwin aarch64-pc-windows-msvc; do
cargo build --offline --locked --lib --target "$target"
done
)
```

Check native definitions with Xcode LLVM. Expect one strong text definition of each symbol in each archive. Excluding bitcode avoids mixing the Rust and Apple LLVM bitcode versions.

```zsh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
for lib in .local/settings-target/aarch64-apple-darwin/debug/libaven_settings_probe.a .local/settings-target/aarch64-pc-windows-msvc/debug/aven_settings_probe.lib; do
  xcrun llvm-nm --no-llvm-bc --defined-only --extern-only "$lib" |
    grep -E ' [A-Z] _?(eidos_app_create|aven_lorica_privacy|aven_lorica_page|aven_find_create|aven_find_presented_create|aven_settings_probe_create|aven_desktop_probe_create|aven_toolbar_probe_create|eidos_ui_updates|eidos_ui_snapshot)$'
done
```

Build the [synthetic consumer](native/main.swift) without launching it. Compile the existing bridge source files with AvenCore's package name to use their internal test surface without new exports. Keep Swift preconditions enabled.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$PWD/.local/settings-host"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -Xfrontend -import-module -Xfrontend EidosBridge -emit-library -static -emit-module -module-name EidosHost -emit-module-path "$out/EidosHost.swiftmodule" ${sources:#*/main.swift} -o "$out/libEidosHost.a"
xcrun swift build --scratch-path .local/settings-core --target AvenCore -j 4 > "$out/build.log" 2>&1
tail -2 "$out/build.log"
core="$PWD/.local/settings-core/debug"
lib="$PWD/.local/settings-target/aarch64-apple-darwin/debug/libaven_settings_probe.a"
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -j 4 -target arm64-apple-macosx14.0 -package-name aven -module-cache-path "$out/cache" -I "$out" -I "$core/Modules" -import-objc-header "$probe/SettingsProbe.h" "$probe/main.swift" core/Sources/AvenCoreDesktopBridge/DesktopSettings{Navigation,Search,Transfer}.swift "$core"/AvenCore.build/*.swift.o "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/SettingsHost"
codesign --force --sign - "$out/SettingsHost"
codesign --verify --strict --verbose=2 "$out/SettingsHost"
shasum -a 256 "$out/SettingsHost"
otool -L "$out/SettingsHost" |grep -vE '(/System/Library/|/usr/lib/)'
```

Run only the verified signed copy in the isolated macOS guest Aqua session, with no arguments. Require exit zero and `PASS Settings AppKit roots, scoped snapshots, selection, intent routing and retirement`. The executable creates two windowless AppKit roots. It uses the real Swift transfer with synthetic Mac and Windows capability inputs. The second root exercises Windows data in AppKit. It cannot qualify WinUI.

## Evidence and limits

Reviewed Aven `0491dd58`, the [Find transport extraction](../../plans/eidos/find-component.md) at `afd8d9fb` and the [Settings owner](../../plans/eidos/settings-search.md) at `0c70a6b6` on 31 December 2026 for QUI-573. Sources include the [Settings owner](../../plans/eidos/settings-navigation.md), [transfer](../../core/Sources/AvenCoreDesktopBridge/DesktopSettingsTransfer.swift), [Find consumers](../eidos-find-probe/native/README.md), [Eidos embedding contract](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/docs/native-integration.md) and [AppKit host](https://github.com/quiddance/eidos/blob/511fc14368bb1be5459189e08f09a102ff529f39/backends/apple/EidosHost.swift).

[Headless ABI tests](tests/host.rs) exercise named factory ownership, exact intent bytes, replay, independent roots and retirement. On 31 December 2026 the driver reported two isolated macOS guest passes with source `7a474db66133db8599de0413d577c71e05efaba2` and ad hoc signed executable SHA-256 `8e429269cfd7678517e081b419bc410236e4918b06f5738d809943bf79acf80c`. Guest staging retired after verification. These results apply to that candidate only. Native focus, assistive technologies, window chrome, actual provider state, pane content, history, search, visual fidelity and browser activation require separate integration evidence.

After integrating the shared Find transport and Settings search owner on 31 December 2026, the driver ran the ad hoc signed executable from `71d9a2b0575cd422dd1fecf2a6a074ed7fa4fb19` (SHA-256 `2156617f37a332fc2140e86f0e3a82f9df78df945eaa44fbdabddab1d417c6dc`) twice in the offline macOS guest. Both runs printed the required success line and exited 0. The retirement receipt confirmed guest shutdown and clean staging.
