# Windows client

For a Windows task, follow the [platform workflow](../../docs/PLATFORM_DEVELOPMENT.md) with `windows` as the primary platform. When a fix starts elsewhere, include affected Windows code and tests in the [same PR](../../docs/PLATFORM_DEVELOPMENT.md#bug-fix-parity).

WinUI 3 owns the window and view tree. [AvenView](WinUI/AvenView.h) composes the [backdrop](WinUI/BrowserBackground.h), [address bar](WinUI/AddressBar.h), [tab sidebar](WinUI/TabSidebar.h), and [command bar](WinUI/CommandBar.h), using the [shared desktop appearance values](../desktop/prototype/appearance.h). Chromium owns the live page host and DevTools. See the [desktop port crosswalk](../../docs/DESKTOP_PORT.md) and [current UI behavior](../../docs/UI_BEHAVIOR.md#arm64-desktop-prototypes).

The ordinary Windows 11 ARM64 DLL build completed through normal staging, GN and Ninja as Chromium `B6DFF51B…` (receipt `E5E72C04…`). Its coherent build cache remains available with a final no-work result. The matching private-boundary WinUI `2684D50D…` (receipt `0BA87C3F…`) preserves all 58 named ordinals, imports and manifest. Focused private appearance cases captured both docks at 192 DPI with the shared 10 DIP page corners and 6 DIP boundary. Both PowerShell cases passed, and the left receiver’s report-only refusal remains recorded. Public Normal and Strong PowerShell cases passed on both docks using the current public input fixture. Their verification record preserves the Normal-left receiver’s capture-helper refusal and independent image verification. Full private lifecycle regression on this pair remains pending. [Public regression verification](../../.local/aven-gn-source-review/windows-pinned-stage-preflight/pinned-private-page-shared-boundary-v1/runtime-public-v1/verification.json) The installed **Aven Prototype** shortcut still uses publication `D9208A6D…`, Chromium `33AF68B5…` and WinUI `562EA9E2…`. These trials preserved its files, profiles and shortcuts. [Ordinary build](../../.local/windows-e2e/windows-native-ordinary-arm64-baseline-v1-compile/attempt-1-terminal.json) · [Matching WinUI](../../.local/windows-e2e/windows-native-pinned-private-page-boundary-on-a696-v1-winui/receipt.json) · [Scoped appearance evidence](../../.local/aven-gn-source-review/windows-pinned-stage-preflight/pinned-private-page-shared-boundary-v1/runtime-appearance-v1/verification.json)

For a quicker local build using prebuilt Chromium, see the [desktop prototype instructions](../desktop/prototype/README.md).

The prototype's [end-to-end runner](Tests/prototype_e2e.ps1) verifies the native sidebar, tab and window lifecycle in the Windows guest. Add `-TestHoverClose` to exercise pointer-close after a divider resize. That sequence is intermittent and remains a separate diagnostic; the default run checks the accessible close action.

## Inline PDF qualification

Stage the matching Windows engine and WinUI shell together. [Desktop staging](../desktop/build.py) applies [the shared PDF patch](../desktop/chromium/pdf_viewer.patch) separately from playback, copies the shared command header and installs the Windows PDF adapter in `aven_desktop`. The native toolbar needs the `AvenWindowPdf1` export. Refresh Chromium and its bundled viewer resources before testing. A shell-only update cannot exercise this path.

Use an isolated guest profile and a synthetic multipage PDF. Check an extensionless PDF, a redirect, an attachment, a corrupt response, an embedded document and the external-PDF preference. Confirm the address, no unsolicited download and a single file on explicit Save. Exercise valid and invalid page edits, fit, rapid pinch reversal, rotate, zoom shortcuts, resizing and switching split panes. Check the focused stream, painted edges during pinch, sharp content after release and Back during an open menu. Test print and save cancellation and completion, keyboard and pointer use, Narrator, high contrast and reduced motion. Record the guest and candidate identities with the results on QUI-108.

## Release qualification

Keep the two Aven text files staged by the desktop build. Retain
`WindowsAppSDK-LICENSE.txt` and `WindowsAppSDK-NOTICE.txt` from the WinUI
output. These come from Microsoft.WindowsAppSDK 2.6.5 through the restored
[NuGet package path](https://learn.microsoft.com/en-us/nuget/consume-packages/package-references-in-project-files#generatepathproperty).
Review the SDK runtime file list against the files placed by NuGet for this
[self-contained deployment](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/deploy-overview).
Check accompanying component terms and notices separately. Before distributing
Microsoft code, document compliance with section 3, including protective
terms agreed by distributors and external users and the indemnity obligation.
Keep those terms scoped to the Microsoft components. Packaging verifies the
two notice hashes only. Hold distribution until that review is complete.

When including Private Spaces, stage the complete provider under
`PrivateStorage`. The release packager checks the manifest, notices, source
archive, changes, installer and rebuild materials. Before shipping, test a
[modified compatible DLL](vault/DOKANY_MODIFICATIONS.md#using-a-modified-user-mode-library)
in a separate local copy with a disposable profile. Record the loaded library
identity and mount, unmount and reopen results. Verify the original signed
candidate independently.

Track [QUI-159](https://linear.app/quiddance/issue/QUI-159) separately for each
signed package. Record the archive SHA-256, Aven and Chromium versions, native
host CPU, package CPU, physical or virtual machine, Windows edition, build and
UBR, graphics adapter, driver, actual acceleration mode and fixture results.
Mark each missing observation untested. Keep profiles and raw credentials out
of the record.

| Target | Evidence available on 23 December 2026 | Still required |
| --- | --- | --- |
| Windows 10 1809 x64, build 17763 | Intended floor in the WinUI project | Native AMD64 first install, earliest working UBR and Direct3D with staged `d3dcompiler_47.dll` and system UCRT |
| Windows 11 x64 | Standalone Swift and WinUI checks under ARM emulation | Integrated package on native AMD64 hardware |
| Windows 11 ARM64 | Development builds in the ARM64 VM | Signed package in a clean guest and on ARM64 hardware with physical GPU and capture devices |

When updating a checkout that already has the previous ADTS patch,
use a full Aven history. The host verifies the exact former patch and
each changed file before replacing the overlay. If the previous blob
is unavailable, fetch the history or stage a fresh pinned checkout.
Preserve unrecognized edits and all staged files.

**Host preflight.** Follow [update packaging](../../docs/APP_UPDATES.md)
for configuration and signing. Keep the exact qualified `custos.dll` with
`Custos/receipt.json` and its entire `licenses/` tree. Any change to that
DLL, including signing, needs a matching qualified SDK receipt. Run from
the repository root with `ARCH=arm64` or `ARCH=amd64` (the build calls it
`x64`). Use a fresh output path outside the candidate directory.

```sh
python3 -m unittest tools.tests.test_windows_updater_package.WindowsReleaseTests
python3 tools/package_update.py pack --root "$CANDIDATE" --os windows --arch "$ARCH" \
  --url "$AVEN_ARTIFACT_URL" --output "$ARCHIVE"
```

`pack` checks the PE headers of the launcher, helper, engine, `chrome_elf.dll`,
`d3dcompiler_47.dll` and selected app-local libraries. It also checks the
update settings, icon font, Chromium data and locale files, staged
notices and Custos receipt. It rejects Widevine-named directories and DLLs.
It cannot establish a complete import graph, effective build flags, signatures,
license clearance or runtime behavior. Check dependency, asset, trademark and
distribution records separately, including Chromium, Swift, Windows App SDK,
media components and the [private storage provider](vault/README.md).

**Clean Windows runs.** Use an isolated test account and disposable installation
and profile. Repeat the following on each supported target with ordinary GPU
settings and a separate software fallback run. Record the actual mode in
`chrome://gpu`. Keep fallback results separate from hardware acceleration.

| Check | Procedure and expected result |
| --- | --- |
| Startup and sandbox | Run [install access tests](Tests/install_access_test.ps1) against an owned temporary output. Check the installer grants both sandbox capabilities throughout the release tree. Open the actual shortcut and bare `Aven.exe`. Verify one WinUI entry, live page paint, input, sandboxed renderers and no sandbox-disabling switches. Relaunch after normal quit and check the saved Space and tabs. [Pinned smoke](#pinned-chromium-smoke) exercises development `chrome.exe` only. |
| Playback and capture | Serve the existing [local fixtures](../../tools/fixtures/README.md) with `python -m http.server 8765 --bind 127.0.0.1 --directory tools/fixtures`. At `http://127.0.0.1:8765/`, exercise `tab-media.html` audio and video, then **Play video**, **Use devices** and **Stop devices** in `pip.html`. Verify deny, allow and release. Record physical capture separately from simulated input. |
| Codec boundaries | Record actual playback or a recoverable unsupported result for `native-media.mp4` and `native-audio.aac`. Compare decoder details with the build and notices. Inspect effective GN arguments for both Widevine flags set to false. Verify a Widevine request remains unavailable and the page stays responsive. `protected-media.html` exercises Clear Key only. |
| Recovery | Rehearse a valid update, a rejected artifact and a failed replacement in disposable installations. Check the original stays usable or is restored, the profile survives, and restart opens WinUI with intact sandbox access. Follow [interrupted update recovery](../../docs/APP_UPDATES.md#connect-a-native-host) if required. |
| Accessibility | Repeat launch, permission and update flows with keyboard, pointer and Narrator, then with animation effects off. Check focus, readable progress and retry or cancel after errors. Reject blank windows, repeated loading and duplicate launcher entries. |

**Open release blockers.** At Aven `57afef48`, the [Windows entry point](chromium/pinned_winui_startup.patch)
requires Aven switches while [updater relaunch](../../updater/platform.go)
starts `Aven.exe` without arguments. [Update staging](../../updater/install.go)
extracts beside the installation, outside its inherited [sandbox grants](install_access.ps1).
Prove correct startup and access after replacement before sign-off. This review
used QUI-159, the linked Aven sources, [desktop staging](../desktop/build.py)
and [Windows packaging tests](../../tools/tests/test_windows_updater_package.py)
on 23 December 2026. No release run is implied.

## Installed release activation

An installed bundle launches `Aven.exe` from its stable installation directory.
The packaged shortcut must point at that executable and use AppUserModelID
`Quiddance.Aven` to group with its taskbar windows. The repository does not
create that shortcut. Use `%LOCALAPPDATA%\Aven\User Data` for normal release
registration so links, bare starts and updater restarts share a singleton.
Any explicit custom profile must also be supplied at launch to reuse it.
`register_browser.ps1` prefers `Aven.exe` and falls back to the existing
`chrome.exe` development layout. The helper's `-PlanOnly` flag previews
the HKCU registration without writing it. Only Windows can choose the default.

Chromium's launcher check also recognizes `Aven.exe` so non-component
builds keep the child-process integrity mitigations and renderer policy
extensions. Check the signed release separately from component builds.

For release QA use a disposable Windows installation and user account.

1. Run `Tests/register_browser_test.ps1`. Launch the package directly, via
   its shortcut and after an update. Verify the profile, one taskbar group,
   capture attribution, working page processes and no stock Chromium tasks.
   Create a Space with a separate profile. Check that desktop shortcut
   arguments, icons and application identity remain unchanged.
2. In General, dismiss Default Apps, then select one and both web protocols.
   Return each time and check the spoken and visible status, including an
   unavailable handler and a failed registration. Exercise keyboard, pointer,
   Narrator and reduced motion.
3. Click one HTTP and one HTTPS link from another application. Repeat cold,
   during pending setup, warm, minimized and on another virtual desktop.
   Test the same URL twice, a surviving secondary window, an open draft,
   a protected destination and Traffic Control routes to Glance and Space.
   For each click record elapsed time to the first usable frame and counts
   of destinations, blank tabs and duplicate deliveries. Check that only the
   chosen destination gains focus. Launch without a URL to verify restoration.

## Run installed Aven

From the repository, run `make windows-run` (`make run-windows` is an alias).
On macOS this uses the existing Parallels CLI and VM
`add74ad3-519a-4a1f-b94c-0e9c200637d1`, as its current user, through the existing
`\\Mac\AvenSource` share. The VM and its signed-in Windows desktop must already
be available. The command does not start the VM, build, install or replace an app.

Directly on Windows, Python can run `tools/windows_run.py`, or use the built-in
PowerShell entry without Python:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File platforms\windows\run.ps1
```

The launcher uses only `%USERPROFILE%\Aven Dev\chrome.exe`, with the normal
`--aven-desktop --aven-winui-island --aven-desktop-swift --aven-pinned-private-window --no-first-run --no-default-browser-check`
flags and `%LOCALAPPDATA%\Aven Dev\User Data`. A matching installed browser is
reused without starting another instance. Ordinary restore/foreground requests
are best effort: the command reports when Windows keeps the current foreground
window, while still succeeding because Aven is already running. Missing,
ambiguous or differently configured installed browsers refuse rather than
falling back to a staged runtime or another profile. A new launch goes through
the existing Explorer desktop and reports that launch was requested; it does
not claim verified startup. The host wait is bounded to30 seconds; a timeout
may leave Aven running and never retries or requests a browser shutdown.
Process arguments are compared internally, never printed or saved; profile
contents are not inspected or modified.

Host dispatch checks: `python3 -m unittest tools.tests.test_windows_run`.
Windows-only mocked decision checks: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File platforms\windows\Tests\windows_run_test.ps1`.
The latter replaces process/activation/launch operations and opens no app.
Verified on 1 December 2026: all seven host dispatch tests and scoped Python style
checks pass. Windows PowerShell 5 parsed both scripts with zero errors; mocked
decision checks exited0. The earlier [host invocation](../../.local/windows-run-operator/windows-run-verification.json)
(`E2B82771…`) exited0/`Activated installed Aven.`, reusing the same 13 processes
and primary 13740, already foreground before and after. The later
[rebuild installation](../../.local/windows-e2e/windows-rebuild/actual-install.json)
(`21163461…`) cold-launched installed primary 7832 through the tracked `run.ps1`
guest entry and verified its visible, stable exact Native929F/UIA012/CoreC8
cohort. A separate [isolated startup successor](../../.local/windows-e2e/windows-rebuild/startup-smoke-successor.json)
passed visibility, modules, 3-second stability and normal typed Int32 exit0.
The utility and installer did not inspect profile contents. Foreground switching
and minimized-window restore remain unverified.

## Incremental Chromium builds on macOS

Keep one Windows checkout and Ninja output per active branch of Chromium, architecture and configuration. Use the commit and depot_tools revision from [the desktop pin](../macos/chromium/lock.json). A Chromium branch change, such as 158 to 159, needs a separate cold build. Keep the working build available during qualification. The release cache in `aven-builds` currently targets macOS. Windows requires its own object files and SDK.

For local edits on a qualified checkout, reuse the existing output. Verify the source pin, target, build arguments, toolchain and SDK before reusing it. With the host-built ARM64 content blocker, Swift bridge and validated Custos package available, stage the current task from its worktree under the shared build lease.

```sh
python3 platforms/desktop/build.py "$CHROMIUM_SRC" windows --arch arm64 \
  --stage-only --preserve-gn-args --custos-sdk "$CUSTOS_PACKAGE" \
  --swift-bridge "$AVEN_WINDOWS_BRIDGE"
```

Omit `--preserve-gn-args` on the first stage to initialize the Windows arguments. The desktop tool composes dependent patches against the pin in a temporary Git index and checks the result before applying it. A conflicting checkout needs inspection. Preserve unknown edits. Repeating the stage leaves identical sources and independent Custos files in place. For a full build use the same desktop entry point with `--preserve-gn-args` and remove only `--stage-only` to keep the qualified SDK and toolchain settings. It holds the shared Chromium lease through pinned host GN and Ninja in `out/aven-win-arm64`. Run any additional dry-run checks inside the qualified producer. Stage the matching WinUI and Swift runtime files separately for an isolated guest test.

Implementation basis on 22 December 2026 was the requested Windows parity work, the Aven desktop staging tools, the cold-build decision in `aven-builds` at `b76ee5c`, and official Chromium `159.0.8154.113` at `d5259508ce2741a8a95a777bc5322901f84ffbf2`. On macOS the stage includes Aven’s existing host gperf adjustment from the 15 November Windows cross-build. It lets the secondary Windows toolchain use the host Xcode executable without importing the Mac-only SDK configuration. The Windows patch contexts follow the upstream message pump, DevTools, private window, GCM and Settings changes. The staging tests in `tools/tests/test_engine.py` and `tools/tests/test_windows_custos.py` cover patch ordering, conflict handling and repeat staging.

On 22 December 2026 the macOS host built the Windows ARM64 `chrome` target at that pin. An immediate second Ninja dry run reported no work. The [navigation declarations](../desktop/chromium/desktop_navigation.h) let Chromium’s browser client register the shared throttle without pulling in Windows UI headers. The [media service](chromium/media_service.h) tracks opaque window identities at pointer width. Its [Windows test](Tests/media_service_test.cc) checks collisions in the low 32 bits and repeated removal. Windows 11 ARM64 verified the staged files and ran the full candidate with a disposable profile. The Custos ABI, simulated hardware callbacks and SQLite creation and reopen checks passed. Physical Windows Hello and the optional mounted-profile fixture were not exercised.

## Build storage

Apply the [mandatory cleanup procedure](../../docs/PLATFORM_DEVELOPMENT.md#build-cleanup) to **both** the Mac and the Windows guest after each run. Record free space on the actual Windows build and staging volumes before and after. A guest that is off or unreachable leaves cleanup pending until the next connection.

- Protect the installed `%USERPROFILE%\Aven Dev` runtime, its managed recovery copy and `%LOCALAPPDATA%\Aven Dev\User Data`, even with the browser closed. Check installation records and executable paths, child processes, loaded DLLs and outstanding handles. Keep private mounts and user files untouched.
- Check owned entries in `%USERPROFILE%\aven-build`, task-specific `%TEMP%` directories, disposable test installations and the Mac's transfer and result directories. Remove finished component payloads, duplicate runtimes, ZIPs, unpacked packages, test-only EXE/DLL/OBJ/PDB copies and temporary traces. Keep release symbols and required shared build inputs. A `\\Mac` share is host storage and must be reconciled there.
- Use the existing fixed work locations and mutexes. Preserve required Chromium, Swift and WinUI incremental caches. Never allocate a numbered replacement for a locked directory. If a handle is still open, record the owner and retry after it exits. Never kill the installed browser, traverse junctions or clear an entire Temp, build or profile tree.

The guarded component caller now uses a fixed `aven-build\aven-sidebar-component-arm64` work location under its existing native-lane mutex. An occupied work directory refuses replacement. After the owned compiler retires, only its verified OBJ/PDB files are removed; the matching EXE remains for the paired test. A fully completed successful run removes the exact disposable payload after its process and runtime-restoration checks. A failed or uncertain run retains that one work location, blocking another allocation until it is deliberately retired. Compile commands, outcomes, hashes and logs stay in the small host result directory. These caller changes are applied: native PowerShell5 verified all seven pinned inputs, parsed the scripts and passed all nine actual filesystem/handle safety cases without running a compiler or product. The fixed-slot compiler-to-run lifecycle remains unverified pending the next needed component change; these safety checks do not change the earlier B07 failure at phase117. Existing ABI/import/provider/native qualification limits are unchanged.

## Custos and Private Spaces

Windows builds require a matching [Custos package](../../tools/windows_custos.py). `platforms/desktop/build.py` refuses Windows staging without `--custos-sdk`; there is no separate SDK download or supported SDK-free product configuration. The package supplies the SQLite-enabled ABI 1 DLL, native C++ adapter inputs, source/build receipt and dependency notices. Staging puts `custos.dll` beside `chrome.exe`, copies the adapter sources/headers into the existing Chromium overlay, and keeps notices plus `receipt.json` under `Custos/`. Keep that directory with the runtime. The separately bundled filesystem provider/driver remains described in [vault packaging](vault/README.md); its local driver installer can be offered while the SDK is available but the driver is not ready.

Build a package from the reviewed SDK source using the existing target-specific Developer PowerShell, pinned Rust/MSVC tools and one reusable output root:

```powershell
$custosSource = 'C:\path\to\custos'
$custosBuild = Join-Path $env:USERPROFILE 'aven-build\custos\target'
$cargo = 'C:\path\to\pinned-rust-toolchain\bin\cargo.exe'
python tools/windows_custos.py build $custosSource --arch arm64 --target-dir $custosBuild --cargo $cargo
$custosSdk = Join-Path $custosBuild 'aarch64-pc-windows-msvc\package'
python tools/windows_custos.py validate $custosSdk --arch arm64
```

Use `--arch x64` and `x86_64-pc-windows-msvc/package` for x64. The build activates the C/SQLite assertions, verifies the target PE architecture and records unchanged source/tool inputs. Native-adapter-only changes can use `repackage` with the same source, architecture and target directory; it refuses changed Rust inputs rather than reusing an old DLL. A Rust/C-ABI change requires `build` again. Do not grow per-change SDK/package/source mirrors; preserve the current testable runtime and one complete known-working rollback under the repository retention rule.

Private Spaces require the current Swift bridge and WinUI client as well as the SDK. New Windows protection is password/passcode based, storage v2 only; old access-only, v1, device-owner and unknown private formats are refused without rewriting them. There is no verifier, Hello or format-migration fallback. Create/Protect saves a new external recovery-key file and requires exclusive creation, flush and byte readback before SDK creation. Cancelling the picker prepares no SDK state. Ordinary browsing stays usable if a damaged installation cannot load its Custos library, with repair guidance for private actions.

The SDK owns keys, credential verification, journal and native encrypted filesystem/lease. Aven owns Core's Space/profile identity and Workspace revision, browser/index/file-consumer drain, verified mount-handle admission, encrypted browsing-structure payload and verified ordinary-profile publication. Fresh removal authenticates the supplied secret through SDK command 13 even when the Space is already open. No SDK state/handle operation runs in a UI getter. Failed Workspace publication can already have become visible: both copies and the SDK journal stay preserved, and alias/copy rollback is forbidden once publication is attempted. Ciphertext retirement requires the actual Core Workspace flush plus a sealed SDK and its still-held lease. A small terminal control journal/receipt stays outside the retired data tree. After restart, verified ordinary profiles remain usable while old ciphertext cleanup is conservatively pending; passwordless restart retirement is not implemented.

Current Windows SDK2 encryption is qualified on the installed ARM64 tuple native `E9040C0B…` / Core `4BB7C13D…` / WinUI `F1B7785F…` / bundled Rust `BEBBAD21…`, descriptor `1F26CE51…`. The [three-phase populated lifecycle](../../.local/windows-crypto/sdk2-full-lifecycle-pass.json) passes recovery-kit enrollment, lock/wrong/correct unlock and stores/input, natural cold secure focus, fresh-proof removal, exact encrypted-data retirement with terminal control retained, and ordinary restart preserving profile and ordered tabs/pins/Essential/folder children. All three browser processes and retained providers exit with actual Int32 zero. [Empty Create](../../.local/windows-e2e/windows-private-storage-capabilities-v1/crypto-sdk2-create-v3-create-dark/result.json), [picker cancel/close](../../.local/windows-e2e/windows-private-storage-capabilities-v1/crypto-sdk2-save-cancel-v1-recoverycancel-dark/result.json), nine [Core cases](../../.local/windows-crypto/core-test-verification.json), and the SDK's [real-provider Creating replay](../../.local/windows-crypto/native-creation-runtime.json) provide separate scoped checks. This is password-only, frozen Windows Auth1–14 SDK2 with no legacy fallback; newer canonical hardware commands are not qualified by this bundle. Earlier failed attempts remain historical evidence. The [verified runtime delivery](../../.local/windows-crypto/actual-sdk2-install.json) is installed in Aven Dev and left running; the prior app closed normally, user-profile data was not read or written by the installer, and an independent rollback remains. Windows 10, x64 browser execution, clean driver installation, full power-loss/crash recovery and the auxiliary private-window matrix remain unqualified; this is not full parity, release clearance or a security audit.

## Build and run

Browser icons use the licensed [shared icon set](../../assets/icons/README.md).
The WinUI build stages `AvenIcons.ttf` and `AvenIcons-LICENSE.txt` beside its DLL;
include both when copying a build into a browser runtime. Existing icon character
codes remain compatible with the derived **Aven Interface Icons** font. The
isolated `Tests/shared_icons.cpp` fixture renders the real font URI against a
missing-file control so silent fallback cannot count as success.

For **Settings → App Icon**, copy `Assets/Aven.ico` and the complete
`Assets/AvenIcons/` directory beside the browser executable. Keep the
matching PNG preview and ICO file for each of Ivory, Cobalt, Midnight
and Ember. The WinUI project already stages these files. The PNGs are
Aven's Fold masters, and each ICO contains nine Windows sizes. See
[`tools/windows_icon.py`](../../tools/windows_icon.py) for regeneration
and [the packaging tests](../../tools/tests/test_windows_icon.py) for checks.

Sync Chromium and depot_tools to the revisions in the [Aven lock](../macos/chromium/lock.json) and run the Chromium dependency hooks in a dedicated checkout. At this revision Chromium requires Visual Studio 2026 C++ build tools, the ARM64 compiler and MFC components for the ARM64 target, and Windows SDK 10.0.28000.2270. The upstream ARM64 host instructions also require the x64 SDK debugger files. Windows 10 1809 x64 is the runtime target to verify. [Chromium build guide](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/docs/windows_build_instructions.md) · [Windows SDK downloads](https://learn.microsoft.com/en-us/windows/apps/windows-sdk/downloads)

From the Aven checkout in a Visual Studio Developer PowerShell, with pinned depot_tools on your path:

```powershell
$chromium = 'C:\path\to\chromium\src'
$env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0'
$custosSdk = 'C:\path\to\custos\target\aarch64-pc-windows-msvc\package'
python platforms/desktop/build.py $chromium windows --custos-sdk $custosSdk
MSBuild platforms/windows/WinUI/AvenWinUI.vcxproj /restore /p:Configuration=Release /p:Platform=ARM64
$out = Join-Path $chromium 'out\aven-win-arm64'
robocopy platforms/windows/WinUI/out/ARM64 $out /E /XD obj /XF *.exp *.lib *.pdb
& ./platforms/windows/install_access.ps1 -AppDirectory $out
& "$out\chrome.exe" --aven-desktop "--user-data-dir=$env:TEMP\Aven-$([guid]::NewGuid())"
```

Pass `--arch x64` to the Chromium build, select the qualified `x86_64-pc-windows-msvc/package` Custos package, use `/p:Platform=x64` for WinUI, and change both output paths to x64 for an x86-64 build. Keep the output directory together, including the app-local Windows App SDK files and resource directories. The WinUI DLL needs to sit next to `chrome.exe`.

After every complete local runtime copy, run [install_access.ps1](install_access.ps1)
before launch. Give it only the app-code directory, with browser user data stored
outside it. It preserves existing access entries and ownership while granting the
two named Chromium installation capabilities read/execute access and inheritance.
The helper checks the entire plain tree before changing access; reparse points,
hardlinked files, embedded browser data and incomplete runtimes refuse. Make real
independent copies before finalizing a test runtime that shares hardlinks with a
build keeper. Do not apply permission propagation to that keeper or a profile.
The CEF build and [staging script](prototype/stage.ps1) use the same finalizer.
For updates to an already finalized directory, stage replacement bytes inside
that directory so they inherit its installation access, preserve the previous
target DACL when replacing a file, then verify the resulting files before launch.
An outside-created `File.Replace` source can retain its old inherited permissions;
the finalizer refuses missing capability access on such a leaf without changing
the existing root grants. It does not repair inconsistent update staging.

This policy follows the official Chromium 158.0.8127.18 installer at pinned commit
`6449d9f9a6a906edff724b7b220199b3fde4615c`, inspected on 21 November 2026:
[installation capability grants](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/installer/setup/configure_app_container_sandbox.cc).
The implementation uses the documented [.NET access-rule](https://learn.microsoft.com/en-us/dotnet/api/system.security.accesscontrol.filesystemsecurity.addaccessrule?view=netframework-4.8.1)
and [directory ACL](https://learn.microsoft.com/en-us/dotnet/api/system.io.directory.setaccesscontrol?view=netframework-4.8.1)
APIs and Aven's existing file-identity checks. It replaces the older broad prototype
grant; it is not a sandbox-disable switch. If setting or verifying access fails,
the original root DACL is restored. Rollback compares every original descriptor
byte except the OS-maintained `SE_DACL_AUTO_INHERITED` (`0x0400`) control bit;
all other flags, protection, owner/group and ACE order/masks remain exact. This
one-bit allowance follows the [Windows descriptor-control documentation](https://learn.microsoft.com/en-us/windows/win32/secauthz/security-descriptor-control),
reviewed on 21 November 2026, and the retained [actual rollback diagnostic](../../.local/windows-e2e/windows-native-user-sidebar-install-access-fixture-v1/rollback-diagnostic.json).
The diagnostic records the original failure and raw SDDL delta; rollback is not
claimed to restore the byte-identical SDDL string. Other refusal/idempotence
checks and the outside parent still require exact snapshots.
The focused [owned temporary-tree check](Tests/install_access_test.ps1) runs with
`powershell.exe -NoProfile -File platforms/windows/Tests/install_access_test.ps1 -OutputRoot C:\path\to\owned-test-output`.
It does not launch Chromium or alter an installed app. Actual Windows fixture and
browser validation are recorded separately; host source review alone does not
establish effective sandbox access or Windows 10/x64 support.

The standalone x64 WinUI DLL passed the native XAML Island lifetime fixture under Windows 11 on ARM x64 emulation. The fixture loaded the app-local x64 XAML and Windowing DLLs, verified the page region with a stock Edit, and retired the child before closing the Island and returning cleanly. [Native x64 WinUI lifetime receipt](../../.local/windows-e2e/windows-native-current-winui-x64-link-lifetime-retry-v2/terminal.json)

For Swift-backed tabs and navigation, build `AvenCoreDesktopBridge` with Swift 6.3 or later for the target architecture. Pass `--swift-bridge C:\path\to\AvenCoreDesktopBridge.dll` to the build command, stage the matching-architecture and matching-version Swift runtime DLLs beside `chrome.exe` (including `FoundationNetworking.dll` and `FoundationXML.dll` for the current Core), and add `--aven-desktop-swift` beside `--aven-desktop` at launch. Select the complete transitive runtime imports using the existing `dumpbin /dependents` traversal in [prototype/stage.ps1](prototype/stage.ps1#L32) as the reference; its CEF copying workflow is not the pinned Chromium staging route. A successful Core build/test with the toolchain on PATH does not prove that the app-local runtime is complete. The existing `Workspace.json` stays in the startup Chromium profile directory. The active Space and its tabs use the matching `Profile <UUID>` directories for browsing under the Chromium user data directory. With a current WinUI DLL that exports `AvenRefreshCommandResults`, the command bar can also display ranked results from Swift and Chromium's local HistoryService. The same shell build exports `AvenUpdateSpacePicker` and `AvenFocusEmptyPage` for the pinned browser's [Space footer](../../docs/UI_BEHAVIOR.md#first-linux-and-windows-clients).

A separate standalone x64 Swift test verified all 85 current C exports and linked a fixture through the bridge import library on Windows 11 on ARM. The fixture used 15 app-local x64 Swift runtime DLLs. A second open returned busy while the first Workspace handle was live. After saving a Space and reopening the Workspace, the fixture found the same selected Space ID. Integrated x64 Chromium, native x64 hardware, and Windows 10 1809 remain unverified. [Native x64 Swift bridge receipt](../../.local/windows-e2e/windows-native-current-swift-x64-bridge-v5/terminal.json) · [ABI fixture output](../../.local/windows-e2e/windows-native-current-swift-x64-bridge-v5/bridge-abi.log)

To repeat the Swift 6.4.2 x64 build on ARM, use an ARM64 Developer PowerShell and the installed ARM64 Swift tools and runtime. Set `SDKROOT` to the Swift 6.4.2 `Windows.sdk`. The ARM64 MSVC environment serves SwiftPM's manifest, and explicit x64 library paths serve the bridge link. The following repeats that build from the checkout using a fixed scratch path, with the Microsoft SDK and tool paths supplied by the Developer PowerShell.

```powershell
$swiftBuild = Join-Path $env:USERPROFILE 'aven-build\swift-x64-release'
$vcX64 = Join-Path $env:VCToolsInstallDir 'lib\x64'
$sdkLib = Join-Path $env:WindowsSdkDir "Lib\$($env:WindowsSDKVersion.TrimEnd('\'))"
$env:AVEN_ENABLE_DOWNLOAD_REPOSITORY = ''
swift build --build-system native --scratch-path $swiftBuild --sdk $env:SDKROOT `
    --triple x86_64-unknown-windows-msvc --product AvenCoreDesktopBridge -c release -j 2 `
    -Xlinker "/LIBPATH:$vcX64" -Xlinker "/LIBPATH:$sdkLib\ucrt\x64" -Xlinker "/LIBPATH:$sdkLib\um\x64"
```

Use the DLL and import library in `$swiftBuild\x86_64-unknown-windows-msvc\release`. Verify the DLL is PE8664 and use the matching 6.4.2 AMD64 runtime for staging. The standalone run extracted its runtime from the installed `rtl.shared.amd64.msm` without installation. [Verified Swift build log](../../.local/windows-e2e/windows-native-current-swift-x64-bridge-v5/swift-link.log) · [Verified runtime inventory](../../.local/windows-e2e/windows-native-current-swift-x64-bridge-v5/runtime.json)

The WinUI shell can be checked independently of Chromium. Build the library, then compile and run the [shell smoke test](Tests/winui_smoke.cpp) from its output directory using a Developer PowerShell for the same CPU architecture.

```powershell
$smoke = Resolve-Path platforms/windows/Tests/winui_smoke.cpp
Push-Location platforms/windows/WinUI/out/ARM64
cl /nologo /EHsc /std:c++20 $smoke user32.lib /Fe:winui_smoke.exe
.\winui_smoke.exe
Pop-Location
```

### Noncomponent build and runtime

The content-blocking DLL is cross-built on the macOS host before staging a
Windows browser. Use the pinned target SDK and the host LLVM linker explicitly:

```sh
python3 platforms/desktop/build_windows_adblock.py --arch arm64 \
  --linker /path/to/host/lld-link \
  --visualc-tools /path/to/VC/Tools/MSVC/version \
  --windows-sdk-lib '/path/to/Windows Kits/10/Lib/version'
```

The installed Rust toolchain must include `aarch64-pc-windows-msvc` (or
`x86_64-pc-windows-msvc` for `--arch x64`). The build uses the existing locked
dependency set and reuses `.local/adblock-target`. Desktop staging requires
the resulting `aven_adblock.dll` and its adjacent `aven_adblock.sdk` build receipt.
The receipt binds the architecture, DLL and Rust lockfile together. Rebuild
after changing the Lorica pin. Only the DLL and notices ship with the browser.
Chromium, WinUI, Core and this DLL must be qualified as one candidate before
replacing the running browser. Windows ARM64 is the verified target for this
integration; the helper's x64 path still needs target-runtime verification.

The Windows 11 ARM64 graph check changed only `is_component_build` to
`false` in a temporary output. Chromium's runtime manifest went from 545
DLL rows to 15. The ChromeMain, browser window, and desktop object recipes
retained their Aven defines. All 4,542 DevTools paths and the seven checked
resource references matched. The existing app-local WinUI and Swift DLLs
were verified separately. Ninja planned 90,937 actions, including both
links and final launcher import ordering. The check verified 32 protected
paths and removed the temporary graph.
[Native graph receipt](../../.local/windows-e2e/windows-native-noncomponent-pointer-graph-v1/result.json)
· [Three-object dry run, 10,601 planned actions](../../.local/windows-e2e/windows-native-noncomponent-pointer-objects-dry-v2/result.json)

A separate full macOS-hosted Windows ARM64 cross-build of the E5 baseline
linked the noncomponent launcher and Chromium DLL. The native Windows stage
verified 1,602 import edges and published 566 files totaling 810,178,695 bytes.
The E5 component control had 1,095 files totaling 1,727,529,002 bytes. Both stages
used identical WinUI and Swift DLLs. Each opened the loopback page and exited
cleanly in a paired first-launch and relaunch observation. The fixed-order
measurements leave the startup gate, Windows 10 1809, and x64 unverified.
[Cross-build terminal](../../.local/aven-windows-cross/20261115/e5-noncomponent-build-v1-resume-v2/terminal.json)
· [Native stage receipt](../../.local/windows-e2e/windows-native-mac-e5-noncomponent-runtime-v1/stage-result.json)
· [Startup comparison](../../docs/UI_BEHAVIOR.md#first-linux-and-windows-clients)

The noncomponent build of the A517 adapter published 566 files totaling
810,179,207 bytes. Its Chromium DLL was the only file that differed from the
E5 noncomponent stage, and all 1,602 verified import edges matched. On Windows
11 ARM64, the tracked `-PinnedPageActions -BeforeUnloadPageOrigin` mode passed
the first-click renderer and Edit focus check, trusted `z` and Backspace,
zoom in, out and reset, and Escape focus return. The scrim consumed the
outside click, and the browser exited successfully. The startup comparison
above used the E5 packages.
[Native A517 stage receipt](../../.local/windows-e2e/windows-native-mac-a517-noncomponent-runtime-v1/stage-result.json)
· [Page Actions result](../../.local/windows-e2e/windows-native-mac-a517-noncomponent-page-actions-v1/20261116-222000-178-pinned/result.json)
· [Native terminal](../../.local/windows-e2e/windows-native-mac-a517-noncomponent-page-actions-v1/smoke-terminal.json)

### Experimental WinUI Island startup

The pinned browser can opt into a same-thread WinUI Island for the primary
window. Use a private runtime built from matching Chromium and WinUI sources.
The app-local WinUI DLL must export `AvenGetPinnedBrowserUiApi1`. Use a fresh
profile for this experimental startup.

```powershell
$profile = Join-Path $env:TEMP ("AvenPinnedWinUI-" + [guid]::NewGuid())
& "$out\chrome.exe" --aven-desktop --aven-winui-island "--user-data-dir=$profile"
```

Add `--aven-desktop-swift` with the matching Swift bridge and runtime to test
workspace restore. The browser waits for native layout and page attachment
before restoring. An unavailable or failed Island ends the opt-in startup.
The linked browser's WinUI activation, page interaction and shutdown still
need an end-to-end run.

To verify the WinUI lifetime independently, compile the
[native fixture](Tests/pinned_winui_lifetime.cpp) in the matching Release
output from a Developer PowerShell. Use the generated Windows App SDK
manifest and keep the fixture beside the app-local SDK resources.

```powershell
$source = (Resolve-Path platforms/windows/Tests/pinned_winui_lifetime.cpp).Path
Push-Location platforms/windows/WinUI/out/ARM64
try {
    $fixture = Join-Path $PWD 'pinned_winui_lifetime.exe'
    cl /nologo /EHsc /std:c++20 /utf-8 $source user32.lib gdi32.lib ole32.lib "/Fe:$fixture"
    if ($LASTEXITCODE -ne 0) { throw 'WinUI fixture compilation failed.' }
    mt.exe -nologo -manifest 'obj\Manifests\WindowsAppSDK.manifest' "-outputresource:$fixture;#1"
    if ($LASTEXITCODE -ne 0) { throw 'WinUI fixture manifest embedding failed.' }
    & $fixture (Join-Path $PWD 'AvenWinUI.dll')
    if ($LASTEXITCODE -ne 0) { throw 'WinUI fixture failed.' }
} finally {
    Pop-Location
}
```

### Pinned Private Browsing

Use a matching pinned Chromium, WinUI and Swift stage with a disposable user
profile. Launch with `--aven-desktop --aven-winui-island --aven-desktop-swift`.
With compatible base WinUI and Swift support, permitted profile policy and remote
debugging disabled, **Aven Menu → New Private Window** or Ctrl+Shift+N opens the
owned off-the-record session. Private tabs and session-only Downloads require
their separate optional bindings; popups and external protocols remain blocked.
The legacy `--aven-pinned-private-window` flag is tolerated but no longer required.

The merged Windows 11 ARM64 `B3E696CB…`/`C63B6C99…` pair passed the v9
private storage and focus sequence, including trusted typing after Escape,
a second close with **Leave Page**, a fresh session with empty storage and
normal regular exit after physical approval. Page Actions and primary pointer
checks passed on the same pair. Default Tab was intermittent. One run passed
in both directions, and the replay timed out from **Follow profile redirect**
into WinUI after Ctrl+L and Escape passed.
The first regular-child run timed out at Settings retirement and primary
foreground. Its replay passed the Settings guard, child activation, primary
park, draft and renderer restoration, independent closes and clean exit. Broader traversal and private parity
remain open. [V9 fixture](../../.local/windows-e2e/windows-native-pinned-private-single-page-promotion-native-v1-library-published-stage/pinned-private-single-page-tracked-v9.ps1) ·
[Native stage receipt](../../.local/windows-e2e/windows-native-pinned-private-single-page-promotion-native-v1-library-published-stage/stage-result.json) ·
[Native result](../../.local/windows-e2e/windows-native-pinned-private-single-page-promotion-native-v1-library-smoke-v9-regular-close/20261117-033312-973-windows-private-product/result.json)

### Pinned Chromium smoke

Run the [pinned smoke test](Tests/pinned_smoke.ps1) from the signed-in Windows
desktop after staging the complete Chromium runtime and its app-local WinUI
and Swift libraries on a local drive. Keep the development build's `chrome.dll`
beside `chrome.exe`. The default is ARM64. Pass
`-Architecture x64` on a native x64 system with the x64 runtime. It uses
Python 3.11 or later for the loopback fixture. The pinned Chromium toolchain's
Python works. The optional `Security` case also needs [OpenSSL 3.5 or newer](https://docs.openssl.org/3.5/man1/openssl-req/)
on `PATH` or an absolute path to its executable in `AVEN_TEST_OPENSSL`.
The fixture creates an expired loopback certificate and a disposable key for
each run. It loads them into the test server and removes both temporary files.
It does not install certificates or change trust settings.

```powershell
$python = 'C:\path\to\local\python.exe'
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass `
  -File '\\Mac\AvenSource\platforms\windows\Tests\pinned_smoke.ps1' `
  -Executable 'C:\path\to\private-stage\chrome.exe' -Python $python `
  -OutputRoot '\\Mac\AvenTestResults'
```

`-ExecutionPolicy Bypass` applies only to this test process. The runner creates
a timestamped result folder under `-OutputRoot`. It loads its adjacent [native input
helper](Tests/pinned_input.cs) from the same checkout. Keep both files together
when running from a host share. `-SelfTest -Python $python` checks the local
loopback fixture and disposable Workspace. Native Windows 11 ARM64 PS5.1
parsing, Add-Type compilation and a fresh SelfTest passed for this extracted
helper on OS build 26300.9974.

Run the primary-pointer and regular-child lifecycle regressions separately.

```powershell
# Primary pointer input while an independent regular child stays open.
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass `
  -File '\\Mac\AvenSource\platforms\windows\Tests\pinned_smoke.ps1' `
  -Executable 'C:\path\to\private-stage\chrome.exe' -Python $python `
  -OutputRoot '\\Mac\AvenTestResults\primary-pointer' `
  -PinnedPageActions -BeforeUnloadPageOrigin -PinnedChildPagePointer `
  -PinnedPageActionsStartupSeconds 300

# Child creation, primary park and owned return using this stage's raw receipt.
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass `
  -File '\\Mac\AvenSource\platforms\windows\Tests\pinned_smoke.ps1' `
  -Executable 'C:\path\to\private-stage\chrome.exe' -Python $python `
  -OutputRoot '\\Mac\AvenTestResults\regular-child' `
  -PinnedRegularChild -PinnedStageReceipt 'C:\path\to\stage-result.json'
```

The latest cumulative ARM64 source was compiled as Chromium `33AF68B5…` and
WinUI `562EA9E2…`. Both dock runs passed the retained child drafts, mounted
plus, hidden Ctrl+T, native renderer return and popup/inline/popup round trip.
The installed Review pair retains its separate publication identity.
[Left combined result](../../.local/windows-e2e/windows-native-pinned-command-bar-popup-inline-transition-v1-mode-fixed-left/20261118-022713-726-pinned/result.json) ·
[Right combined result](../../.local/windows-e2e/windows-native-pinned-command-bar-popup-inline-transition-v1-mode-fixed-right/20261118-022955-763-pinned/result.json)

**Versioned child cases.** Use `-PinnedCase Normal`, `Strong`, `Downloads`, or
`CloseVeto` for one isolated run. Keep the adjacent
[pinned_input.cs](Tests/pinned_input.cs), [shared child exercise](Tests/pinned_child.ps1),
[Normal case](Tests/pinned_child_normal.ps1) and
[loopback server](Tests/pinned_child_fixture.py) with the entry. The server uses
the repository's relative Linux loopback seed helper. Result files stay under
the ignored output root.

Supply the complete stage receipt and its SHA-256 for the actual executable.
The runner verifies the receipt's runtime rows before and after, using their
actual count. `-Dock left|right` and `-Architecture ARM64|x64` describe the
runtime being tested. Native preflight and current application evidence here
use Windows 11 ARM64. The x64 SelfTest is an inert routing check.

```powershell
$stageReceipt = 'C:\path\to\stage-result.json'
$stageReceiptSha = (Get-FileHash -LiteralPath $stageReceipt).Hash
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass `
  -File '\\Mac\AvenSource\platforms\windows\Tests\pinned_smoke.ps1' `
  -Executable 'C:\path\to\review-stage\chrome.exe' -Python $python `
  -PinnedCase Normal -StageReceipt $stageReceipt -StageReceiptSha256 $stageReceiptSha `
  -Dock left -Architecture ARM64 -OutputRoot '\\Mac\AvenTestResults\public-normal'
```

Normal uses native focus, one page-boundary Tab and trusted page events. It
starts without `--force-renderer-accessibility` and makes no renderer/global
UI Automation query. Its command-field lookup is restricted to the exact
focused WinUI site and visible owned WinUI popup. Strong adds native/global
Edit identity, retained drafts, the Work command-mode round trip and owned
captures. Downloads adds controlled loopback transfers and profile-isolated
row/action checks. CloseVeto adds the native child unload and focus return.
Strong requires `-CaptureHelper` and `-CaptureHelperSha256`. The other cases
accept that same pair for their owned captures. Legacy flags remain separate.

Build the [owned capture helper](Tests/window_capture.cpp) in a matching native
Visual Studio developer prompt with the Windows SDK and C++/WinRT headers.
Use an owned fresh output directory and record the resulting executable's
actual digest.

```powershell
$captureOut = Join-Path $env:TEMP 'aven-owned-window-capture-build'
New-Item -ItemType Directory -Path $captureOut -ErrorAction Stop | Out-Null
cl.exe /nologo /std:c++20 /EHsc /O2 /MD /utf-8 .\platforms\windows\Tests\window_capture.cpp `
  /Fo"$captureOut\window_capture.obj" /Fd"$captureOut\window_capture.pdb" `
  /Fe"$captureOut\window-capture.exe" /link d3d11.lib windowsapp.lib user32.lib
if ($LASTEXITCODE -ne 0) { throw 'Capture helper build failed.' }
$capture = Join-Path $captureOut 'window-capture.exe'
$captureSha = (Get-FileHash -LiteralPath $capture).Hash
```

Pass `$capture` and `$captureSha` with `-PinnedCase Strong`, `Downloads` or
`CloseVeto`. The helper takes only the verified HWND, PID, executable image
and output path. It keeps the OS capture border and rechecks ownership while
waiting for the frame. Its Aven-authored source is unchanged from the retained
`0D790CA3…` source. A fresh ARM64 SDK 10.0.28000.0 build produced `DA0DB302…`
(58,368 bytes). Native PE and inert argument/owner guards passed, and the first
tracked Downloads run captured the owned popup with that exact executable.
[Native helper build](../../.local/windows-e2e/windows-native-owned-capture-e2e-v1/native-build-receipt.json) ·
[Native helper guards](../../.local/windows-e2e/windows-native-owned-capture-e2e-v1/native-inert-guards-receipt.json)

The permanent Review publication now records the exact `33AF68B5…` Chromium,
`562EA9E2…` WinUI and `781C1B75…` shell-dialog library. Its same-directory
three-DLL refresh preserved the existing profile, shortcuts, launcher, Swift
bridge and 1,092 other rows. Public entry parsing/Add-Type and the five
mixed-case SelfTests passed. Normal and Strong then passed against that
installed package on both docks. Normal recorded zero renderer/global AX
queries and no forced renderer accessibility. Strong retained its drafts and
Work command-mode round trip. Downloads stopped at the owned native hit guard
after a successful capture. CloseVeto on each dock timed out waiting for the
original renderer/Edit focus after Cancel. Stage-before/after verification
passed in every run. The hit and close-focus cases remain under investigation.
[Installed publication](../../.local/windows-e2e/windows-native-pinned-review-cumulative-refresh-v3/stage-result.json) ·
[Public native preflight](../../.local/windows-e2e/windows-native-public-child-v8-preflight/native-preflight-result.json) ·
[First public Downloads result](../../.local/windows-e2e/windows-native-public-child-v8-downloads-left/20261118-033345-017-pinned/result.json) ·
[Public Normal left](../../.local/windows-e2e/windows-native-public-child-v8-normal-left/20261118-034144-887-pinned/result.json) ·
[Public Normal right](../../.local/windows-e2e/windows-native-public-child-v8-normal-right/20261118-034415-973-pinned/result.json) ·
[Public Strong left](../../.local/windows-e2e/windows-native-public-child-v8-strong-left/20261118-034428-957-pinned/result.json) ·
[Public Strong right](../../.local/windows-e2e/windows-native-public-child-v8-strong-right/20261118-034451-939-pinned/result.json) ·
[CloseVeto left](../../.local/windows-e2e/windows-native-public-child-v8-closeveto-left/20261118-034509-346-pinned/result.json) ·
[CloseVeto right](../../.local/windows-e2e/windows-native-public-child-v8-closeveto-right/20261118-041149-576-pinned/result.json)

The runner creates an isolated `Default/Workspace.json` with three Spaces and
two profiles. It starts with `--aven-winui-island` and verifies the native
primary window class, browser process arguments, and loaded app-local modules
before sending input. It checks that Ctrl+L focuses the Command Bar, typed text
reaches its field, and Escape returns to the same live draft. The live check
uses Tab and Shift+Tab to cross between WinUI and the page's first and last
focusable DOM elements. It sends one key at each page-to-WinUI boundary and
waits for valid WinUI focus. The ordered traversal, draft and fixture request
checks still apply. It also checks profile storage, a late Chromium
beforeunload veto with two retained drafts, and a clean relaunch. On the
linked Windows 11 ARM64 CE83 build, the matched runs reached WinUI before
and after opening the Command Bar, and the complete default run passed
all browser checks. An earlier run observed the first page Edit instead
of WinUI. The cause remains open.
[Default linked result](../../.local/windows-e2e/windows-native-pinned-primary-focus-combined-v1-settled-tab-boundary-v1/20261116-232030-360-pinned/result.json)

The linked EE04 Windows 11 ARM64 build captured the owned title bar, left
sidebar, and live page in Light and Dark at 100% Space opacity. Separate
22% opacity tests in both appearances measured blur in the sidebar and
page-edge chrome while the page retained its draft and single request.
The visual runs verified all 1,095 staged files before and after.
[Light window](../../.local/windows-e2e/windows-native-pinned-visual-ee04-v1-window-light-1/20261117-012832-112-pinned/aven-window.png) ·
[Dark window](../../.local/windows-e2e/windows-native-pinned-visual-ee04-v1-window-dark-1/20261117-012954-350-pinned/aven-window.png) ·
[Light optical result](../../.local/windows-e2e/windows-native-pinned-visual-ee04-v1-material-light-022/20261117-012906-442-pinned/result.json) ·
[Dark optical result](../../.local/windows-e2e/windows-native-pinned-visual-ee04-v1-material-dark-022/20261117-013131-685-pinned/result.json)

The same build captured the owned **Aven Menu** flyout after a physical click
on the logo. Escape returned focus to the invoking button and preserved
the original page and draft.
[Owned menu capture](../../.local/windows-e2e/windows-native-pinned-title-logo-menu-wgc-ee04-v1/20261117-013714-572-pinned/aven-menu.png) ·
[Native menu result](../../.local/windows-e2e/windows-native-pinned-title-logo-menu-wgc-ee04-v1/20261117-013714-572-pinned/result.json)

The runner captures `work-page.png` from the visible Chromium viewport owned
by the fixture browser. In normal contrast, the sampled Work background must
match the loopback page color (`#DCE8F0`). In high contrast, the report records
the contrast state and samples without requiring that color. Both modes
require a native primary mouse click on **Save Work marker** and exactly one
trusted DOM `pointerdown`, `pointerup`, and `click` on the original Work
document. The click must leave the same document and viewport in place
without a new navigation request. `result.json` records the capture hash,
contrast state, input evidence, process roles, loaded module paths, fixture
requests, Windows build and update revision (UBR), and checked PE
architectures. The runner also preserves the Chromium log when available.

- `-PinnedIslandFirstTab` runs only the first WinUI-to-page keyboard crossing.
  It starts at **Aven Menu** and uses physical Tab through WinUI to the exact
  **Personal Draft field** and its native renderer, without first focusing the
  page in the test. The field value, document and request must stay unchanged,
  and the browser must exit cleanly. Pass `-BeforeUnloadPageOrigin` to match the
  linked run verified on Windows 11 ARM64. Run it separately from the other
  feature checks.
- `-PinnedSidebar` adds saved Essentials, a root pin and a folder pin to the
  default run. It requires a compatible rich-sidebar WinUI DLL and checks
  native selection, folder and Space disclosure, retained focus and Work
  draft, and both saved disclosure states after relaunch.
- `-PinnedSidebarPin` runs separately with matching Chromium and WinUI Pin
  bindings. Pass `-BeforeUnloadPageOrigin` to match the linked Windows 11
  ARM64 run. Shift+F10 and Enter move the selected Personal tab to root pins
  and back while retaining its live renderer, draft, and profile. The test
  denies a save on its disposable Workspace, retries, and restores the root
  pin after a clean relaunch. The visible-window wait defaults to 15 seconds.
  The linked functional run used `-PinnedSidebarPinStartupSeconds 300`.
  [Pin smoke receipt](../../.local/windows-e2e/windows-native-pinned-sidebar-pin-smoke-startup300-v1/20261116-100722-734-pinned/result.json)
  Use `-ExpectPinnedSidebarPinUnavailable` with this mode to check an ordinary
  row on a runtime that lacks the paired capability.
- `-PinnedSidebarRename` runs separately with matching Chromium and WinUI Rename
  bindings. Add `-PinnedSidebarRename -BeforeUnloadPageOrigin -PinnedSidebarRenameStartupSeconds 300`
  to the command above to match the linked Windows 11 ARM64 functional run.
  The default visible-window wait is 15 seconds. The test opens **Rename…**
  by physical right-click on an ordinary tab, root pin, and folder pin. It
  checks Escape, a refused Workspace save and Enter retry, same-window Tab
  blur, and the saved titles after a clean relaunch. Each rename must preserve
  the original live renderer, document, draft, and profile. The longer wait
  measures feature behavior. The default wait remains the startup check.
- `-PinnedSidebarReorder` runs separately with matched Chromium and WinUI
  Reorder bindings on Windows ARM64. Add
  `-PinnedSidebarReorder -BeforeUnloadPageOrigin -PinnedSidebarReorderStartupSeconds 300`
  to match the linked functional run. The default visible-window wait is 15
  seconds. The test uses native **Move Up** and **Move Down** menu commands and
  real mouse drags to check ordinary-tab reordering, retained renderer and
  draft, and the saved UUID order and shared profile after relaunch. It checks
  that the Workspace stays unchanged before release, on Escape, and on
  invalid or equivalent drops. It also checks a refused Workspace save
  followed by a successful retry. Owned sidebar captures verify row movement
  and the upper and lower insertion cues.
  [Reorder smoke receipt](../../.local/windows-e2e/windows-native-pinned-sidebar-ordinary-reorder-visual-v3-smoke-retry-v1/20261116-125158-821-pinned/result.json)
- `-PinnedReturn` runs a separate scenario with an away root pin and a WinUI
  DLL that supports pinned Return. Native keyboard activation opens the
  Chromium unload prompt. Enter on **Cancel** must preserve the original draft
  and Workspace without a destination request. **Leave** starts one destination
  GET while the fixture holds its response. The saved address must change only
  after Chromium commits the destination. Native **Back** must return to the
  away address in the same saved tab and browsing context. Run this mode
  separately from `-PinnedSidebar`.
- `-PinnedSidebarPreferences` runs separately with a compatible WinUI
  preference binding. It starts hidden on the right, shows the sidebar,
  moves it left through the title button's menu, and hides it again. It
  checks saved preferences and viewport reflow while keeping the same Work
  document and draft. Relaunch must restore the sidebar hidden on the left.
- `-TestRendererSidebarShortcut` adds a physical Ctrl+S from the owned Work
  page to `-PinnedSidebarPreferences`. It requires Chromium's renderer
  shortcut binding and verifies a saved visibility change without opening
  a save dialog or delivering Ctrl+S to the page.
- `-TestSidebarPointer` adds right-edge hover and divider checks to
  `-PinnedSidebarPreferences`. It requires the linked Chromium and WinUI
  sidebar pointer bindings and can run with the renderer shortcut check.
  Revealing the sidebar must intercept the Work pointer target without
  resizing the viewport. A physical covered click runs only when the test
  finds an inert sidebar surface at that point. Trusted Work clicks must
  arrive before reveal and after dismissal, with an unchanged count during
  reveal. The test also checks that Escape from the Command Bar restores
  Work field focus and a native divider drag resizes the viewport while
  retaining the same Work document, draft and saved preferences.
- `-PinnedSettings` runs separately with compatible Chromium, WinUI and Swift
  Settings bindings. The test opens **Aven Menu → Settings…** by physical
  click and checks that Ctrl+, from the live Personal page activates the same
  owned Settings window. It tabs from **General** to **Left**, then physically
  clicks **Right** while it holds a lock on the disposable Workspace. The
  refusal must restore **Left** and keep the saved bytes and live sidebar in
  place. A second click after unlocking must save **Right**. Escape, Ctrl+W,
  and a physical click on the native Close caption must each close Settings
  and return focus to the original renderer and Edit. The document, draft,
  requests, saved Workspace bytes and right dock must survive. A normal
  relaunch must retain **Right** in the same profile. Use
  `-SelfTest -PinnedSettings` to check the visible Left seed without launching
  Chromium. The visible-window wait defaults to 15 seconds. Add
  `-PinnedSettingsStartupSeconds 300` to match the passing Windows 11 ARM64
  runs for Escape and the two additional close paths. The default startup
  gate remains unverified on this pair.
  [Escape smoke result](../../.local/windows-e2e/windows-native-pinned-settings-dock-transaction-v7-r3-escape-restore-smoke-v3/20261116-145930-263-pinned/result.json) ·
  [Ctrl+W and caption Close result](../../.local/windows-e2e/windows-native-pinned-settings-dock-transaction-v7-r3-close-paths-smoke-v1/20261116-151753-176-pinned/result.json) ·
  [Close-path run receipt](../../.local/windows-e2e/windows-native-pinned-settings-dock-transaction-v7-r3-close-paths-smoke-v1/smoke-terminal.json)
- `-PinnedPageActions` runs separately with the linked Page Actions Chromium,
  WinUI and Swift bindings. Use `-SelfTest -PinnedPageActions -BeforeUnloadPageOrigin`
  to verify the loopback setup. For the physical ARM64 run, use
  `-PinnedPageActions -BeforeUnloadPageOrigin -PinnedPageActionsStartupSeconds 300`
  with the staged executable and native Python. The normal visible-window wait
  defaults to 15 seconds. The first physical click must focus the original
  field and renderer from the primary frame. Trusted `z` and Backspace restore
  its draft before the fixture checks **Page Actions**. The fixture sends one
  Tab from the final page link and waits for native WinUI focus. It checks the
  committed HTTP origin and connection wording, then measures Chromium zoom
  in, out and reset on the same live draft. Escape after keyboard entry returns
  to the original Chromium document. The pointer path verifies Escape returns
  trusted typing to the original field. The scrim consumes an outside click.
  [Tracked first-click and Page Actions result](../../.local/windows-e2e/windows-native-pinned-primary-renderer-pointer-focus-v1-tracked-pageactions-v1-physical/20261116-214140-492-pinned/result.json) ·
  [Windows 11 ARM64 result](../../.local/windows-e2e/windows-native-pinned-page-actions-on-settings-v7-r3-focus-paths-v4-retry-v1/20261116-153216-616-pinned/result.json) ·
  [Passing single-Tab follow-up](../../.local/windows-e2e/windows-native-pinned-page-actions-on-settings-v7-r3-focus-paths-v5/20261116-153537-408-pinned/result.json)
- `-PinnedChildPagePointer -PinnedPageActions -BeforeUnloadPageOrigin` runs the
  two-window input regression with the linked Windows ARM64 package. Use
  `-SelfTest` with the same flags to verify the isolated loopback witness.
  Use `-PinnedPageActionsStartupSeconds 300` for the visible-window startup
  allowance. The physical run places a blank child beside the primary, clicks
  the exposed primary caption and clicks the original live Edit. The same
  renderer and accessibility Edit must receive trusted mouse events, an
  `x` and Backspace while the child stays open. The draft, profile and single
  page request must survive. The warm Windows 11 ARM64 run passed on the
  E5BF Chromium build. The first run timed out waiting for foreground before
  sending either pointer or keyboard input.
  [Passing pointer run](../../.local/windows-e2e/windows-native-pinned-child-renderer-pointer-focus-v1-pointer-v2-abi-v2-smoke-retry-v1/20261116-171351-290-pinned/result.json) ·
  [Artifact and cleanup receipt](../../.local/windows-e2e/windows-native-pinned-child-renderer-pointer-focus-v1-pointer-v2-abi-v2-smoke-retry-v1/smoke-terminal.json) ·
  [First foreground timeout](../../.local/windows-e2e/windows-native-pinned-child-renderer-pointer-focus-v1-pointer-v2-abi-v2-smoke/20261116-170800-686-pinned/result.json)
- `-PinnedPrimaryViewportPointer` runs separately with the linked Windows
  ARM64 package and a same-origin loopback fixture. Use
  `-SelfTest -PinnedPrimaryViewportPointer` to check fixture setup. The physical
  test follows two links, verifies the foreground viewport holds focus, then
  clicks the original **History Third field**. The trusted click must move
  native and accessibility focus to the same renderer and Edit while retaining
  the document, draft and requests. The run allows 300 seconds for the visible
  window.
  [Tracked viewport pointer result](../../.local/windows-e2e/windows-native-pinned-primary-focus-combined-v1-permanent-pointer-v1-physical/20261116-224210-336-pinned/result.json)
- `-PinnedDevTools` runs separately on the linked Windows ARM64 build with
  `-BeforeUnloadPageOrigin`. The default `-PinnedDevToolsMode Docked` uses
  Chromium’s fresh profile default. It opens the inspector with F12, checks
  that the same page shrinks, switches input between the document and Console,
  types and deletes a letter, then closes with F12 and verifies the original
  viewport, draft and typing focus. Live Paste and Ctrl+W remain unverified.
  The other modes seed only their disposable Personal profile with Chromium
  159’s separate-window preference. `-PinnedDevToolsMode Focus` checks F12
  and Page Actions from keyboard and pointer entry. It physically closes
  each Chromium inspector and verifies that the original page receives focus.
  The F12 and pointer paths also verify trusted typing in the original Edit
  and recovery of its draft. `-PinnedDevToolsMode PanelReuse` opens the
  inspector with F12, then uses Page Actions to reveal the same native window.
  `-PinnedDevToolsMode BackgroundMenu` opens a blank child through Aven Menu
  and checks that closing the original background inspector leaves the exact
  child Search Edit and foreground unchanged. Each mode runs in its own
  disposable profile. Use `-SelfTest -PinnedDevTools -BeforeUnloadPageOrigin`
  to verify setup without launching Chromium. The visible-window wait defaults
  to 15 seconds. `-PinnedDevToolsStartupSeconds 300` gives the functional checks
  a separate startup allowance. The earlier three separate-window modes passed
  before docking was added on Windows 11 ARM64 build 26300.9974.
  The physical runs exited cleanly, and the
  harness verified all 1,095 staged files before and after each run. The
  15-second startup gate, earlier Windows releases and x64 remain unverified.
  [Tracked setup receipt](../../.local/windows-e2e/windows-native-pinned-devtools-tracked-v1-selftest/smoke-terminal.json) ·
  [Tracked F12 and Page Actions focus result](../../.local/windows-e2e/windows-native-pinned-devtools-tracked-v1-focus/20261116-163157-740-pinned/result.json) ·
  [Tracked inspector reuse result](../../.local/windows-e2e/windows-native-pinned-devtools-tracked-v1-panelreuse/20261116-163231-934-pinned/result.json) ·
  [Tracked background close result](../../.local/windows-e2e/windows-native-pinned-devtools-tracked-v1-backgroundmenu/20261116-163301-798-pinned/result.json)
- `-PinnedSpaceEditor` runs separately with the linked Space Editor bindings.
  It opens **Edit Space…** from the Work heading by keyboard and checks the
  saved name and its selection where exposed by UI Automation. The test
  saves Light while retaining the stored gradient, grain and explicit
  opacity. It then blocks replacement of its disposable Workspace, checks
  that the editor retains the opacity draft and the page stays live, and
  retries the save. Focus must return to the same Space heading. Relaunch
  verifies the saved style and inherited opacity in the same profile.
- `-PinnedPrimaryPlacement` runs separately with the linked WinUI and Swift
  placement exports. It gives Personal a separate loopback origin so the
  hidden page's unload veto is distinguishable from Work's approval. It
  records the first observed visible primary frame before fixture activation,
  then checks that physical caption movement and border resizing save their
  exact completed frames. The late veto must keep the previous saved frame,
  the newer normal bounds, and both drafts. Approved quit while maximized
  must save those normal bounds for relaunch. A final launch with Restore
  Session off checks the native default frame and preserves the seed on exit.
  The linked Windows 11 ARM64 test passed with an initial 1917 × 1080 pixel
  frame at 192 DPI.
  [Linked placement result](../../.local/windows-e2e/windows-native-pinned-primary-focus-combined-v1-tracked-primary-placement-v1/20261116-231851-702-pinned/result.json)
- `-PinnedRegularChild -PinnedStageReceipt $receipt` runs separately with the
  linked Windows ARM64 regular-child adapter. Pass the reviewed staging
  receipt for the local executable. The test checks the closure hashes before
  launch and after exit, then uses Ctrl+N from the live primary and a guarded
  physical click on **Aven Menu** to reach **New Window**. It checks child
  focus, typing, reuse of the exact HWND, and clean retirement. When the shell
  exposes Settings, the test checks that Ctrl+N leaves focus in Settings.
  While the second child holds foreground, the test closes the
  primary and verifies that it becomes hidden without starting unload. The
  original viewport, document, request count and Workspace bytes must survive,
  and the child must keep its focused Edit. The test records the hidden draft
  if Windows exposes it. Closing that child must restore the same visible
  primary and renderer focus on the original named Edit with its draft intact,
  even if Windows gives the restored control a new accessibility ID. Use
  `-SelfTest -PinnedRegularChild` to exercise the seed and stage verification
  without launching Chromium.
  On Windows 11 ARM64, the linked 2BA77 run verified the first reused
  child’s retirement and focus return to the original renderer and Edit.
  The later Aven Menu input guard stopped the run before the Settings and
  parked-primary checks.
  [Linked first-close result](../../.local/windows-e2e/windows-native-pinned-regular-child-close-renderer-focus-v1-replay-retry-v1/20261117-002420-169-pinned/result.json)
  On the linked EE04 build, the tracked Windows 11 ARM64 test passed with
  guarded physical **Aven Menu** clicks and UI Automation invocation of
  exact items in the owned flyout. It verified Ctrl+N, both child closes,
  return to the original renderer and Edit, child Edit focus during park,
  and the Settings guard. It preserved the original document, draft, single
  page request and Workspace bytes. The final **Leave** decision led to
  clean exit, and all 1,095 staged files matched before and after the run.
  [Tracked passing result](../../.local/windows-e2e/windows-native-pinned-regular-child-parked-renderer-focus-v1-tracked-v2/20261117-012000-594-pinned/result.json)
  The earlier tracked run verified the reused child’s focus return and the
  next physical menu opening, then stopped at the Settings item’s pre-key
  guard. [Tracked first-close result](../../.local/windows-e2e/windows-native-pinned-regular-child-parked-renderer-focus-v1-tracked/20261117-011031-130-pinned/result.json) ·
  [Isolated parked-close replay](../../.local/windows-e2e/windows-native-pinned-regular-child-parked-renderer-focus-v1-replay-v4/20261117-010507-640-pinned/result.json)
- `-BeforeUnloadPageOrigin` gives the Personal fixture a separate loopback
  port. The default and sidebar runs verify that each unload prompt shows the
  committed page's origin. The Return and Space Editor modes still exercise
  Work on one origin when this switch is enabled.
- `-SelfTest -Python $python` checks the Windows input helper, PE parser,
  Workspace seed and loopback reporting for the selected mode without
  launching Chromium. All seventeen setup combinations passed on Windows 11
  ARM64. Default, sidebar, Return, Space Editor, and the four combinations
  of optional preferences checks each ran with and without
  `-BeforeUnloadPageOrigin`. Primary placement uses the distinct-origin
  setup only.
  A disposable Win32 window also passed the mouse ownership and button
  release checks. A standalone WinUI primary at 192 DPI passed the placement
  helper's physical caption move and corner resize. The linked default and
  primary placement runs also verified live page paint, input, focus,
  navigation and unload. See the individual modes for the linked editor and
  placement persistence checks.
  [Native architecture API](https://learn.microsoft.com/en-us/windows/win32/api/wow64apiset/nf-wow64apiset-iswow64process2)

Windows 10 1809 x64 (build 17763) is the intended minimum, and the earliest
working update revision (UBR) remains unverified. Windows 11 ARM64 is a separate
validation target. [Windows App SDK support](https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/support) · [Chrome system requirements](https://support.google.com/chrome/answer/95414?hl=en-en)

On 1809, verify the staged `d3dcompiler_47.dll` with the system's Universal C
Runtime (UCRT), since Chromium documents possible Direct3D failures with newer
SDKs on Windows 1909 and earlier. [Pinned Chromium Windows build guide](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/docs/windows_build_instructions.md)
