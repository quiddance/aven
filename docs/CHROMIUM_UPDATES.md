# Chromium updates and verification

Chromium updates are candidate builds until the exact engine, native framework, and interface have passed verification together. Upstream source is pinned in [lock.json](../chromium/lock.json); our changes live in [the patch set](../chromium/patches/native-ui.patch) and [the embedder](../chromium/embedder/aven_engine.mm).

The native baseline uses Chromium 158.0.8127.18 and bridge ABI 7. All seven acceptance gates must pass, including the Swift tests, update-tool tests, and the browser runtime checks in both the candidate app and its saved copy. The runtime checks include native header alignment, Space profile reassignment with session-cookie preservation, split views, downloads and file synchronization, encrypted media, internal-page/file/source navigation, sidebar layout, shortcut remapping, renderer Find/zoom/reload, and undocked Developer Tools. The accepted local receipt is `.local/accepted.json`. This records a development baseline, not a distributable release.

## Fast daily development

After accepting an engine baseline, use `python3 tools/engine.py dev --run` for SwiftUI and AvenKit changes. Close the previous development app before replacing its signed bundle. The command keeps the engine libraries unchanged at `.local/development/out`, so macOS can reuse their validation instead of encountering a new runtime directory each time.

| Check | Daily UI development | Chromium update acceptance |
|---|---|---|
| Verified baseline integrity and compatible native inputs | Required | Required |
| Swift build and small framework tests | Required | Required |
| Certificate signing, bundle validation, identity continuity | Required | Required |
| Chromium compile, patch/dependency checks | Reuse verified baseline | Required |
| Update-tool tests | Run when changing tools | Required |
| Renderer fixture suite | Optional: `dev --smoke` | Required |
| Saved-copy fixture suite | Optional: full `verify` | Required |

`dev` validates the accepted baseline, compares engine/bridge/patch/build-argument inputs and the Xcode/SDK/certificate identity, then builds and tests Swift. It copies the runtime once, updates the UI and branding, signs the UI and enclosing bundles, and checks the bundle signature and designated requirement. Unchanged engine libraries retain their signatures. Subsequent runs verify and reuse that development runtime. An incomplete or changed runtime is reseeded from the accepted copy. Browser data stays outside the runtime directory.

Development receipts are separate from acceptance receipts and cannot replace them. Changing Chromium, the bridge, native build inputs, toolchain, or certificate blocks the fast path until full `verify` and `accept` pass. Changes to the tools themselves should run `python3 -m unittest discover -s tools/tests`; ordinary UI builds do not run that suite automatically. `dev` without `--run` prepares the app without launching another window.

On the local Apple Silicon machine on 7 November, initial runtime preparation took 30.3 seconds; a repeat build with unchanged sources took 4.2 seconds, including 11 framework tests and signing checks. These timings exclude app startup. The first launch at a new runtime location can still wait for macOS library validation.

## Source and compatibility boundaries

Each upstream commit has a separate checkout under `.local/engines/<commit>`. Syncing a new release does not rewrite a checkout for the previously accepted revision. depot_tools is pinned and automatic tool updates are disabled during commands.

Verification fingerprints the source inputs, selected signing certificate, and local Xcode/SDK/Swift toolchain identity. Builds stage and sign an APFS copy of the compiler outputs, preserving component-library paths without rewriting the compiler's libraries or a running accepted build. After tests pass, verification takes a final snapshot. Runtime file hashes must match the tested build. Acceptance points to that snapshot, so incremental development builds on the same Chromium revision cannot replace the accepted app's binaries.

The final snapshot also runs the Website Profiles fixture. It uses separate cookies and local storage for two profiles on the same host, and verifies that a redirected navigation sends the assigned profile’s cookie on its first request.

## Local signing setup

Select an existing Apple Development certificate from `security find-identity -v -p codesigning`. Save its 40-character SHA-1 fingerprint as the `identity` value in `.local/signing.json`. The ignored local file contains only the public certificate selector; the private key remains in macOS Keychain. Browser builds fail if the identity is missing or configured for ad hoc signing.

