# QUI-615 · AppKit command field

[CommandHost.swift](CommandHost.swift) mounts one synthetic command editor
at a time. It uses the [probe factory](CommandProbe.h) with platform 1
and the fixture session ending in 001. It never launches a browser, selects
a real command, or reads a profile. The host receives scoped markers only.
It checks the synthetic editor contents in memory and never prints them.

## Native checks

- Each opening starts from a blank Eidos root. Snapshot `1` presents
  a focused, editable field with identifier `CommandBarInput`, accessible
  label **Search or Enter URL** and one enabled, selected **New Document**
  row. The editor must acquire focus itself.
- A single insertion through the AppKit field editor emits `edit:1:1`
  and removes the old result. Return at this point must yield no command.
  Snapshot `2` updates the selected result to the synthetic provider while
  preserving field editor identity, draft and selection. Shift-Return
  must produce exactly `submit:2:1:1000`.
- In a separate opening, `2T` after the edit accepts plain Tab with
  `tab:2:1` and keeps focus in the same editor. Plain Tab on `1` must
  produce `pass:1:0` and traverse to an inert key view. Shift-Tab on
  `1T` bypasses the callback and traverses in reverse. Only app-local
  key pairs targeted at the probe window are posted. The window counts
  dispatches and releases.
- A zero-byte snapshot retires each opening. Check field and result
  detachment, close the host, remove its root and verify focus and callback
  silence before the next opening.

## Intent delivery · QUI-736

AppKit may finish dispatching both key events before Eidos delivers the
command on the main queue. Wait for a nonempty queue using the existing
five-second deadline, then require exactly one payload with the expected
bytes. Missing, duplicate and unexpected payloads still fail. Keep the
silent input cases and the retirement checks independent.

On 1 January 2027 the original synthetic host at Aven `2c87d3c9` passed
once and failed once with the public Eidos candidate `20a6395`. A diagnostic
copy observed an empty queue immediately after Shift-Return. The Eidos
Apple host dispatches its intent callback asynchronously. The corrected
probe passed six consecutive runs in the hidden guest. This exercises
a component in isolation. Browser E2Es and visual parity remain separate.

The public candidate and [merged Eidos #59](https://github.com/quiddance/eidos/pull/59)
have tree `251258e3cca2d8303c5f7a77d90fcfdbc8b61123`. The Windows host built
on the Mac at `2c87d3c9` passed twice in the Windows guest without host
changes. Each run verified the executable, icon font, license and 53
runtime files. The Mac-only delivery check at `27c1a5a7` used the same SDK.

| Guest executable | SHA-256 |
| --- | --- |
| AppKit | `ecc063ae4172247abe67508486f01e9776c3b7378c1fa83687f72a98647027e5` |
| WinUI | `75624794b1bd39134ddc9ba78772b7da5a5fc6d65ed926136bc6bcaff75fe868` |

## Host build and isolation

Build the [combined probe](../README.md) and EidosHost static Apple
module on the Mac at the same pinned SDK revision. Set `out` to its
bounded module directory, with EidosBridge module map, matching
`eidos_ui.h` and a dedicated compiler cache. Set `lib` to the verified
arm64 Rust archive. Use a fresh executable slot.

```zsh
probe=tools/eidos-settings-probe/native
xcrun swiftc -Onone -swift-version 5 -package-name aven -parse-as-library \
  -target arm64-apple-macosx14.0 -module-cache-path "$out/cache" -I "$out" \
  -import-objc-header "$probe/CommandProbe.h" "$probe/CommandHost.swift" \
  "$out/libEidosHost.a" "$lib" -framework AppKit -framework CoreText -o "$out/CommandHost"
codesign --force --sign - "$out/CommandHost"
codesign --verify --strict "$out/CommandHost"
shasum -a 256 "$out/CommandHost"
```

Never launch on the host. Use only an initially stopped, exclusively
owned `aven-test` Tart guest with `--no-graphics --no-clipboard --no-audio`
and read-only transfer. Verify the owned process, Aqua, absence of competing
probes or Aven, free space, copied digest and signature. Use a fresh home
and temporary directory for each run with `--guest-command`. Argument
and VirtualMac model checks precede AppKit initialization. Retire the
owned copies after exit and stop the owned VM.

## Provenance and limits

31 December 2026. Aven `d1ecf033` supplied the guest guards and local
field editing pattern in `MacSettingsCommand.swift`, the AppKit key
dispatch pattern in `tools/eidos-find-probe/selection/FindKeyboard.swift`
and command view row labels. Eidos #41 at
`1a3539edd9805fdf5e8bcfde4ac55133a9d127a0` supplies the public Apple
host and conditional plain Tab API. Mac retains ordinary Return handling.
No held-key guarantee, physical keyboard, system input method, assistive
technology session, visual comparison, actual provider activation or
shipping route is qualified.

## Observed result

Factory `2812a5e6140b8740b58febf8cad762c86bf1ac80` incorporates
[the key policy](../../../plans/eidos/command-field-keys.md).
Scoped Swift lint and format checks passed. Two runs of the same signed
binary in separate disposable homes passed on hidden macOS 26.6.2.
The guest copy and read-only transfer were retired, the owned guest
stopped and the disposable host build removed.

| Artifact | SHA-256 |
| --- | --- |
| CommandHost.swift | `a744d56def716b13ec71df1315c17166db5591060d639f95470f938eed71b3aa` |
| CommandProbe.h | `86ed58b4cea6e404146bf5e39d602380c99bcb748942d8ef88ac40fb521269c8` |
| EidosHost static library | `b9c81b8f2e6c97f507085a0fd229316fddeeda736f0f5d79efd5655010ddd07a` |
| Rust static library | `9baa7cfe587524eeeb08b2d64f7901ae4ec6b342a8647de073ecc7fdcc1a4ff5` |
| Signed arm64 executable | `f331fba76111f16a87e47ba9f1c2aed323d1330b6f8a7ae55eade4bdca1da53f` |

## QUI-615 · Eidos #43 recheck

On 31 December 2026 the Mac host rebuilt the same CommandHost.swift
and CommandProbe.h at Aven `e061a3f6` with Eidos #43
`7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac`. Both source hashes matched
the original run above. Both fresh-home runs passed on isolated macOS
26.6.2 with graphics, audio and clipboard disabled. The guest copy and
shared staging were retired and the owned guest stopped. The same
verification limits apply.

| Artifact | SHA-256 |
| --- | --- |
| EidosHost static library | `97266e692b2766e7e38c8882908f629359914daaa90e1f51a8e5e7f36a16439a` |
| Rust archive | `b6399ea10225a0fbd8e517523856372cfa8da86fa1aede2419109860a90962fd` |
| Signed arm64 executable | `63dc750306f61a0a546a1c887b971758d0c31142f926cf981c0c48e310cd4c3a` |
