# Windows command editor · QUI-615

[CommandHost.cpp](CommandHost.cpp) mounts the synthetic [command editor](../../../../platforms/desktop/command-view/src/editor.rs) through the [platform 2 factory](../CommandProbe.h). The existing [WinUI fixture](../../../eidos-find-probe/native/WinFixture.h) requires an invisible and unactivated window. The editor requests focus during mount. The probe does not call Activate or inject keyboard events.

1. Start with an empty 640 × 360 root. Send ASCII `1`. Check the enabled editable TextBox, `CommandBarInput` automation ID, Search or Enter URL name and placeholder, blank text and New Document result.
2. Replace the synthetic text once through the TextBox property. Require immediate row removal and exactly one `edit:1:1` marker. Send `2T` and require the original editor and its text to survive with a new enabled Docs provider row. Exercise a retained old button via its local automation peer if still enabled.
3. Invoke the refreshed peer. Require one click, immediate row removal, and one deferred `select:2:1` marker. Attempt a repeat if still enabled. Clear with zero bytes, change the detached editor and require no new callback or remount.

The [fixture](../../tests/fixtures/command-editor-v1.jsonl) supplies only synthetic rows. No browser command runs. The probe never logs editor contents. The second frame permits Tab, but no keyboard event is injected. The intended checks cover result retirement and selection. Focus, IME, Tab consumption or traversal, Return, held-key suppression, modifier combinations and assistive technology remain unverified in WinUI.

## Host build and acceptance criteria

Follow the [host cross-build](README.md#cross-build) using the combined archive, `.local/command-win`, `CommandHost.cpp` and `CommandHost.exe`. Build on Apple Silicon with [Eidos #43](https://github.com/quiddance/eidos/tree/7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac). Use the verified 53 app-local runtime files, font and license in fresh guest staging. Launch hidden with no arguments, a hidden console and no shell. Require exit 0, empty stdout and this stderr marker.

```text
PASS: WinUI command edit, refresh, selection and clear
```

## Earlier guard stop on Eidos #41 · 31 December 2026

**The first guest run failed the activation guard. Do not repeat with #41.** WinUI reported STA readiness and then `FAIL: unexpected window activation`. The owned process exited with status −1073740791 and zero stdout bytes. No successful editor or action sequence is claimed. The existing guard remained intact and the second run was cancelled.

One possible path is the [editor focus request](../../../../platforms/desktop/command-view/src/editor.rs#L205) with a [null native owner](../../../eidos-find-probe/native/WinFixture.h#L76). The [Eidos focus dispatcher](https://github.com/quiddance/eidos/blob/1a3539edd9805fdf5e8bcfde4ac55133a9d127a0/backends/windows/focus.h#L125-L153) permits a null owner through the foreground check and can request programmatic focus on a loaded, enabled control. The observation does not identify which operation triggered activation.

Aven `7d6d7696` cross-linked the factory and header supplied by `2812a5e6`. Both source and header hashes were verified again after integration. Scoped formatting passed. The existing runtime check verified all 53 runtime files, the font, license and executable. Guest staging was removed after process exit. The host transfer and cross-build slot were retired. Guest free bytes changed from 17,167,257,600 to 17,167,073,280 and shared host availability changed from 18,423,636 to 16,899,772 KiB amid concurrent work.

| Artifact | SHA-256 |
| --- | --- |
| CommandHost.cpp | `b5d1e120edd5856d0e2e4be94e1c6e75e3344aa6f17adf5571d30f6e8f544dc8` |
| CommandProbe.h | `86ed58b4cea6e404146bf5e39d602380c99bcb748942d8ef88ac40fb521269c8` |
| WinFixture.h | `7dae7a64336867aaf45ad0b0c7ef4b38925a7bf5ae04fab62977a5b7103c6de5` |
| aven_settings_probe.lib | `38093c539dd42960ac3261ce0503562ffb4bcab6cd540c8b9c60b1464198aa73` |
| CommandHost.exe | `3cb7474e058abcbe7082814d09d62c29d63bf1e090ccbcaf9a318d936be20872` |

## Eidos #43 verification · 31 December 2026

**Both hidden Windows ARM64 runs passed.** The Mac cross-build at Aven `78e3a914` used the same command source, header, WinUI fixture, activation guard and Rust archive recorded above. The [upstream change](https://github.com/quiddance/eidos/compare/1a3539edd9805fdf5e8bcfde4ac55133a9d127a0...7d646505b29ae94ca60f4eb0f5e2cc0eaf40e9ac) alters the Windows focus path, its documentation and tests. It checks XAML host and native window visibility, minimized state and foreground ownership even when no owner is supplied. The Rust source, dependencies and ABI are unchanged.

The guest slot and mutex were available. Each invocation emitted the expected marker, exited 0 with empty stdout and completed without an activation guard failure. This verifies the hidden edit, result replacement, selection and teardown sequence. Keyboard and visible-window behavior remain outside the check.

| Artifact | SHA-256 |
| --- | --- |
| Windows backend object | `79966c9d7e0521219ef9bf4c21588a777464a4331961a974b29c8cb990a602c4` |
| CommandHost.exe | `f1b989729db3bb8d5f855516d973c3c055b53f8a451725ec5f6baa9774b95e13` |

Both guest copies, the host transfer and the cross-build slot were retired. Guest available bytes changed from 13,637,304,320 to 13,637,296,128 after the first run and stayed there after the second. Shared host availability changed from 13,682,824 to 13,214,048 KiB amid concurrent work.

## Editor lifetime recheck · 31 December 2026

At Aven `5cbd4dde` the Mac cross-linked the updated Rust archive from
`9d5cef6f` with a fresh Eidos #43 backend build. CommandHost.cpp,
CommandProbe.h and WinFixture.h retained the hashes above. The build
checked the new backend object digest before and after linking.

Both hidden Windows ARM64 runs verified all 53 runtime files, the font,
license and executable. Both emitted the expected marker and exited zero
with empty stdout. The activation guard remained enabled. This retests
the edit, refresh, deferred selection and detached-editor checks after
the owner lifetime change. It does not measure memory reclamation or
exercise keyboard input.

| Artifact | SHA-256 |
| --- | --- |
| aven_settings_probe.lib | `13fb0390af64d8b2ce33d641039238705b2acb5703fd57b4eeae418f72eb0538` |
| Windows backend object | `218e54118725659e3591852434dea1768c28c273b8666a3dc60778001cd1a71e` |
| CommandHost.exe | `bda12e9b572eab9c62be7d018e47db50921816e69b772ed5830cdb1d882d01d4` |

Both guest copies, the host transfer and the command build slot were
retired. Guest free space changed from 13,606,969,344 to 13,606,146,048
bytes and shared host availability from 13,601,084 to 13,288,644 KiB
amid concurrent work.
