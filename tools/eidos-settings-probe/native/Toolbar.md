# Isolated AppKit toolbar check · QUI-579

[ToolbarHost](ToolbarHost.swift) is a windowless synthetic consumer for an isolated macOS guest. The named factory selects the Mac presentation. The probe reads the [six shared frames](../tests/fixtures/toolbar-native-v1.jsonl) and exercises edit-current, Back, Forward, Stop, Reload and empty-selection editing. It checks the retained address button’s AppKit name, visible text and help on both button and cell. Only revision 2 carries the warning. It compares the exact original event bytes after refresh, attempts to activate detached controls, and confirms a zero-byte snapshot clears both slots. A failed snapshot is fatal. These checks cover neither physical input nor VoiceOver output.

## Host build

From the Aven root in zsh, use a clean [Eidos #27](https://github.com/quiddance/eidos/tree/76758d57c160b808f49555ef01517ccea76ea052) sibling and the same verified Apple ARM64 [probe archive](../README.md) including one strong definition of `aven_toolbar_probe_create`. Use only system dynamic dependencies. Do not launch on the host.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$PWD/.local/toolbar-host"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -Xfrontend -import-module -Xfrontend EidosBridge -emit-library -static -emit-module -module-name EidosHost -emit-module-path "$out/EidosHost.swiftmodule" ${sources:#*/main.swift} -o "$out/libEidosHost.a"
lib="$PWD/.local/settings-target/aarch64-apple-darwin/debug/libaven_settings_probe.a"
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -import-objc-header "$probe/ToolbarProbe.h" "$probe/ToolbarHost.swift" "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/ToolbarHost"
codesign --force --sign - "$out/ToolbarHost"
codesign --verify --strict --verbose=2 "$out/ToolbarHost"
shasum -a 256 "$out/ToolbarHost" "$probe/../tests/fixtures/toolbar-native-v1.jsonl"
otool -L "$out/ToolbarHost"
```

## Guest only

Copy the verified executable and unchanged fixture to the isolated test guest. Verify both digests and run in its Aqua session.

```sh
./ToolbarHost toolbar-native-v1.jsonl
```

Require exit zero and `PASS Toolbar AppKit retained address, warning help, navigation, scoped intents and clear`.

Reviewed 31 December 2026 using Aven `3fffdea7`, the [window probe](DesktopHost.swift), [toolbar owner](../../../plans/eidos/toolbar-owner.md), [named factory](../src/lib.rs) and Eidos #27 public Apple host. No browser, user profile, global accessibility access or production routes are involved.

## Guest evidence · 31 December 2026

The signed Apple ARM64 probe from Aven `73d70760` passed twice in the
hidden test guest with separate disposable homes and no clipboard or audio
sharing. Each run checked all six frames. The temporary copies were retired,
the transfer directory was empty apart from its lock and the guest stopped.

| Input | SHA-256 |
| --- | --- |
| ToolbarHost | `a81042f04e57e53fc0f0fc0ade26a460137fa3d240d5b151caca326a46287ec2` |
| Rust archive | `6df0453597abe1f4f4dd42d46ad94b9154924c545ea5e2301356442293ac557f` |
| Shared frames | `84a2cf4302c202aada18e8916921b298da57bd944c21dc9c58be23381738fb18` |
