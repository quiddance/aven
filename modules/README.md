# Build-time Settings modules

AvenCore resolves trusted modules that contribute services, General settings sections or both. macOS is the first host. The default Swift package has no Eidos dependency. A module build links one trusted Rust bundle with one Eidos runtime. Aven never searches for modules at startup or loads extensions from the network.

## Try the example

Keep the existing Custos checkout beside Aven. For the example, also place an Eidos checkout with the external host, intrinsic sizing, snapshot and intent APIs beside Aven. The Rust kit resolves that local dependency through `../../../eidos/crates/eidos` from its own directory. Run these commands from the Aven root on macOS.

```sh
swift test --scratch-path .local/modules-public --filter 'ModuleSettingsTests|ModuleRegistryTests'
cargo test --manifest-path modules/Cargo.toml --workspace --locked
python3 tools/build_modules.py --bundle modules/example --test-example
```

The last command builds the opt-in AvenUI library in `.local/modules-enabled` and runs focused AvenCore and windowless UI tests. It leaves the installed browser alone. In a module-enabled app the two examples appear in Settings → General, above Updates. Expand **Show details** and use **Open Keyboard Shortcuts**. Leaving General resets local state. Neither example needs an account. A third example shows account status only when an account provider is available.

For the browser test, stage the example library as `Contents/Frameworks/AvenUI.dylib` in a separate, signed development candidate with matching Chromium and bridge versions. Keep the personal browser untouched. Run the [hidden Settings test](../platforms/macos/Sources/AvenUI/EngineSmokeModules.swift) against that candidate using its engine version.

```sh
python3 tools/smoke.py /path/to/isolated/Aven.app 158.0.8127.18 --module-settings-only --headless
```

Only the `--test-example` build includes this test. It creates the real Settings controller with the test browser’s store, keeps the window hidden and drives the native controls. The runner checks the example marker before launch. This test cannot verify visible presentation or keyboard focus.

## Supply a bundle from another checkout

Use an ordinary Rust static library with Eidos external entry mode. Depend on the [kit](kit/Cargo.toml) by path and register the modules with `aven_modules!` once in the final crate. The [example](example/src/lib.rs) declares a dependency out of order and a conditional account section. Module declarations can live in different crates. The original `general_sections!` source syntax still works after rebuilding with the new kit. Use a single version of the kit and use distinct stable lowercase ASCII IDs with digits, dots or hyphens. Empty metadata, invalid IDs and collisions fail compilation.

```sh
python3 tools/build_modules.py --bundle /absolute/path/to/checkout/bundle
```

Use trusted source and pinned checkouts in a private job. Cargo build scripts and native module code run with the builder's or application's privileges. Keep generated output, cache and logs separate from public jobs. The helper requires an explicit package directory, prepares Eidos in a fresh temporary directory, and supplies the resulting build folder to SwiftPM through `AVEN_MODULES_PATH`. It builds the UI library only. Distribution, signing and release CI remain separate. No remote checkout is needed for the public build.

## Registration and lifetime

The [v1 C interface](../core/Sources/AvenModuleABI/aven_modules.h) exposes immutable module descriptors, dependency IDs and ranges in a flat General section catalog. AvenCore's [ModuleRegistry](../core/Sources/AvenCore/ModuleRegistry.swift) orders eligible modules by dependency, choosing the earliest declared ready module first. Reading metadata runs no service or UI factories. Duplicate or malformed registrations, missing dependencies, cycles, unsupported capabilities and failed starts block the affected module and its dependents. Other modules continue. The registry records reasons in `blocked`. A later update can retry a failed start.

Each host owns a registry. The macOS host starts a session with General, including modules with no sections. A module can return a service from `start`, use `stateless` for UI alone or return `None` if it cannot run. A successful start owns one instance per session. Keep these UI-thread callbacks short. Release resources in Rust `Drop`. Services currently share the Settings lifetime. They do not run in the background after Settings closes.

