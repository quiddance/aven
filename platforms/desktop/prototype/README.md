# Desktop prototypes

The prototypes use the prebuilt Chromium Embedded Framework (CEF) to exercise Aven's native window and tab interactions with live Chromium pages. Use the matching Release minimal distribution of CEF **158.0.3+g8c29be2+chromium-158.0.8127.18** for each platform and architecture. The ARM64 packages for this revision are listed in the [CEF automated builds index](https://cef-builds.spotifycdn.com/index.html). The [feature parity guide](../../../docs/FEATURE_PARITY.md#first-build) defines the milestone.

## Linux

Configure and build from the repository root with CMake, Ninja, a C++20 compiler, and the runtime dependencies listed in the CEF distribution.

```sh
cmake -S platforms/desktop/prototype -B /path/to/prototype-build -G Ninja \
  -DCEF_ROOT=/path/to/cef -DCMAKE_BUILD_TYPE=Release -DPROJECT_ARCH=arm64
cmake --build /path/to/prototype-build
```

If the host requires Chromium's setuid sandbox helper, have an administrator install `Release/chrome-sandbox` from the verified CEF archive in a root-owned directory with mode `4755`. Run inside the desktop session. If the host supports Chromium's user-namespace sandbox, omit the environment variable.

```sh
CHROME_DEVEL_SANDBOX=/usr/local/libexec/aven-prototype-chrome-sandbox \
  /path/to/prototype-build/bin/AvenPrototype --ozone-platform=wayland https://example.com/
```

Use `-DPROJECT_ARCH=x64` and the Linux x86-64 distribution for an x86-64 build.

## Windows

From the repository root in the ARM64 Visual Studio Developer PowerShell, build WinUI and the sandboxed CEF host. Use the CEF directory with forward slashes.

```powershell
MSBuild platforms/windows/WinUI/AvenWinUI.vcxproj /restore /p:Configuration=Release /p:Platform=ARM64
cmake -S platforms/desktop/prototype -B C:/path/to/prototype-build -G Ninja `
  -DCEF_ROOT=C:/path/to/cef -DCMAKE_BUILD_TYPE=Release -DPROJECT_ARCH=arm64 -DUSE_SANDBOX=ON
cmake --build C:/path/to/prototype-build
& ./platforms/windows/prototype/stage.ps1 -CefRoot C:/path/to/cef -BuildDir C:/path/to/prototype-build
& C:/path/to/prototype-build/bin/AvenPrototype.exe https://example.com/
```

Use the x64 Developer PowerShell, `/p:Platform=x64`, `-DPROJECT_ARCH=x64`, `-Platform x64` when staging, and the Windows x86-64 distribution for an x86-64 build. Keep the output directory together on the guest's local filesystem. Staging merges the Windows App SDK registration and compatibility declarations into the CEF bootstrap executable's existing manifest.

### Windows end-to-end tests

Run the suite in the signed-in Windows desktop session with the staged executable on the guest's local disk. It uses Windows UI Automation, keyboard and pointer input, an isolated temporary profile, and two loopback pages. Leave the desktop available while it runs.

```powershell
powershell.exe -NoProfile -STA -File .\platforms\windows\Tests\prototype_e2e.ps1 `
  -Executable C:\path\to\prototype-build\bin\AvenPrototype.exe
```

The runner returns a nonzero exit code on failure. Each run saves `result.json` and PNG captures in its own timestamped folder under the ignored `.local/windows-e2e/` directory. For a Parallels checkout mounted read-only as `\\Mac\AvenSource`, run the script from that share and pass `-OutputRoot '\\Mac\AvenTestResults'`. Map that writable share to the checkout's `.local/windows-e2e/` directory.

For the current Parallels build, run from macOS:

```sh
prlctl exec 'Windows 11' --current-user powershell.exe -NoProfile -STA \
  -ExecutionPolicy Unrestricted -File '\\Mac\AvenSource\platforms\windows\Tests\prototype_e2e.ps1' \
  -Executable 'C:\Users\nick\aven-build\aven-live-win\bin\AvenPrototype.exe' \
  -OutputRoot '\\Mac\AvenTestResults'
```

The execution policy applies to this PowerShell process. The guest reads the script from the shared checkout and writes only the test artifacts to the results share. For the Swift-linked Windows candidate, replace the executable with `C:\Users\nick\aven-build\aven-workspace-style\bin\AvenPrototype.exe` and pass `-TestWorkspace -TestRankedCommands -TestHoverClose -TestLiveOverlay -TestSpaceStyle`. The runner uses a disposable profile and reopens it after an approved quit to check persisted tab identities and selection. Run `20261114-062903-915` passed 20 checks on Windows 11 ARM64 with app-local Swift libraries. Windows 10 1809 and x64 still need separate runtime verification.

