# AppKit synthetic download check · QUI-586

[DownloadHost](DownloadHost.swift) starts with the second [synthetic frame](../../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl) into the [Mac factory](../src/lib.rs). The factory supplies hover for row 31. The check requires six exact text fields in order and a single playback control on the interrupted row. The blocked and completed rows have no actions. It verifies Aven’s decorative play template, the existing **Pause** tooltip and **Pause Download** accessibility label, and the exact **resume** event with the original window, token and row. This preserves the [existing wording discrepancy](../../../plans/eidos/download-view.md).

A click must disable playback immediately. A second click cannot produce a duplicate. The decision must remain queued through a zero-byte clear. After removal the detached control must have no target or action. A further click and main-loop drain must yield only the original decision. Closing rejects further snapshots.

## Host build

Use Apple Silicon and Xcode. Build the combined [settings probe archive](../README.md) with [Eidos #63](https://github.com/quiddance/eidos/tree/20a9906bec507fdef34b48486c455684b91b7be5), requiring one strong definition each of `aven_download_probe_create`, `aven_download_reveal_probe_create`, `aven_download_filter_probe_create` and `aven_download_empty_probe_create`. Use the [Mac Find build](../../eidos-find-probe/visual/macos/README.md) reference AvenKit objects, module maps and matching AppKit host library. Verify the reference icon source and catalog against the candidate. Set `debug` to the reference Swift debug directory, `host` to the EidosHost module directory and `lib` to the verified ARM64 archive. In zsh from the Aven root run the following without launching the executable.

```zsh
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
out="$PWD/.local/download-host"
mkdir -p "$out"
probe=tools/eidos-settings-probe/native
flags=()
while IFS= read -r value; do flags+=(-Xcc "$value"); done < <(
  python3 -c 'import json,sys; a=next(c for c in json.load(open(sys.argv[1]))["swiftCommands"].values() if c["moduleName"]=="AvenUI")["otherArguments"]; print("\n".join(a[i+1] for i,v in enumerate(a) if v=="-Xcc"))' "$debug/description.json"
)
xcrun swiftc -Onone -swift-version 5 -package-name aven -parse-as-library \
  -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$host" \
  -I "$debug/Modules" "${flags[@]}" -import-objc-header "$probe/DownloadProbe.h" \
  "$probe/DownloadHost.swift" platforms/macos/Sources/AvenUI/AvenIcon.swift \
  "$debug"/AvenKit.build/{AvenIconCatalog,resource_bundle_accessor}.swift.o \
  "$host/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/DownloadHost"
codesign --force --sign - "$out/DownloadHost"
codesign --verify --strict "$out/DownloadHost"
otool -L "$out/DownloadHost"
```

## Isolated guest receipt

On 31 December 2026, host source `f5f70b9c` included factory `c1a1cc8f` and used AvenKit from clean main `f7c1719f`. The signed executable had system dependencies only. A disposable Aqua session on macOS 26.6.2 used Tart with graphics, clipboard and audio disabled. The guest verified the three staged digests and executable signature. Its private temporary directory contained the executable, the JSONL fixture and [AvenIcons.json](../../../platforms/macos/Sources/AvenKit/Resources/AvenIcons.json) under `Aven_AvenKit.bundle/Resources/`. With isolated home and temporary storage, `./DownloadHost download-v1.jsonl` exited 0 and printed `PASS Downloads AppKit rows, playback, deferred resume and clear`. Guest staging was retired and the guest stopped.

| Input | SHA-256 |
| --- | --- |
| Executable | `67fb59f93b8029dc8e681dc9f7c6e5dbe505e271985ce778140057c6b45f11c6` |
| Combined archive | `5fb92b27c7f19275ae13577e946e99b3668d5260fdc26a5937543bff3aea1b2f` |
| AppKit host library | `f536aaea0d3a4f45af950755402c1217a30e61005ec91976b61897a063bfa883` |
| Synthetic fixture | `8ed6e92b6ad7db87633d084bde22b7be5ade59f46af47b7425db8dc2ca8eb246` |
| Icon catalog | `da4741824494ed58c8d2bf88a9f406321cc3f2730f040ab234940950157b303a` |

Sources include the [Mac Library row](../../../platforms/macos/Sources/AvenUI/DownloadViews.swift), [shared view](../../../platforms/desktop/download-view/src/lib.rs), [owner contract](../../../plans/eidos/download-owner.md) and [prior guest check](PermissionHost.swift). The probe does not qualify real transfers, physical hover, VoiceOver announcements or browser routing.

## Compact Reveal · QUI-851

On 2 January 2027 UTC, two isolated guest runs of Aven `15f835c5`
with Eidos `20a9906b` and main `40c5a02f` icon resources passed.
The second root uses the [Reveal sequence](../README.md#download-protocol).
Verify one Show in Finder button with the matching accessibility label
and decorative magnifying glass, then the same clear and duplicate checks
as playback. Each run printed both lines and exited zero.

```text
PASS Downloads AppKit compact Reveal, scoped delivery and clear
PASS Downloads AppKit rows, playback, deferred resume and clear
```

Signed probe SHA-256 `546f2ad6588478ec51e4af71c543a0576e8bcc365df6a53389b3b6386a270053`.
Archive SHA-256 `536946dfc17bf05e65a3589c9cd6926674ee9fff313b2330387c4f953c6f8a0f`.

## Library results · QUI-857

On 2 January 2027 UTC, two isolated runs of signed host `b039ac10`
with main `40c5a02f` resources and Eidos `20a9906b` passed. For the
[current protocol](../README.md#download-protocol), also stage
[AvenIcons.ttf](../../../assets/icons/AvenIcons.ttf) and its
[license](../../../assets/icons/LICENSE) beside the executable. Verify
both digests in the guest. Registration lasts only for this process.
Use a fresh temporary home per run. Expect the following line before
the Reveal and playback lines in each run.

```text
PASS Downloads AppKit Library filter, day, empty states and clear
```

The probe checks the wide 14-point filter template and bold 48-point
empty icon from [AvenIcon](../../../platforms/macos/Sources/AvenUI/AvenIcon.swift),
field contents, names, Clear Search visibility, label order and control
withdrawal. No keyboard or menu interaction was attempted.

Signed probe SHA-256 `265967de75a6075c3a78da0de032933ce9c3a4c21e4a67d5b45abebff02247ae`.
Archive SHA-256 `85b8322e5d0b64b1bb98e22c916bd2b10f3b5a88a5d000cc851c64b2efc5a9e2`.

## Compact and titled Filter · QUI-860

On 2 January 2027 UTC the hidden Mac guest passed two isolated runs at
`ec61cbf7` with Eidos `20a9906b`. The second empty mount checks the
icon-only 16-point template and the titled cases still check 14 points.
Both runs checked removal, Reveal and playback. Each mount receives its
width mode explicitly. Live resizing remains unverified.

Signed probe SHA-256 `2f0982ed7c89c0978b81b8e3b783bd3a1eef4d26ba8708303aa7abdde95de3db`.
Archive SHA-256 `e037ca08d17b71ad3f209c9dd9ad7ca53bdfc12c555fcad6263c925162d8425d`.
