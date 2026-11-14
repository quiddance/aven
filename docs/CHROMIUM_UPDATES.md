# Chromium builds and updates

[platforms/macos/chromium/lock.json](../platforms/macos/chromium/lock.json) pins the official Chromium and depot_tools revisions for Apple Silicon. [tools/engine.py](../tools/engine.py) keeps source, tools, build products, and verification receipts under `.local/`. Aven's startup integration lives in [the Chromium patch](../platforms/macos/chromium/patches/native-ui.patch) and [embedder](../platforms/macos/chromium/embedder).

## Local signing setup

Run `security find-identity -v -p codesigning` and select your Apple Development certificate. Create `.local/signing.json` with its 40-character SHA-1 fingerprint:

```json
{"identity": "REPLACE_WITH_YOUR_CERTIFICATE_FINGERPRINT"}
```

The private key stays in Keychain. The build stages a copy of the runtime and signs nested code and external component libraries before signing the app. It checks the signature and designated requirement. Switching signing identities can require approving Keychain access again. Use separate development data for tests. [Apple code-signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

## Sync and verify

From the repo root on Apple Silicon macOS with Xcode, Python 3.11 or later, Git, and Rust/Cargo:

```sh
python3 tools/engine.py sync
export AVEN_TEST_SCRATCH="$(mktemp -d "$(pwd -P)/.local/aven-import-tests.XXXXXX")"
python3 tools/engine.py verify
```

Initial sync needs network access and 100 GiB of free space. The checkout lives at `.local/engines/<commit>/src`. Each revision has its own directory. The tool uses pinned depot_tools for Chromium commands and disables automatic depot_tools updates.

`verify` prepares the checkout, builds and signs the native app, checks Chromium and dependency revisions, runs the Swift and Python suites, and runs the embedded-browser fixtures against both the candidate and its saved copy. The saved copy also runs the Website Profiles fixture. The smoke runner uses disposable profiles, loopback fixtures, and a mock Keychain for its own test data. [Engine tool](../tools/engine.py) · [Smoke runner](../tools/smoke.py) · [Native checks](../platforms/macos/Sources/AvenUI/EngineSmoke.swift)

Use the checkout-local scratch directory for SQLite import tests. The reader uses SQLite's no-follow flag. Keep the variable set when running Swift tests or verifying a candidate.

Verification checks the patch and staged integration, dependency revisions, toolchain and signing inputs, and output hashes. It writes a failed receipt before starting and records success only after checking the tested copy. Release review still needs to cover downloaded bootstrap, CIPD, and GCS artifacts, distribution signing, notarization, and real-profile operation.

## Accept and run

```sh
python3 tools/engine.py accept
python3 tools/engine.py run
```

Acceptance requires the completed checks and matching inputs and artifacts. It updates `.local/accepted.json` and records the lock in `platforms/macos/chromium/lock.json`. The previous receipt stays in `.local/previous-accepted.json`. Launch validates the accepted artifacts and keeps development browser data under `.local/`.

## Fast daily development

Close the previous development browser before replacing its bundle:

```sh
python3 tools/engine.py dev --run
```

The command reuses a compatible accepted Chromium runtime, builds and tests the Swift targets, and signs the updated app. It checks the native inputs, toolchain, signing identity, and accepted runtime. Add `--smoke` for a renderer run or omit `--run` to prepare the app without launching it. A change to the engine, patch, bridge, or native build configuration requires full verification and acceptance.

Moving the macOS Chromium inputs into `platforms/macos/chromium/` preserves the fingerprint used to reuse a compatible accepted engine. Run `verify` again before accepting a candidate verified before the move, because the full source fingerprint includes the repository layout.

## Create a candidate

Resolve the official macOS arm64 stable version with `candidate --latest`, or pass an explicit `--version`. The default output is `.local/candidate.lock.json`. Review the lock, then use that file consistently:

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