The focused Windows Find check uses `C:\Users\nick\aven-build\aven-workspace-find-matches\bin\AvenPrototype.exe` with `-FindOnly`. Run `20261114-065605-870` verified live Chromium matches, keyboard and pointer controls, and preservation of the page draft. This is a separate staged build and focused run.

The focused Windows profile check uses `C:\Users\nick\aven-build\aven-workspace-profile-verified\bin\AvenPrototype.exe` with `-ProfilesOnly`. Run `20261114-065813-655` verified separate profile storage, same-profile sharing, cookie and localStorage persistence, cross-profile navigation cancellation, and clean quits.

The same Windows profile candidate passed `-ShortcutsOnly` in run `20261114-070107-633`, covering numbered and relative tab and Space selection through live Chromium and the empty Space.

The focused Windows Downloads check uses `C:\Users\nick\aven-build\aven-workspace-downloads-verified\bin\AvenPrototype.exe` with `-DownloadsOnly`. Run `20261114-072007-863` verified a completed Unicode attachment and exact bytes, the native footer popup, engine pause, resume and cancel, and clean exit. The accessibility diagnostics confirmed Chromium exposed the draft field and both attachment links.

The focused Windows Split View check uses `C:\Users\nick\aven-build\aven-workspace-child-layout\bin\AvenPrototype.exe` with `-SplitOnly`. Runs `20261114-073903-559` and `20261114-073935-082` verified two live Chromium panes, independent drafts, stable geometry across focus changes, side-by-side and stacked arrangements, clean relaunch, and detachment. The optional `-OverlayMotionOnly` diagnostic records each motion case and checks actual browser pixels, command focus and draft retention.

The focused Split View command candidate is `C:\Users\nick\aven-build\aven-workspace-split-shortcut\bin\AvenPrototype.exe`. Run `20261114-081753-126` used `-SplitCommandOnly` to verify the keyboard shortcut, menu activation, an uncommitted preview, a retained live page, one request each for the third and fourth panes, all four rendered grid cells, and a fresh duplicate alongside the original focused tab. The separate dimmer stage `aven-workspace-scrim-verified` preserved Chromium paint and focus across four motion cases in `20261114-080534-967`, with a process-exit timeout after the window closed.

The focused Windows Space editor candidate is `C:\Users\nick\aven-build\aven-workspace-space-editor-verified\bin\AvenPrototype.exe`. Run `20261114-085256-236` used `-SpaceEditorOnly` to verify native Identity and Theme controls, both sidebar docks, visible Chromium under the editor, canceled and invalid drafts, an atomic Swift save, and clean relaunch with the saved style. The report and captures are under `.local/windows-e2e/20261114-085256-236/`.

The Windows Recent Tabs candidate is `C:\Users\nick\aven-build\aven-workspace-recent-tabs-verified\bin\AvenPrototype.exe`. Run `20261114-100321-189` used `-RecentTabsOnly` and recorded held forward and reverse cycling, selecting on Ctrl release, and retaining a protected live draft after an unload veto. It timed out acquiring foreground ownership at the closing action. The report and captures are under `.local/windows-e2e/20261114-100321-189/`.

