# Inactive toolbar owner · QUI-578

[DesktopToolbarBinding](../../core/Sources/AvenCoreDesktopBridge/DesktopToolbarBinding.swift) scopes the [address](address-owner.md) and [navigation](navigation-view.md) controls to the same regular or private window. A synchronous owner read supplies one authorized selection for both. Return nil on loss of access, closure or uncertainty. Rotate the selection generation on target replacement and rotate the shared epoch on selection, history, load, admission or preference changes, including transitions away and back. A mismatched window, page, document, tab, profile or epoch cannot produce a combined presentation. The workspace supplies the current tab even for a local Folio.

Version 1 sends the independently bound window UUID, increasing revision, page lifetime and the two existing component presentations. Empty and Folio selections have an address button and explicit null navigation. A new native page, generation, selected tab, profile or document advances the page lifetime. The component tokens are independent. A recognized current click consumes both. Unrecognized input leaves current controls available. An expired selection revokes both. Use a resolved target immediately on the same executor, preserving all host admission and unload checks. Never queue, log or persist presentation data.

Call retire on access loss, replacement or close. Stop input and clear both controls at the host on retirement or any failed send, including failed revalidation after delivery. Close the root if a clear cannot be confirmed. Swift invalidation alone cannot remove native content. No native placement, keyboard, editor, routing or production ABI changes are included.

## Verification and provenance

Reviewed 31 December 2026 using Aven `10023c68` with the address fix `efd8df14`, [UI behavior](../../docs/UI_BEHAVIOR.md#address-bar-and-loading), the component contracts above and [shared navigation policy](../../core/Sources/AvenCoreDesktopBridge/DesktopPageNavigation.swift). [Focused Swift tests](../../core/Tests/AvenCoreDesktopBridgeTests/DesktopToolbarBindingTests.swift) compare [synthetic frames](../../platforms/desktop/toolbar-view/tests/fixtures/toolbar-v1.jsonl) after runtime identity substitutions. They cover stale, failed and mixed deliveries, access, private settings, Folios, empty selection and single-use actions.

The [separate Swift peer](../../tools/eidos-toolbar-check/main.swift) exchanges synthetic lines with the Rust toolbar example. Both presentation modes resolved edit-current, Back, Forward, Stop and Reload in order and rejected replay. This verifies headless byte delivery. Native application behavior, user input and visual results remain unverified.

On Apple Silicon with Xcode, use a clean pinned Custos checkout with its release archive and Eidos #26 as siblings. From the Aven root in zsh use the focused test build and compile the Swift peer separately.

```zsh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test --scratch-path .local/swift-build -j 6 --filter 'DesktopToolbarBindingTests|DesktopPageNavigationTests|DesktopAddressBindingTests|DesktopPageActionsTests'
d=.local/swift-build/debug
xcrun swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target arm64-apple-macosx15.0 \
  -package-name aven -I "$d/Modules" -I ../custos/include \
  core/Tests/AvenCoreDesktopBridgeTests/ToolbarFixture.swift tools/eidos-toolbar-check/main.swift \
  "$d"/{AvenCore,AvenCoreDesktopBridge,CustosMac}.build/*.swift.o \
  ../custos/target/release/libcustos.a -liconv -o .local/toolbar-check
export CARGO_TARGET_DIR="$PWD/.local/toolbar-target"
cargo build --manifest-path platforms/desktop/toolbar-view/Cargo.toml --offline --locked --example round_trip
python3 - <<'PY'
import subprocess
for mode in ([], ["--windows"]):
    with subprocess.Popen([".local/toolbar-check"], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as swift:
        with subprocess.Popen([".local/toolbar-target/debug/examples/round_trip", *mode],
                              stdin=swift.stdout, stdout=swift.stdin) as rust:
            swift.stdout.close()
            swift.stdin.close()
            try:
                if swift.wait(10) != 0 or rust.wait(10) != 0:
                    raise SystemExit("Toolbar exchange failed")
            finally:
                for process in (swift, rust):
                    if process.poll() is None:
                        process.kill()
PY
```