On 7 November, the owner authorized use of their existing Apple Development account for local builds. The previous ad hoc signatures had hash-based designated requirements: changing even an icon changed the identity that Keychain trusted. Certificate signing regenerates the designated requirement from the certificate and bundle identifier instead of preserving the old hash-based requirement. See [Apple's signing-requirement documentation](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

The signing tests cover configuration, target ordering, runtime-path containment, and rejection of hash-bound requirements. An additional test with the actual development certificate signed two different resource builds and confirmed that their code hashes differed while their designated requirements matched. Verification records the certificate and requirement in the acceptance receipt, and rejects an unexpected requirement change when the same certificate is selected. Changing the local certificate also changes the verification-input fingerprint.

The first move from an ad hoc build to the account-signed build can require a new Keychain approval. A persistent approval for the new identity is needed for macOS to remember it; subsequent builds preserve that identity. No existing encryption key or Keychain access-control list is replaced by the build tools.

The upstream patch touches macOS browser startup, its source list, application quit/reopen hooks, and Aven's product branding. Chromium's application delegate remains installed: the pinned source explicitly checks its identity, and its application subclass bypasses the standard termination delegate method. Aven asks its own pages for quit approval before forwarding termination to Chromium. Dock reopen brings back the existing native window. Chromium-specific profile, WebContents, navigation, observer, and lifetime APIs stay in Objective-C++. Swift consumes the versioned [bridge protocol](../chromium/bridge/include/AvenBridge.h). A mismatched bridge version prevents the Swift framework from using the engine.

Patch application fails on conflicts. Preparation checks for unexpected tracked source changes and local edits to its copied embedder before replacing them. Dependency verification requires exact Git revisions from DEPS and rejects tracked source edits. A DEPS override of a parent's gitlink is allowed only when that nested checkout has its own verified dependency entry. depot_tools must also match its pinned commit without tracked edits. This is not a cryptographic audit of every generated or ignored file in the checkout.

## Create a candidate

Resolve the current official macOS arm64 stable version to an exact commit:

```sh
python3 tools/engine.py candidate --latest
```

Or select a particular upstream release, such as a security patch release:

```sh
python3 tools/engine.py candidate --version 158.0.8127.18
```

Both write `.local/candidate.lock.json` by default. They do not change the accepted lock or running app. An explicit `--lock` path selects another candidate file. Read the lock diff before proceeding; version resolution is not evidence that an update works with our framework.

## Sync and verify

```sh
python3 tools/engine.py sync --lock .local/candidate.lock.json
python3 tools/engine.py verify --lock .local/candidate.lock.json
```

Verification must complete all of the following:

| Gate | Check |
|---|---|
| Patch application | Our startup patch applies against the pinned commit |
| Dependency revisions | Source HEAD, prepared patch/overlay, and Git dependencies match the expected checkout |
| Native build | GN configuration, Chromium C++/Objective-C++ code, and the SwiftUI dynamic library compile; runtime executables, libraries, helpers, frameworks, and the app are signed inside out and verified against the selected certificate |
| Framework tests | Address handling, local persistence, and workspace consistency tests pass |
| Update-tool tests | Failed, missing, stale, and changed-artifact receipts cannot replace the accepted build |
| Renderer smoke | Actual Chromium executes page JavaScript through the app's SwiftUI page host, verifies its content bounds, resolves a site favicon, navigates back, retains a same-profile cookie, isolates another profile's cookies, switches a Space to another profile and back without losing its session cookie, and blocks an untrusted TLS certificate |
| Saved-build smoke | The copied build passes the same renderer suite from its saved location |

The renderer test uses temporary browser data and loopback HTTP/HTTPS servers. The HTTPS server uses a temporary self-signed certificate; Chromium must report a certificate error and send no HTTP request to that server. The fixture does not add system trust or bypass validation. It does not use a personal browser profile, external website, disabled sandbox, or mock rendering engine. It checks the running Chromium version against the selected lock.

The fixture uses Chromium's mock Keychain with its temporary data; it does not verify access to the owner's real Keychain. On 7 November, the accepted local app restored the existing workspace but page loads waited in `KeychainPassword::GetPassword` → `SecItemCopyMatching` → macOS SecurityAgent. The owner must handle that system permission prompt. Do not bypass Keychain protection, replace the existing encryption key, or add the mock-Keychain flag to normal launches. A real-profile startup check and a stable release signing identity remain necessary beyond these isolated gates.

Each verification starts by writing a failed receipt. Only successful completion replaces it with a passed receipt containing the lock, source/toolchain-input fingerprint, dependency revisions, completed checks, and hashes of the app bundle and component runtime files. Inputs and dependency revisions are checked again after the test run. Source or artifact changes invalidate acceptance.

The saved copy runs the renderer suite again after copying. Its artifacts and source inputs must still match afterward. First launch of a new component-build copy can take several minutes while macOS validates its libraries. The first certificate-signed component build exceeded the former five-minute allowance while macOS was still validating individual libraries. The outer process allowance is ten minutes; the in-app browser checks retain their separate one-minute deadline. Timeout failures preserve the end of the process log for diagnosis. No platform security settings are changed.

## Accept and run

```sh
python3 tools/engine.py accept --lock .local/candidate.lock.json
python3 tools/engine.py run
```

Acceptance requires a complete, current passed receipt and unchanged tested artifacts. It atomically switches `.local/accepted.json` to the tested app and records the lock in `chromium/lock.json`. The previous receipt and checkout are retained. Launching the accepted app rechecks its artifacts; ongoing edits to development sources do not prevent running a previously tested build.

The launcher releases the build-operation lock after validating the accepted copy. Keeping the browser open therefore does not prevent syncing or building an update.

This is local development acceptance. It does not publish a release, establish release-quality privacy behavior, or replace signing, notarization, installer/update testing, or a release review.

Development staging installs the supplied ivory app icon and SwiftUI library. A separate staged copy signs every Mach-O runtime library and bare helper executable, then nested helper apps, frameworks, and the outer browser with the configured certificate. Existing entitlements and security flags are preserved; identifiers and designated requirements are regenerated. Strict verification checks both the complete nested bundle and the external component libraries, including the final saved copy. This Apple Development setup enables local testing; Developer ID distribution signing and notarization remain release work.

Notification alerts run in separate helper bundles. Staging installs the approved image as `Aven.icns` in the browser and both alert-helper variants, removes their upstream asset-catalog icon override, and signs those helpers before signing the outer app. The distinct filename avoids reusing the cached Chromium `app.icns` image for an existing notification identity. Their bundle identifiers are retained, preserving their notification identities. A build with no recognized notification helper fails instead of silently retaining upstream branding. The branding tests cover both helpers, unrelated bundles, and repeated staging. When replacing a previously registered local build, refresh only the Aven bundles with Launch Services `lsregister -f`; do not reset global notification settings or purge the system icon cache.

On 7 November, macOS's native icon service rendered the updated helper as Aven, but System Settings retained the previous Chromium notification image. System Integrity Protection prevented restarting `usernoted` to reload that separate cache. The packaged icon is verified; delivery of a new notification and refresh of an existing cached settings image still need visual verification. Preserve notification preferences and platform security protections when investigating this cache.

## Roll back

```sh
python3 tools/engine.py rollback
python3 tools/engine.py run
```

Rollback verifies the previous build's receipt and artifact hashes before switching back. Retain its checkout and outputs while it is the rollback candidate. Rollback does not reverse browser-profile storage migrations made by a newer Chromium revision; test profile compatibility before any release channel promises downgrade support.

## Expanding verification

The current fixture suite is a first regression boundary. Add tests as the browser gains functionality: certificate errors, permission prompts, unload cancellation, renderer crashes, session restore, pin reset, space/profile switching, command-bar keyboard interaction, downloads, extensions, and split views.

An upstream security patch still goes through the same gates. Patch conflicts and regressions should be repaired in the adapter or patch set and reverified, never worked around by accepting a failed result.

No remote CI runner, release signing identity, distribution endpoint, or scheduled update checker has been configured yet. A trusted macOS arm64 build runner can execute this same sync/verify workflow; do not treat a workflow definition alone as a passing build.
