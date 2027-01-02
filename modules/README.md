# Build-time Settings modules

AvenCore resolves trusted modules that contribute services, General settings sections or both. macOS is the first host. The default Swift package has no Eidos dependency. A module build links one trusted Rust bundle with one Eidos runtime. Aven never searches for modules at startup or loads extensions from the network.

## Pairing input

The [input validator](../core/Sources/AvenPairingInput/pairing_input.h)
is shared by the Swift pairing model and the Rust account UI. Keep the
module kit in this checkout so its build script can compile the C bridge
with the target C toolchain. The bridge borrows UTF-8 bytes and never
stores the link or digits. The provider performs the authoritative checks.

For ARM64 cross builds, the bridge uses Eidos's `EIDOS_LLVM_BIN`
(clang-cl and llvm-lib) for Windows and the NDK Clang linker and adjacent
llvm-ar for Android. Explicit cc-rs compiler and archiver settings take
precedence. Verified the C archive format and exports on the macOS host
with LLVM 20 and NDK 30. These checks cover the bridge only.

QUI-292, 26 December 2026. Ported from Aven 255c34a3, using the existing
DevicePairing and module kit rules. Compared the original Swift and Rust
implementations with the shared validator on 10,558 synthetic inputs.
The build dependencies cc, find-msvc-tools and shlex in modules/Cargo.lock
are available under MIT or Apache-2.0. No asset or branding changes.

## Try the example

For disposable checks use `make build-test SUITE=modules` and `make build-test SUITE=module-host`. The [build session](../docs/BUILD_SESSIONS.md) releases the native library after testing. Use the explicit builder below when staging it for a subsequent browser check.

Keep the existing Custos checkout beside Aven. For the example, also place an Eidos checkout with the external host, snapshot, grouped code input and native switch APIs beside Aven. The Rust kit resolves that local dependency through `../../../eidos/crates/eidos` from its own directory. Run these commands from the Aven root on macOS.

```sh
python3 tools/build_sessions.py run swift test --filter 'ModuleSettingsTests|ModuleRegistryTests'
make build-test SUITE=modules
python3 tools/build_modules.py --bundle modules/example --test-example
```

The last command builds the opt-in AvenUI library and runs focused AvenCore and windowless UI tests in a disposable session. The library expires at exit. For an active isolated browser test, append `--retain` to stage it in `.local/modules-enabled` and record its cleanup trigger. It leaves the installed browser alone. In a module-enabled app the two examples appear in Settings → General, above Updates. Expand **Show details** and use **Open Keyboard Shortcuts**. Leaving General resets local state. Neither example needs an account. A third example appears in Settings → Account with a configured provider.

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

Use trusted source and pinned checkouts in a private job or the [protected module check](../docs/INTEL_CI.md). Cargo build scripts and native module code run with the builder's or application's privileges. Keep generated output, cache and logs separate from public jobs. The helper requires an explicit package directory, prepares Eidos in a fresh temporary directory, and supplies the resulting build folder to SwiftPM through `AVEN_MODULES_PATH`. It builds the UI library only. Distribution, signing and release CI remain separate. No remote checkout is needed for the public build.

## Registration and lifetime

The [v1 C interface](../core/Sources/AvenModuleABI/aven_modules.h) exposes immutable module descriptors, dependency IDs and ranges in a flat General section catalog. AvenCore's [ModuleRegistry](../core/Sources/AvenCore/ModuleRegistry.swift) orders eligible modules by dependency, choosing the earliest declared ready module first. Reading metadata runs no service or UI factories. Duplicate or malformed registrations, missing dependencies, cycles, unsupported capabilities and failed starts block the affected module and its dependents. Other modules continue. The registry records reasons in `blocked`. A later update can retry a failed start.

