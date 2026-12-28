# Linux client

Aven uses Chromium Views on Ozone for its browser window, sidebar, and command bar. The page is a Chromium WebContents. See the [desktop feature parity guide](../../docs/FEATURE_PARITY.md) for the milestone and the [current UI behavior](../../docs/UI_BEHAVIOR.md#first-linux-and-windows-clients) for implemented interactions.

For a quicker local build using prebuilt Chromium, see the [desktop prototype instructions](../desktop/prototype/README.md).

## Build storage

Apply the [mandatory cleanup procedure](../../docs/PLATFORM_DEVELOPMENT.md#build-cleanup) to **both** the Mac and Ubuntu after every run. Check free space on the actual guest filesystem before transfer and after cleanup. Keep the existing installer headroom check.

- Verify the `aven-linux-preview.service` executable, its process tree and `preview-run.json`. Protect `~/aven-build/linux-spaces/runtime`, the single `runtime-rollback`, the service configuration and `~/.config/aven-linux-preview`. Keep the service running. Never restart it to release space.
- Under the corresponding host and guest locks, reconcile `.local/linux-cross/runtime-staging`, guest `runtime-staging`, transfer packages, test-only copies under `~/aven-build` and owned temporary directories. Retire each disposable copy as soon as transfer, installation and verification no longer need it. A failed install must restore or retain a healthy preview first.
- Check legacy prototype and visual test locations such as `swift-core-port` and `sidebar-visual-candidate` for duplicated binaries, libraries and extracted runtimes. These directories can also contain source and toolchains. Verify individual outputs, open descriptors, mapped libraries, working directories and mounts before removal. Never recursively clean a mixed parent, follow links to shared helpers or cross into `/media/psf`.

## Persistent VM preview

Build-host policy (3 December 2026): compile VM test artifacts on macOS and use Ubuntu for installation, execution and verification. This applies across platforms; see [AGENTS.md](../../AGENTS.md#build-hosts-for-vm-testing). The configured ARM64 host build is qualified for development preview use; evidence and retention decisions are in `.local/linux-cross/PLAN.md`. The former on-VM producer is retired. Other target architectures and distribution releases require their own qualification.

The Chromium 159 ARM64 preview uses the [shared revision](../macos/chromium/lock.json)
and the host output `.local/aven-linux-cross/159/src/out/aven-linux-arm64`.
The desktop overlay is built with Chromium Views. Neither this build nor its
Swift and Custos adapters need the separate [CEF prototype SDK](../desktop/prototype/README.md).
Use a matching Linux sysroot and LLVM target runtime from the pinned tree.
When changing revisions, requalify the builder, including the Swift destination
and compiler wrappers, before retiring the old source. See the
[159 migration record](../../docs/CHROMIUM_UPDATES.md#chromium-159-for-linux-arm64).

For day-to-day Linux development in the configured **Ubuntu 26.04 ARM64** VM, run
this from the host Aven checkout:

```sh
make linux-build
```

To launch the latest successfully built version without compiling, use
`make linux-run`. It validates and relaunches `runtime`, preserving any unfinished
staging build and the rollback.

Run `make linux-build` on macOS. `make linux-run` also works from
`/media/psf/AvenSource` in the guest. Keep the VM running and its GNOME desktop
signed in. The host command uses Parallels Tools and the existing shared checkout;
no source-transfer server is needed.

`make linux-build` invokes the macOS builder and transfers its
Linux runtime package to Ubuntu. It requires release Core, architecture-matched
ELF files, complete file hashes and private-Space runtime receipts. The build and
transfer share a host lock; installation uses the existing guest service lock.
It keeps the current browser open while compiling, validates the new package,
gracefully stops this user's Aven browser instances, and replaces the
preview. Other browsers are unaffected. The persistent profile is
`~/.config/aven-linux-preview` in the guest; build replacement never deletes it.
Build failure leaves the old browser running. Failed startup restores the
previous build. Shutdown that does not finish within two minutes aborts
replacement without force-killing the browser or its private storage.

The host builder and baseline must match their qualification receipt before and
after compilation. The runtime receipt records `buildHost` as `Darwin` and
`coreConfiguration` as `release`; debug Core and changed or incomplete packages
are rejected before stopping the browser. A missing host qualification never
falls back to VM compilation.

The configured build root is `~/aven-build/linux-spaces` in the guest:

- `runtime` is the current preview, `runtime-staging` is the bounded candidate
  slot, and `runtime-rollback` is the preceding working build.
- `preview-run.json` records the latest successful replacement's hashes and PID.
- `~/.config/aven-linux-run.json` identifies the guest staging directory; its old
  build baseline remains a historical record. Host builder qualification is in
  `.local/linux-cross/preview-qualification.json`. Changes to its recorded inputs
  require requalification. ARM64 preview checks do not qualify an x86-64 browser.

The enabled user service `aven-linux-preview.service` starts with the graphical
session and restarts the preview if it exits. To intentionally stop it, use
`systemctl --user stop aven-linux-preview.service` inside the guest; use `start`
to restore it and `status` or `journalctl --user -u aven-linux-preview.service`
to inspect it. After meaningful Linux changes, use `make linux-build`, and leave
one preview running at handoff. Close disposable test browsers afterward.

Both standard preview commands install Aven's desktop entry and Fold ivory icon
under the user's data directory (`XDG_DATA_HOME`, otherwise `~/.local/share`).
The native Wayland ID `aven` matches `aven.desktop`; X11 uses class `Aven`.
The launcher starts this same service and profile. Artwork and provenance are
in [assets](assets/README.md). This launcher is for the configured preview;
distribution packages need their own executable entry.

Implementation sources: the user's live-preview requirements (1 December 2026),
Aven's existing guest incremental build/link scripts and checked-in build/package
helpers. The command is `tools/linux_run.py`; replacement, process selection,
package-transfer and failure-preservation checks are in
`tools/tests/test_linux_run.py`. The configured service uses a persistent
exact-executable AppArmor user-namespace rule for the Chromium sandbox.
Verified on 1 December 2026: the build-and-relaunch workflow (now
`make linux-build`) completed in the configured VM;
the visible replacement used the same profile, exactly one Aven browser process
remained, and the current/rollback executables were independent files. Eleven
focused workflow tests and scoped lint/format checks passed. The separated
`make linux-run` was then verified in the VM: it relaunched the same binary
hashes with the same profile and performed no compilation. This verification
did not repeat the browser feature suite or an x86-64 run.

Host migration checks, 3 December 2026: the complete pinned Chromium cohort and
reviewed Custos successor compiled on the Mac with native host tools. The fixed
builder uses Chromium's pinned Python 3.11 rather than macOS's older default,
and checks 685 immutable tool/SDK/config inputs. Eighteen launcher tests and scoped
style checks pass, including refusal of guest compilation, changed/incomplete
packages, concurrent replacement, failed transfer and rollback. A successful
installation receipt authorizes retirement of the previous host package copy;
an unrecognized or failed candidate remains protected.

The isolated macOS Swift 6.4.2 toolchain cross-builds release Core with `-O` and
whole-module optimization, without `DEBUG`. Its tests ran in Ubuntu: 276 tests,
zero failures and one TPM-dependent skip. `AVEN_TEST_FIXTURES` supplies the
guest-visible fixtures while ordinary local tests retain their default paths.
The normal library retains all existing C exports, uses only `$ORIGIN` in
RUNPATH, and has no writable/executable LOAD segment. Custos also cross-builds
on macOS using matching guest TPM/glibc link inputs; startup, ABI checks and 66
tests across six Mac-built suites pass in Ubuntu. The complete package passes
557 ELF dependency checks and the native Space/profile, command/Find, unload-veto,
clean-relaunch and navigation-preflight smoke. Optional Qt backends are unavailable
in this GNOME VM; TPM-backed mounts, a full x86-64 browser and release portability
remain unqualified.

`make linux-build` installed this package through the normal service transaction.
`make linux-run` then relaunched identical binaries without changing build logs or
component receipts. The persistent profile and independent working rollback were
verified; one preview remains active. Detailed identities are in
`.local/linux-cross/adoption.json`.

The controlled native comparison held the old Core, synthetic workload,
foreground state and viewport fixed. Median forced-layout time changed from
56.3 ms to 10.31 ms; idle animation remained approximately 60 fps in both builds.
These synthetic results do not establish the cause of the reported website lag,
a sole cause, or removal of a frame-rate cap. Receipts are in
`.local/linux-cross/performance-{before,after,comparison}.json`.

The Linux GN configuration leaves `use_ozone` at Chromium's per-toolchain
default: enabled for Linux target objects and disabled for macOS host generators.
Forcing it globally also changes host tools and breaks their compilation. The
isolated host graph's actual Linux and macOS compile commands verify this split;
the explicit Wayland/X11/headless platform selection remains unchanged.

Performance follow-up, 2 December 2026: the installed Swift build records show
`-Onone -DDEBUG` for Core and its desktop bridge; the native UI already uses
`-O2`. The release launcher/staging change passes twelve tooling tests, including
rejection of a stale debug Core. Guest release compilation confirms `-O` and
whole-module optimization for both Core modules, without `-DDEBUG`. Release
Core/bridge tests passed 271 cases; the encrypted-mount case is unqualified in
this VM without its required TPM device. The exact release library also passed
eleven native split/drag checks with the retained engine in isolated staging;
that terminal staging copy was retired after verification. Optimized-engine
adoption is tracked separately from the frozen DCHECK-off native comparison in
`.local/linux-performance/PLAN.md`. That earlier guest rebuild was checkpointed and superseded by the qualified
Mac-host cohort described above. Use the managed guest rollback for recovery. Future builds use the Mac-host baseline.

## Source-build reference

The commands in this section describe the earlier source workflow. For VM
testing, use the host-only policy and qualified preview commands above. Do not
resume the Rosetta/on-VM build route during the macOS migration.

Sync Chromium and depot_tools to the revisions in the [Aven lock](../macos/chromium/lock.json) and run the Chromium dependency hooks. Use a separate Chromium checkout for desktop development. The upstream [Linux build guide](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/docs/linux/build_instructions.md) documents an x86-64 host. An ARM64 host also needs to run pinned x86-64 tools such as Clang and Rust.

From the Aven checkout, with the pinned depot_tools on your path:

```sh
python3 platforms/desktop/build.py /path/to/chromium/src linux
cd /path/to/chromium/src
out/aven-linux-arm64/chrome --aven-desktop --ozone-platform=wayland --user-data-dir="$(mktemp -d)"
```

The [GN arguments](args.gn) include Wayland, X11, and headless Ozone backends. Pass `--arch x64` to build for x86-64. The output then goes to `out/aven-linux-x64`. Keep the output directory together for a component build. Use an isolated user data directory for each test run.

For Swift-backed tabs and navigation, build `AvenCoreDesktopBridge` with Swift 6.3 or later for the target architecture, using `swift build --configuration release --product AvenCoreDesktopBridge`. Pass `--swift-bridge /path/to/libAvenCoreDesktopBridge.so` to the build command and add `--aven-desktop-swift` beside `--aven-desktop` at launch. The bridge loads from the executable's directory. Make the matching Swift runtime available to the dynamic loader, as described in the [bridge build instructions](../desktop/prototype/README.md). The existing `Workspace.json` stays in the startup Chromium profile directory. The active Space and its tabs use the matching `Profile <UUID>` directories for browsing under the Chromium user data directory.

On an ARM64 Ubuntu build host using Parallels Rosetta, install the pinned amd64 sysroot with `python3 build/linux/sysroot_scripts/install-sysroot.py --arch=amd64` from the Chromium checkout. Set `host_toolchain = "//build/toolchain/linux:clang_x64"` with `--gn-args`. The x86-64 loader and runtime libraries need to be available even to build subprocesses that start with an empty environment. The target stays ARM64.

The Ubuntu 26.04 ARM64 verification build also required the pinned Wayland 1.26.0 scanner compiled for the native host. The guest-only build adjustment and focused generator commands from that run are in the ignored `.local/linux-port-transfer/resume-gn-wayland.sh` evidence. The resumed full build log is `~/aven-build/build-linux-chromium-native-scanner.log` in the guest. Ordinary builds keep Chromium’s existing scanner target.

## Verify the prototype on Ubuntu in Parallels

For the pinned Chromium build, use [pinned_smoke.py](Tests/pinned_smoke.py) with
the existing host-side input driver. Copy it and `workspace_e2e.py` into the
same guest directory. Set up an executable guest wrapper for the signed-in
`parallels` GNOME Wayland user:

```sh
#!/bin/sh
export LD_LIBRARY_PATH=/home/parallels/aven-build/swift-core-port/toolchain/usr/lib/swift/linux
exec /usr/bin/python3 /home/parallels/aven-tests/pinned_smoke.py "$@"
```

Keep the staged Chromium runtime, the corresponding Swift bridge, and the
configured Chromium sandbox available in the guest. From the host:

```sh
run=$(date -u +%Y%m%d-%H%M%S)
python3 platforms/linux/Tests/run_workspace_e2e.py 'Ubuntu 26.04 ARM64' \
  /home/parallels/aven-tests/run-pinned-smoke /home/parallels/aven-gn-stage/chrome \
  "/tmp/aven-pinned-$run" ".local/linux-e2e/pinned-$run"
```

The guest runner creates its own disposable Chromium user-data directory. It
checks command and Find focus, distinct cookie and localStorage state, shared
state across two Spaces in one profile, cross-profile request refusal, and a
late beforeunload veto of a hidden page after the active page approves. The
report includes the browser/renderer process evidence and request log. A
scoped timeout or unavailable accessibility target exits unsuccessfully.
`python3 platforms/linux/Tests/pinned_smoke.py --self-test` checks the seed
and loopback fixture without launching Chromium. The fixture was validated
against pinned Chromium 158.0.8127.18 on Ubuntu 26.04 ARM64 Wayland and Swift
6.4.2. The 15 November 2026 run verified both native beforeunload prompts,
keyboard veto, retained drafts, approved process exit, and clean relaunch.
The exact executable and captures are indexed in
`.local/linux-e2e/20261115-pinned-runtime-index.json`.

### CEF prototype

Open the prototype at `https://www.chromium.org/` and leave the window active
with the sidebar on the left. Run the host-side capture sequence from macOS.

```sh
bash platforms/linux/Tests/verify_prototype.sh
```

Inspect the timestamped screenshots in `.local/linux-e2e/`:

1. Chromium's favicon and the selected tab appear beside the live page.
2. Ctrl+L selects the current address and opens the full command bar over the
   still-visible, dimmed page. Escape restores the original view.
3. Ctrl+S hides the sidebar and expands the live page. Pressing it again docks
   the sidebar.
4. Ctrl+Shift+S moves the docked sidebar and its Linux window controls to the
   other edge. The second press restores the original side.
5. Ctrl+T opens the new-tab command bar. Submitting `example.com` opens a second
   live tab. Ctrl+W returns to the first live tab.

This sequence sends real guest input. It captures evidence for visual
inspection and does not infer a pass from a successful screenshot command.

## Test the Swift-backed Workspace

Use the Swift-linked build from the [desktop prototype instructions](../desktop/prototype/README.md). In the Ubuntu guest, copy `Tests/workspace_e2e.py` to the signed-in `parallels` user's filesystem. Create an executable guest wrapper that sets the Swift library path and, when needed, `CHROME_DEVEL_SANDBOX`. The wrapper then runs `python3 /path/to/workspace_e2e.py "$@"`. The guest needs Python GI and the AT-SPI 2.0 typelib. Run the host driver from macOS while the Ubuntu GNOME Wayland session is signed in.

```sh
python3 platforms/linux/Tests/run_workspace_e2e.py 'Ubuntu 26.04 ARM64' \
    /home/parallels/run-workspace-test /home/parallels/aven/bin/AvenPrototype \
    /tmp/aven-workspace-results .local/linux-e2e/workspace
```

Use a fresh guest result directory for each run. The guest confirms the fixture window is active through AT-SPI before requesting input. The host sends real Parallels keyboard events and acknowledges each request through the run's private files. The test uses a loopback HTTP fixture and temporary browser data, closes and relaunches the same Workspace, and collects screenshots, `result.json`, and `browser.log` under the specified local directory. A passing report verifies folder and Essential actions, open- and closed-tab results, live draft retention after Space switches and close veto, and persistent tab and Space identity.

Add `--profiles` before `"$@"` in a separate guest wrapper to run the profile scenarios. They verify cookies and local storage in two separate Chromium profiles across relaunch, storage shared by Spaces in the same profile, and routing of assigned addresses against the profile of the actual browser context.

Use `--regular-windows` to test the native Ctrl+N and window activation workflow. The test checks the focused command bar, inherited Space, one live renderer, independent child selection, retained draft and history, and restoration of the hidden primary when the last child closes. Use `--show-in-new-window` to test the direct tab context action, unchanged primary selection, and retention without a repeated network request.

Use `--find` in the guest wrapper to run the native Find scenarios. The fixture exercises real Chromium counts and active matches, query replacement, clearing and dismissal, and preservation of the page’s live form across a tab switch.

Use `--downloads` to test the native Downloads view. The fixture saves a disposable attachment twice, compares both files' bytes, and checks completion, Escape, and the retained live form. The files stay inside the test’s temporary browser data directory.

Use `--download-controls` to pause, resume, and cancel a slow local attachment through the native keyboard controls. The fixture checks Chromium's received byte counts, terminal status, absence of a final file, and return to the live browser.

Use `--split` to test two Chromium views in one Swift-backed group. The fixture verifies separate document bounds for both arrangements, focus changes through live form fields, draft retention across resize and detach, and group identity and selection after relaunch.

Use `--split-command` with a bridge that exports the split command to test Ctrl+Shift+= on the US layout, preview cancellation, selected-tab duplication, a ranked existing page, a new destination, and the four-pane limit.

Use `--quick-view` with a bridge that exports the link presentation policy and Quick View lifecycle. Pass `--guest-pointer /path/to/disposable-mouse` to the host driver for compositor-delivered clicks. The pointer helper receives physical guest screen coordinates, so its display bounds and the test's GNOME top-bar offset must match the test desktop. The test only clicks within the active, disposable fixture window. It checks preview focus, unload veto and approval, repeated and outside dismissal, a fresh page on reopen, source draft retention, and refusal of cross-profile link and redirect requests.

Use `--space-theme` to exercise the Identity and Theme sections, presets, color counts, validation, immediate opaque-palette preview, and saved gradients after relaunch. It checks the live page across Escape and Save, and captures a dark complementary pair beside the left dock and a light three-color draft beside the right dock. The gradient swatch is painted in the editor. The browser uses a sampled opaque background and the gradient’s primary accent.

Use `--recent-tabs` with a bridge that exports the Recent Tabs session. The host test holds and releases the virtual Control and Shift keys separately. It checks retention of separate live forms across Spaces, reversal, Escape and accessible backdrop dismissal, and both unload decisions on a protected tab. Use `--recent-tabs-paging` to verify wrapping between two native pages of rows. The separate `--recent-tabs-pointer` diagnostic uses the disposable mouse helper and checks physical dismissal before releasing Control.

Use `--settings` with a bridge that exports the browser preferences. The test verifies a separate native Settings window, its menu and Ctrl+, entry points, keyboard and accessible button actions, both sidebar positions, complete URL display, and physical Shift-click with Quick View off and on. It uses the disposable mouse helper for link input and for reactivating the fixture browser if Wayland declines automatic activation.

## Spaces and private storage

The Library includes the Spaces manager and the existing Identity/Theme editor.
The source build now stages the architecture-matched encrypted-Space runtime for
both x86-64 and ARM64. See [runtime, dependency and verification details](vault/README.md).
Use `Tests/spaces_e2e.py` with the same guest wrapper and host input relay as
`pinned_smoke.py` to exercise the drawer, encrypted profiles and clean shutdown.
The guest fixture creates and removes only its own configuration-root profile.
