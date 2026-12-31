# Synthetic desktop AppKit consumer · QUI-575

The [named factory](src/lib.rs) creates one [desktop composition](../../plans/eidos/window-frame.md) in a fresh Eidos root for a caller-supplied regular window UUID. Pass 36 canonical uppercase UUID bytes to [aven_desktop_probe_create](native/DesktopProbe.h). Reject a null result and transfer each successful handle exactly once to its own host. The test archive still provides the Folio default and the named Lorica, Find and Settings factories. No production route or shipping build changes.

This factory takes the existing complete UTF-8 JSON window snapshots directly. There is no Settings revision prefix. Supply a strictly newer explicit revocation on invalidation or close the root. A rejected snapshot does not flush a native clear. This synthetic check deliberately challenges a peer with a foreign first frame and replays an older frame immediately before revocation. A real owner must stop input on rejection and independently revalidate queued events before acting.

## Build and run

Use the [combined test archive recipe](README.md) from the Aven worktree root, with the same Eidos sibling and pinned dependencies. Verify exactly one strong definition of `aven_desktop_probe_create` in each archive in addition to the existing eight symbols. Compile the [guest check](native/DesktopHost.swift) without launching it.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$PWD/.local/desktop-host"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -Xfrontend -import-module -Xfrontend EidosBridge -emit-library -static -emit-module -module-name EidosHost -emit-module-path "$out/EidosHost.swiftmodule" ${sources:#*/main.swift} -o "$out/libEidosHost.a"
lib="$PWD/.local/settings-target/aarch64-apple-darwin/debug/libaven_settings_probe.a"
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -import-objc-header "$probe/DesktopProbe.h" "$probe/DesktopHost.swift" "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/DesktopHost"
codesign --force --sign - "$out/DesktopHost"
codesign --verify --strict --verbose=2 "$out/DesktopHost"
shasum -a 256 "$out/DesktopHost"
otool -L "$out/DesktopHost"|grep -vE '(/System/Library/|/usr/lib/)'
```

Copy the verified executable, [frames](../../platforms/desktop/desktop-view/tests/fixtures/window-v1.jsonl) and [expected intents](../../platforms/desktop/desktop-view/tests/fixtures/window-events-v1.jsonl) to a disposable offline macOS guest. In the guest Aqua session run `./DesktopHost window-v1.jsonl window-events-v1.jsonl`. Require exit zero and `PASS Desktop AppKit roots, sidebar, Find, command results, scoped intents and retirement`.

The consumer supplies a distinct synthetic UUID for the peer. It checks the Find seed, displayed count and count-only refresh, sidebar and command control identity, command selection, exact scoped bytes from each of the three action types, queued delivery across replacement, revocation and isolation after one root closes. Dismissing the last surface must drop its pending action.

## Evidence and limits

Source review on 31 December 2026 used Aven `b64a0881`, [the shared host transport](../../platforms/desktop/desktop-view/src/host.rs), [Settings integration](README.md) and [Eidos 511fc143](https://github.com/quiddance/eidos/tree/511fc14368bb1be5459189e08f09a102ff529f39). The test uses synthetic data only. Two windowless roots cannot qualify actual browser windows, engine embedding, page focus, keyboard selection, IME, motion, visual parity, assistive behavior or a shipping integration. The command field stays native. No browser effects execute.

On 31 December 2026 the driver ran the ad hoc signed macOS ARM64 executable at source `cd7c8430df18f5a0306bac0342fc0b74cd4e4dc8` twice in the hidden guest. Both runs printed the expected line and exited 0. The retirement receipt confirmed guest shutdown and staging cleanup. SHA-256 identities for those runs follow.

| Input | SHA-256 |
| --- | --- |
| DesktopHost | `bc3185bcced67065687a817c4ce34fa9c601c9f6def40181de256c8d5e64285f` |
| window-v1.jsonl | `8de549b295fe2bdad480552d76805b9f8f4108c3fe6e6e8ba523ee0e0024d228` |
| window-events-v1.jsonl | `47c4bdadcd6014100a02f4662a97b0b7f2f7807770343cceb52f194bb4f35e56` |

The driver also reported two successful WinUI guest runs with the same fixtures. The two native consumers share the desktop factory and transport.
