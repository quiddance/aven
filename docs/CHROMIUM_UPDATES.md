# Chromium builds and updates

[platforms/macos/chromium/lock.json](../platforms/macos/chromium/lock.json) pins the official Chromium and depot_tools revisions for Apple Silicon. [tools/engine.py](../tools/engine.py) keeps source, tools, build products, and verification receipts under `.local/`. Aven's startup integration lives in [the Chromium patch](../platforms/macos/chromium/patches/native-ui.patch) and [embedder](../platforms/macos/chromium/embedder).

## One active Chromium version

Fetch `origin/main` once in any linked checkout. Default local builds resolve the full Chromium and depot_tools lock from that shared Git ref at invocation time. This works offline after a fetch. A missing ref stops the build. Existing, new and detached worktrees can keep their own tracked files and staged edits. Never copy or symlink the lock across branches.

```sh
git fetch origin main
make chromium-pin
make build-status
```

Use `aven-build chromium-pin` from any directory in a registered worktree with the [installed guard](BUILD_SESSIONS.md#host-guard). It prints the effective lock as JSON even in a checkout without these targets. Update a pre-QUI-901 installation once. For hands-free updates on macOS, [enable background refresh](BUILD_SESSIONS.md#automatic-main-refresh-on-macos) once for the clone. Without it, fetch manually after a new pin lands. A fresh pin does not download engine sources, change a running browser or qualify existing binaries. If main advances mid-build, verify the new pin and repeat qualification before using the result.

Keep one working source tree per platform and distinct architecture and configuration outputs. The platform overlays and generated files differ. Never hardlink mutable outputs or copy an engine into a task worktree.

| Command | What it checks |
| --- | --- |
| `make build-status` | Offline pin, caller lock, local acceptance and recovery receipts, and actual Chromium Git HEADs in registered worktrees |
| `make build-audit` | The same inventory with allocated sizes, including source, output and verification directories. Shared APFS blocks can appear more than once |
| `make chromium-check` | Read-only comparison with live Aven main, the latest published [Stable release](https://github.com/quiddance/aven/releases), active Mac ARM64 Stable rollouts and the broad release’s Gitiles tag. Requires GitHub CLI access and curl |

The [local engine CLI](../tools/engine.py) holds a clone-wide lease for sync, build, verification and acceptance. It rejects duplicate macOS checkouts before download. If another worktree owns that engine, coordinate a build with the owner using the intended task sources and existing platform staging procedure. Stop if the sources or ownership cannot be established. Never silently build the owner's branch. The desktop staging API and CLI share this lease through overlay staging, GN, Ninja and immediate consumers. The Linux preview holds it through the qualified builder. The [host guard](BUILD_SESSIONS.md#host-guard) checks the exact source and adapter of a frozen preview before dispatch. Keep Linux and Windows in the common checkout’s `.local/aven-<platform>-cross/<major>/src` with architecture-specific output directories. Duplicate checkouts, mismatched revisions and redirected output roots stop the build. Old scripts run outside the guard, independent clones, distribution workers and relink kits require separate controls. Continue to serialize Chromium compilation across all platforms. The [desktop builder](../platforms/desktop/build.py) checks the selected platform checkout against the pin captured under the lease. Full host cross-builds require clean pinned GN and autoninja launchers in the common checkout’s `.local/depot_tools`. Frozen Linux preview recipes and incremental Mac builds must be requalified if their runtime differs. Use a current Mac promotion adapter. The installed host driver rechecks the pin before sending a qualified Linux build to the guest.

The CLI records its PID, target, action and pin in the common checkout’s `.local/build-sessions/chromium-pending.json` before dispatch. A killed controller may leave a compiler running. If the record remains, check the exact owner and descendants, target handles, source state and any platform checkpoint. Only after confirming all producers have exited, archive the matching interrupted record under the same `chromium.lock` lease with the retention decision. A free lock or missing parent alone is insufficient. Leave ambiguous records in place.

Only stage one newer version at a time with an explicit reviewed `--lock`. Keep it separate from the working version. Record verification and the retention decision before the next roll. Default acceptance updates local receipts only. Explicit candidate acceptance with `--lock` and an explicit rollback still update the worktree lock. Use a dedicated roll branch for those actions. Release planning and source-only distribution kits keep their own committed or packaged inputs. The shared baseline advances through a reviewed change to main. Preserve the accepted engine, rollback, required caches and active evidence under the [cleanup rules](PLATFORM_DEVELOPMENT.md#build-cleanup). A missing source HEAD can mean an interrupted sync or retained receipts. The inventory grants no deletion authority. `make build-clean` handles disposable test sessions only.

The scheduled Stable watcher remains responsible for advisories and update proposals. The local check and `candidate --latest` use the highest active non-control version serving at least half of a rollout group. They exclude expired releases and report incomplete feeds as errors. Check announced security updates separately even at a smaller fraction. Use a reviewed explicit version when appropriate. A new branch needs migration review. The check never starts a sync, changes a lock or publishes a release.

On 2 January 2027 the [Version History feed](https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/stable/versions/all/releases?filter=endtime%3Dnone%2Cfraction%3E0) served 160.0.8195.44 at 0.5%. The broad release, [Aven Stable 1.0.1](https://github.com/quiddance/aven/blob/macos/v1.0.1/platforms/macos/chromium/lock.json) and Aven main at `7f295c38` agreed on [159.0.8154.113](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2). See the [host checks](../tools/chromium_host.py) and [fixtures](../tools/tests/test_chromium_host.py). Source and receipt checks alone cannot verify installed or guest binaries.

## Chromium 159 for macOS ARM64

On 19 December 2026, the [Mac ARM64 Stable feed](https://versionhistory.googleapis.com/v1/chrome/platforms/mac_arm64/channels/stable/versions/all/releases?filter=endtime%3Dnone%2Cfraction%3E0) and [17 December desktop advisory](https://chromereleases.googleblog.com/2026/12/stable-channel-update-for-desktop_01147941507.html) identified [159.0.8154.113](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2). The 160 group was at 0.5% without a matching announcement. The launch target uses the broadly released 159 branch. The depot_tools revision is unchanged.

The 158 overlay from Aven 45439a1c needed twelve hunk updates in ten files. The macOS patch retains Chromium's WebTransport throttling argument, P2P request limit, external protocol checks, fullscreen re-entry state and mutable link target. Aven still passes the network owner, supplies its socket factory, handles native authentication and routes picture-in-picture links. Applying and reversing the patch against all 107 affected upstream files restored their original contents. This verifies patch compatibility only. A new milestone requires a cold compilation and runtime checks before distribution.

On 19 December 2026, compiling the macOS adapters against the same revision exposed a DNS alias API change. Chromium’s [host resolver](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/net/dns/host_resolver.h) and [socket](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/net/socket/socket.h) use `base::flat_set`, while [AddressList](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/net/base/address_list.h) provides a vector. `aven_host_resolver.cc` and `aven_socket_factory.cc` follow the updated interfaces. `aven_vpn_stream_socket.cc` converts the address list once and `VPNStreamSocketTest.KeepsDistinctDnsAliasesBeforeConnecting` checks that distinct names survive without opening a connection.

The same review on 19 December 2026 covered Chromium 159’s [LoginHandler teardown contract](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/chrome/browser/ui/login/login_handler.h). `AvenLoginHandler` in `aven_engine.mm` now unregisters pending authentication before closing the macOS sheet. The [non-UI regression harness](../platforms/macos/Tests/external_protocol_test.py) exercises pending destruction and late completion.

On 20 December 2026, the macOS build of Aven `80b1f8f7` reached Reader Mode and failed on the removed `dom_distiller` header. Chromium 159’s [extraction API](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/components/web_distiller/core/extraction_utils.h) takes [DistillerOptions](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/components/web_distiller/core/distiller_options.h) and retains the article fields used by Aven. The [browser target](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/components/web_distiller/content/browser/BUILD.gn) already exposes the core library. The macOS adapter in `aven_engine.mm` uses the default options and retains its isolated world, document lifetime checks and text limits.

## Local signing setup

Run `security find-identity -v -p codesigning` and select your Apple Development certificate. Create `.local/signing.json` with its 40-character SHA-1 fingerprint:

```json
{"identity": "REPLACE_WITH_YOUR_CERTIFICATE_FINGERPRINT"}
```

The private key stays in Keychain. The build stages a copy of the runtime and signs nested code and external component libraries before signing the app. It checks the signature and designated requirement. Switching signing identities can require approving Keychain access again. Use separate development data for tests. [Apple code-signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

When a provisioning profile is configured, the [signing helper](../tools/engine.py) uses the existing fingerprint as the local identity selector. It resolves that selector to one SHA-256 certificate fingerprint and requires a matching certificate in the profile. The two fingerprint fields were checked against macOS `security find-certificate -a -Z` output for the public system roots on 27 December 2026. No change to the signing configuration is needed.

### Provisioning Apple browser passkeys

The organization's Account Holder uses the [macOS Browsers Passkeys form](https://developer.apple.com/contact/request/macos-browsers-passkeys/) to request Apple's [browser public key credential entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential). After approval, enable the [managed capability](https://developer.apple.com/help/account/reference/provisioning-with-managed-capabilities/) for the explicit Mac App ID `dev.aven.browser` and regenerate the appropriate profile with the signing certificate and Aven Keychain access. For local builds point the existing configuration at that profile.

```json
{
  "identity": "REPLACE_WITH_YOUR_CERTIFICATE_FINGERPRINT",
  "provisioning_profile": "/absolute/path/to/Aven.provisionprofile"
}
```

[The signing tool](../tools/engine.py) requests `com.apple.developer.web-browser.public-key-credential` only for a validated profile granting boolean true and an Aven browser with HTTP and HTTPS handlers. A wildcard app identifier cannot enable it. Profiles without the grant keep existing Keychain access. After approval, replace the configured profile with the regenerated one and sign a new build. The browser checks its own signed entitlement when it first checks for Apple passkey support. Only Boolean true enables it, without a separate flag or preference. A profile change alone cannot alter an already signed binary. The signer adds this capability only to the main app and checks the resulting signature for missing or stale grants. Inspect the final signed candidate with `codesign -d --entitlements - --xml /path/to/Aven.app` and check that helpers do not acquire the grant. Repeat for each distribution signing path before [device qualification](MACOS_PROMPT_AUDIT.md#apple-platform-passkeys). Keep profiles and signing configuration local.

## Sync and verify

Use Apple Silicon macOS with Xcode, Python 3.11 or later, Git and Rust/Cargo. Run these commands from the repository root in an [isolated host session](#run-smoke-tests-off-your-desktop). The Swift tests in `verify` open windows.

```sh
python3 tools/engine.py sync
export AVEN_TEST_SCRATCH="$(mktemp -d "$(pwd -P)/.local/aven-import-tests.XXXXXX")"
python3 tools/engine.py verify
```

Initial sync needs network access and 100 GiB of free space. The checkout lives at `.local/engines/<commit>/src`. Keep the commit-addressed checkout in its owning worktree and use the staging rule above. The tool uses pinned depot_tools for Chromium commands and disables automatic depot_tools updates.

The optimized macOS and Windows component build recipes explicitly set `dcheck_always_on = false`. Chromium otherwise enables fatal and expensive development DCHECKs for non-official builds even when `is_debug = false`. This is a build configuration choice, not an upstream fix for an assertion or permission to suppress ordinary CHECKs and Aven's runtime validation. Changing it requires rebuilding the native engine and qualifying the matching signed runtime. The disposable `tools/smoke.py APP VERSION --renderer-stability-only` fixture exercises atomic DOM moves, content visibility, layout, image decoding, resizing and painted-frame capture. It complements the ordinary browser and scoped-network fixtures; it does not establish prolonged website stability.

`verify` prepares the checkout, builds and signs the native app, checks Chromium and dependency revisions, runs the Swift and Python suites, and runs the embedded-browser fixtures against both the candidate and its saved copy. The saved copy also runs the Website Profiles fixture. The smoke runner uses disposable profiles, loopback fixtures, and a mock Keychain for its own test data. [Engine tool](../tools/engine.py) · [Smoke runner](../tools/smoke.py) · [Native checks](../platforms/macos/Sources/AvenUI/EngineSmoke.swift)

Use the checkout-local scratch directory for SQLite import tests. The reader uses SQLite's no-follow flag. Keep the variable set when running Swift tests or verifying a candidate.

Verification checks the patch and staged integration, dependency revisions, toolchain and signing inputs, and output hashes. It writes a failed receipt before starting and records success only after checking the tested copy. Release review still needs to cover downloaded bootstrap, CIPD, and GCS artifacts, distribution signing, notarization, and real-profile operation.

## Accept and run

```sh
python3 tools/engine.py accept
python3 tools/engine.py run
```

Acceptance requires the completed checks and matching inputs and artifacts. This command records the verified pin in `.local/accepted.json` and leaves the tracked lock alone. The previous receipt stays in `.local/previous-accepted.json`. Launch validates the accepted artifacts and keeps development browser data under `.local/`.

## macOS launch paths

### Installed browser

For everyday use open **Aven** from Applications or the Dock. The Terminal equivalent is `open /Applications/Aven.app` after verifying that the link points to the intended signed build. Launch the bundle through macOS so the browser owns the session. Running `Contents/MacOS/Aven` from a script can attribute camera and microphone use to the script host. The installed app needs no Python interpreter, log collector or debugging endpoint.

For a managed local installation with a recorded profile or workspace override, use `make macos-run` in the checkout that owns the snapshot. It verifies the saved build and its Applications link, asks Launch Services to open `/Applications/Aven.app` and exits after checking the browser PID and activating it. If Aven is already open this only activates it. A change to launch attribution takes effect after a normal quit and fresh launch. Wait for the user's go-ahead before interrupting a call or private session.

For managed updates, use `tools/macos_run.py`’s `relaunch` under the operation lock. The first runtime slot holds the installed browser. Keep both the Applications link and the resolved `Aven.app` directory stable because Dock pins can remember the resolved URL and file ID. Only a one-time transition from a legacy installation replaces the link. Build and test in a spare slot. After normal quit, the updater exchanges signed Contents and changed component libraries, keeping the prior version in the spare slot for rollback. Failed startup restores the old version at the installed path. Read the updated build and rollback paths from the receipts after success. Never rotate the link between test builds, edit Dock preferences or restart the Dock as part of an update.

### Testing and debugging

Keep the installed app running and untouched. Build a separate signed candidate on the host. Use its absolute path and matching Chromium version with the [isolated smoke runner](#run-smoke-tests-off-your-desktop). For example, with `CANDIDATE_APP` and `ENGINE_VERSION` set to the verified spare app and its version, run

```sh
python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION" --history-only --headless
```

The runner supplies a temporary profile and workspace. Use the hidden macOS guest for interactive debugging, native dialogs or focus tests. Enable [remote debugging](#remote-debugging) only in that disposable session when needed. Close the owned test browser and discard its test data afterward. The accepted-engine and development commands use persistent checkout data by default and do not provide disposable test isolation.

For timing diagnostics, pipe the owned test process's combined output to `python3 tools/macos_run.py --filter-timings` without saving raw logs. This command reads standard input to EOF and never launches or attaches to Aven. It appends only validated timing records, renderer-exit markers and reduced IPC rejection metadata to the private, 8 MiB capped `.local/macos-run/performance.jsonl`.

### Browser identity checks

The Mac packaging step builds the app and document icon catalog from Aven’s existing Fold artwork. Retain the matching engine checkout and its generated `gen/repack/*.pak` and `.pak.info` files for incremental staging. The [packaging check](../tools/macos_branding.py) resolves resource names against that build and verifies the staged pack contents before signing. When updating Chromium, review added or removed identity slots and changed dimensions. Do not reuse numeric resource IDs from an older engine. Run `python3 -m unittest tools.tests.test_macos_branding tools.tests.test_macos_run` for the isolated branding and launcher checks.

## Fast daily development

Use these targets in the qualified workspace only when ready to relaunch the user's browser. For testing, [use an isolated candidate](#testing-and-debugging).

```sh
make macos-build
make macos-run
```

`macos-build` compiles the Custos and Swift products, stages an independent signed runtime, and asks the existing browser to quit normally only after compilation and signing succeed. It waits for native startup, publishes `.local/macos-arm64-build.json`, and keeps the preceding runtime in `.local/macos-build-rollback.json`. The existing quit/unsaved-page dialogs are respected; a cancelled or unfinished quit does not replace the current runtime. Changed or unrecognized rollback contents are preserved for review. Profiles and workspaces are never copied into runtime slots, reset or restored from a binary rollback.

`macos-run` reads the latest local snapshot receipt and starts or activates that exact build with its saved profile/workspace and the native no-startup-window flags. It does not invoke the browser build. The first invocation compiles a small cached AppKit control utility for bundle launch, scoped activation and normal quit. Both targets use Python 3.11+, selecting an installed Homebrew interpreter if needed. Without a local snapshot receipt, they use the accepted engine and the existing development-data defaults.

`make macos-build` now compiles the Swift UI and guardian with the release configuration, while retaining development branding and normal runtime guards. Normal launches have no background collector. The optimized UI omits the earlier injected lock/unlock spans. The recorded `swift_configuration` must also be `release` before a source-matching diagnostic UI may be reused; a previous debug or unlabelled UI is rebuilt. `make macos-run` still opens the exact recorded build without compiling. This does not bypass native/SDK qualification or change the running app automatically.

The targets share the engine-operation lock, reuse the bounded local runtime slots and reject changed Chromium/toolchain or SDK cohorts before replacing a browser. Full native/SDK qualification and release acceptance remain separate. Full verification receipts now include SDK source hashes for incremental admission. Existing diagnostic binaries can be retained after a no-product-source-change rebuild; changed product sources use freshly compiled outputs. Available duration records are filtered to numeric `AVEN_PERF` events in `.local/macos-run/performance.jsonl`, mode 0600 and capped at 8 MiB; unrelated browser output is discarded. Existing diagnostic logs are retained.

Run `dev` in an isolated host session. Close the previous development browser before replacing its bundle.

```sh
python3 tools/engine.py dev --run
```

The command reuses a compatible accepted Chromium runtime, builds and tests the Swift targets, and signs the updated app. It checks the native inputs, toolchain, signing identity, and accepted runtime. Add `--smoke` for a renderer run or omit `--run` to prepare the app without launching it. A change to the engine, patch, bridge, or native build configuration requires full verification and acceptance.

Moving the macOS Chromium inputs into `platforms/macos/chromium/` preserves the fingerprint used to reuse a compatible accepted engine. Run `verify` again before accepting a candidate verified before the move, because the full source fingerprint includes the repository layout.

### Run smoke tests off your desktop

On macOS, run one suite from [`LOCAL_HEADLESS_SUITES`](../tools/smoke.py) at a time for a hidden local test. Use a signed candidate and its actual engine version. The runner uses disposable profiles, hides Aven's windows and disables activation. For example, with `AVEN_SMOKE_VM` unset, run any one of these commands.

```sh
python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION" --arc-import-only --headless
python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION" --history-only --headless
python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION" --pdf-only --headless
python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION" --full-page-only --headless
python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION" --cosmetic-only --headless
```

Without a guest override, `--headless` rejects unsupported suites. The runner checks for `aven-local-headless-v1` before launch. The app reports whether it ended the test inactive with no visible windows. Test focus, input and popup presentation separately in the guest.

Run `--folio-only` alone. Like full-page capture and module Settings, it requires hidden mode even in a guest. The runner checks for Folio support before launch.

Run `--cosmetic-only` alone with a disposable linked build containing `aven-local-headless-cosmetic-v1`. It maps test hosts to loopback and uses a temporary home, profile and workspace. It exercises static and dynamic element hiding, frame boundaries, text fragments, live exceptions, transparency, manual CSS, muted local video playback and history restoration. The numeric loopback address is the packaged generic-hiding exception control.

Run `--full-page-only` alone on a disposable linked build. The runner requires `aven-local-headless-full-page-v1` and refuses a headed launch. It opens a loopback document, cancels a full-page capture, waits for a viewport read, then retries through the Developer Mode capture controller. Check the PNG dimensions, alternating rows, sticky header, image and frame plus the page's scroll and selection. A standalone Chromium shell test does not exercise the Aven bridge.

The `--pdf-only` suite requires the `aven-local-headless-pdf-v1` marker. It opens a generated two-page document served as both PDF and binary content, checks that an explicit attachment still downloads, and selects that download in the hidden Library. It exercises the native page and zoom controls, verifies cleanup on navigation and uses an isolated callback to test Reveal without opening Finder. Test real file dialogs and printing in the guest.

The [module Settings test](../modules/README.md#try-the-example) runs with `--module-settings-only --headless` on an isolated example build. It requires the `aven-local-headless-modules-v1` marker, runs alone and keeps the window hidden even in an explicitly selected guest.

The `--glance-colors-only --headless` diagnostic compares Chromium-rendered color patches in an ordinary tab and a hidden Glance host. It additionally requires the `aven-local-headless-glance-colors-v1` binary marker and refuses older builds before launch. It checks renderer captures and host opacity, not the WindowServer's final on-screen color composition. `AVEN_COLOR_RENDERS` can name an existing output directory for the two synthetic captures; no real website or user profile is used.

On macOS, other suites default to the Tart guest `aven-test`. Setting `AVEN_SMOKE_VM` selects a guest even with `--headless`. The guest runs the same build, fixtures and assertions. It uses hidden mode for `HIDDEN_ONLY` suites and a real guest desktop for the rest, including Picture in Picture focus checks. Start Tart without a host window.

Set up an Apple Silicon macOS guest with Python 3.11 or newer and Tart Guest Agent running in a signed-in, unlocked desktop session. With the guest stopped, configure its display and start it from the checkout root. [Tart setup](https://tart.run/quick-start/) · [Guest Agent](https://github.com/openai/tart-guest-agent)

```sh
mkdir -p .local/smoke-share
tart set aven-test --display 1920x1200pt
tart run aven-test --no-graphics --dir "aven-smoke:$(pwd -P)/.local/smoke-share:ro"
python3 tools/smoke.py /path/to/Aven.app 159.0.8154.113 --pip-only
```

The runner archives the signed runtime and fixtures together so framework symlinks survive the read-only VirtioFS share. It unpacks them in a temporary guest directory, checks the app signature and returns the guest exit status. Use a test signature valid in the guest. A development profile limited to the host may prevent guest launch. The runner does not re-sign the app. Missing tooling or guest setup stops the run without opening host UI. Use `--headed` on the host only after explaining why neither hidden mode can reproduce the behavior.

For a disposable guest without multicast name resolution or an audio output device, use `AVEN_SMOKE_VM_MEDIA=1 python3 tools/smoke.py "$CANDIDATE_APP" "$ENGINE_VERSION"`. Use the standard virtual network with a default route. This option affects the full guest suite only. Its local WebRTC peers use numeric guest addresses and Chromium clocks playback without a hardware sink. The fixture still tests real permission prompts, negotiation, decoding and playback. It does not verify mDNS privacy or audible sound.

The full macOS suite and `--extension-actions-only` load the same three-frame page. Run `--meeting-pip-only` to isolate meeting controls, focus transfer and reopening after a lock. Check the full suite with both normal and reduced motion. The 28 December 2026 fixture updates follow [EngineSmoke](../platforms/macos/Sources/AvenUI/EngineSmoke.swift), [Glance title checks](../platforms/macos/Tests/AvenUITests/GlanceWindowListTests.swift), [pane clipping tests](../platforms/macos/Tests/AvenUITests/BrowserPaneTests.swift) and the [Aven prompt](../platforms/macos/Sources/AvenUI/AvenPrompt.swift).

Run core and reviewed offscreen tests locally. The full `swift test`, `engine.py dev` and `engine.py verify` commands include visible AppKit tests. Run them in an isolated desktop session on the Mac host so compilation stays on the host. A filtered run leaves real focus behavior unverified.

Implementation and tests: [Smoke runner](../tools/smoke.py), [native smoke](../platforms/macos/Sources/AvenUI/EngineSmoke.swift), [window guard](../platforms/macos/Sources/AvenUI/AvenWindow.swift), [routing tests](../tools/tests/test_smoke.py). This default and visible-run exception are recorded in [AGENTS.md](../AGENTS.md).

## Create a candidate

Resolve the broadly served macOS arm64 Stable version with `candidate --latest`, or pass an explicit `--version`. The candidate and patch proposal tools use `curl` for HTTPS metadata requests to Chrome Version History and Chromium Gitiles. They honor curl's proxy environment and require a direct 200 response. The default output is `.local/candidate.lock.json`. Review the lock, then use that file consistently:

```sh
python3 tools/engine.py candidate --latest
python3 tools/engine.py sync --lock .local/candidate.lock.json
python3 tools/engine.py verify --lock .local/candidate.lock.json
python3 tools/engine.py accept --lock .local/candidate.lock.json
```

## Roll back

```sh
python3 tools/engine.py rollback
python3 tools/engine.py run
```

Rollback validates the previous receipt against the current inputs and saved artifacts before switching back. Keep its checkout and runtime available. Chromium profile migrations are outside rollback.

## Remote debugging

Use **Settings → Advanced → Allow remote debugging connections** to start Chromium's loopback server for the current session. Copy the displayed browser WebSocket endpoint into a CDP client and approve the connection in Aven. The approval flow uses a direct WebSocket connection. Clients that require HTTP `/json/version` or `/json/list` discovery need direct-endpoint support. A connected client can read and control signed-in pages. Disabling the setting disconnects clients and stops the server. The opt-in resets when Aven relaunches.

Aven's normal DevTools command opens Chromium's inspector in the web area and supports undocking. View Page Source opens a separate Aven tab. [Developer controls](UI_BEHAVIOR.md#developer-mode-and-screenshots) · [Debugging settings](../platforms/macos/Sources/AvenUI/DebuggingSettings.swift) · [Chrome DevTools Protocol](https://chromedevtools.github.io/devtools-protocol/)

## Chromium 159 for Linux ARM64

On 28 December 2026, QUI-399 moved the Mac-hosted Linux preview to
[Chromium 159.0.8154.113](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/).
The Wayland blur patch now applies around Chromium's `SupportsAckGlobalRemove()`
check. The protected profile settings guard covers both branches of the
refreshed default route. Chromium also consolidated its [Views button color overrides](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/ui/views/controls/button/md_text_button.h)
into `ui::ColorVariant`. The Linux sidebar resolves the optional background
against its current color provider before testing transparency. The editor
and manager preserve their physical colors and theme IDs.
Use `.local/aven-linux-cross/159/src`, its pinned Linux dependencies,
Debian ARM64 sysroot and matching Clang builtins from `DEPS`. Regenerate the
release Core destination and Custos wrappers against those same inputs.
The legacy CEF prototype has an independent SDK and no role in this build.

The macOS host generated the ARM64 graph and cross-compiled release Core
and Custos. Ubuntu ran 855 Swift tests with one TPM skip and no failures,
plus 66 passing Custos tests. The complete 159 component build linked on
macOS. The Ubuntu GNOME guest verified 803 package files and 558 ELF objects.
Qt backends were unavailable. The pinned browser smoke covered Space and
profile storage, command and Find, a late unload veto, clean relaunch and
navigation preflight. The Spaces manager suite passed eight checks, including
live light and dark appearance changes. The editor passed ten checks on
a fresh run. An earlier editor launch timed out opening the menu during
guest GPU context loss. The retry completed without a GPU restart.

Chromium 159’s [XDG portal integration](https://chromium.googlesource.com/chromium/src/+/d5259508ce2741a8a95a777bc5322901f84ffbf2/components/dbus/xdg/systemd.cc)
can move descendants from the test service to the browser's application scope.
The pinned smoke test follows that exact PID-specific scope and the original
service, verifies the browser identity and checks for renderer retirement.

Two managed `make linux-build` runs installed the tested package and verified
the incremental path. The second build reused the Chromium output. Both
package manifests matched. Ubuntu retained the same preview profile and an
independent 159 rollback copy.
Hardware TPM mounts, x86-64 and distribution
remain outside this preview qualification.

## Linux optimized engine qualification — 1 December 2026

The Linux recipe explicitly sets `dcheck_always_on = false`, matching the optimized Mac/Windows configuration. This requires a complete compatible native cohort, including Chromium components and Aven's patched sources; replacing only `window.o`/`desktop.o` is insufficient. The Ubuntu ARM64 successor is being qualified in the fixed `out/aven-linux-arm64-optimized` slot. The verified running preview and its old graph remain intact. The incremental `linux-build` baseline must be requalified before adoption; a changed recipe must not silently use the old engine. Status, rollback/retention decisions, source provenance and bounded synthetic before/after measurements are recorded in `.local/linux-performance/PLAN.md`. No performance improvement, website fix, or release qualification is claimed while that build is pending.

The ongoing ARM64 rebuild reached 8,451 actions before Rosetta failed to launch the pinned x64 Node host tool. The guest now uses the official ARM64 build of the same Node 24.12.0 version, with its distribution checksum, upstream version check and previously failed CSS-generation target verified. Both Python execution and GN dependency paths were updated in the idle guest source cache and added to its before/after build guards; the original x64 tool, compiler, browser args, Core and preview were preserved. This is a guest host-tool correction, not a new browser dependency or a completed native qualification. The reversible delta and artifact identities are recorded in `.local/linux-performance/PLAN.md` and the guest `linux-performance/native-node.json`.

The 2 December Linux audit also found unoptimized Swift: recorded compiler tasks for `AvenCore` and `AvenCoreDesktopBridge` use `-Onone -DDEBUG`; their product hash matches the installed and frozen comparison libraries. Native UI commands already use `-O2`, retaining libc++ extensive hardening in both graphs. The launcher now requests release Core and supplies its exact path to staging, verifies the staged hash, and records the configuration before promotion. Twelve tooling checks pass, including stale-debug refusal. The guest release product compiled with `-O` and whole-module optimization for both Core modules, without `-DDEBUG`; its source and command hashes are recorded in `.local/linux-performance/release-core.json`. Release Core/bridge tests passed 271 cases after correcting a JSON-key-order-dependent rollback assertion; the optional encrypted-mount test failed when explicitly invoked with the production owner in this VM, which has no required `/dev/tpmrm0` device. The exact staged release Core subsequently passed eleven native split/drag checks with the retained engine; its isolated staging copy was retired after terminal verification, leaving the preview and frozen comparison libraries intact. Optimized-engine qualification and normal pipeline adoption remain pending. Future baseline qualification must include the updated linker consumer and launcher source, not just the Swift build command. Linux ordinary pointer tracking already converts event coordinates and avoids unchanged-state work; the remaining global cursor lookup is confined to cross-window tab dragging and is retained. Sources: Aven's own launcher, Linux event handlers, pinned GN commands and Swift Build task records, retained in `.local/linux-performance/optimization-audit.json`. No other platform source, SDK or API changed in this audit.


### Mac-host Linux migration — 3 December 2026

The earlier guest producer is checkpointed and superseded by the complete macOS-host cross-build in `.local/aven-linux-cross/src/out/aven-linux-arm64`. The target remains Linux ARM64; native Mac LLVM, Python, Node and Go run the build. Chromium remains pinned to `6449d9f9a6a906edff724b7b220199b3fde4615c`. Target Ozone follows upstream per-toolchain defaults so Mac generators do not accidentally inherit Linux Ozone. The complete DCHECK-off cohort and reviewed Custos successor passed compilation, input hashes and separate compiler-retirement checks. Fixed host caches are reused; guest compilation is refused. `AGENTS.md` records the user's all-platform host-build policy.

The matched native-only synthetic comparison retained installed Core, viewport and foreground checks: median forced-layout time 56.3 ms before / 10.31 ms after; idle RAF about 60 fps in both. This is not a website-lag reproduction, sole-cause finding or frame-cap claim. The final normal package uses Mac-cross-built release Core (`-O`, WMO, no DEBUG), current Custos, and the unchanged provider. VM execution passed 276 Core tests (one TPM skip), 66 Custos tests, 557 ELF dependency checks and native profile/command/unload/navigation smoke. Eighteen launcher tests cover package and rollback failures. The standard host builder is guarded by pinned Python and immutable input identities; its qualification is scoped to Ubuntu26.04 ARM64 GNOME development preview, excluding Qt, TPM ceremonies, full x86-64 and distribution release qualification. Sources are Aven's own build helpers, the pinned official Chromium source/toolchain and the official Swift6.4.2 toolchain. Detailed identities, failed launcher attempts, independent test/normal Core caches, comparison retirement and adoption evidence are retained in `.local/linux-cross/PLAN.md` and its receipts.