Each host owns a registry. A managed macOS build starts a separate registry for browser services before Settings opens. Register a module with `BROWSER_SERVICE | ACCOUNT_STATUS` and no sections to receive changes through `Service::account_changed`. It receives `Entitled` only on a verified active decision, `NeedsSubscription` for an explicit negative decision and `Unverified` for all other enabled states. No setup, billing or navigation intents are available. These services live across regular windows and close on browser shutdown. The managed macOS host checks a saved account on startup and every two hours. Modules share the result and do not need their own polling timers. See [browser modules](../platforms/macos/Sources/AvenUI/BrowserModules.swift) and [subscription status](../docs/MANAGED_SERVICES.md#browser-wide-subscription-status-13-december-2026).

For pane modules the macOS host routes modules requesting `ACCOUNT_STATUS`, `SUBSCRIPTION` or `BILLING` to the account pane and all others to General. Register dependencies in the same pane as their consumers. Each pane starts its own session, including modules without UI. A module can return a service from `start`, use `stateless` for UI alone or return `None` if it cannot run. A successful start owns one instance per session. Keep these UI-thread callbacks short. Release resources in Rust `Drop`. Services currently share the Settings lifetime. They do not run in the background after Settings closes.

Aven renders the existing SettingsGroup, heading and scroller in General. Account modules supply their own Eidos section chrome and headings. Put checkout and portal intents in a separate billing module so that a missing billing permission leaves the plan visible. Every section factory creates a fresh Eidos surface. Each module keeps its state across unrelated changes. When eligibility changes, Aven closes dependent surfaces and services before their dependencies, rejects old intents and starts newly eligible modules. Leaving the pane ends its session. All callbacks and releases for an instance run on its creating thread.

## Host communication

| Request | Availability | What the module gets |
| --- | --- | --- |
| No capabilities | While the host is active | Window appearance |
| `OPEN_SHORTCUTS` | A host supporting that action | Permission to request the existing Shortcuts pane |
| `ACCOUNT_STATUS` | An included, available account provider | One coarse account status at activation and on change |
| `SUBSCRIPTION` | Use with `ACCOUNT_STATUS` | Request the native account creation confirmation on an unverified account. The host checks for an empty installation. |
| `BROWSER_SERVICE` | A managed browser host and no UI sections | A browser lifetime independent of Settings |
| `PREFERENCES` | Verified service access and an account status grant for writes | Local named Boolean choices scoped by the host |
| `BILLING` | A hosted billing provider and verified device with billing permission | Eligibility to run while that permission holds |

Capabilities can be combined and never propagate through dependencies. Unknown bits disable the requesting module. AvenCore projects the existing [managed snapshot](../core/Sources/AvenCore/ManagedServices.swift). A local hint, pending operation, recovery review, missing checkpoint or hosted link cannot enable billing. The status is a display hint. Services must separately authorize paid operations. Linking a module gives its native code process privileges, so only trusted code belongs in a bundle.

Eidos receives bytes `[1, appearance]` or, for status observers, `[2, appearance, status]`. Light is 0 and dark is 1. Account status is unverified (1), connected (2), needs subscription (3), entitled (4) or closed (5). A service can observe the same value through `Service::account_changed` without creating a view. No IDs, device lists, credentials, history heads, recovery files, service names, browsing data or billing URLs are transmitted. Subscription and billing modules can also receive `[4, appearance, status]` followed by a JSON array of public offers with months, currency and integer amount in minor units. The first offer is the initial selection for billing review. The host ignores unknown values.

| Bytes | Request | Required grants |
| --- | --- | --- |
| `[1, 1]` | Open Shortcuts from General | `OPEN_SHORTCUTS` |
| `[1, 2]` | Review a plan on a hosted checkout page | `ACCOUNT_STATUS` and `BILLING` with a missing subscription |
| `[1, 6, months]` | Request hosted checkout for a currently offered interval of 1, 3 or 12 months | `ACCOUNT_STATUS` and `BILLING` with a missing subscription |
| `[1, 3]` | Open the hosted billing portal | `ACCOUNT_STATUS` and `BILLING` |
| `[1, 4, months]` | Request setup with an offered period selected for review, without opening checkout | `ACCOUNT_STATUS` and `SUBSCRIPTION` with unverified status |
| `[1, 4]` | Request setup confirmation on an empty installation | `ACCOUNT_STATUS` and `SUBSCRIPTION` with unverified status |

The [identity bundle and host contract](identity/README.md) describe the shared Eidos views, privileged snapshot channel and platform adapters. An independent bundle uses the default account configuration. A managed bundle supplies Rust artwork, text, ordering, fixed origins and access policy through the kit’s `@brand` registration. The macOS browser links a single Eidos archive from `AVEN_MODULES_PATH`.

Modules declaring `PREFERENCES | ACCOUNT_STATUS` receive the ordinary status snapshot until entitled. An entitled snapshot starts with bytes `[3, appearance, 4]`, followed by a UTF-8 JSON array of enabled keys. Local switch edits send `[1, 5, enabled]` followed by a key of 1–64 lowercase ASCII letters, digits or hyphens. Only 0 and 1 are accepted for enabled. The host checks the active grant and keeps storage scoped to the current account, device and module. A stored choice never grants access or starts a service.

## Provenance

The 13 December 2026 Aven modularization request and the local embedding experiments established the scope. The starting Aven revision is `5f6c3688`, including main at `31e50bc9`. The macOS browser check used an independently staged copy of Aven’s signed Chromium 158.0.8127.18 runtime with the example UI library built from this worktree. See [the verified behaviors and limitations](../docs/UI_BEHAVIOR.md) and [test runner](../tools/smoke.py). Eidos was a local checkout based on `43d3d9c` with the uncommitted external-host changes from the Improving Eidos for embedding thread. That base revision alone lacks the new APIs. Implementation references include Eidos's `docs/native-integration.md`, `include/eidos_ui.h` and `backends/apple/EidosHost.swift`, Aven's [Settings window](../platforms/macos/Sources/AvenUI/SettingsWindow.swift), [module host](../platforms/macos/Sources/AvenUI/ModuleSettingsSections.swift), [build helper](../tools/build_modules.py) and [headless tests](../platforms/macos/Tests/AvenUITests/ModuleSettingsTests.swift).

On 13 December 2026 Nick approved the isolated integration. The source review found Aven-authored glue, examples and tests, with no new artwork, third-party branding or vendored source. The optional build uses a separate owner-supplied Eidos checkout. Its crates have no declared license. Cargo metadata for the locked external dependencies lists MIT, Apache-2.0, Zlib and Unicode-3.0 terms. Review Eidos distribution rights and package applicable notices before shipping a linked binary. This check covers the source branch only.

The 13 December 2026 registry work builds on Aven `a315325` and fetched main `31e50bc9`. Sources were the Aven account and subscription scope, AvenCore managed state, the existing example and the local Eidos host contract above. See [registry tests](../core/Tests/AvenCoreTests/ModuleRegistryTests.swift), [Rust service tests](kit/src/lib.rs) and [source compatibility](kit/tests/compatibility.rs). The updated module interface adds no dependency or asset. No commercial service or live identity was used in these tests.

The registry was confirmed on 13 December 2026. The public build, example build and combined Eidos and Tessera build passed focused tests. The signed macOS test covered hidden Settings. Visible interaction and other platform hosts remain unverified.

### Development integration on 22 December 2026

The Aven request to keep identity and Orbit out of releases applies to the optional account, pairing and service hosts from the modules worktree at e2b65828, integrated with browser main 954c8999. The [provider](../platforms/macos/Sources/AvenUI/ManagedProvider.swift) rejects non-debug builds with development integrations. The [Settings contract](../docs/UI_BEHAVIOR.md) describes availability. No service SDK, commercial bundle, key material, external artwork or vendor implementation is included. Source checks used the local Eidos checkout bf6fc4c and locked Cargo metadata. The additional QR generator declares MIT terms. Confirm Eidos distribution permission and applicable third-party notices before distributing any linked build.
