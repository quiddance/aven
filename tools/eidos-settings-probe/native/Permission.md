# Isolated AppKit permission check · QUI-583

[PermissionHost](PermissionHost.swift) hosts synthetic controls without a window. The [named factory](PermissionProbe.h) accepts only the four [fixture lines](../../../platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl) in order and a final zero-byte clear. The probe never calls a permission service, reads a browser profile or contacts a requesting origin.

The first two frames exercise disabled and enabled choices in one opening. The third removes the one-time choice and embedding text. The fourth groups camera and microphone wording and displays two embedding lines. The check compares native text, horizontal Mac button order and exact scoped decisions for Allow This Time, Allow and Don’t Allow. It tries disabled, duplicate and detached buttons. Each winning click must return before its callback arrives. Exactly one decision must remain pending across each subsequent replacement or final clear. After the main run loop drains, the callback must carry the original token and action. The check then verifies close. With Swift 6.2 or later and macOS 26 or later it checks the origin field and cell heading roles. Earlier configurations do not verify heading support.

## Build on the Mac host

Use a clean [Eidos #29](https://github.com/quiddance/eidos/tree/6c0430434494c4ecaf0d569187dc5382a9f8a38e) sibling and the [combined archive procedure](../README.md) with that pin. Require one strong definition of `aven_permission_probe_create` in the ARM64 archive and only system dynamic dependencies in the executable. From the Aven root in zsh run the following without launching the result.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$PWD/.local/permission-host"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -Xfrontend -import-module -Xfrontend EidosBridge -emit-library -static -emit-module -module-name EidosHost -emit-module-path "$out/EidosHost.swiftmodule" ${sources:#*/main.swift} -o "$out/libEidosHost.a"
lib="$PWD/.local/settings-target/aarch64-apple-darwin/debug/libaven_settings_probe.a"
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -import-objc-header "$probe/PermissionProbe.h" "$probe/PermissionHost.swift" "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/PermissionHost"
codesign --force --sign - "$out/PermissionHost"
codesign --verify --strict --verbose=2 "$out/PermissionHost"
shasum -a 256 "$out/PermissionHost" "platforms/desktop/permission-view/tests/fixtures/permission-v1.jsonl"
otool -L "$out/PermissionHost"
```

## Isolated guest only

Copy the verified executable and unchanged JSONL fixture into the offline Mac guest, verify both SHA-256 digests and run in the guest Aqua session.

```sh
./PermissionHost permission-v1.jsonl
```

Require exit zero and `PASS Permission AppKit text, Mac choices, scoped decisions and clear`.

Reviewed 31 December 2026 using Aven `d45be902`, [permission behavior](../../../docs/UI_BEHAVIOR.md), [shared component](../../../platforms/desktop/permission-view/src/lib.rs), [prior AppKit check](ToolbarHost.swift) and Eidos #29 Apple host. No live requests, system prompts, VoiceOver announcements, physical input or browser behavior are qualified by this check.