The Windows Quick View candidate is `C:\Users\nick\aven-build\aven-workspace-quick-view\bin\AvenPrototype.exe`. Use `-QuickViewOnly` to exercise the ordinary Shift-click entry. That entry remains unverified on the Windows ARM64 guest. See the [Quick View runtime evidence](../../../docs/UI_BEHAVIOR.md#windows-swift-linked-prototype) for the separate loopback control that exercised the preview and restored source focus and draft.

The Windows Settings candidate is `C:\Users\nick\aven-build\aven-workspace-settings-native\bin\AvenPrototype.exe`. Run `20261114-102331-835` used `-SettingsOnly` to verify menu and keyboard entry, native ownership, live dock and address updates, the Links switch, restorable Chromium focus and draft, and persistence across clean exit and relaunch. Run `20261114-102256-723` also passed with `-SettingsOnly -SettingsAutomationOnly`. Reports and screenshots are under `.local/windows-e2e/`.

The same Windows executable completed 46 checks across eight suites. Use `.local/windows-e2e/20261114-consolidated-settings-native.json` to find each report and binary checksum. The index retains incomplete attempts for physical command-dimmer dismissal, Downloads controls, and the repeated split command. It also keeps both Recent Tabs attempts.

The focused Windows split-menu fix is staged at `C:\Users\nick\aven-build\aven-workspace-split-focus\bin\AvenPrototype.exe`. Run `-SplitCommandOnly` with browser-owned foreground. Windows Search retained foreground on the attempted full run. The separate loopback accessibility control `20261114-104612-157` passed repeated menu activation and a live four-viewport grid with no extra requests. [Split View behavior](../../../docs/UI_BEHAVIOR.md#windows-swift-linked-prototype)

The Windows Archive candidate is `C:\Users\nick\aven-build\aven-workspace-archive-verified\bin\AvenPrototype.exe`. Run `20261114-110100-574` passed all four checks with `-ArchiveOnly -ArchiveAutomationOnly`, including left Library with right browser sidebar, live draft retention, exact-profile restoration, and clean exit. Use `-ArchiveOnly` with browser-owned foreground to exercise Escape, keyboard focus, and captures. The reports are under `.local/windows-e2e/`.

The Windows input-restoration candidate is `C:\Users\nick\aven-build\aven-workspace-source-ax\bin\AvenPrototype.exe`. Runs `20261114-111240-239` and `20261114-111316-583` passed the Archive fixture with ordinary and forced Chromium accessibility, respectively. Pass `-UseDefaultRendererAccessibility` to exercise the ordinary path. This candidate also includes the pending-Archive cancellation fix.

The Windows native Maximize candidate is `C:\Users\nick\aven-build\aven-workspace-quick-view-promotion-verified\bin\AvenPrototype.exe`. The separate loopback run `20261114-112447-523` exercised the actual WinUI control and verified live Chromium draft continuity, one request per original and preview page, and clean close. Its production-stage Archive regression passed in `20261114-112723-789`. Run `-QuickViewOnly -TestQuickViewPromotion` with browser-owned foreground to exercise standard entry and Maximize. The foreground guard stopped that attempt in `20261114-112647-659`. Binary checksums are in `.local/windows-e2e/windows-quick-view-promotion-artifacts.json`.

## AvenCore-backed desktop build

Build the shared library with Swift 6.3 or later on the target architecture. The WinUI and Views clients use the same Swift AvenCore as macOS for durable Workspace state and local command results. Build without the bridge only for the in-memory bring-up shell.

```sh
swift build -c release --product AvenCoreDesktopBridge --scratch-path .local/aven-core-bridge
cmake -S platforms/desktop/prototype -B /path/to/prototype-build \
  -DAVEN_CORE_BRIDGE_LIBRARY=/absolute/path/to/libAvenCoreDesktopBridge.so
cmake --build /path/to/prototype-build
```

Apply the CMake flag to the configured Linux prototype build or include the normal CEF configure flags on a fresh build. On Windows, pass the absolute import-library path in `AVEN_CORE_BRIDGE_LIBRARY` and the matching DLL in `AVEN_CORE_BRIDGE_RUNTIME`. The CMake build copies the bridge alongside the prototype. On Linux a development run can set `LD_LIBRARY_PATH` to the target toolchain's `usr/lib/swift/linux` directory. For a Windows development bundle, pass `-SwiftRuntimeDir` to `stage.ps1` with the matching Swift runtime's `usr\bin` directory. Staging uses `dumpbin` from the Developer PowerShell to copy the bridge's Swift and Foundation import dependencies beside the launcher. Keep the bundle together. The current Windows guest used the ARM64 Swift 6.4.2 runtime. Clean-machine packaging and Windows 10 1809 remain separate verification items.

The bridge handles direct HTTP(S) destinations and profile search. The prototype's Chromium parser still canonicalizes the URL, rejects credentials, and checks the scheme. Compared with the fallback CEF resolver, the Swift path handles bare IPv4 addresses outside loopback, bracketed IPv6, case-insensitive HTTP(S), and Unicode whitespace using AvenCore's rules. The prototype keeps a narrower policy than macOS for internal and app links.

The [bridge smoke test](Tests/aven_core_bridge_test.cc) links directly to the C exports and exercises UTF-8 input, result ownership, valid destinations, and rejected input. On Linux or macOS, from the repository root after the Swift build, with the same Swift runtime library path used for the prototype:

```sh
bridge_dir="$PWD/.local/aven-core-bridge/release"
c++ -std=c++20 platforms/desktop/prototype/Tests/aven_core_bridge_test.cc \
  -L"$bridge_dir" -Wl,-rpath,"$bridge_dir" -lAvenCoreDesktopBridge -o /tmp/aven-core-bridge-test
/tmp/aven-core-bridge-test
```

The [workspace smoke test](Tests/workspace_test.cc) uses a disposable directory and exercises persistence, sidebar projections, result selection, and theme editing:

```sh
c++ -std=c++20 platforms/desktop/prototype/Tests/workspace_test.cc \
  -L"$bridge_dir" -Wl,-rpath,"$bridge_dir" -lAvenCoreDesktopBridge -o /tmp/aven-workspace-test
/tmp/aven-workspace-test "$(mktemp -d)"
```
