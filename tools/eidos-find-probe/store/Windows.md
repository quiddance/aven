# Windows Find action bridge · QUI-511

[WinStore.cpp](WinStore.cpp) mounts the combined archive's
`aven_find_presented_create` in the [hidden WinUI fixture](../native/WinFixture.h).
It sets the native TextBox text programmatically and invokes native button
peers. On each dispatcher turn it checks the delivered bytes against the
fixture's scoped intent, then decodes the query or direction from the
actual event. The [existing C++ adapter](../../../platforms/desktop/prototype/workspace.h#L20-L27)
calls [aven_core_find_action](../../../core/Sources/AvenCoreDesktopBridge/DesktopFindAction.swift)
in the app-local Swift bridge.

| Input | Expected bridge result |
| --- | --- |
| Enter 東京 at generation 1 | Initial forward, revision 2 |
| Refresh count, invoke Next then Previous | Next forward, next backward, both revision 2 |
| Replace the query with one space | Initial forward, revision 3 |
| Clear the field | Stop, revision 4 |
| Invoke Close | Separate generation-only intent, no sixth resolver call |

This exercises the stateless shared resolver. The synthetic count and button
states are fixture inputs. There is no browser store, live WebContents,
eligibility check, document continuity decision, page search, private window
policy, keyboard or IME interaction. The fixture checks exact decimal scope
tokens before parsing and never reads scope IDs as floating-point numbers.

## Reproduce

Use the [combined #17 build](../combined/Windows.md#combined-selection-build-and-paired-snapshots--qui-511)
and the [Mac cross-build recipe](../native/README.md#winui). Set `bridge` to
the directory of a verified ARM64 desktop bridge build of the same sources.
Compile the same Eidos backend. Replace the client and final link steps with

```python
source = Path("tools/eidos-find-probe/store/WinStore.cpp").resolve()
archive = Path(".local/combined-target/aarch64-pc-windows-msvc/debug/aven_combined_probe.lib").resolve()
tool.compile(source, out / "store.obj", includes, defines)
tool.link(out / "WinStore.exe", [out / "store.obj", out / "backend.obj",
          archive, bridge / "AvenCoreDesktopBridge.lib"], console=True)
```

Confirm the executable imports `aven_core_find_action` from
`AvenCoreDesktopBridge.dll`. Stage that DLL, its matching Swift runtime,
the WinUI dependencies and [font and license](../presentation/README.md)
as independent, hash-verified files in a disposable guest directory. Launch
hidden with no shell or console. Require the success line, exit 0 and
process retirement before cleanup. Run the original standalone
[FindHost checks](../native/README.md#winui-delayed-delivery--qui-511)
separately with Find as the default factory.

## Evidence

On 31 December 2026 the host built both fixtures at Aven base `212064e7`
against Eidos `b25384ab`. The retained QUI-508 ARM64 bridge came from
`03c75f16`. Its AvenCore and desktop bridge sources and ABI header matched
the test revision. Its DLL digest matched the build's export receipt.
The staging guard initially rejected the leading underscore of the
verified `_FoundationICU.dll` before copying files. An exact filename
allowance let the same runtime through with hash checks intact.

Both hidden processes passed and exited 0. FindHost retained its two-root
routing, disposal and delayed unsigned 64-bit revision checks. WinStore
passed all five resolver calls and Close with 53 WinUI runtime files and
17 Swift runtime files. Guest copies were retired.

| Artifact | SHA-256 |
| --- | --- |
| AvenCoreDesktopBridge.dll | `65323acd2edb9e2db238cdcc2230325372a526f620eaf0ba6ebae4e5a7523e0d` |
| AvenCoreDesktopBridge.lib | `17c7337917457420a5adab2e6b0c7d6d41995355ea00d57be9f09813e78406bc` |
| WinStore.exe | `26f38822ba1613de1928d4171b34230d58bb642d3c4541b6b384522b01345df4` |
| FindHost.exe | `37bb895508528b836f063d274bf526c6e866097d8c81a6267e7d8c95a73baef5` |
