# Windows command editor · QUI-615

[CommandHost.cpp](CommandHost.cpp) mounts the synthetic [command editor](../../../../platforms/desktop/command-view/src/editor.rs) through the [platform 2 factory](../CommandProbe.h). The existing [WinUI fixture](../../../eidos-find-probe/native/WinFixture.h) requires an invisible and unactivated window. The editor requests focus during mount. The probe does not call Activate or inject keyboard events.

1. Start with an empty 640 × 360 root. Send ASCII `1`. Check the enabled editable TextBox, `CommandBarInput` automation ID, Search or Enter URL name and placeholder, blank text and New Document result.
2. Replace the synthetic text once through the TextBox property. Require immediate row removal and exactly one `edit:1:1` marker. Send `2T` and require the original editor and its text to survive with a new enabled Docs provider row. Exercise a retained old button via its local automation peer if still enabled.
3. Invoke the refreshed peer. Require one click, immediate row removal, and one deferred `select:2:1` marker. Attempt a repeat if still enabled. Clear with zero bytes, change the detached editor and require no new callback or remount.

The [fixture](../../tests/fixtures/command-editor-v1.jsonl) supplies only synthetic rows. No browser command runs. The probe never logs editor contents. The second frame permits Tab, but no keyboard event is injected. The intended checks cover result retirement and selection. Focus, IME, Tab consumption or traversal, Return, held-key suppression, modifier combinations and assistive technology remain unverified in WinUI.

## Host build and acceptance criteria

Follow the [host cross-build](README.md#cross-build) using the combined archive, `.local/command-win`, `CommandHost.cpp` and `CommandHost.exe`. Build on Apple Silicon with [Eidos #41](https://github.com/quiddance/eidos/tree/1a3539edd9805fdf5e8bcfde4ac55133a9d127a0). Use the verified 53 app-local runtime files, font and license in fresh guest staging. Keep guest runs paused pending a nonactivating focus path. The failed run used no arguments, a hidden console and no shell. Require exit 0, empty stdout and this stderr marker.

```text
PASS: WinUI command edit, refresh, selection and clear
```

## Blocked · 31 December 2026

**The first guest run failed the activation guard. Do not repeat until safe nonactivation is established.** WinUI reported STA readiness and then `FAIL: unexpected window activation`. The owned process exited with status −1073740791 and zero stdout bytes. No successful editor or action sequence is claimed. The existing guard remained intact and the second run was cancelled.

One possible path is the [editor focus request](../../../../platforms/desktop/command-view/src/editor.rs#L205) with a [null native owner](../../../eidos-find-probe/native/WinFixture.h#L76). The [Eidos focus dispatcher](https://github.com/quiddance/eidos/blob/1a3539edd9805fdf5e8bcfde4ac55133a9d127a0/backends/windows/focus.h#L125-L153) permits a null owner through the foreground check and can request programmatic focus on a loaded, enabled control. The observation does not identify which operation triggered activation.

Aven `7d6d7696` cross-linked the factory and header supplied by `2812a5e6`. Both source and header hashes were verified again after integration. Scoped formatting passed. The existing runtime check verified all 53 runtime files, the font, license and executable. Guest staging was removed after process exit. The host transfer and cross-build slot were retired. Guest free bytes changed from 17,167,257,600 to 17,167,073,280 and shared host availability changed from 18,423,636 to 16,899,772 KiB amid concurrent work.

| Artifact | SHA-256 |
| --- | --- |
| CommandHost.cpp | `b5d1e120edd5856d0e2e4be94e1c6e75e3344aa6f17adf5571d30f6e8f544dc8` |
| CommandProbe.h | `86ed58b4cea6e404146bf5e39d602380c99bcb748942d8ef88ac40fb521269c8` |
| WinFixture.h | `7dae7a64336867aaf45ad0b0c7ef4b38925a7bf5ae04fab62977a5b7103c6de5` |
| aven_settings_probe.lib | `38093c539dd42960ac3261ce0503562ffb4bcab6cd540c8b9c60b1464198aa73` |
| CommandHost.exe | `3cb7474e058abcbe7082814d09d62c29d63bf1e090ccbcaf9a318d936be20872` |