Aven renders the existing SettingsGroup, heading and scroller. Every section factory creates a fresh Eidos surface. Each module keeps its state across unrelated changes. When eligibility changes, Aven closes dependent surfaces and services before their dependencies, rejects old intents and starts newly eligible modules. Leaving General ends the session. All callbacks and releases for an instance run on its creating thread.

## Host communication

| Request | Availability | What the module gets |
| --- | --- | --- |
| No capabilities | While the host is active | Window appearance |
| `OPEN_SHORTCUTS` | A host supporting that action | Permission to request the existing Shortcuts pane |
| `ACCOUNT_STATUS` | An included, available account provider | One coarse account status at activation and on change |
| `BILLING` | A verified membership with the current device's billing right | Eligibility to run while that permission holds |

Capabilities can be combined and never propagate through dependencies. Unknown bits disable the requesting module. AvenCore projects the existing [managed snapshot](../core/Sources/AvenCore/ManagedServices.swift). A local hint, pending operation, recovery review, missing checkpoint or hosted link cannot enable billing. The status is a display hint. Services must separately authorize paid operations. Linking a module gives its native code process privileges, so only trusted code belongs in a bundle.

Eidos receives bytes `[1, appearance]` or, for status observers, `[2, appearance, status]`. Light is 0 and dark is 1. Account status is unverified (1), connected (2), needs subscription (3), entitled (4) or closed (5). A service can observe the same value through `Service::account_changed` without creating a view. No IDs, device lists, credentials, history heads, recovery files, service names, browsing data or billing URLs are transmitted. The only supported intent is `[1, 1]` for Shortcuts. Aven checks the live activation, declared capability, current pane and profile access.

The macOS integration reads the existing provider result. It never requests a refresh or initiates checkout. The public example exercises the contract with synthetic account states in tests. Commercial modules, release packaging and other platform hosts remain separate work.

## Provenance

The 13 December 2026 Aven modularization request and the local embedding experiments established the scope. The starting Aven revision is `5f6c3688`, including main at `31e50bc9`. The macOS browser check used an independently staged copy of Aven’s signed Chromium 158.0.8127.18 runtime with the example UI library built from this worktree. See [the verified behaviors and limitations](../docs/UI_BEHAVIOR.md) and [test runner](../tools/smoke.py). Eidos was a local checkout based on `43d3d9c` with the uncommitted external-host changes from the Improving Eidos for embedding thread. That base revision alone lacks the new APIs. Implementation references include Eidos's `docs/native-integration.md`, `include/eidos_ui.h` and `backends/apple/EidosHost.swift`, Aven's [Settings window](../platforms/macos/Sources/AvenUI/SettingsWindow.swift), [module host](../platforms/macos/Sources/AvenUI/ModuleSettingsSections.swift), [build helper](../tools/build_modules.py) and [headless tests](../platforms/macos/Tests/AvenUITests/ModuleSettingsTests.swift).

On 13 December 2026 Nick approved the isolated integration. The source review found Aven-authored glue, examples and tests, with no new artwork, third-party branding or vendored source. The optional build uses a separate owner-supplied Eidos checkout. Its crates have no declared license. Cargo metadata for the locked external dependencies lists MIT, Apache-2.0, Zlib and Unicode-3.0 terms. Review Eidos distribution rights and package applicable notices before shipping a linked binary. This check covers the source branch only.

The 13 December 2026 registry work builds on Aven `a315325` and fetched main `31e50bc9`. Sources were the Aven account and subscription scope, AvenCore managed state, the existing example and the local Eidos host contract above. See [registry tests](../core/Tests/AvenCoreTests/ModuleRegistryTests.swift), [Rust service tests](kit/src/lib.rs) and [source compatibility](kit/tests/compatibility.rs). The updated module interface adds no dependency or asset. No commercial service or live identity was used in these tests.

The registry was confirmed on 13 December 2026. The public build, example build and combined Eidos and Tessera build passed focused tests. The signed macOS test covered hidden Settings. Visible interaction and other platform hosts remain unverified.
