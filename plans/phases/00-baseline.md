# Phase 0 · Establish the unchanged test baseline

**Priority P0 · Effort medium, plus native build time · Risk medium · Dependencies: an Apple Silicon macOS GUI runner with the repository's development signing setup.** Prepared 12 November 2026. The checkout had no Git `HEAD` at review. Use actual source and test fingerprints. This is a verification-only phase. Read [the migration contract](../001-extract-shared-browser-core.md), [verification and engine contracts](../verification.md), and [AGENTS.md](../../AGENTS.md).

## Outcome and scope

The executor has a passing, reproducible pre-migration result for every existing test suite, including the signed browser and all focused E2E modes. Record exact inputs, evidence and environment. This phase writes only disposable build and verification data under `.local` and phase status in the plan index. Source, `Package.swift`, bridge, browser lock, accepted build pointer, test drivers, assertions and fixtures are frozen. The planned engine is Chromium `158.0.8127.18` at `6449d9f9a6a906edff724b7b220199b3fde4615c`, ABI 33. Follow any reviewed newer baseline if the checkout legitimately moved before migration work started.

## Ordered execution

Run 0.1 through 0.4 in order. Each step depends on the previous step's verification, so the results and signed artifact refer to the same pre-migration snapshot.

### 0.1 · Identify the snapshot and freeze test inputs

1. From the repository root run `git rev-parse --verify HEAD`, `git status --short`, and `git status --short --untracked-files=all -- Package.swift core platforms/macos tools chromium updater`. Record the `HEAD` and scoped status if available. When there is no `HEAD`, capture sorted relative paths and SHA-256 per file for the current package manifest, app/bridge sources, tooling and fixtures you will compare against. Leave contributors' existing work in place.
2. Run the script in [Freeze the existing tests](../verification.md#freeze-the-existing-tests), save individual hashes, and record `shasum -a 256 chromium/adblock/src/lib.rs` for the existing Rust tests. At detailed plan review the script returned 62 files and `cd5e27930fc60ad1205fac98a88b2a506c7ff91ae7ea8ba7b26eeaaa09ecf990`. This differs from the earlier tested fingerprint. Review the pre-migration drift before setting the freeze.
3. Establish a stable verification window. The engine verifier fingerprints the source, toolchain, signing identity, lock and dependencies. Coordinate with anyone changing those inputs. A subsequent changed source snapshot needs a matching rerun.

**Verify** · The digest is the reviewed one, or all drift predates the migration, is accounted for, and has its own recorded digest. The comparison includes legacy `platforms/macos/Tests/AvenKitTests`, `platforms/macos/Tests/AvenUITests`, `tools/tests`, `tools/fixtures`, `tools/smoke.py`, `platforms/macos/Sources/AvenUI/EngineSmoke.swift`, Go test files and the Rust source. Later portable tests are outside this freeze.

### 0.2 · Prepare and check the macOS runner

1. Check `uname -m`, `sw_vers`, `xcodebuild -version`, `swift --version`, `python3 --version`, `go version`, and `rustc --version`. Use a live unlocked Apple Silicon desktop with window focus, clipboard, temporary-file access, and loopback HTTP/TLS. Run only one GUI fixture job at a time. Existing Aven profiles and workspace are outside the fixture job.
2. Confirm the checkout for the lock exists and follows the [documented sync and signing workflow](../../docs/CHROMIUM_UPDATES.md#sync-and-verify). If it needs preparation, run `python3 tools/engine.py sync`. Set up the existing development identity through the [signing instructions](../../docs/CHROMIUM_UPDATES.md#local-signing-setup). Keep signing configuration local.
3. Use the existing checkout-local SQLite fixture setting in the same shell as the test and E2E commands.

   ```sh
   mkdir -p .local
   AVEN_TEST_SCRATCH=$(mktemp -d "$(pwd -P)/.local/aven-import-tests.XXXXXX")
   export AVEN_TEST_SCRATCH
   ```

**Verify** · `uname -m` is `arm64`, the fixture directory is writable, tooling versions are recorded, and the app can be signed using the normal development path. If the profile import tests fail in a generic temp directory, rerun on the normal host with the explicit scratch directory above. Preserve SQLite no-follow checks.

### 0.3 · Run the unmodified framework and tooling suites

From that shell run these commands in order. Save complete results or the log paths in the phase record.

```sh
swift test --scratch-path .local/swift-build
python3 -m unittest discover -s tools/tests -v
go -C updater test ./...
cargo test --locked --manifest-path chromium/adblock/Cargo.toml
```

**Verify** · The reviewed source has 147 AvenKit and 81 AvenUI XCTest methods, 34 Python tests, four Go updater tests and three Rust blocker tests. All pass as discovered. The review already achieved these counts, but a fresh baseline ties the results to the executor's working tree. A local-network or GUI failure needs the correct host permissions and a rerun of the original test.

### 0.4 · Build the signed baseline and run every E2E mode

1. Run `python3 tools/engine.py verify` in the same shell. It runs the default renderer checks on the candidate and saved copy and runs website-profile smoke on the saved copy. Keep the full build and verification logs. A passing old accepted receipt or the engine-free preview has a different input or runtime contract.
2. Run the receipt and artifact checks in [Phase gate procedure](../verification.md#phase-gate-procedure). With its `aven_app` and `aven_version`, run these modes serially on the exact verified app.

   ```sh
   for aven_mode in --roadmap-only --website-profiles-only --quick-view-hover-only --developer-mode-only --tab-media-only --pip-only; do
       python3 tools/smoke.py "$aven_app" "$aven_version" "$aven_mode" || exit 1
   done
   ```

3. Compare the verification receipt with current sources and preserve the baseline record. Record actual check sets and results, without copying private signing data. `verify` leaves the accepted runtime pointer unchanged.

**Verify** · Candidate and saved-copy default runs each pass the 95 exact checks. The six additional runs pass 6, 3, 6, 6, 4 and 14 checks respectively. `tools/smoke.py` enforces expected names, success, pinned Chromium version and zero requests to the untrusted TLS fixture. The receipt must match the verified source and app hashes.

## Exit gate and failure handling

- Recompute the frozen test hashes. Record the baseline revision or source fingerprint, fixture path policy, four suite results, signed receipt and all E2E results in the [phase index](../README.md). Hand phase 1 the exact compatibility snapshot.
- If signing, native build, GUI, or loopback prerequisites fail, report the named prerequisite and leave the E2E gate open. If a test fails on the unchanged snapshot, record its exact name and reproduce on the supported runner. Resolve the baseline failure before starting phase 1. Preserve test source and assertions while diagnosing it.
