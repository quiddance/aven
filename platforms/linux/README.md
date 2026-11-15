# Linux client

Aven uses Chromium Views on Ozone for its browser window, sidebar, and command bar. The page is a Chromium WebContents. See the [desktop feature parity guide](../../docs/FEATURE_PARITY.md) for the milestone and the [current UI behavior](../../docs/UI_BEHAVIOR.md#first-linux-and-windows-clients) for implemented interactions.

For a quicker local build using prebuilt Chromium, see the [desktop prototype instructions](../desktop/prototype/README.md).

## Build and run

Sync Chromium and depot_tools to the revisions in the [Aven lock](../macos/chromium/lock.json) and run the Chromium dependency hooks. Use a separate Chromium checkout for desktop development. The upstream [Linux build guide](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/docs/linux/build_instructions.md) documents an x86-64 host. An ARM64 host also needs to run pinned x86-64 tools such as Clang and Rust.

From the Aven checkout, with the pinned depot_tools on your path:

```sh
python3 platforms/desktop/build.py /path/to/chromium/src linux
cd /path/to/chromium/src
out/aven-linux-arm64/chrome --aven-desktop --ozone-platform=wayland --user-data-dir="$(mktemp -d)"
```

The [GN arguments](args.gn) include Wayland, X11, and headless Ozone backends. Pass `--arch x64` to build for x86-64. The output then goes to `out/aven-linux-x64`. Keep the output directory together for a component build. Use an isolated user data directory for each test run.

For Swift-backed tabs and navigation, build `AvenCoreDesktopBridge` with Swift 6.3 or later for the target architecture. Pass `--swift-bridge /path/to/libAvenCoreDesktopBridge.so` to the build command and add `--aven-desktop-swift` beside `--aven-desktop` at launch. The bridge loads from the executable's directory. Make the matching Swift runtime available to the dynamic loader, as described in the [bridge build instructions](../desktop/prototype/README.md). The existing `Workspace.json` stays in the startup Chromium profile directory. The active Space and its tabs use the matching `Profile <UUID>` directories for browsing under the Chromium user data directory.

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
