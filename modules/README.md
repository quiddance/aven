# Build-time Settings modules

Aven's macOS UI can include an ordered list of General settings sections. The default Swift package has no Eidos dependency. A module build links one trusted Rust bundle with one Eidos runtime. Aven never searches for modules at startup or loads extensions from the network.

## Try the example

Keep the existing Custos checkout beside Aven. For the example, also place an Eidos checkout with the external host, intrinsic sizing, snapshot and intent APIs beside Aven. The Rust kit resolves that local dependency through `../../../eidos/crates/eidos` from its own directory. Run these commands from the Aven root on macOS.

```sh
swift test --scratch-path .local/modules-public --filter ModuleSettingsTests
cargo test --manifest-path modules/Cargo.toml --workspace --locked
python3 tools/build_modules.py --bundle modules/example --test-example
```

The last command builds the opt-in AvenUI library in `.local/modules-enabled` and runs a windowless SwiftUI test. It leaves the installed browser alone. In a module-enabled app the two examples appear in Settings → General, above Updates. Expand **Show details** and use **Open Keyboard Shortcuts**. Leaving General resets local state. Neither example needs an account.

For the browser test, stage the example library as `Contents/Frameworks/AvenUI.dylib` in a separate, signed development candidate with matching Chromium and bridge versions. Keep the personal browser untouched. Run the [hidden Settings test](../platforms/macos/Sources/AvenUI/EngineSmokeModules.swift) against that candidate using its engine version.

```sh
python3 tools/smoke.py /path/to/isolated/Aven.app 158.0.8127.18 --module-settings-only --headless
```

Only the `--test-example` build includes this test. It creates the real Settings controller with the test browser’s store, keeps the window hidden and drives the native controls. The runner checks the example marker before launch. This test cannot verify visible presentation or keyboard focus.

## Supply a bundle from another checkout

Use an ordinary Rust static library with Eidos external entry mode. Depend on the [kit](kit/Cargo.toml) by path and compose the desired sections with `general_sections!` once in the final crate. The [example](example/src/lib.rs) has two factories. Factories may live in different crates. List them in display order and use distinct stable lowercase ASCII IDs with digits, dots or hyphens. Empty metadata, invalid IDs and collisions fail compilation.

```sh
python3 tools/build_modules.py --bundle /absolute/path/to/checkout/bundle
```

Use trusted source and pinned checkouts in a private job. Cargo build scripts and native module code run with the builder's or application's privileges. Keep generated output, cache and logs separate from public jobs. The helper requires an explicit package directory, prepares Eidos in a fresh temporary directory, and supplies the resulting build folder to SwiftPM through `AVEN_MODULES_PATH`. It builds the UI library only. Distribution, signing and release CI remain separate. No remote checkout is needed for the public build.

## Contract

The [v1 C interface](../core/Sources/AvenModuleABI/aven_modules.h) exposes the number of sections, immutable metadata and an indexed creation function. Registration reads static metadata only. The SwiftUI client mounts one Eidos host per section and owns its lifetime. Aven renders its existing SettingsGroup, heading and outer scroller. Give the surface flexible height so text can wrap as the available width changes.

The kit supplies a reactive appearance signal. The host snapshot contains version byte 1 followed by 0 for light or 1 for dark. The one supported navigation intent contains version byte 1 and action byte 1 for Keyboard Shortcuts. The browser checks the current pane and profile access before navigating. Unknown actions do nothing. Closing a section drops queued callbacks. The protocol carries no browsing state, account credentials or billing details.

The first client is macOS. Additional clients can consume the same catalog through their native Eidos hosts. The existing managed identity path remains independent. This first slot does not implement payments, grant entitlements or expose arbitrary browser commands.

## Provenance

The 13 December 2026 Aven modularization request and the local embedding experiments established the scope. The starting Aven revision is `5f6c3688`, including main at `31e50bc9`. The macOS browser check used an independently staged copy of Aven’s signed Chromium 158.0.8127.18 runtime with the example UI library built from this worktree. See [the verified behaviors and limitations](../docs/UI_BEHAVIOR.md) and [test runner](../tools/smoke.py). Eidos was a local checkout based on `43d3d9c` with the uncommitted external-host changes from the Improving Eidos for embedding thread. That base revision alone lacks the new APIs. Implementation references include Eidos's `docs/native-integration.md`, `include/eidos_ui.h` and `backends/apple/EidosHost.swift`, Aven's [Settings window](../platforms/macos/Sources/AvenUI/SettingsWindow.swift), [module host](../platforms/macos/Sources/AvenUI/ModuleSettingsSections.swift), [build helper](../tools/build_modules.py) and [headless tests](../platforms/macos/Tests/AvenUITests/ModuleSettingsTests.swift).

On 13 December 2026 Nick approved the isolated integration. The source review found Aven-authored glue, examples and tests, with no new artwork, third-party branding or vendored source. The optional build uses a separate owner-supplied Eidos checkout. Its crates have no declared license. Cargo metadata for the locked external dependencies lists MIT, Apache-2.0, Zlib and Unicode-3.0 terms. Review Eidos distribution rights and package applicable notices before shipping a linked binary. This check covers the source branch only.
