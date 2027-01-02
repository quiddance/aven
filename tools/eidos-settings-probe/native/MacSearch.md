# Guest-only AppKit Settings search check · QUI-605

[MacSearchHost](MacSearchHost.swift) checks the inactive [probe factory](../src/lib.rs) in a virtual Mac. Each case creates an independent 640 × 360 window and a fresh root with the fixed window and session identifiers in [the shared fixture](../../../platforms/desktop/settings-view/tests/fixtures/search-v1.jsonl). No search field or panel may be visible before the opening frame. The first frame represents a host request. The native field must appear with the expected placeholder and automation identifier and take editor focus without the probe assigning focus to it.

The script sends ASCII frame identifiers, edits the local field editor with fixed synthetic text and gives Eidos first refusal on local key events. Unhandled keys go directly to the owned window. Escape must be handled by Eidos. Each run checks the exact ordered callbacks and removes the search surface with an empty snapshot. Closing the root rejects further frames.

| Frames | Expected native behavior |
| --- | --- |
| 1, 2, 3 | One disabled “No matching settings” row resists Down. A replacement edit dismisses that panel. Two enabled, named rows appear for the new results. Down, Down, Up and Down move the highlight while the editor retains focus and text. Return submits scoped `pick:1` exactly once. |
| 1, 3 | Return without a highlight sends `enter`. Independent openings check Escape, focus loss and clearing while still open. Focus loss hides the panel and keeps the field until clear. |
| 1 | Escape with no open popup still ends the editor session. |
| B | The enabled Back button sends the scoped `back` action at revision 1. |

## Host build

Use the verified ARM64 [combined probe archive](../README.md) as `lib` with matching [Eidos #39](https://github.com/quiddance/eidos/tree/8c2ce745cb25b685e86217a3e2dfe5d936819929) at `../eidos`. From the Aven root in zsh use a fresh owned slot.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$PWD/.local/search-host"
test "$(git -C ../eidos rev-parse HEAD)" = 8c2ce745cb25b685e86217a3e2dfe5d936819929
test -z "$(git -C ../eidos status --porcelain)"
mkdir -p "$out"
cp ../eidos/include/eidos_ui.h "$out/"
printf 'module EidosBridge { header "eidos_ui.h" export * }\n' > "$out/module.modulemap"
sources=(../eidos/backends/apple/*.swift)
xcrun swiftc -j 4 -Onone -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -Xfrontend -import-module -Xfrontend EidosBridge -emit-library -static -emit-module -module-name EidosHost -emit-module-path "$out/EidosHost.swiftmodule" ${sources:#*/main.swift} -o "$out/libEidosHost.a"
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -swift-version 5 -package-name aven -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" -import-objc-header "$probe/MacSearchProbe.h" "$probe/MacSearchHost.swift" "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/MacSearchHost"
codesign --force --sign - "$out/MacSearchHost"; codesign --verify --strict "$out/MacSearchHost"; otool -L "$out/MacSearchHost"; shasum -a256 "$out/MacSearchHost"
```

Run only in a disposable `aven-test` Aqua session started from stopped with `--no-graphics --no-clipboard --no-audio`. Stage only the signed binary over a read-only share. Verify its SHA-256 and signature again in private guest staging. Run `./MacSearchHost --guest-search` twice with separate disposable home and temporary directories. Require success and the exact PASS line on each run. Retire owned staging after process exit and stop the owned guest.

## Scope

The [Eidos controls contract](https://github.com/quiddance/eidos/blob/8c2ce745cb25b685e86217a3e2dfe5d936819929/docs/controls.md#search-suggestions-on-macos-and-windows) and the Aven [guest guard](../../interaction/GuestWindow.swift) inform the 31 December 2026 check. This exercises AppKit in process. Native application menu and shortcut routing, hardware typing, input methods, VoiceOver, mouse tracking and destination layout remain unverified. No browser or real settings store participates.

## Guest evidence · 31 December 2026

The macOS 26.6.2 guest returned `PASS AppKit Settings search, focus, empty, highlight, submit, Escape, Back and clear` twice, with all seven cases in each run. The factory at `273e9bb7` supplied archive SHA-256 `0d2f03ec7640edd8140653c99632ee74fabdc886fa3faa2af40b56030480def4`. AppKit probe source `2957d47e` produced signed executable SHA-256 `444b382c28d871217d09592660bf26e57bbd8df3387d3eaf6ef3c0e02053b020`.

Two earlier probe attempts failed. The first counted embedded search-field controls among sibling buttons. The second inspected table cells before AppKit had displayed them. The final check treats the search field as a single control and waits up to five seconds for existing cells without creating them. It verifies the two visible labels, enabled and accessibility states, exact callbacks, keyboard selection and retained editor text.

All three sessions stopped and removed their private staging. Available guest space in KiB was 13,120,848 → 13,095,100, 12,944,896 → 13,068,132 and 13,099,572 → 13,074,992. The host build slot measured 163,324 KiB including the reusable EidosHost module.
