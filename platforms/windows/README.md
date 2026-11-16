# Windows client

WinUI 3 owns the window and view tree. [AvenView](WinUI/AvenView.h) composes the [backdrop](WinUI/BrowserBackground.h), [address bar](WinUI/AddressBar.h), [tab sidebar](WinUI/TabSidebar.h), and [command bar](WinUI/CommandBar.h), using the [shared desktop appearance values](../desktop/prototype/appearance.h). Chromium owns the live page host and DevTools. See the [desktop port crosswalk](../../docs/DESKTOP_PORT.md) and [current UI behavior](../../docs/UI_BEHAVIOR.md#arm64-desktop-prototypes).

For a quicker local build using prebuilt Chromium, see the [desktop prototype instructions](../desktop/prototype/README.md).

The prototype's [end-to-end runner](Tests/prototype_e2e.ps1) verifies the native sidebar, tab and window lifecycle in the Windows guest. Add `-TestHoverClose` to exercise pointer-close after a divider resize. That sequence is intermittent and remains a separate diagnostic; the default run checks the accessible close action.

## Build and run

Sync Chromium and depot_tools to the revisions in the [Aven lock](../macos/chromium/lock.json) and run the Chromium dependency hooks in a dedicated checkout. At this revision Chromium requires Visual Studio 2026 C++ build tools, the ARM64 compiler and MFC components for the ARM64 target, and Windows SDK 10.0.28000.2270. The upstream ARM64 host instructions also require the x64 SDK debugger files. Windows 10 1809 x64 is the runtime target to verify. [Chromium build guide](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/docs/windows_build_instructions.md) · [Windows SDK downloads](https://learn.microsoft.com/en-us/windows/apps/windows-sdk/downloads)

From the Aven checkout in a Visual Studio Developer PowerShell, with pinned depot_tools on your path:

```powershell
$chromium = 'C:\path\to\chromium\src'
$env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0'
python platforms/desktop/build.py $chromium windows
MSBuild platforms/windows/WinUI/AvenWinUI.vcxproj /restore /p:Configuration=Release /p:Platform=ARM64
$out = Join-Path $chromium 'out\aven-win-arm64'
robocopy platforms/windows/WinUI/out/ARM64 $out /E /XD obj /XF *.exp *.lib *.pdb
& "$out\chrome.exe" --aven-desktop "--user-data-dir=$env:TEMP\Aven-$([guid]::NewGuid())"
```

Pass `--arch x64` to the Chromium build, use `/p:Platform=x64` for WinUI, and change both output paths to x64 for an x86-64 build. Keep the output directory together, including the app-local Windows App SDK files and resource directories. The WinUI DLL needs to sit next to `chrome.exe`.

For Swift-backed tabs and navigation, build `AvenCoreDesktopBridge` with Swift 6.3 or later for the target architecture. Pass `--swift-bridge C:\path\to\AvenCoreDesktopBridge.dll` to the build command, stage the matching Swift runtime DLLs beside `chrome.exe`, and add `--aven-desktop-swift` beside `--aven-desktop` at launch. The existing `Workspace.json` stays in the startup Chromium profile directory. The active Space and its tabs use the matching `Profile <UUID>` directories for browsing under the Chromium user data directory. With a current WinUI DLL that exports `AvenRefreshCommandResults`, the command bar can also display ranked results from Swift and Chromium's local HistoryService. The same shell build exports `AvenUpdateSpacePicker` and `AvenFocusEmptyPage` for the pinned browser's [Space footer](../../docs/UI_BEHAVIOR.md#first-linux-and-windows-clients).

The WinUI shell can be checked independently of Chromium. Build the library, then compile and run the [shell smoke test](Tests/winui_smoke.cpp) from its output directory using a Developer PowerShell for the same CPU architecture.

```powershell
$smoke = Resolve-Path platforms/windows/Tests/winui_smoke.cpp
Push-Location platforms/windows/WinUI/out/ARM64
cl /nologo /EHsc /std:c++20 $smoke user32.lib /Fe:winui_smoke.exe
.\winui_smoke.exe
Pop-Location
```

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

### Pinned Chromium smoke

Run the [pinned smoke test](Tests/pinned_smoke.ps1) from the signed-in Windows
desktop after staging the complete Chromium runtime and its app-local WinUI
and Swift libraries on a local drive. Keep the development build's `chrome.dll`
beside `chrome.exe`. The default is ARM64. Pass
`-Architecture x64` on a native x64 system with the x64 runtime. It uses
Python 3.11 or later for the loopback fixture. The pinned Chromium toolchain's
Python works.

```powershell
$python = 'C:\Users\nick\aven-build\src\third_party\cpython3\host\bin\python3.exe'
powershell.exe -NoProfile -STA -ExecutionPolicy Unrestricted `
  -File '\\Mac\AvenSource\platforms\windows\Tests\pinned_smoke.ps1' `
  -Executable 'C:\path\to\private-stage\chrome.exe' -Python $python `
  -OutputRoot '\\Mac\AvenTestResults'
```

The runner creates an isolated `Default/Workspace.json` with three Spaces and
two profiles. It starts with `--aven-winui-island` and verifies the native
primary window class, browser process arguments, and loaded app-local modules
before sending input. It checks that Ctrl+L focuses the Command Bar, typed text
reaches its field, and Escape returns to the same live draft. The live check
uses Tab and Shift+Tab to cross between WinUI and the page's first and last
focusable DOM elements, then verifies that the draft and fixture requests are
unchanged. It also checks profile storage, a late Chromium beforeunload veto
with two retained drafts, and a clean relaunch.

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

- `-PinnedSidebar` adds saved Essentials, a root pin and a folder pin to the
  default run. It requires a compatible rich-sidebar WinUI DLL and checks
  native selection, folder and Space disclosure, retained focus and Work
  draft, and both saved disclosure states after relaunch.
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
- `-PinnedRegularChild -PinnedStageReceipt $receipt` runs separately with the
  linked Windows ARM64 regular-child adapter. Pass the reviewed staging
  receipt for the local executable. The test checks the closure hashes before
  launch and after exit, then uses Ctrl+N from the live primary and **Aven Menu
  → New Window** to check child focus, typing, reuse of the exact HWND, and
  clean retirement. It checks Ctrl+N in Settings when the shell exposes
  Settings. While the second child holds foreground, the test closes the
  primary and verifies that it becomes hidden without starting unload. The
  original viewport, document, request count and Workspace bytes must survive,
  and the child must keep its focused Edit. The test records the hidden draft
  if Windows exposes it. Closing that child must restore the same visible
  primary and renderer focus on the original named Edit with its draft intact,
  even if Windows gives the restored control a new accessibility ID. Use
  `-SelfTest -PinnedRegularChild` to exercise the seed and stage verification
  without launching Chromium.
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
  helper's physical caption move and corner resize. Live page paint, input,
  focus, navigation, unload, and editor and placement persistence still need
  the linked Chromium run.
  [Native architecture API](https://learn.microsoft.com/en-us/windows/win32/api/wow64apiset/nf-wow64apiset-iswow64process2)

Windows 10 1809 x64 (build 17763) is the intended minimum, and the earliest
working update revision (UBR) remains unverified. Windows 11 ARM64 is a separate
validation target. [Windows App SDK support](https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/support) · [Chrome system requirements](https://support.google.com/chrome/answer/95414?hl=en-en)

On 1809, verify the staged `d3dcompiler_47.dll` with the system's Universal C
Runtime (UCRT), since Chromium documents possible Direct3D failures with newer
SDKs on Windows 1909 and earlier. [Pinned Chromium Windows build guide](https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/docs/windows_build_instructions.md)
