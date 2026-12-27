param(
    [string]$Executable,
    [string]$Python = 'python.exe',
    [string]$OutputRoot = (Join-Path $PSScriptRoot '..\..\..\.local\windows-e2e'),
    [switch]$SelfTest,
    [ValidateSet('ARM64', 'x64')][string]$Architecture = 'ARM64',
    [switch]$BeforeUnloadPageOrigin,
    [switch]$PinnedSidebar,
    [switch]$PinnedReturn,
    [switch]$PinnedSidebarPreferences,
    [switch]$PinnedSettings,
    [ValidateRange(15, 300)][int]$PinnedSettingsStartupSeconds = 15,
    [switch]$TestRendererSidebarShortcut,
    [switch]$TestSidebarPointer,
    [switch]$PinnedSpaceEditor,
    [switch]$PinnedPrimaryPlacement,
    [switch]$PinnedRegularChild,
    [Alias('StageReceipt')][string]$PinnedStageReceipt,
    [Alias('StageReceiptSha256')][ValidatePattern('^[A-Fa-f0-9]{64}$')][string]$PinnedStageReceiptSha256,
    [ValidateSet('Normal', 'Strong', 'Downloads', 'CloseVeto', 'Private', 'Creation', 'SaveRecovery', 'SelectedClose', 'Security', 'Settings', 'Library', 'QuickView', 'MultiWindow', 'SplitDrag', 'SidebarSplitJoin', 'SpaceEditor')][string]$PinnedCase,
    [string]$SplitMetadataReceipt,
    [ValidateSet('General', 'Legacy', 'Providers', 'NativeSearch', 'NativeSearchFallback')][string]$SettingsCapability = 'General',
    [ValidateSet('Icon', 'Name', 'Direct')][string]$CreationCapability = 'Icon',
    [ValidateSet('Primary', 'Child')][string]$CreationWindow = 'Primary',
    [switch]$CreationProfileFailure,
    [string]$SecurityHttpsUrl,
    [string]$SecurityHttpsExpectedText,
    [ValidateSet('left', 'right')][string]$Dock = 'left',
    [ValidateRange(15, 300)][int]$PinnedCaseStartupSeconds = 300,
    [string]$CaptureHelper,
    [switch]$CaptureMotion,
    [ValidatePattern('^[A-Fa-f0-9]{64}$')][string]$CaptureHelperSha256,
    [switch]$PinnedIslandFirstTab,
    [switch]$PinnedPrivateSubmitFocus,
    [switch]$PinnedPrimaryViewportPointer,
    [switch]$PinnedSidebarRename,
    [ValidateRange(15, 300)][int]$PinnedSidebarRenameStartupSeconds = 15,
    [switch]$PinnedSidebarReorder,
    [ValidateSet('Full', 'PlacementDemo')][string]$PinnedSidebarReorderMode = 'Full',
    [ValidateRange(15, 300)][int]$PinnedSidebarReorderStartupSeconds = 15,
    [switch]$PinnedChildPagePointer,
    [switch]$PinnedDevTools,
    [ValidateSet('Docked', 'Focus', 'PanelReuse', 'BackgroundMenu')][string]$PinnedDevToolsMode = 'Docked',
    [ValidateRange(15, 300)][int]$PinnedDevToolsStartupSeconds = 15,
    [switch]$PinnedPageActions,
    [ValidateRange(15, 300)][int]$PinnedPageActionsStartupSeconds = 15,
    [switch]$PinnedSidebarPin,
    [switch]$PinnedSidebarSavedFavicon,
    [switch]$ExpectPinnedSidebarPinUnavailable,
    [ValidateRange(15, 300)][int]$PinnedSidebarPinStartupSeconds = 15
)

$ErrorActionPreference = 'Stop'
if ($PinnedCase) {
    $PinnedCase = @{ Normal = 'Normal'; Strong = 'Strong'; Downloads = 'Downloads'; CloseVeto = 'CloseVeto'; Private = 'Private'; Creation='Creation'; SaveRecovery='SaveRecovery'; SelectedClose='SelectedClose'; Security='Security'; Settings='Settings'; Library='Library'; QuickView='QuickView'; MultiWindow='MultiWindow'; SplitDrag='SplitDrag'; SidebarSplitJoin='SidebarSplitJoin'; SpaceEditor='SpaceEditor' }[$PinnedCase]
    $Dock = $Dock.ToLowerInvariant()
    $Architecture = if ($Architecture -ieq 'ARM64') { 'ARM64' } else { 'x64' }
    $caseParameters = @('Executable', 'Python', 'OutputRoot', 'Architecture', 'SelfTest', 'PinnedCase',
        'PinnedStageReceipt', 'PinnedStageReceiptSha256', 'Dock', 'PinnedCaseStartupSeconds',
        'CaptureHelper', 'CaptureHelperSha256', 'CreationCapability', 'CreationWindow', 'CreationProfileFailure', 'SecurityHttpsUrl', 'SecurityHttpsExpectedText', 'SettingsCapability', 'SplitMetadataReceipt')
    if (@($PSBoundParameters.Keys | Where-Object { $caseParameters -cnotcontains $_ }).Count -or
        (!$SelfTest -and (!$PinnedStageReceipt -or !$PinnedStageReceiptSha256)) -or
        ([bool]$CaptureHelper -ne [bool]$CaptureHelperSha256) -or
        (!$SelfTest -and $PinnedCase -cin @('Strong','Private') -and !$CaptureHelper)) {
        throw 'Run one pinned case with a stage receipt and digest; Strong and Private also require the owned capture helper and digest.'
    }
    if ((($PSBoundParameters.ContainsKey('CreationCapability') -or $PSBoundParameters.ContainsKey('CreationWindow') -or $CreationProfileFailure) -and $PinnedCase -cne 'Creation') -or
        (($SecurityHttpsUrl -or $PSBoundParameters.ContainsKey('SecurityHttpsExpectedText')) -and $PinnedCase -cne 'Security')) { throw 'Feature-specific arguments require their exact pinned case.' }
    if ($PSBoundParameters.ContainsKey('SettingsCapability') -and $PinnedCase -cne 'Settings') { throw 'Settings capability requires the Settings case.' }
    if ($PinnedCase -ceq 'Settings') { $SettingsCapability=@{General='General';Legacy='Legacy';Providers='Providers';NativeSearch='NativeSearch';NativeSearchFallback='NativeSearchFallback'}[$SettingsCapability] }
    if (!$SelfTest -and $PinnedCase -ceq 'Settings' -and $SettingsCapability -ceq 'Providers' -and !$CaptureHelper) {
        throw 'Providers requires the existing owned capture helper and digest.'
    }
    if (!$SelfTest -and $PinnedCase -ceq 'Settings' -and
        $SettingsCapability -cin @('NativeSearch','NativeSearchFallback') -and !$CaptureHelper) {
        throw 'Native Search cases require the existing owned capture helper and digest.'
    }
    if (!$SelfTest -and $PinnedCase -ceq 'QuickView' -and !$CaptureHelper) {
        throw 'Quick View requires the existing owned capture helper and digest.'
    }
    if (!$SelfTest -and $PinnedCase -ceq 'MultiWindow' -and !$CaptureHelper) {
        throw 'MultiWindow requires the existing owned capture helper and digest.'
    }
    if (($SplitMetadataReceipt -and $PinnedCase -cnotin @('SplitDrag','SidebarSplitJoin')) -or
        (!$SelfTest -and $PinnedCase -cin @('SplitDrag','SidebarSplitJoin') -and
            (!$CaptureHelper -or !$SplitMetadataReceipt -or $Architecture -cne 'ARM64'))) {
        throw 'The first ARM64 SplitDrag case requires its stage-linked metadata receipt and existing owned capture helper and digest.'
    }
    if (!$SelfTest -and $PinnedCase -ceq 'SpaceEditor' -and !$CaptureHelper) {
        throw 'SpaceEditor requires the existing owned capture helper and digest, plus UI146 full-child editor capability.'
    }
    if ($PinnedCase -ceq 'Creation') {
        $CreationCapability=@{Icon='Icon';Name='Name';Direct='Direct'}[$CreationCapability]
        $CreationWindow=@{Primary='Primary';Child='Child'}[$CreationWindow]
        if (($CreationWindow -ceq 'Child' -and $CreationCapability -cne 'Icon') -or
            ($CreationProfileFailure -and $CreationWindow -cne 'Child')) {
            throw 'Use current Icon capability for child creation; its profile-load fault arm requires the Child window.'
        }
    }
    if ($PinnedCase -ceq 'Security' -and !$SelfTest) {
        $securityDestination=$null
        if (![Uri]::TryCreate($SecurityHttpsUrl,[UriKind]::Absolute,[ref]$securityDestination) -or
            $securityDestination.Scheme -cne 'https' -or $securityDestination.UserInfo -or
            [string]::IsNullOrWhiteSpace($SecurityHttpsExpectedText) -or $SecurityHttpsExpectedText.Length -gt 256 -or
            $SecurityHttpsExpectedText -match '[\x00-\x1f\x7f]') {
            throw 'Security requires an explicit normally verified credential-free HTTPS endpoint and its expected visible text.'
        }
    }
} elseif ($PinnedStageReceiptSha256 -or (($CaptureHelper -or $CaptureHelperSha256) -and !$PinnedSidebarPin -and !$PinnedSidebarReorder) -or
    $PSBoundParameters.ContainsKey('Dock') -or $PSBoundParameters.ContainsKey('PinnedCaseStartupSeconds') -or
    $PSBoundParameters.ContainsKey('CreationCapability') -or $PSBoundParameters.ContainsKey('CreationWindow') -or
    $CreationProfileFailure -or $SecurityHttpsUrl -or $PSBoundParameters.ContainsKey('SecurityHttpsExpectedText') -or
    $PSBoundParameters.ContainsKey('SettingsCapability')) {
    throw 'Pass -PinnedCase for the versioned child case arguments.'
}
if ($PSBoundParameters.ContainsKey('PinnedSidebarReorderMode') -and !$PinnedSidebarReorder) {
    throw 'Pass -PinnedSidebarReorder for its scoped mode.'
}
if ($PinnedSidebarReorder) {
    $PinnedSidebarReorderMode = @{Full='Full';PlacementDemo='PlacementDemo'}[$PinnedSidebarReorderMode]
    if ($PinnedSidebarReorderMode -ceq 'PlacementDemo' -and !$SelfTest -and !$CaptureMotion) {
        throw 'PlacementDemo requires CaptureMotion and the existing exact owned helper and digest.'
    }
}
if ($CaptureMotion -and ((!$PinnedSidebarPin -and !$PinnedSidebarReorder) -or !$CaptureHelper -or !$CaptureHelperSha256)) {
    throw 'CaptureMotion requires the Pin or Reorder case and its exact owned helper and digest.'
}
if ($PinnedSidebarSavedFavicon -and (!$PinnedSidebarPin -or $ExpectPinnedSidebarPinUnavailable -or !$CaptureHelper -or !$CaptureHelperSha256)) {
    throw 'Saved favicon proof requires the available Pin case and its exact owned capture helper and digest.'
}
if (($PinnedSidebarPin -or $PinnedSidebarReorder) -and ([bool]$CaptureHelper -ne [bool]$CaptureHelperSha256)) {
    throw 'Pass both the optional owned capture helper and digest for the Pin or Reorder fixture.'
}
if ($PinnedPrivateSubmitFocus -and ($Architecture -cne 'ARM64' -or
    @($PSBoundParameters.Keys | Where-Object { @('Executable', 'Python', 'OutputRoot', 'Architecture', 'SelfTest',
        'PinnedPrivateSubmitFocus') -cnotcontains $_ }).Count)) {
    throw 'Run the private submit focus check separately on Windows ARM64.'
}
if ($PinnedPrimaryViewportPointer -and ($Architecture -cne 'ARM64' -or
    @($PSBoundParameters.Keys | Where-Object { @('Executable', 'Python', 'OutputRoot', 'Architecture', 'SelfTest',
        'PinnedPrimaryViewportPointer') -cnotcontains $_ }).Count)) {
    throw 'Run the pinned primary viewport pointer check separately on Windows ARM64 with the same-origin fixture.'
}
if ($PinnedSettings -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences -or $PinnedSpaceEditor -or
        $PinnedPrimaryPlacement -or $PinnedRegularChild -or $PinnedIslandFirstTab -or $PinnedSidebarPin -or
        $PinnedSidebarRename -or $PinnedSidebarReorder)) {
    throw 'Run pinned Settings in a separate invocation.'
}
if ($PinnedSidebar -and $PinnedReturn) { throw 'Run the sidebar disclosure and pinned Return checks separately.' }
if ($PinnedSidebarPreferences -and ($PinnedSidebar -or $PinnedReturn)) { throw 'Run sidebar preferences in a separate invocation.' }
if ($TestRendererSidebarShortcut -and !$PinnedSidebarPreferences) { throw 'The renderer shortcut check requires -PinnedSidebarPreferences.' }
if ($TestSidebarPointer -and !$PinnedSidebarPreferences) { throw 'The sidebar pointer check requires -PinnedSidebarPreferences.' }
if ($PinnedSpaceEditor -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences)) {
    throw 'Run the Space editor check in a separate invocation.'
}
if ($PinnedIslandFirstTab -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences -or
        $PinnedSpaceEditor -or $PinnedPrimaryPlacement -or $PinnedRegularChild)) {
    throw 'Run the Island-first Tab check in a separate invocation.'
}
if ($PinnedSidebarRename -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences -or $PinnedSpaceEditor -or
        $PinnedPrimaryPlacement -or $PinnedRegularChild -or $PinnedIslandFirstTab -or $PinnedSidebarPin)) {
    throw 'Run the sidebar Rename check in a separate invocation.'
}
if ($PinnedSidebarReorder -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences -or
        $PinnedSpaceEditor -or $PinnedPrimaryPlacement -or $PinnedRegularChild -or $PinnedIslandFirstTab -or
        $PinnedSidebarPin -or $PinnedSidebarRename -or $Architecture -cne 'ARM64')) {
    throw 'Run ordinary pinned sidebar reorder separately on Windows ARM64.'
}
if ($PinnedChildPagePointer -and (!$PinnedPageActions -or !$BeforeUnloadPageOrigin -or $PinnedDevTools)) {
    throw 'Run -PinnedChildPagePointer with -PinnedPageActions and -BeforeUnloadPageOrigin.'
}
if ($PSBoundParameters.ContainsKey('PinnedDevToolsMode') -and !$PinnedDevTools) {
    throw 'Pass -PinnedDevTools with -PinnedDevToolsMode.'
}
if ($PinnedDevTools) {
    if ($PinnedPageActions -or !$BeforeUnloadPageOrigin) {
        throw 'Run -PinnedDevTools separately with -BeforeUnloadPageOrigin.'
    }
    $PinnedPageActions = $true
}
if ($PinnedPageActions -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences -or
        $PinnedSpaceEditor -or $PinnedPrimaryPlacement -or $PinnedRegularChild -or $PinnedIslandFirstTab -or
        $PinnedSidebarRename -or $PinnedSidebarReorder -or $PinnedSidebarPin -or $PinnedSettings -or $Architecture -cne 'ARM64')) {
    throw 'Run pinned Page Actions separately on Windows ARM64.'
}
if ($ExpectPinnedSidebarPinUnavailable -and !$PinnedSidebarPin) {
    throw 'Pass -PinnedSidebarPin for the compatibility check.'
}
if ($PinnedSidebarPin -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences -or
        $PinnedSpaceEditor -or $PinnedPrimaryPlacement -or $PinnedRegularChild -or $PinnedIslandFirstTab)) {
    throw 'Run the sidebar Pin check in a separate invocation.'
}
if ($PinnedPrimaryPlacement) {
    if ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences -or $PinnedSpaceEditor) {
        throw 'Run the primary placement check in a separate invocation.'
    }
    $BeforeUnloadPageOrigin = $true
}
if ($PinnedRegularChild -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences -or
        $PinnedSpaceEditor -or $PinnedPrimaryPlacement -or $Architecture -cne 'ARM64')) {
    throw 'Run the blank regular-child check separately on Windows ARM64.'
}
if (($PinnedRegularChild -and !$SelfTest -and !$PinnedStageReceipt) -or
    ($PinnedStageReceipt -and !$PinnedRegularChild -and !$PinnedCase)) {
    throw 'Pass the reviewed stage receipt with -PinnedStageReceipt for the linked -PinnedRegularChild run.'
}
$fixtureModule = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\linux\Tests\pinned_smoke.py')).ProviderPath
if (!$SelfTest) {
    $run = Join-Path $OutputRoot ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff') + '-pinned')
    New-Item -ItemType Directory -Path $run | Out-Null
}
$fixturePrefix = if ($PinnedCase -ceq 'Private') { 'aven-private-fixture-' } else { 'aven-pinned-' }
$temp = Join-Path ([IO.Path]::GetTempPath()) ($fixturePrefix + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
$data = if ($PinnedCase -ceq 'Private') { $temp } else { Join-Path $temp 'browser' }
if ($data -cne $temp) { New-Item -ItemType Directory -Path $data | Out-Null }
$workspace = Join-Path $data 'Default\Workspace.json'
$report = [ordered]@{
    status = 'unavailable'
    executable = $Executable
    requested_architecture = $Architecture
    artifact_architectures = [ordered]@{}
    distinct_page_origins = [bool]$BeforeUnloadPageOrigin
    unload_prompts = [Collections.Generic.List[object]]::new()
    checks = [Collections.Generic.List[string]]::new()
}
if ($PinnedIslandFirstTab) { $report.pinned_island_first_tab_requested = $true }
if ($PinnedSidebar) { $report.pinned_sidebar_requested = $true }
if ($PinnedSidebarReorder) { $report.pinned_sidebar_reorder_mode = $PinnedSidebarReorderMode }
if ($PinnedReturn) { $report.pinned_return_requested = $true }
if ($PinnedSidebarPreferences) { $report.pinned_sidebar_preferences_requested = $true }
if ($TestRendererSidebarShortcut) { $report.renderer_sidebar_shortcut_requested = $true }
if ($TestSidebarPointer) { $report.sidebar_pointer_requested = $true }
if ($PinnedSpaceEditor) { $report.pinned_space_editor_requested = $true }
if ($PinnedPrimaryPlacement) {
    $report.pinned_primary_placement = [ordered]@{ openings = [Collections.Generic.List[object]]::new() }
}
if ($PinnedRegularChild) {
    $report.pinned_regular_child = [ordered]@{ openings = [Collections.Generic.List[object]]::new() }
}
$browser = $fixture = $window = $null
$script:retainedPinnedCaseBrowser = $null
$browserModules = @('chrome.dll', 'AvenWinUI.dll', 'AvenCoreDesktopBridge.dll')
if ($PinnedCase -ceq 'Library') { $browserModules += 'AvenDownloadRepositoryBridge.dll' }

function Read-PeMachine([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        $stream = $reader.BaseStream
        if ($stream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5A4D) {
            throw [IO.InvalidDataException]::new("Invalid Windows PE header in $Path.")
        }
        $stream.Position = 0x3C
        $offset = $reader.ReadUInt32()
        if ($offset -lt 64 -or $offset -gt ($stream.Length - 6)) {
            throw [IO.InvalidDataException]::new("Invalid Windows PE offset in $Path.")
        }
        $stream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550) {
            throw [IO.InvalidDataException]::new("Invalid Windows PE signature in $Path.")
        }
        $reader.ReadUInt16()
    } finally { $reader.Dispose() }
}

$machines = @{ 0xAA64 = 'ARM64'; 0x8664 = 'x64' }
function Format-Architecture([int]$Machine) {
    if ($machines.ContainsKey($Machine)) { return $machines[$Machine] }
    '0x{0:X4}' -f $Machine
}

try {
    if (!$SelfTest) {
        if (!$Executable) { throw 'Pass the staged pinned chrome.exe with -Executable.' }
        if (![Environment]::UserInteractive -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0 -or
            [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
            throw 'Run from the signed-in Windows desktop using powershell.exe -STA.'
        }
        $exe = (Resolve-Path -LiteralPath $Executable).ProviderPath
        if ($exe.StartsWith('\\') -or (Split-Path $exe -Leaf) -ine 'chrome.exe') {
            throw 'Use the staged pinned chrome.exe on a local guest drive.'
        }
        $stage = Split-Path $exe
    }
    # Import only the platform-neutral loopback and seed functions.
    $fixtureHost = Join-Path $temp 'fixture.py'
    @'
import base64
import hashlib
import importlib.util
import json
import sys
from contextlib import ExitStack
from pathlib import Path
from threading import Event, Thread

spec = importlib.util.spec_from_file_location("pinned_fixture", sys.argv[1])
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)
sidebar_enabled = "sidebar" in sys.argv[4:]
return_enabled = "return" in sys.argv[4:]
preferences_enabled = "sidebar-preferences" in sys.argv[4:]
settings_enabled = "settings" in sys.argv[4:]
shortcut_enabled = "renderer-sidebar-shortcut" in sys.argv[4:]
pointer_enabled = "sidebar-pointer" in sys.argv[4:]
editor_enabled = "space-editor" in sys.argv[4:]
rename_enabled = "sidebar-rename" in sys.argv[4:]
reorder_enabled = "sidebar-reorder" in sys.argv[4:]
page_actions_enabled = "page-actions" in sys.argv[4:]
child_page_pointer = "child-page-pointer" in sys.argv[4:]
devtools_network_witness = "devtools-network-witness" in sys.argv[4:]
viewport_pointer_enabled = "viewport-pointer" in sys.argv[4:]
private_submit_focus = "private-submit-focus" in sys.argv[4:]
saved_favicon_path = next((arg.split("=", 1)[1] for arg in sys.argv[4:] if arg.startswith("saved-favicon=")), None)
history_titles = ("History First", "History Second", "History Third")
home_path = "/pinned-return-home"
release_path = "/release-pinned-return"

class ReportingFixture(fixture.Fixture):
    def do_GET(self):
        if devtools_network_witness and self.path != "/smoke-results":
            row = {"method": self.command, "path": self.path}
            for key in ("Dest", "Mode", "Site", "User"):
                row["sec_fetch_" + key.lower()] = self.headers.get("Sec-Fetch-" + key)
            self.server.request_metadata.append(row)
        if self.path == "/smoke-results":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            report = {
                "requests": self.server.requests,
                "loads": self.server.loads,
                "events": self.server.events,
            }
            if devtools_network_witness:
                report["request_metadata"] = self.server.request_metadata
            if return_enabled:
                report["return_released"] = self.server.return_gate.is_set()
            self.wfile.write(json.dumps(report).encode())
        elif self.path == "/favicon.ico":
            # Independently authored tiny checker image; same bytes as the owned PNG fixture.
            body = bytes.fromhex(
                "89504e470d0a1a0a0000000d4948445200000010000000100802000000909168360000002549444154789c6378bddd0d8e34a6dd81235ce20c835003318a90c507a3864118ac23311e00abd1c1104d328bee0000000049454e44ae426082"
            )
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif sidebar_enabled and self.path == "/sidebar-root-pin":
            self.server.requests.append(self.path)
            self.respond("<!doctype html><title>Sidebar Root Page</title>"
                         "<input aria-label='Sidebar Root field' autofocus>")
        elif return_enabled and self.path == home_path:
            self.server.requests.append(self.path)
            if not self.server.return_gate.wait(30):
                self.send_error(408)
                return
            self.respond("""<!doctype html><title>Pinned Return Home</title>
<input aria-label="Pinned Return Home field">
<script>
const session = sessionStorage.getItem('aven-pinned-return') || 'empty';
const marker = localStorage.getItem('smoke-marker') || 'empty';
const cookie = document.cookie.match(/(?:^|; )smoke-marker=([^;]+)/)?.[1] || 'empty';
navigator.sendBeacon('/event/return-home/' + session + '/' + marker + '|' + cookie);
</script>""")
        else:
            super().do_GET()

    def do_POST(self):
        if return_enabled and self.path == release_path:
            self.server.return_gate.set()
            self.send_response(204)
            self.end_headers()
        else:
            super().do_POST()

    def respond(self, page):
        if reorder_enabled and self.path in ("/work", "/reorder-first"):
            page = page.replace("</script>", """
record('reorder-visibility', document.visibilityState);
addEventListener('visibilitychange', () => record('reorder-visibility', document.visibilityState));
</script>""", 1)
        if reorder_enabled and self.path == "/work":
            page = page.replace("<script>", '<button id=sidebarHistory>Record sidebar history</button><script>', 1)
            page = page.replace("</script>", """
let sidebarHistoryPushed = false;
sidebarHistory.addEventListener('click', event => {
  if (!event.isTrusted || event.pointerType !== 'mouse' || event.button !== 0 ||
      event.detail !== 1 || event.target !== sidebarHistory) return;
  const before = history.length;
  if (!sidebarHistoryPushed) {
    history.pushState({avenSidebarHistory: location.href}, '', location.href);
    sidebarHistoryPushed = true;
  }
  record('sidebar-history', before + '|' + history.length + '|' + JSON.stringify(history.state) + '|' + location.href);
});
</script>""", 1)
        if private_submit_focus and self.path == "/private-submit-focus":
            page = page.replace("</script>", """
draft.addEventListener('focusin', event => {
  if (event.isTrusted && event.target === draft && document.activeElement === draft && document.hasFocus())
    record('private-submit-focus');
});
document.addEventListener('pointerdown', event => {
  if (event.isTrusted) record('private-submit-pointer');
}, true);
</script>""", 1)
        if viewport_pointer_enabled and self.path in ("/history-0", "/history-1", "/history-2"):
            index = int(self.path[-1])
            if index < 2:
                page = page.replace("<script>", f'<p><a href="/history-{index + 1}">Open History {index + 1}</a></p><script>', 1)
            page = page.replace("</script>", """
addEventListener('pageshow', event => { if (event.isTrusted) record('history-shown'); });
for (const type of ['pointerdown', 'pointerup', 'click']) {
  draft.addEventListener(type, event => {
    const mouse = event.isTrusted && event.target === draft && event.pointerType === 'mouse' && event.button === 0;
    record('history-entry-' + type, mouse ? 'trusted-mouse' : 'other');
    if (mouse && type === 'click')
      record('history-entry-active', document.activeElement === draft ? 'draft' : 'other');
  });
}
</script>""", 1)
        if page_actions_enabled and self.path == "/personal":
            page = page.replace("</script>", """
const actionProbe = document.createElement('button');
actionProbe.type = 'button';
actionProbe.tabIndex = -1;
actionProbe.textContent = 'Page Actions pointer probe';
actionProbe.style.cssText = 'position:fixed;right:56px;bottom:72px;width:126px;height:48px';
document.body.appendChild(actionProbe);
for (const type of ['pointerdown', 'pointerup', 'click']) {
  actionProbe.addEventListener(type, event => {
    const mouse = event.isTrusted && event.pointerType === 'mouse' && event.button === 0;
    record('page-actions-' + type, mouse ? 'trusted-mouse' : 'other');
  });
}
const reportActionViewport = () => record('page-actions-viewport', innerWidth + '|' + devicePixelRatio);
reportActionViewport();
addEventListener('resize', reportActionViewport);
draft.addEventListener('keydown', event => {
  if (event.isTrusted && event.key === 'x') record('page-actions-key', 'x');
});
</script>""", 1)
        if page_actions_enabled and not (child_page_pointer or devtools_network_witness) and self.path == "/personal":
            page = page.replace("</script>", """
for (const type of ['pointerdown', 'pointerup', 'click']) {
  draft.addEventListener(type, event => {
    const mouse = event.isTrusted && event.target === draft && event.pointerType === 'mouse' && event.button === 0;
    record('primary-entry-' + type, mouse ? 'trusted-mouse' : 'other');
  });
}
draft.addEventListener('keydown', event => {
  if (event.isTrusted && event.target === draft && ['z', 'Backspace'].includes(event.key))
    record('primary-entry-key', event.key);
});
</script>""", 1)
        if child_page_pointer and self.path == "/personal":
            page = page.replace("</script>", """
for (const type of ['pointerdown', 'pointerup', 'click']) {
  draft.addEventListener(type, event => {
    const trusted = event.isTrusted && event.target === draft &&
      event.pointerType === 'mouse' && event.button === 0;
    record('child-page-edit-' + type, trusted ? 'trusted-mouse' : 'other');
  });
}
draft.addEventListener('keydown', event => {
  if (event.isTrusted && event.target === draft && ['x', 'Backspace'].includes(event.key))
    record('child-page-edit-key', event.key);
});
</script>""", 1)
        if self.path == "/work":
            page = page.replace("</script>", """
for (const type of ['pointerdown', 'pointerup', 'click']) {
  save.addEventListener(type, event => {
    const mouse = event.isTrusted && event.pointerType === 'mouse' &&
      event.button === 0 && event.target === save && (type !== 'click' || event.detail === 1);
    record('save-' + type, mouse ? 'trusted-mouse' : 'other');
  });
}
</script>""", 1)
            if return_enabled:
                page = page.replace("</script>", """
const returnSession = sessionStorage.getItem('aven-pinned-return') || crypto.randomUUID();
sessionStorage.setItem('aven-pinned-return', returnSession);
record('return-session', returnSession);
addEventListener('pageshow', event => { if (event.persisted) record('return-session', returnSession); });
</script>""", 1)
            if shortcut_enabled:
                page = page.replace("</script>", """
addEventListener('keydown', event => {
  if (event.isTrusted && event.ctrlKey && event.code === 'KeyS') record('sidebar-ctrl-s');
});
</script>""", 1)
            if pointer_enabled:
                page = page.replace("</script>", """
const edgeProbe = document.createElement('button');
edgeProbe.type = 'button';
edgeProbe.textContent = 'Work pointer routing probe';
edgeProbe.style.cssText = 'position:fixed;right:48px;top:65%;width:96px;height:40px';
document.body.appendChild(edgeProbe);
edgeProbe.addEventListener('click', event => {
  const mouse = event.isTrusted && event.pointerType === 'mouse' && event.button === 0 && event.detail === 1;
  record('sidebar-probe', (mouse ? 'trusted-mouse|' : 'other|') + event.clientX + ',' + event.clientY);
});
const recordSidebarSize = () => record('sidebar-size', innerWidth + 'x' + innerHeight);
recordSidebarSize();
addEventListener('resize', recordSidebarSize);
</script>""", 1)
        super().respond(page)

root = Path(sys.argv[2])
with ExitStack() as stack:
    server = stack.enter_context(fixture.ThreadingHTTPServer(("127.0.0.1", 0), ReportingFixture))
    server.requests, server.events = [], []
    server.loads = {key: [] for key in fixture.PAGES}
    if devtools_network_witness:
        server.request_metadata = []
    if return_enabled:
        server.return_gate = Event()
    origin = fixture.origin_for(server)
    personal_origin = None
    if sys.argv[3] == "distinct":
        if page_actions_enabled:
            personal = stack.enter_context(fixture.ThreadingHTTPServer(("127.0.0.1", 0), ReportingFixture))
            personal.requests, personal.loads, personal.events = server.requests, server.loads, server.events
            if devtools_network_witness:
                personal.request_metadata = server.request_metadata
            Thread(target=personal.serve_forever, daemon=True).start()
        else:
            personal = stack.enter_context(fixture.fixture_server(server))
        stack.callback(personal.shutdown)
        personal_origin = fixture.origin_for(personal)
    spaces = fixture.seed_workspace(root / "browser", origin, personal_origin=personal_origin)
    if devtools_network_witness and "devtools-undocked" in sys.argv[4:]:
        # Chromium 159 DevToolsSettings::GetDockSide reads a JSON-encoded
        # string inside devtools.preferences. Only seed a fresh fixture.
        profile = root / "browser" / ("Profile " + spaces["personal"]["profileID"])
        profile.mkdir()
        with (profile / "Preferences").open("x", encoding="utf-8") as stream:
            json.dump({"devtools": {"preferences": {"currentDockState": json.dumps("undocked")}}}, stream)
    if private_submit_focus:
        fixture.PAGES["private-submit-focus"] = ("Private Submit", "Personal")
        server.loads["private-submit-focus"] = []
    if sidebar_enabled:
        work = spaces["work"]
        folder = fixture.fixture_id()
        work["folders"] = [{"id": folder, "name": "Sidebar Reading Folder", "collapsed": False}]
        work["pinsCollapsed"] = False
        draft = work["tabs"][0]
        draft.update(pinned=True, pinnedURL=draft["url"], pinnedTitle="Sidebar Draft Pin", folderID=folder)
        root_route = "/shared" if rename_enabled else "/sidebar-root-pin"
        for title, route, essential in (("Sidebar Essential", "/sidebar-essential", True),
                                        ("Sidebar Root Pin", root_route, False)):
            url = origin + route
            work["tabs"].append({"id": fixture.fixture_id(), "url": url, "title": title,
                                 "pinned": True, "pinnedURL": url, "pinnedTitle": title, "essential": essential})
    elif return_enabled:
        draft = spaces["work"]["tabs"][0]
        draft.update(pinned=True, pinnedURL=origin + home_path, pinnedTitle="Return Fixture Pin")
    if editor_enabled:
        spaces["work"]["theme"] = {
            "appearance": "dark", "opacity": 0.63, "grain": 0.20,
            "gradient": {"hue": 0.24, "spread": 0.23, "hasThirdColor": True, "primarySaturation": 0.65},
        }
    reorder = None
    if reorder_enabled:
        work = spaces["work"]
        draft = work["tabs"][0]
        reorder = {"draft": draft}
        reorder["folder"] = {"id": fixture.fixture_id(), "name": "Reorder Placement Folder", "collapsed": False}
        work["folders"] = [reorder["folder"]]
        for key, title in (("pin", "Reorder Pin"), ("first", "Reorder First"), ("last", "Reorder Last")):
            route = f"reorder-{key}"
            fixture.PAGES[route] = (title, "Work")
            server.loads[route] = []
            url = f"{origin}/{route}"
            tab = {"id": fixture.fixture_id(), "url": url, "title": title, "pinned": key == "pin"}
            if key == "pin":
                tab.update(pinnedURL=url, pinnedTitle=title)
            reorder[key] = tab
        work["tabs"] = [reorder["pin"], reorder["first"], draft, reorder["last"]]
        work["selectedTabID"] = reorder["first"]["id"]
        work["theme"] = {"appearance": "light"}
    if viewport_pointer_enabled:
        for index, title in enumerate(history_titles):
            key = f"history-{index}"
            fixture.PAGES[key] = (title, "Personal")
            server.loads[key] = []
        spaces["personal"]["tabs"][0].update(url=origin + "/history-0", title=history_titles[0])
    saved_favicon = None
    if saved_favicon_path:
        image = Path(saved_favicon_path).read_bytes()
        digest = hashlib.sha256(image).hexdigest()
        if digest != "0bad7401d849d9432d3eea203acd3f5ba00f78aa4c36a4ab3eb9b645420b4f94":
            raise ValueError("The owned saved TIFF fixture changed")
        key = "saved-favicon-" + fixture.fixture_id().lower()
        fixture.PAGES[key] = ("Saved TIFF Favicon", "Work")
        server.loads[key] = []
        url = origin + "/" + key
        tab = {"id": fixture.fixture_id(), "url": url, "title": "Saved TIFF Favicon", "pinned": True,
               "pinnedURL": url, "pinnedTitle": "Saved TIFF Favicon", "faviconData": base64.b64encode(image).decode("ascii")}
        spaces["work"]["tabs"].append(tab)
        saved_favicon = {"tab": tab, "key": key, "route": "/" + key, "sha256": digest, "bytes": len(image),
                         "profile": spaces["work"]["profileID"], "selected": spaces["work"]["selectedTabID"]}
    if sidebar_enabled or return_enabled or preferences_enabled or settings_enabled or editor_enabled or reorder_enabled or viewport_pointer_enabled or saved_favicon:
        snapshot = root / "browser" / "Default" / "Workspace.json"
        saved = json.loads(snapshot.read_text(encoding="utf-8"))
        saved["spaces"] = list(spaces.values())
        if reorder_enabled:
            saved.update(selectedSpaceID=spaces["work"]["id"], sidebarVisible=True, sidebarPosition="left")
        if preferences_enabled:
            saved.update(sidebarVisible=False, sidebarPosition="right")
        if settings_enabled:
            saved.update(sidebarVisible=True, sidebarPosition="left")
        if editor_enabled:
            saved["backgroundOpacity"] = 0.42
        snapshot.write_text(json.dumps(saved), encoding="utf-8")
    ready = root / "ready.tmp"
    seed = {"origin": origin, "spaces": spaces}
    if reorder_enabled:
        seed["reorder"] = reorder
    if saved_favicon:
        seed["saved_favicon"] = saved_favicon
    ready.write_text(json.dumps(seed), encoding="utf-8")
    ready.replace(root / "ready.json")
    server.serve_forever()
'@ | Set-Content -LiteralPath $fixtureHost -Encoding ASCII

    Add-Type -AssemblyName @('UIAutomationClient', 'UIAutomationTypes', 'System.Windows.Forms', 'System.Drawing')
    $pinnedInputPath = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'pinned_input.cs')).ProviderPath
    Add-Type -ReferencedAssemblies @('System.dll', 'System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($pinnedInputPath))

    $hostVersion = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    if ($null -eq $hostVersion.CurrentBuildNumber -or $null -eq $hostVersion.UBR) {
        throw 'Could not read the Windows build and update revision.'
    }
    $report.os_build = [int]$hostVersion.CurrentBuildNumber
    $report.os_ubr = [int]$hostVersion.UBR
    $report.os = '{0}.{1}.{2}.{3}' -f $hostVersion.CurrentMajorVersionNumber,
        $hostVersion.CurrentMinorVersionNumber, $report.os_build, $report.os_ubr
    $report.host_architecture = Format-Architecture ([AvenPinnedInput]::NativeMachine())
    if (!$SelfTest) {
        $report.executable = $exe
        if ($report.host_architecture -ine $Architecture) {
            throw "Expected a native $Architecture Windows host. Found $($report.host_architecture)."
        }
        foreach ($name in @('chrome.exe') + $browserModules) {
            $path = Join-Path $stage $name
            if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing staged $name." }
            $actualArchitecture = Format-Architecture (Read-PeMachine $path)
            $report.artifact_architectures[$name] = $actualArchitecture
            if ($actualArchitecture -ine $Architecture) {
                throw "Expected a $Architecture PE for $name. Found $actualArchitecture."
            }
        }
        $report.executable_sha256 = (Get-FileHash -LiteralPath $exe).Hash
    }

    function Wait-For([string]$Description, [scriptblock]$Check, [int]$TimeoutSeconds = 15) {
        $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
        do {
            try { $result = & $Check } catch [Windows.Automation.ElementNotAvailableException] { $result = $null }
            if ($result) { return $result }
            Start-Sleep -Milliseconds 120
        } while ([DateTime]::UtcNow -lt $deadline)
        throw "Timed out waiting for $Description."
    }

    function Read-RegularChildStage([string]$ReceiptPath, [string]$StageRoot,
        [string]$ExpectedArchitecture = 'ARM64', [string]$ExpectedDigest) {
        $root = [IO.Path]::GetFullPath($StageRoot).TrimEnd('\')
        $receiptHash = (Get-FileHash -LiteralPath $ReceiptPath -Algorithm SHA256).Hash
        if ($ExpectedDigest -and $receiptHash -ine $ExpectedDigest) { throw 'The stage receipt digest changed.' }
        $expectedMachine = if ($ExpectedArchitecture -ceq 'ARM64') { 'AA64' } else { '8664' }
        if ($ExpectedDigest) {
            $receiptItem = Get-Item -LiteralPath $ReceiptPath -Force
            if ($receiptItem.PSIsContainer -or ($receiptItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'The stage receipt must be an ordinary file.'
            }
            $ancestor = Get-Item -LiteralPath $root -Force
            while ($ancestor) {
                if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    throw 'The case runtime uses a reparse point.'
                }
                $ancestor = $ancestor.Parent
            }
        }
        $receipt = Get-Content -LiteralPath $ReceiptPath -Raw | ConvertFrom-Json
        if ($receipt.status -cne 'staged' -or $receipt.target -cne '//chrome:chrome' -or
            $receipt.architecture -cne $ExpectedArchitecture -or !$receipt.stage -or
            [IO.Path]::GetFullPath($receipt.stage).TrimEnd('\') -ine $root -or
            $receipt.plan_sha256 -notmatch '^[0-9a-f]{64}$' -or
            $receipt.reader_sha256 -notmatch '^[0-9a-f]{64}$') {
            throw "The reviewed receipt does not identify this local $ExpectedArchitecture pinned stage."
        }
        $records = @{}
        foreach ($record in $receipt.files) {
            if (!$record.path -or ($ExpectedDigest -and $record.path -match '[^a-zA-Z0-9._/()+, -]|(?:^|/)[.]{1,2}(?:/|$)|^/|/$|//') -or
                $records.ContainsKey($record.path) -or
                $record.sha256 -notmatch '^[0-9a-f]{64}$') {
                throw 'The staged closure contains a missing or duplicate path or digest.'
            }
            $records[$record.path] = $record
        }
        $binaries = [ordered]@{}
        foreach ($name in @('chrome.exe') + $browserModules) {
            $record = $records[$name]
            if (!$record -or $record.path -cne $name -or $record.machine -cne $expectedMachine) {
                throw "The staged receipt must identify the exact $ExpectedArchitecture $name."
            }
            $binaries[$name] = $record.sha256
        }
        $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
        $pending.Push((Get-Item -LiteralPath $root))
        $count = 0
        $bytes = 0L
        while ($pending.Count) {
            $directory = $pending.Pop()
            if ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "A staged directory is a reparse point: $($directory.FullName)."
            }
            foreach ($entry in Get-ChildItem -LiteralPath $directory.FullName -Force) {
                if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    throw "A staged path is a reparse point: $($entry.FullName)."
                }
                if ($entry.PSIsContainer) {
                    $pending.Push($entry)
                    continue
                }
                $relative = $entry.FullName.Substring($root.Length + 1).Replace('\', '/')
                $record = $records[$relative]
                if (!$record -or $record.path -cne $relative -or $record.size -ne $entry.Length -or
                    (Get-FileHash -LiteralPath $entry.FullName -Algorithm SHA256).Hash -ine $record.sha256) {
                    throw "Staged closure differs at $relative."
                }
                $count++
                $bytes += $entry.Length
            }
        }
        if ($count -ne $records.Count -or $bytes -ne $receipt.portable_bytes -or
            (Get-FileHash -LiteralPath $ReceiptPath -Algorithm SHA256).Hash -cne $receiptHash) {
            throw 'The staged closure is incomplete or its receipt changed.'
        }
        [pscustomobject]@{ stage = $root; receipt = $ReceiptPath; receipt_sha256 = $receiptHash
            plan_sha256 = $receipt.plan_sha256; files = $count; bytes = $bytes; binaries = $binaries }
    }

    function Property($ID, $Value) {
        [Windows.Automation.PropertyCondition]::new($ID, $Value)
    }

    function Find-Named($Root, [string]$Name, $Type) {
        $query = [Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $Type))
        $Root.FindFirst([Windows.Automation.TreeScope]::Descendants, $query)
    }

    function UIA-Item([string]$Name, $Type) {
        Wait-For $Name {
            $item = Find-Named -Root $script:window -Name $Name -Type $Type
            if ($item -and !$item.Current.IsOffscreen) { return $item }
            $hwnd = [IntPtr]$script:window.Current.NativeWindowHandle
            foreach ($child in [AvenPinnedInput]::ChromiumChildren($hwnd, $script:browser.Id)) {
                $root = [Windows.Automation.AutomationElement]::FromHandle($child)
                $item = Find-Named -Root $root -Name $Name -Type $Type
                if ($item -and !$item.Current.IsOffscreen) { return $item }
            }
        }
    }

    function Invoke-Item([string]$Name, $Type) {
        $item = UIA-Item $Name $Type
        $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    }

    function Press([string]$Keys) {
        if ($script:browser.HasExited -or
            [AvenPinnedInput]::Owner([AvenPinnedInput]::GetForegroundWindow()) -ne $script:browser.Id) {
            throw 'The fixture browser does not own foreground input.'
        }
        [Windows.Forms.SendKeys]::SendWait($Keys)
    }

    function Field-Value($Item) {
        $Item.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
    }

    function Read-TabFocus([IntPtr]$Owner, [switch]$ObserveTransition) {
        $browserPid = $script:browser.Id
        if ($script:browser.HasExited -or [AvenPinnedInput]::GetForegroundWindow() -ne $Owner -or
            [AvenPinnedInput]::Owner($Owner) -ne $browserPid) {
            if ($ObserveTransition) { return }
            throw 'The exact pinned browser lost foreground during Tab traversal.'
        }
        $native = [AvenPinnedInput]::FocusedWindow($Owner)
        $child = [AvenPinnedInput]::DirectChild($Owner, $native)
        if ($child -eq [IntPtr]::Zero -or [AvenPinnedInput]::Owner($child) -ne $browserPid -or
            [AvenPinnedInput]::Owner($native) -ne $browserPid) { return }
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        if (!$focused) { return }
        $control = $focused.Current
        if (!$control.HasKeyboardFocus -or $control.IsOffscreen -or
            [AvenPinnedInput]::FocusedWindow($Owner) -ne $native) { return }
        $runtimeId = $focused.GetRuntimeId() -join ','
        if (!$runtimeId) { return }
        $nativeClass = [AvenPinnedInput]::ClassName($native)
        $childClass = [AvenPinnedInput]::ClassName($child)
        if ($childClass -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge' -and
            $nativeClass -ceq 'InputSiteWindowClass' -and $control.ProcessId -eq $browserPid) {
            $surface = 'chrome'
        } elseif ($childClass.StartsWith('Chrome_', [StringComparison]::Ordinal)) {
            $surface = 'page'
        } else { return }

        if ($ObserveTransition -and [AvenPinnedInput]::GetForegroundWindow() -ne $Owner) { return }
        [pscustomobject]@{
            surface = $surface
            name = $control.Name
            control_type = $control.ControlType.ProgrammaticName
            runtime_id = $runtimeId
            uia_pid = $control.ProcessId
            owner_pid = $browserPid
            owner_hwnd = $Owner.ToInt64()
            native_child_hwnd = $child.ToInt64()
            native_child_class = $childClass
            focus_hwnd = $native.ToInt64()
            focus_class = $nativeClass
        }
    }

    function Advance-TabFocus([IntPtr]$Owner, [bool]$Reverse, $From,
        $Steps = $report.tab_traversal.steps, [switch]$AwaitWinUI) {
        $key = if ($Reverse) { 'Shift+Tab' } else { 'Tab' }
        [AvenPinnedInput]::PressTab($Owner, $script:browser.Id, [IntPtr]$From.focus_hwnd, $Reverse)
        $destination = if ($AwaitWinUI) { ' into WinUI' } else { '' }
        $next = Wait-For "$key to move focus from $($From.name)$destination" {
            $observed = Read-TabFocus $Owner
            if ($observed -and (!$AwaitWinUI -or $observed.surface -ceq 'chrome') -and
                ($observed.runtime_id -cne $From.runtime_id -or
                    $observed.native_child_hwnd -ne $From.native_child_hwnd)) { $observed }
        }
        $Steps.Add([ordered]@{ key = $key; focus = $next })
        $next
    }

    function Verify-TabTraversal($FirstField) {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $targets = @($FirstField,
            (UIA-Item 'Save Personal marker' ([Windows.Automation.ControlType]::Button)),
            (UIA-Item 'Follow profile redirect' ([Windows.Automation.ControlType]::Hyperlink)))
        $targetIds = @($targets | ForEach-Object { $_.GetRuntimeId() -join ',' })
        $before = Fixture-State
        $documents = @($before.loads.personal)
        if ($documents.Count -ne 1) { throw 'Tab traversal requires one original Personal document.' }
        $report.tab_traversal = [ordered]@{
            document = $documents[0]
            draft_before = (Field-Value $FirstField)
            requests_before = @($before.requests)
            steps = [Collections.Generic.List[object]]::new()
        }
        $focus = Wait-For 'the exact Personal DOM field after Escape' {
            $observed = Read-TabFocus $owner
            if ($observed -and $observed.surface -ceq 'page' -and $observed.runtime_id -ceq $targetIds[0]) {
                $observed
            }
        }
        $viewport = $focus.native_child_hwnd
        $report.tab_traversal.steps.Add([ordered]@{ key = 'initial'; focus = $focus })
        for ($index = 1; $index -lt $targets.Count; $index++) {
            $focus = Advance-TabFocus -Owner $owner -Reverse $false -From $focus
            if ($focus.surface -cne 'page' -or $focus.native_child_hwnd -ne $viewport -or
                $focus.runtime_id -cne $targetIds[$index]) {
                throw "Tab skipped the expected Personal DOM control '$($targets[$index].Current.Name)'."
            }
        }

        $focus = Advance-TabFocus -Owner $owner -Reverse $false -From $focus -AwaitWinUI
        if ($focus.surface -cne 'chrome') { throw 'Tab from the last DOM control missed native WinUI chrome.' }
        $island = $focus.native_child_hwnd
        $chromeStops = [Collections.Generic.List[string]]::new()
        do {
            if ($focus.native_child_hwnd -ne $island -or $chromeStops.Contains($focus.runtime_id) -or
                $chromeStops.Count -ge 24) { throw 'Forward native chrome traversal did not reach the page.' }
            $chromeStops.Add($focus.runtime_id)
            $focus = Advance-TabFocus -Owner $owner -Reverse $false -From $focus
        } while ($focus.surface -ceq 'chrome')
        if ($focus.native_child_hwnd -ne $viewport -or $focus.runtime_id -cne $targetIds[0]) {
            throw 'Tab from WinUI did not return to the first DOM field in the original viewport.'
        }

        for ($index = $chromeStops.Count - 1; $index -ge 0; $index--) {
            $focus = Advance-TabFocus -Owner $owner -Reverse $true -From $focus -AwaitWinUI:($index -eq $chromeStops.Count - 1)
            if ($focus.surface -cne 'chrome' -or $focus.native_child_hwnd -ne $island -or
                $focus.runtime_id -cne $chromeStops[$index]) {
                throw 'Shift+Tab did not retrace the witnessed native WinUI focus order.'
            }
        }
        $focus = Advance-TabFocus -Owner $owner -Reverse $true -From $focus
        if ($focus.surface -cne 'page' -or $focus.native_child_hwnd -ne $viewport -or
            $focus.runtime_id -cne $targetIds[-1]) {
            throw 'Shift+Tab from WinUI did not return to the last DOM control in the original viewport.'
        }
        $after = Fixture-State
        $report.tab_traversal.documents_after = @($after.loads.personal)
        $report.tab_traversal.draft_after = Field-Value $FirstField
        $report.tab_traversal.requests_after = @($after.requests)
        if ($report.tab_traversal.draft_after -cne $report.tab_traversal.draft_before -or
            ($after.loads.personal -join ',') -cne $documents[0] -or
            ($after.requests -join "`n") -cne ($before.requests -join "`n") -or
            $after.events -ccontains "/event/retired/personal/$($documents[0])/") {
            throw 'Tab traversal changed the original Personal draft, document, or fixture requests.'
        }
    }

    function Edit([string]$Name, [string]$Value, [scriptblock]$OnTextFailure = $null) {
        $item = UIA-Item $Name ([Windows.Automation.ControlType]::Edit)
        $item.SetFocus()
        Wait-For "$Name focus" { $item.Current.HasKeyboardFocus } | Out-Null
        Press '^a'
        if ($Value) { Press $Value } else { Press '{DELETE}' }
        if ($OnTextFailure) {
            try { Wait-For "$Name entered text" { (Field-Value $item) -ceq $Value } | Out-Null }
            catch {
                $originalFailure=$_
                try { & $OnTextFailure $item }
                catch { $originalFailure.Exception.Data['observer_error_type']=$_.Exception.GetBaseException().GetType().FullName }
                throw $originalFailure
            }
        } else {
        Wait-For "$Name entered text" { (Field-Value $item) -ceq $Value } | Out-Null
        }
    }

    $script:sidebarPublishStderr = [Collections.Generic.List[object]]::new()
    function Start-Browser {
        if ($script:retainedPinnedCaseBrowser) {
            $previous = $script:retainedPinnedCaseBrowser
            $previousExit = if ($previous.HasExited) { $previous.get_ExitCode() } else { $null }
            if ($null -eq $previousExit -or $previousExit.GetType().FullName -cne 'System.Int32' -or $previousExit -ne 0) {
                throw 'The retained browser must exit normally before another launch.'
            }
        }
        $options = @('--aven-desktop', '--aven-winui-island', '--aven-desktop-swift', '--aven-skip-onboarding', '--force-renderer-accessibility',
            '--enable-logging', '--lang=en-US', ('--user-data-dir="' + $data + '"'),
            ('--log-file="' + (Join-Path $temp 'chrome_debug.log') + '"'))
        if ($PinnedCase -cin @('MultiWindow','SplitDrag','SidebarSplitJoin','SpaceEditor')) {
            $options = @($options | Where-Object { $_ -cne '--force-renderer-accessibility' })
        }
        if ($PinnedPrivateSubmitFocus -or $PinnedCase -ceq 'Security') { $options += '--aven-pinned-private-window' }
        $options += '--mute-audio'
        if ($PinnedCase -cin @('QuickView','SplitDrag')) {
            $options += '--vmodule=*/aven_desktop/desktop.cc=1,*/aven_desktop/window.cc=1'
        }
        if ($PinnedPrimaryPlacement) { $startup = [Diagnostics.Stopwatch]::StartNew() }
        $launch = @{}
        if ($PinnedSidebarPin -or $PinnedSidebarReorder) {
            $stderrLeaf = 'sidebar-publish-stderr-' + $script:sidebarPublishStderr.Count + '.log'
            $stderrPath = Join-Path $temp $stderrLeaf
            if (Test-Path -LiteralPath $stderrPath) { throw 'The owned sidebar publication stderr destination already exists.' }
            $launch.RedirectStandardError = $stderrPath
        }
        $script:browser = Start-Process -FilePath $exe -ArgumentList $options -WorkingDirectory $stage -PassThru @launch
        $script:retainedPinnedCaseBrowser = $script:browser
        $null = $script:retainedPinnedCaseBrowser.get_Handle()
        if ($PinnedSidebarPin -or $PinnedSidebarReorder) {
            $retained = @{process=$script:browser;pid=$script:browser.Id;leaf=$stderrLeaf;created_utc=$null;creation_ticks=$null}
            $script:sidebarPublishStderr.Add($retained)
            $null = $script:browser.get_Handle()
            try {
                $created = $script:browser.StartTime.ToUniversalTime()
                $retained.created_utc = $created.ToString('o')
                $retained.creation_ticks = $created.Ticks.ToString([Globalization.CultureInfo]::InvariantCulture)
            } catch { $retained.identity_error_type = $_.Exception.GetBaseException().GetType().FullName }
        }
        if ($PinnedPrimaryPlacement) {
            $opening = Observe-PrimaryPlacement $startup
            $report.pinned_primary_placement.openings.Add($opening)
        }
        $root = [Windows.Automation.AutomationElement]::RootElement
        $visibleWindowTimeout = if ($PinnedSidebarPin) { $PinnedSidebarPinStartupSeconds }
            elseif ($PinnedSidebarRename) { $PinnedSidebarRenameStartupSeconds }
            elseif ($PinnedSidebarReorder) { $PinnedSidebarReorderStartupSeconds }
            elseif ($PinnedSettings) { $PinnedSettingsStartupSeconds }
            elseif ($PinnedDevTools) { $PinnedDevToolsStartupSeconds }
            elseif ($PinnedPageActions) { $PinnedPageActionsStartupSeconds }
            elseif ($PinnedPrimaryViewportPointer -or $PinnedPrivateSubmitFocus) { 300 }
            elseif ($PinnedCase) { $PinnedCaseStartupSeconds }
            else { 15 }
        try {
            $script:window = Wait-For 'the visible pinned WinUI Island' {
                if ($script:browser.HasExited) { throw "Pinned Chromium exited ($($script:browser.ExitCode))." }
                $matching = $root.FindAll([Windows.Automation.TreeScope]::Children,
                    (Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) $script:browser.Id))
                foreach ($item in $matching) {
                    $handle = [IntPtr]$item.Current.NativeWindowHandle
                    if ($item.Current.Name -eq 'Aven' -and !$item.Current.IsOffscreen -and
                        [AvenPinnedInput]::Owner($handle) -eq $script:browser.Id -and
                        [AvenPinnedInput]::ClassName($handle) -ceq 'AvenPrimaryIslandWindow') { return $item }
                }
            } -TimeoutSeconds $visibleWindowTimeout
            $null = Browser-Identity
            $hwnd = [IntPtr]$script:window.Current.NativeWindowHandle
            if ($PinnedPrimaryPlacement -and $opening.hwnd -ne $hwnd.ToInt64()) {
                throw 'The first observed primary window did not become the verified fixture owner.'
            }
            $report.primary_window_class = [AvenPinnedInput]::ClassName($hwnd)
            [AvenPinnedInput]::SetForegroundWindow($hwnd) | Out-Null
            Wait-For 'foreground fixture browser' {
                [AvenPinnedInput]::GetForegroundWindow() -eq $hwnd -and [AvenPinnedInput]::Owner($hwnd) -eq $script:browser.Id
            } | Out-Null
        } catch {
            $startupFailure = $_
            $diagnostic = [ordered]@{observed_utc=[DateTime]::UtcNow.ToString('o');pid=$script:browser.Id;
                failure=$startupFailure.Exception.Message;launched_executable=$exe;launched_arguments=$options;
                windows=@();modules=@();log_records=@();errors=@()}
            try {
                $foreground = [AvenPinnedInput]::GetForegroundWindow()
                $diagnostic.foreground = [ordered]@{hwnd=$foreground.ToInt64();
                    pid=[AvenPinnedInput]::Owner($foreground);class=[AvenPinnedInput]::ClassName($foreground);
                    default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()}
                if ('AvenLastInputObservation' -as [type]) {
                    $diagnostic.foreground.last_input_age_milliseconds = [AvenLastInputObservation]::AgeMilliseconds()
                } else { $diagnostic.foreground.age_unavailable = 'observer_not_loaded' }
            } catch { $diagnostic.errors += ('foreground: '+$_.Exception.Message) }
            try {
                $script:browser.Refresh()
                $diagnostic.has_exited = $script:browser.HasExited
                if ($diagnostic.has_exited) { $diagnostic.exit_code = $script:browser.ExitCode }
                $diagnostic.created_utc = $script:browser.StartTime.ToUniversalTime().ToString('o')
                $native = Get-CimInstance Win32_Process -Filter ("ProcessId="+$script:browser.Id)
                $dataFlag = '(?:^|\s)"?--user-data-dir="?' + [regex]::Escape($data) + '"?(?:\s|$)'
                if (!$diagnostic.has_exited -and $native -and $native.ExecutablePath -ieq $exe -and
                    $native.CommandLine -match $dataFlag -and $native.CommandLine -notmatch '(?:^|\s)--type=') {
                    $diagnostic.executable = $native.ExecutablePath
                    $diagnostic.command_line = $native.CommandLine
                    $diagnostic.native_created_utc = $native.CreationDate.ToUniversalTime().ToString('o')
                    foreach ($handle in [AvenPinnedInput]::NormalOwnedWindows($script:browser.Id)) {
                        if ($script:browser.HasExited -or [AvenPinnedInput]::Owner($handle) -ne $script:browser.Id) { break }
                        $diagnostic.windows += [ordered]@{hwnd=$handle.ToInt64();
                            class=[AvenPinnedInput]::ClassName($handle);title=[AvenPinnedInput]::WindowTitle($handle);
                            visible=[AvenPinnedInput]::IsWindowVisible($handle);enabled=[AvenPinnedInput]::IsWindowEnabled($handle)}
                    }
                    foreach ($name in @('chrome.dll','AvenWinUI.dll','AvenCoreDesktopBridge.dll','AvenDownloadRepositoryBridge.dll')) {
                        try {
                            $mapped = $script:browser.Modules | Where-Object ModuleName -ieq $name | Select-Object -First 1
                            if ($mapped) {
                                $module = [ordered]@{name=$name;path=$mapped.FileName}
                                if ($mapped.FileName -ieq (Join-Path $stage $name)) {
                                    $module.sha256 = (Get-FileHash -LiteralPath $mapped.FileName).Hash
                                }
                                $diagnostic.modules += $module
                            }
                        } catch { $diagnostic.errors += ('module '+$name+': '+$_.Exception.Message) }
                    }
                } elseif (!$diagnostic.has_exited) { $diagnostic.errors += 'Retained browser identity could not be authenticated.' }
            } catch { $diagnostic.errors += ('process: '+$_.Exception.Message) }
            try {
                $log = Join-Path $temp 'chrome_debug.log'
                if (Test-Path -LiteralPath $log -PathType Leaf) {
                    $stream = [IO.File]::Open($log,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                    try {
                        $offset = [Math]::Max([long]0,$stream.Length-65536)
                        $null = $stream.Seek($offset,[IO.SeekOrigin]::Begin)
                        $buffer = [byte[]]::new(65536)
                        $count = $stream.Read($buffer,0,$buffer.Length)
                    } finally { $stream.Dispose() }
                    $lines = [Text.Encoding]::UTF8.GetString($buffer,0,$count) -split '\r?\n'
                    if ($offset -gt 0 -and $lines.Count) { $lines = @($lines | Select-Object -Skip 1) }
                    $diagnostic.log_scanned_bytes = $count
                    $diagnostic.log_prefix_truncated = $offset -gt 0
                    $diagnostic.log_records = @($lines | Where-Object { $_ -match ':(?:ERROR|FATAL):' } |
                        Select-Object -Last 16 | ForEach-Object { $_.Substring(0,[Math]::Min(1024,$_.Length)) })
                }
            } catch { $diagnostic.errors += ('log: '+$_.Exception.Message) }
            try {
                $diagnostic | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $run 'startup-diagnostic.json') -Encoding UTF8
                $report.startup_diagnostic = 'startup-diagnostic.json'
            } catch { $report.startup_diagnostic_error = $_.Exception.Message }
            throw $startupFailure
        }

    }

    function Request-Close {
        $hwnd = [IntPtr]$script:window.Current.NativeWindowHandle
        if ($script:browser.HasExited -or [AvenPinnedInput]::Owner($hwnd) -ne $script:browser.Id -or
            ![AvenPinnedInput]::PostMessage($hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'Could not request close for the fixture window.'
        }
    }

    function Unload-Prompt([string]$Page, [string]$Action, [scriptblock]$BeforeDecision, [string]$DisplayedSpace = 'work') {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $pidOfBrowser = $script:browser.Id
        $origin = ([Uri]($script:seed.spaces.$Page.tabs[0].url)).GetLeftPart([UriPartial]::Authority)
        $buttonType = [Windows.Automation.ControlType]::Button
        $text = Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Text)
        $names = [Collections.Generic.HashSet[string]]::new()
        try {
            $prompt = Wait-For "owned $Page unload dialog, Page: $origin and initial Cancel focus" {
                $foreground = [AvenPinnedInput]::GetForegroundWindow()
                if ($foreground -eq $owner -or [AvenPinnedInput]::Owner($foreground) -ne $pidOfBrowser) { return }
                $dialog = [Windows.Automation.AutomationElement]::FromHandle($foreground)
                $names.Add($dialog.Current.Name) | Out-Null
                if ($dialog.Current.Name -cne 'Leave site?' -or $dialog.Current.IsOffscreen -or
                    [AvenPinnedInput]::ModalOwner($foreground) -ne $owner -or
                    [AvenPinnedInput]::IsWindowEnabled($owner)) { return }
                $cancel = Find-Named -Root $dialog -Name Cancel -Type $buttonType
                $focused = [Windows.Automation.AutomationElement]::FocusedElement
                if (!$cancel -or !$focused -or !$cancel.Current.HasKeyboardFocus -or
                    ($focused.GetRuntimeId() -join ',') -cne ($cancel.GetRuntimeId() -join ',')) { return }
                $focus = [AvenPinnedInput]::FocusedWindow($foreground)
                if ($focus -ne $foreground -and ![AvenPinnedInput]::DirectChild($foreground, $focus)) { return }
                $labels = @(
                    $dialog.FindAll([Windows.Automation.TreeScope]::Descendants, $text) |
                        Where-Object { !$_.Current.IsOffscreen } |
                        ForEach-Object { $_.Current.Name -split '\r?\n' } |
                        Where-Object { $_.StartsWith('Page: ', [StringComparison]::Ordinal) }
                )
                if ($labels.Count -ne 1 -or $labels[0] -cne "Page: $origin") { return }
                $target = if ($Action -ceq 'Cancel') { $cancel } else { Find-Named -Root $dialog -Name $Action -Type $buttonType }
                if ($target -and !$target.Current.IsOffscreen) {
                    [pscustomobject]@{ hwnd = $foreground; focus = $focus; button = $target; cancel = $cancel; page_label = $labels[0] }
                }
            }
        } catch { throw "$_. Active fixture window titles: $($names -join ', ')." }
        if ($BeforeDecision) {
            & $BeforeDecision $prompt
            if (!$prompt.cancel.Current.HasKeyboardFocus -or [AvenPinnedInput]::FocusedWindow($prompt.hwnd) -ne $prompt.focus) {
                throw 'The genuine Cancel focus changed while reading the modal fixture state.'
            }
        }
        if ([AvenPinnedInput]::GetForegroundWindow() -ne $prompt.hwnd -or
            [AvenPinnedInput]::Owner($prompt.hwnd) -ne $pidOfBrowser -or
            [AvenPinnedInput]::ModalOwner($prompt.hwnd) -ne $owner -or
            [AvenPinnedInput]::IsWindowEnabled($owner) -or
            (Saved-Workspace).selectedSpaceID -cne $script:seed.spaces.$DisplayedSpace.id) {
            throw 'The exact dialog lost its owner, modality, or displayed Space.'
        }
        $report.unload_prompts.Add([ordered]@{
            page = $Page; label = $prompt.page_label; dialog_hwnd = $prompt.hwnd.ToInt64()
            owner_hwnd = $owner.ToInt64(); browser_pid = $pidOfBrowser; owner_enabled = $false
            initial_focus = 'Cancel'; input = $(if ($Action -ceq 'Cancel') { 'Enter' } else { 'Space' })
        })
        if ($Action -ceq 'Cancel') {
            if (!$prompt.button.Current.HasKeyboardFocus) { throw 'Cancel lost its initial focus before Enter.' }
            [AvenPinnedInput]::PressEnter($prompt.hwnd, $pidOfBrowser, $prompt.focus)
        } else {
            $sameModal = {
                !$script:browser.HasExited -and [AvenPinnedInput]::GetForegroundWindow() -eq $prompt.hwnd -and
                    [AvenPinnedInput]::Owner($prompt.hwnd) -eq $pidOfBrowser -and [AvenPinnedInput]::Owner($owner) -eq $pidOfBrowser -and
                    [AvenPinnedInput]::ModalOwner($prompt.hwnd) -eq $owner -and
                    [AvenPinnedInput]::IsWindowVisible($owner) -and ![AvenPinnedInput]::IsWindowEnabled($owner) -and
                    [AvenPinnedInput]::IsWindowVisible($prompt.hwnd) -and [AvenPinnedInput]::IsWindowEnabled($prompt.hwnd)
            }
            $identity = $prompt.button.GetRuntimeId() -join ','
            if (!(& $sameModal) -or !$identity -or $prompt.button.Current.ProcessId -ne $pidOfBrowser -or
                $prompt.button.Current.IsOffscreen -or !$prompt.button.Current.IsEnabled -or
                !$prompt.button.Current.IsKeyboardFocusable) { throw 'The exact Leave button is no longer available for Space.' }
            if (!$prompt.button.Current.HasKeyboardFocus) { $prompt.button.SetFocus() }
            $focus = Wait-For 'the exact Leave button keyboard focus' {
                if (!(& $sameModal)) { throw 'The unload dialog lost its modality before Leave.' }
                $current = Read-OwnedKeyboardFocus $owner
                if ($current -and $current.foreground -eq $prompt.hwnd.ToInt64() -and
                    ($current.focus -eq $current.foreground -or [AvenPinnedInput]::DirectChild($prompt.hwnd, [IntPtr]$current.focus)) -and
                    $current.element.Current.ProcessId -eq $pidOfBrowser -and $current.element.Current.IsEnabled -and
                    $current.element.Current.Name -ceq 'Leave' -and $current.element.Current.ControlType -eq $buttonType -and
                    ($current.element.GetRuntimeId() -join ',') -ceq $identity) { $current }
            }
            if (!(& $sameModal)) { throw 'The unload dialog lost its modality before Space.' }
            [AvenPinnedInput]::PressSpace($prompt.hwnd, $pidOfBrowser, [IntPtr]$focus.focus)
        }
        Wait-For "the $Page unload dialog to close" {
            ![AvenPinnedInput]::IsWindowVisible($prompt.hwnd)
        } | Out-Null
    }

    function Fixture-State {
        Invoke-RestMethod -UseBasicParsing -Uri ($script:seed.origin + '/smoke-results') -TimeoutSec 2
    }

    function Work-PointerEvents($State) {
        $State.events | Where-Object { $_ -cmatch '^/event/save-(pointerdown|pointerup|click)/work/' }
    }

    function Verify-WorkPointer {
        $before = Fixture-State
        $requests = @($before.requests | Where-Object { $_ -cne '/favicon.ico' })
        $tokens = @($before.loads.work)
        if ($tokens.Count -ne 1 -or $tokens[0] -cnotmatch '^[a-f0-9]{32}$' -or (Work-PointerEvents $before)) {
            throw 'A single unclicked Work fixture document is required.'
        }
        $token = $tokens[0]
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $pidOfBrowser = $script:browser.Id
        $item = UIA-Item 'Save Work marker' ([Windows.Automation.ControlType]::Button)
        $bounds = $item.Current.BoundingRectangle
        $dpi = [AvenPinnedInput]::GetDpiForWindow($owner)
        if ($bounds.IsEmpty -or !$dpi -or $bounds.Width -lt 8 -or $bounds.Width -gt 960 -or
            $bounds.Height -lt 8 -or $bounds.Height -gt 400) { throw 'Invalid owned Work marker button bounds.' }
        $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
        $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
        $sampleY = [int][Math]::Ceiling($bounds.Bottom + 8 * $dpi / 96)
        $area = [Drawing.Rectangle]::FromLTRB([int][Math]::Ceiling($bounds.Left), [int][Math]::Ceiling($bounds.Top),
            [int][Math]::Floor($bounds.Right), $sampleY + 2)
        $viewport = [AvenPinnedInput]::PageHit($owner, $pidOfBrowser, $x, $y)
        if ($viewport -eq [IntPtr]::Zero -or
            $viewport -notin [AvenPinnedInput]::ChromiumChildren($owner, $pidOfBrowser) -or
            [AvenPinnedInput]::PageHit($owner, $pidOfBrowser, $x, $sampleY) -ne $viewport) {
            throw 'The visible Work marker and paint sample do not belong to the exact Chromium child.'
        }
        $highContrast = [Windows.Forms.SystemInformation]::HighContrast
        $capture = Join-Path $run 'work-page.png'
        $image = [AvenPinnedInput]::CapturePage($owner, $pidOfBrowser, $viewport, $area)
        try {
            $image.Save($capture, [Drawing.Imaging.ImageFormat]::Png)
            $paint = [Collections.Generic.List[string]]::new()
            for ($dy = -1; $dy -le 1; $dy++) {
                for ($dx = -1; $dx -le 1; $dx++) {
                    $pixel = $image.GetPixel($x - $area.X + $dx, $sampleY - $area.Y + $dy)
                    $paint.Add(('{0:X2}{1:X2}{2:X2}' -f $pixel.R, $pixel.G, $pixel.B))
                }
            }
            $report.work_pointer = [ordered]@{
                document = $token; owner_pid = $pidOfBrowser; owner_hwnd = $owner.ToInt64()
                viewport_hwnd = $viewport.ToInt64(); viewport_class = [AvenPinnedInput]::ClassName($viewport)
                dpi = $dpi; click = @($x, $y); sample = @($x, $sampleY); sample_rgb = @($paint.ToArray())
                capture = 'work-page.png'; capture_bounds = @($area.Left, $area.Top, $area.Width, $area.Height)
                capture_sha256 = (Get-FileHash -LiteralPath $capture).Hash; high_contrast = $highContrast
                normal_background = if ($highContrast) { $null } else { 'DCE8F0' }
            }
            if (!$highContrast -and ($paint | Where-Object { $_ -cne 'DCE8F0' })) {
                throw 'The owned Work viewport did not paint its normal loopback background (#DCE8F0).'
            }
        } finally { $image.Dispose() }
        if ($item.Current.IsOffscreen -or $item.Current.BoundingRectangle -ne $bounds) {
            throw 'The accessible Work marker moved before the physical click.'
        }
        [AvenPinnedInput]::ClickPage($owner, $pidOfBrowser, $viewport, $x, $y)
        $expected = @('click', 'pointerdown', 'pointerup' | ForEach-Object { "/event/save-$_/work/$token/trusted-mouse" })
        $report.work_pointer.expected_events = $expected
        $report.work_pointer.events = Wait-For 'one trusted mouse down, up and click on the original Work marker' {
            $state = Fixture-State
            if (($state.loads.work -join ',') -cne $token -or $state.events -ccontains "/event/retired/work/$token/") {
                throw 'The Work marker click changed or retired the original document.'
            }
            $events = @(Work-PointerEvents $state)
            if ($events.Count -gt 3 -or ($events | Where-Object { $expected -cnotcontains $_ })) {
                throw 'The Work marker reported extra input or input other than a trusted primary mouse event.'
            }
            if (($events | Sort-Object) -join ',' -ceq ($expected -join ',')) { $events }
        }
        Marker work Work
        $after = Fixture-State
        $afterRequests = @($after.requests | Where-Object { $_ -cne '/favicon.ico' })
        if ([AvenPinnedInput]::PageHit($owner, $pidOfBrowser, $x, $y) -ne $viewport -or
            (Saved-Workspace).selectedSpaceID -cne $script:seed.spaces.work.id -or
            ($after.loads.work -join ',') -cne $token -or ($afterRequests -join ',') -cne ($requests -join ',')) {
            throw 'The Work marker click navigated or changed the selected Space or viewport.'
        }
        $report.work_pointer.navigation_requests_before = $requests
        $report.work_pointer.navigation_requests_after = $afterRequests
        $report.checks.Add($(if ($highContrast) {
            'The captured high-contrast Work viewport received one trusted native mouse click without navigating.'
        } else {
            'The original Work viewport painted its loopback page and received one trusted native mouse click without navigating.'
        }))
    }

    function Saved-Workspace([switch]$Digest) {
        # Swift may atomically replace the snapshot while this read is open.
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $stream = [IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
        try {
            if ($Digest) { return (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
            $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::UTF8, $true)
            try { $content = $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $stream.Dispose() }
        $content | ConvertFrom-Json
    }

    function Test-SameWorkspaceValue($Left, $Right) {
        if ($null -eq $Left -or $null -eq $Right) { return ($null -eq $Left -and $null -eq $Right) }
        if ($Left.GetType() -ne $Right.GetType()) { return $false }
        if ($Left -is [pscustomobject]) {
            $leftProperties = @($Left.PSObject.Properties)
            $rightProperties = @($Right.PSObject.Properties)
            if ($leftProperties.Count -ne $rightProperties.Count) { return $false }
            foreach ($property in $leftProperties) {
                $matchedItems = @($rightProperties | Where-Object { [String]::Equals($_.Name, $property.Name, [StringComparison]::Ordinal) })
                if ($matchedItems.Count -ne 1 -or !(Test-SameWorkspaceValue $property.Value $matchedItems[0].Value)) { return $false }
            }
            return $true
        }
        if ($Left -is [Array]) {
            if ($Left.Length -ne $Right.Length) { return $false }
            for ($index = 0; $index -lt $Left.Length; ++$index) {
                if (!(Test-SameWorkspaceValue $Left[$index] $Right[$index])) { return $false }
            }
            return $true
        }
        if ($Left -is [string]) { return [String]::Equals($Left, $Right, [StringComparison]::Ordinal) }
        return ($Left -ceq $Right)
    }

    function Observe-PrimaryPlacement([Diagnostics.Stopwatch]$Startup) {
        do {
            if ($script:browser.HasExited) { throw "Pinned Chromium exited ($($script:browser.ExitCode))." }
            $pidOfBrowser = $script:browser.Id
            $handle = [AvenPinnedInput]::VisiblePrimary($pidOfBrowser)
            if ($handle -ne [IntPtr]::Zero) {
                $frame = [AvenPinnedInput]::PrimaryFrame($handle, $pidOfBrowser)
                if (!$frame.IsEmpty) {
                    $elapsed = $Startup.Elapsed.TotalMilliseconds
                    $dpi = [AvenPinnedInput]::GetDpiForWindow($handle)
                    if (!$dpi -or ![AvenPinnedInput]::PrimaryIsPerMonitorV2($handle)) {
                        throw 'The visible pinned primary must use Per Monitor V2 coordinates.'
                    }
                    return [pscustomobject]@{ hwnd = $handle.ToInt64(); pid = $pidOfBrowser; frame = $frame;
                        first_observed_visible_ms = $elapsed; dpi = $dpi; per_monitor_v2 = $true;
                        work_area = [AvenPinnedInput]::WorkArea($handle) }
                }
            }
            Start-Sleep -Milliseconds 10
        } while ($Startup.Elapsed.TotalSeconds -lt 15)
        throw 'The fixture did not expose a visible native primary frame.'
    }

    function Placement-SeedFrame([Drawing.Rectangle]$Area, [int]$Dpi) {
        $width = [Math]::Max([Math]::Ceiling(560 * $Dpi / 96), [Math]::Floor($Area.Width * 0.56))
        $height = [Math]::Max([Math]::Ceiling(520 * $Dpi / 96), [Math]::Floor($Area.Height * 0.56))
        $frame = [Drawing.Rectangle]::new(($Area.X + 32), ($Area.Y + 36), $width, $height)
        $clearance = [Drawing.Rectangle]::new($frame.X, $frame.Y, ($frame.Width + 240), ($frame.Height + 200))
        if (!$Dpi -or !$Area.Contains($clearance)) { throw 'The fixture work area lacks room for safe native movement and resizing.' }
        $frame
    }

    function Placement-DefaultFrame([Drawing.Rectangle]$Area, [int]$Dpi) {
        # Match OpenBrowserIsland's positive MulDiv rounding and integer centering.
        $width = [Math]::Min($Area.Width, [Math]::Floor(1240 * $Dpi / 96 + 0.5))
        $height = [Math]::Min($Area.Height, [Math]::Floor(820 * $Dpi / 96 + 0.5))
        [Drawing.Rectangle]::new(($Area.X + [Math]::Floor(($Area.Width - $width) / 2)),
            ($Area.Y + [Math]::Floor(($Area.Height - $height) / 2)), $width, $height)
    }

    function Workspace-Placement($Saved) {
        $frame = $Saved.primaryWindowFrame
        if ($frame.Count -ne 2 -or $frame[0].Count -ne 2 -or $frame[1].Count -ne 2) {
            throw 'The disposable Workspace did not contain an outer window placement.'
        }
        foreach ($pair in $frame) {
            foreach ($edge in $pair) {
                if ($edge -ne [int]$edge) { throw 'The Workspace did not store an exact native pixel coordinate.' }
            }
        }
        [Drawing.Rectangle]::new($frame[0][0], $frame[0][1], $frame[1][0], $frame[1][1])
    }

    function Seed-Placement([Drawing.Rectangle]$Frame, [bool]$Restore) {
        if ($script:browser -and !$script:browser.HasExited) { throw 'The fixture browser still owns the Workspace.' }
        $saved = Saved-Workspace
        $saved | Add-Member -NotePropertyName primaryWindowFrame -NotePropertyValue @(@($Frame.X, $Frame.Y), @($Frame.Width, $Frame.Height)) -Force
        $saved | Add-Member -NotePropertyName preferences -NotePropertyValue @{ restoreSession = $Restore } -Force
        [IO.File]::WriteAllText($workspace, ($saved | ConvertTo-Json -Depth 24), [Text.UTF8Encoding]::new($false))
        if (!(Workspace-Placement (Saved-Workspace)).Equals($Frame) -or (Saved-Workspace).preferences.restoreSession -ne $Restore) {
            throw 'The disposable Workspace did not retain the exact placement seed.'
        }
    }

    function Move-PrimaryPlacement([IntPtr]$Owner, [int]$Hit, [int]$DX, [int]$DY) {
        $pidOfBrowser = $script:browser.Id
        $before = [AvenPinnedInput]::PrimaryFrame($Owner, $pidOfBrowser)
        $dpi = [AvenPinnedInput]::GetDpiForWindow($Owner)
        $scale = $dpi / 96
        $area = [AvenPinnedInput]::WorkArea($Owner)
        $point = $null
        if ($Hit -eq 2) {  # HTCAPTION
            for ($y = $before.Top + [int](10 * $scale); $y -lt $before.Top + [int](35 * $scale) -and !$point; $y += 5) {
                for ($x = $before.Left + [int](90 * $scale); $x -lt $before.Right - [int](110 * $scale); $x += 35) {
                    if ([AvenPinnedInput]::PrimaryHit($Owner, $pidOfBrowser, $x, $y) -eq $Hit) { $point = @($x, $y); break }
                }
            }
        } else {  # HTBOTTOMRIGHT
            for ($y = 2; $y -le [int](9 * $scale) -and !$point; $y += 2) {
                for ($x = 2; $x -le [int](9 * $scale); $x += 2) {
                    if ([AvenPinnedInput]::PrimaryHit($Owner, $pidOfBrowser, ($before.Right - $x), ($before.Bottom - $y)) -eq $Hit) {
                        $point = @(($before.Right - $x), ($before.Bottom - $y)); break
                    }
                }
            }
        }
        if (!$point -or !$area.Contains($point[0], $point[1]) -or !$area.Contains(($point[0] + $DX), ($point[1] + $DY))) {
            throw "The fixture lacks an owned, in-work-area native drag path for hit $Hit."
        }
        $savedBefore = Workspace-Placement (Saved-Workspace)
        $digest = Saved-Workspace -Digest
        $writeTime = [IO.File]::GetLastWriteTimeUtc($workspace)
        try {
            [AvenPinnedInput]::BeginPlacementDrag($Owner, $pidOfBrowser, $point[0], $point[1], $Hit)
            $capture = [Diagnostics.Stopwatch]::StartNew()
            while (![AvenPinnedInput]::PrimaryMoving($Owner, $pidOfBrowser)) {
                if ($capture.ElapsedMilliseconds -ge 2500 -or [AvenPinnedInput]::GetForegroundWindow() -ne $Owner) {
                    throw 'The exact primary did not enter its move or resize loop.'
                }
                Start-Sleep -Milliseconds 15
            }
            for ($step = 1; $step -le 4; $step++) {
                [AvenPinnedInput]::MovePlacementDrag($Owner, $pidOfBrowser,
                    [int]($point[0] + $DX * $step / 4), [int]($point[1] + $DY * $step / 4))
                Start-Sleep -Milliseconds 60
            }
            if (!(Workspace-Placement (Saved-Workspace)).Equals($savedBefore) -or (Saved-Workspace -Digest) -cne $digest -or
                [IO.File]::GetLastWriteTimeUtc($workspace) -ne $writeTime) {
                throw 'Workspace changed during the held native move or resize.'
            }
        } finally { [AvenPinnedInput]::ReleaseOwnedDrag() }
        Wait-For 'the completed native move or resize' { ![AvenPinnedInput]::PrimaryMoving($Owner, $pidOfBrowser) } | Out-Null
        $after = [AvenPinnedInput]::PrimaryFrame($Owner, $pidOfBrowser)
        if (($Hit -eq 2 -and ($after.Size -ne $before.Size -or $after.X - $before.X -lt 30 -or $after.Y - $before.Y -lt 20)) -or
            ($Hit -eq 17 -and ($after.Location -ne $before.Location -or $after.Width - $before.Width -lt 100 -or $after.Height - $before.Height -lt 80))) {
            throw 'The physical native move or resize did not create the intended frame change.'
        }
        Wait-For 'the exact settled primary frame saved on release' { (Workspace-Placement (Saved-Workspace)).Equals($after) } | Out-Null
        [pscustomobject]@{ hit = $Hit; press = $point; before = $before; after = $after;
            saved_while_held = $savedBefore; held_workspace_digest = $digest; held_workspace_write_utc = $writeTime.ToString('o') }
    }

    function Set-PlacementCache([IntPtr]$Owner, [Drawing.Rectangle]$Frame) {
        $pidOfBrowser = $script:browser.Id
        if (![AvenPinnedInput]::SetNormalPrimaryFrame($Owner, $pidOfBrowser, $Frame)) {
            throw 'Could not update the exact owned normal frame without a native drag.'
        }
        Wait-For 'the new live normal frame' { ([AvenPinnedInput]::PrimaryFrame($Owner, $pidOfBrowser)).Equals($Frame) } | Out-Null
    }

    function Wait-PinnedSidebarState([string]$Selected, [bool]$PinsCollapsed, [bool]$FolderCollapsed) {
        $seedWork = $script:seed.spaces.work
        Wait-For "saved Work selection $Selected and sidebar disclosure $PinsCollapsed/$FolderCollapsed" {
            $saved = Saved-Workspace
            $space = $saved.spaces | Where-Object { $_.id -ceq $seedWork.id }
            $folder = $space.folders | Where-Object { $_.id -ceq $seedWork.folders[0].id }
            if ($saved.selectedSpaceID -ceq $seedWork.id -and $space.selectedTabID -ceq $Selected -and
                $folder -and $folder.collapsed -eq $FolderCollapsed -and $space.pinsCollapsed -eq $PinsCollapsed) {
                $space
            }
        }
    }

    function Sidebar-Button([string]$Name) {
        $item = Find-Named -Root $script:window -Name $Name -Type ([Windows.Automation.ControlType]::Button)
        if ($item -and !$item.Current.IsOffscreen -and $item.Current.ProcessId -eq $script:browser.Id) { $item }
    }

    function Press-SidebarButton([IntPtr]$Owner, [string]$Name, [switch]$UseSpace, [switch]$OpenMenu) {
        if ($OpenMenu) {
            $rowQuery = [Windows.Automation.AndCondition]::new(
                (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name),
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button)))
            $button = Wait-For $Name {
                $rows = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $rowQuery) |
                    Where-Object { $_.Current.ProcessId -eq $script:browser.Id -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled })
                if ($rows.Count -gt 1) { throw 'The pointer context-menu source is not one unique owned Button.' }
                if ($rows.Count -eq 1) { $rows[0] }
            }
        } else {
            $button = Wait-For $Name { Sidebar-Button $Name }
        }
        $identity = $button.GetRuntimeId() -join ','
        $focus=$null;$phase='set_focus';$pointer=$null
        try {
            if ($OpenMenu) {
                $phase='pointer_row'
                $browserPid = $script:browser.Id
                $ownerIdentity = $script:window.GetRuntimeId() -join ','
                $bounds = $button.Current.BoundingRectangle
                $status = [string]$button.Current.ItemStatus
                $pointer = [ordered]@{ input='native_right_click';owner_hwnd=$Owner.ToInt64();pid=$browserPid;
                    owner_runtime_id=$ownerIdentity;row=$Name;row_runtime_id=$identity;bounds=$bounds;item_status=$status;sent=$null;
                    probes=[Collections.Generic.List[object]]::new() }
                if (!$identity -or !$ownerIdentity -or $bounds.IsEmpty -or $bounds.Width -lt 2 -or $bounds.Height -lt 2) {
                    throw 'The exact pointer context-menu source has no identity or usable physical bounds.'
                }
                $phase='pointer_layout'
                $layout=[ordered]@{initial_bounds=$bounds;bounds=$bounds;stable_since_ms=$null;stable_ms=[long]0;
                    minimum_stable_ms=160;timeout_seconds=2;samples=0;bounds_changes=0}
                $pointer.layout=$layout
                $layoutClock=[Diagnostics.Stopwatch]::StartNew()
                # Save warnings can move this row after it first becomes available.
                $readLayout = {
                    if($script:browser.HasExited -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                        [AvenPinnedInput]::GetForegroundWindow() -ne $Owner -or [AvenPinnedInput]::Owner($Owner) -ne $browserPid -or
                        [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $Owner -or ![AvenPinnedInput]::IsWindowEnabled($Owner)){
                        throw 'The exact context-menu owner lost foreground, availability or the default input desktop before layout settled.'
                    }
                    try{
                        if([IntPtr]$script:window.Current.NativeWindowHandle -ne $Owner -or
                            $script:window.Current.ProcessId -ne $browserPid -or
                            ($script:window.GetRuntimeId() -join ',') -cne $ownerIdentity){
                            throw 'The exact context-menu root changed before layout settled.'
                        }
                        $rows=@($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,$rowQuery) |
                            Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled })
                        if($rows.Count -ne 1 -or ($rows[0].GetRuntimeId() -join ',') -cne $identity -or
                            $rows[0].Current.Name -cne $Name -or [string]$rows[0].Current.ItemStatus -cne $status){
                            throw 'The exact context-menu row identity, name, availability or status changed before layout settled.'
                        }
                        $currentBounds=$rows[0].Current.BoundingRectangle
                    }catch [Windows.Automation.ElementNotAvailableException]{
                        throw 'The exact context-menu root or row retired before layout settled.'
                    }
                    if($currentBounds.IsEmpty -or $currentBounds.Width -lt 2 -or $currentBounds.Height -lt 2){
                        throw 'The exact context-menu row lost usable physical bounds before layout settled.'
                    }
                    $elapsed=$layoutClock.ElapsedMilliseconds
                    ++$layout.samples
                    if(!$currentBounds.Equals($layout.bounds)){
                        $layout.bounds=$currentBounds;$layout.stable_since_ms=$elapsed;++$layout.bounds_changes
                    }
                    if($null -eq $layout.stable_since_ms){$layout.stable_since_ms=$elapsed}
                    $layout.stable_ms=$elapsed-$layout.stable_since_ms
                    if($layout.stable_ms -lt $layout.minimum_stable_ms){return}
                    $bounds=$layout.bounds
                    foreach($fraction in @(0.5,0.25,0.4,0.6,0.75)) {
                        $point=[Windows.Point]::new([Math]::Floor($bounds.Left+$bounds.Width*$fraction),[Math]::Floor($bounds.Top+$bounds.Height/2))
                        $seen=& $readPoint $point
                        $pointer.probes.Add($seen)
                        if($script:browser.HasExited -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                            [AvenPinnedInput]::GetForegroundWindow() -ne $Owner -or [AvenPinnedInput]::Owner($Owner) -ne $browserPid -or
                            [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $Owner -or ![AvenPinnedInput]::IsWindowEnabled($Owner) -or
                            [IntPtr]$script:window.Current.NativeWindowHandle -ne $Owner -or
                            $script:window.Current.ProcessId -ne $browserPid -or
                            ($script:window.GetRuntimeId() -join ',') -cne $ownerIdentity) {
                            throw 'The exact context-menu root or owner changed during point admission.'
                        }
                        $freshRows=@($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,$rowQuery) |
                            Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled })
                        if($freshRows.Count -ne 1 -or ($freshRows[0].GetRuntimeId() -join ',') -cne $identity -or
                            $freshRows[0].Current.Name -cne $Name -or [string]$freshRows[0].Current.ItemStatus -cne $status) {
                            throw 'The exact context-menu row identity, name, availability or status changed during point admission.'
                        }
                        $freshBounds=$freshRows[0].Current.BoundingRectangle
                        if($freshBounds.IsEmpty -or $freshBounds.Width -lt 2 -or $freshBounds.Height -lt 2) {
                            throw 'The exact context-menu row lost usable bounds during point admission.'
                        }
                        if(($seen.reason -ceq 'source_row_changed' -and $seen.first_failed_clause -cne 'bounds') -or
                            $seen.reason -ceq 'UIA_element_retired') {
                            throw 'The exact context-menu row changed during point admission.'
                        }
                        if(!$freshBounds.Equals($bounds) -or
                            ($seen.reason -ceq 'source_row_changed' -and $seen.first_failed_clause -ceq 'bounds')) {
                            $layout.bounds=$freshBounds;$layout.stable_since_ms=$layoutClock.ElapsedMilliseconds
                            $layout.stable_ms=0;++$layout.bounds_changes
                            return
                        }
                        if($seen.eligible){$layout.chosen=$seen;return $true}
                    }
                    throw 'No interior point proved exact owned row and native SiteBridge ownership for the context menu.'
                }
                $readPoint = {
                    param([Windows.Point]$At)
                    $x=[int]$At.X;$y=[int]$At.Y
                    $hitWindow=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
                    $site=[AvenPinnedInput]::IslandHit($Owner,$browserPid,$x,$y)
                    $seen=[ordered]@{x=$x;y=$y;target_hwnd=$hitWindow.ToInt64();target_pid=[AvenPinnedInput]::Owner($hitWindow);
                        island_hwnd=$site.ToInt64();eligible=$false;reason='no_exact_owned_site';ancestry=[Collections.Generic.List[object]]::new()}
                    $pointer.last_probe=$seen
                    if ($site -eq [IntPtr]::Zero -or $seen.target_pid -ne $browserPid -or
                        ![AvenPinnedInput]::IsDefaultInputDesktop() -or [AvenPinnedInput]::GetForegroundWindow() -ne $Owner -or
                        [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $Owner -or ![AvenPinnedInput]::IsWindowEnabled($Owner) -or
                        [IntPtr]$script:window.Current.NativeWindowHandle -ne $Owner -or $script:window.Current.ProcessId -ne $browserPid -or
                        ($script:window.GetRuntimeId() -join ',') -cne $ownerIdentity) { return $seen }
                    try {
                        $rows=@($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,$rowQuery) |
                            Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled })
                        $rowGuard=[ordered]@{count=$rows.Count;count_matches=($rows.Count -eq 1);
                            runtime_id=$null;runtime_id_matches=$null;bounds=$null;bounds_match=$null;
                            point_in_latched_bounds=$null;status=$null;status_matches=$null}
                        $failed=if($rowGuard.count_matches){''}else{'count'}
                        if(!$failed){
                            $rowGuard.runtime_id=$rows[0].GetRuntimeId() -join ','
                            $rowGuard.runtime_id_matches=$rowGuard.runtime_id -ceq $identity
                            if(!$rowGuard.runtime_id_matches){$failed='runtime_id'}
                        }
                        if(!$failed){
                            $rowGuard.bounds=$rows[0].Current.BoundingRectangle
                            $rowGuard.bounds_match=$rowGuard.bounds.Equals($bounds)
                            if(!$rowGuard.bounds_match){$failed='bounds'}
                        }
                        if(!$failed){
                            $rowGuard.point_in_latched_bounds=$bounds.Contains($At)
                            if(!$rowGuard.point_in_latched_bounds){$failed='point'}
                        }
                        if(!$failed){
                            $rowGuard.status=[string]$rows[0].Current.ItemStatus
                            $rowGuard.status_matches=$rowGuard.status -ceq $status
                            if(!$rowGuard.status_matches){$failed='status'}
                        }
                        if($failed){
                            $seen.reason='source_row_changed';$seen.first_failed_clause=$failed;$seen.row_guard=$rowGuard
                            $seen.current_rows_timing='after_original_guard_refused';$seen.current_rows_truncated=$rows.Count -gt 4
                            try{
                                $seen.current_rows=@(for($index=0;$index -lt [Math]::Min(4,$rows.Count);++$index){
                                    $current=$rows[$index].Current
                                    [ordered]@{runtime_id=($rows[$index].GetRuntimeId() -join ',');bounds=$current.BoundingRectangle;
                                        status=$current.ItemStatus;enabled=$current.IsEnabled;offscreen=$current.IsOffscreen}
                                })
                            }catch{$seen.current_rows_error=$_.Exception.GetType().Name}
                            return $seen
                        }
                        $hit=[Windows.Automation.AutomationElement]::FromPoint($At)
                        $walker=[Windows.Automation.TreeWalker]::RawViewWalker
                        for ($depth=0;$depth -lt 8 -and $hit -and $hit.Current.ProcessId -eq $browserPid;++$depth) {
                            $control=$hit.Current;$id=$hit.GetRuntimeId() -join ','
                            $seen.ancestry.Add([ordered]@{name=$control.Name;runtime_id=$id;type=$control.ControlType.ProgrammaticName;
                                hwnd=$control.NativeWindowHandle;visible=!$control.IsOffscreen;enabled=$control.IsEnabled})
                            if ($id -ceq $identity) {
                                $seen.eligible=$control.Name -ceq $Name -and $control.ControlType -eq [Windows.Automation.ControlType]::Button -and
                                    !$control.IsOffscreen -and $control.IsEnabled -and $control.BoundingRectangle.Equals($bounds) -and
                                    $control.BoundingRectangle.Contains($At) -and [string]$control.ItemStatus -ceq $status
                                $seen.reason='exact_owned_row'
                                return $seen
                            }
                            $hit=$walker.GetParent($hit)
                        }
                        # Match the established Rename proof when UIA exposes only the native site and owner at a row point.
                        $chain=$seen.ancestry
                        if ($chain.Count -eq 2 -and $hitWindow -eq $site -and
                            $chain[0].type -ceq 'ControlType.Pane' -and !$chain[0].name -and $chain[0].visible -and $chain[0].enabled -and
                            $chain[0].hwnd -eq $site.ToInt64() -and $chain[1].type -ceq 'ControlType.Window' -and
                            $chain[1].hwnd -eq $Owner.ToInt64() -and $chain[1].runtime_id -ceq $ownerIdentity -and
                            $chain[1].visible -and $chain[1].enabled) {
                            $ancestors=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                            $seen.source_ancestors=[Collections.Generic.List[object]]::new()
                            $ancestor=$rows[0];$reachedRoot=$false
                            for($depth=0;$depth -lt 32;++$depth){
                                $ancestor=$walker.GetParent($ancestor)
                                if(!$ancestor){break}
                                $control=$ancestor.Current;$parentId=$ancestor.GetRuntimeId() -join ','
                                if($control.ProcessId -ne $browserPid -or !$parentId -or $parentId -ceq $identity -or
                                    !$ancestors.Add($parentId)){break}
                                $seen.source_ancestors.Add([ordered]@{runtime_id=$parentId;type=$control.ControlType.ProgrammaticName;hwnd=$control.NativeWindowHandle})
                                if($parentId -ceq $ownerIdentity){
                                    $reachedRoot=$control.NativeWindowHandle -eq $Owner.ToInt64() -and
                                        $control.ControlType -eq [Windows.Automation.ControlType]::Window
                                    break
                                }
                            }
                            if(!$reachedRoot){$seen.reason='source_ancestor_root_unproven';return $seen}
                            $controls=Property ([Windows.Automation.AutomationElement]::IsControlElementProperty) $true
                            $overlap=@($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,$controls) |
                                Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled -and
                                    $_.Current.BoundingRectangle.Contains($At) -and ($_.GetRuntimeId() -join ',') -cne $identity -and
                                    !$ancestors.Contains(($_.GetRuntimeId() -join ',')) -and
                                    ($_.Current.IsKeyboardFocusable -or $_.Current.ControlType.ProgrammaticName -in @(
                                        'ControlType.Button','ControlType.Hyperlink','ControlType.Edit','ControlType.MenuItem',
                                        'ControlType.CheckBox','ControlType.RadioButton','ControlType.ComboBox','ControlType.Slider',
                                        'ControlType.ListItem','ControlType.TabItem','ControlType.SplitButton','ControlType.Thumb')) })
                            $seen.eligible=$overlap.Count -eq 0
                            $seen.reason=if($seen.eligible){'exact_site_bridge_and_unique_owned_row_bounds'}else{'overlapping_control'}
                        }
                    } catch [Windows.Automation.ElementNotAvailableException] { $seen.reason='UIA_element_retired' }
                    $seen
                }
                $null=Wait-For "the same owned $Name stable bounds and actual point proof" $readLayout -TimeoutSeconds 2
                $bounds=$layout.bounds;$pointer.bounds=$bounds;$chosen=$layout.chosen
                $phase='pointer_row'
                $point=[Windows.Point]::new($chosen.x,$chosen.y);$island=[IntPtr]$chosen.island_hwnd
                $hitRow=[Func[bool]]{
                    $seen=& $readPoint $point
                    return $seen.eligible -and $seen.island_hwnd -eq $island.ToInt64()
                }
                $phase='pointer_presend'
                $pointer.sent=[AvenPinnedInput]::RightClickIsland($Owner,$browserPid,$island,$chosen.x,$chosen.y,$hitRow)
                $pointer.island_hwnd=$island.ToInt64();$pointer.x=$chosen.x;$pointer.y=$chosen.y
                $focus=$pointer
            } else {
                $button.SetFocus()
                $phase='focus_wait'
                $focus = Wait-For "owned WinUI focus on $Name" {
                    $observed = Read-TabFocus $Owner
                    if ($observed.surface -ceq 'chrome' -and $observed.runtime_id -ceq $identity) { $observed }
                }
                $phase='presend'
                if ($UseSpace) {
                    [AvenPinnedInput]::PressSpace($Owner, $script:browser.Id, [IntPtr]$focus.focus_hwnd)
                } else {
                    [AvenPinnedInput]::PressEnter($Owner, $script:browser.Id, [IntPtr]$focus.focus_hwnd)
                }
            }
        } catch {
            $failure=$_
            $sample=[ordered]@{name=$Name;phase=$phase;utc=[DateTime]::UtcNow.ToString('o');open_menu=[bool]$OpenMenu;use_space=[bool]$UseSpace;
                expected_owner=$Owner.ToInt64();expected_pid=$script:browser.Id;expected_focus=$(if($focus){$focus.focus_hwnd}else{0});expected_item=$identity}
            if($OpenMenu){$sample.pointer=$pointer}
            try {
                $front=[AvenPinnedInput]::GetForegroundWindow();$native=[AvenPinnedInput]::FocusedWindow($Owner)
                $sample.foreground=@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front)}
                $sample.native_focus=@{hwnd=$native.ToInt64();pid=[AvenPinnedInput]::Owner($native);class=[AvenPinnedInput]::ClassName($native)}
                foreach($entry in @(@{handle=$front;state=$sample.foreground},@{handle=$native;state=$sample.native_focus})){
                    $entry.state.parent=[AvenPinnedInput]::GetParent($entry.handle).ToInt64()
                    $entry.state.root=[AvenPinnedInput]::GetAncestor($entry.handle,2).ToInt64()
                    $entry.state.root_owner=[AvenPinnedInput]::GetAncestor($entry.handle,3).ToInt64()
                    $entry.state.owner_child=[AvenPinnedInput]::DirectChild($Owner,$entry.handle).ToInt64()
                    $entry.state.visible=[AvenPinnedInput]::IsWindowVisible($entry.handle)
                    $entry.state.enabled=[AvenPinnedInput]::IsWindowEnabled($entry.handle)
                }
                $sample.gui=[AvenPinnedInput]::ProbeGuiState($Owner)
                $sample.default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                if('AvenLastInputObservation' -as [type]){$sample.last_input_age_ms=[AvenLastInputObservation]::AgeMilliseconds()}
                $focused=[Windows.Automation.AutomationElement]::FocusedElement
                if($focused){
                    $state=$focused.Current
                    $sample.uia_focus=@{pid=$state.ProcessId;control_type=$state.ControlType.ProgrammaticName}
                    if($state.ProcessId -eq $script:browser.Id){
                        $sample.uia_focus.name=$state.Name;$sample.uia_focus.runtime_id=$focused.GetRuntimeId() -join ','
                        $sample.uia_focus.has_keyboard_focus=$state.HasKeyboardFocus;$sample.uia_focus.enabled=$state.IsEnabled;$sample.uia_focus.offscreen=$state.IsOffscreen
                    }
                }
            } catch {$sample.observation_error=$_.Exception.GetBaseException().GetType().Name}
            if(!$report.Contains('sidebar_input_refusals')){$report.sidebar_input_refusals=[Collections.Generic.List[object]]::new()}
            $report.sidebar_input_refusals.Add($sample)
            throw $failure
        }
        $focus
    }

    function Read-ActivationWindow([IntPtr]$Handle) {
        [ordered]@{ hwnd = $Handle.ToInt64(); pid = [AvenPinnedInput]::Owner($Handle)
            class = [AvenPinnedInput]::ClassName($Handle); visible = [AvenPinnedInput]::IsWindowVisible($Handle)
            enabled = [AvenPinnedInput]::IsWindowEnabled($Handle) }
    }

    function Verify-IslandFirstTab {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        $proof = [ordered]@{
            scenario = 'island_first'; status = 'beginning'; owner_hwnd = $owner.ToInt64()
            native_before_test_focus = Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
            steps = [Collections.Generic.List[object]]::new()
        }
        $report.tab_traversal = $proof
        Marker personal empty
        $page = Read-SidebarPage $owner 'Personal Draft field'
        $before = Fixture-State
        $documents = @($before.loads.personal)
        if ($documents.Count -ne 1 -or !$documents[0] -or
            ($before.requests -join '|') -cne '/personal' -or $page.value -cne '') {
            throw 'Island-first Tab requires one untouched Personal document and request.'
        }
        $proof.document = $documents[0]
        $proof.page_before = $page
        $proof.requests_before = @($before.requests)
        $menu = Wait-For 'the owned Aven Menu button' { Sidebar-Button 'Aven Menu' }
        $menuId = $menu.GetRuntimeId() -join ','
        if (!$menuId -or $script:browser.HasExited -or
            ![AvenPinnedInput]::IsDefaultInputDesktop() -or
            [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
            [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or
            ![AvenPinnedInput]::IsWindowEnabled($owner)) {
            throw 'Island-first Tab requires the exact visible, enabled foreground primary.'
        }
        $menu.SetFocus()
        $focus = Wait-For 'native Island focus on the known Aven Menu button' {
            $current = Read-TabFocus $owner
            if ($current -and $current.surface -ceq 'chrome' -and $current.name -ceq 'Aven Menu' -and
                $current.runtime_id -ceq $menuId) { $current }
        }
        $proof.steps.Add([ordered]@{ key = 'initial'; focus = $focus })
        $island = $focus.native_child_hwnd
        $stops = [Collections.Generic.HashSet[string]]::new()
        do {
            if ($focus.native_child_hwnd -ne $island -or $stops.Count -ge 24 -or !$stops.Add($focus.runtime_id)) {
                throw 'Island-first Tab looped or left the original WinUI control order.'
            }
            $lastChrome = $focus
            $focus = Advance-TabFocus -Owner $owner -Reverse $false -From $focus
        } while ($focus.surface -ceq 'chrome')
        $proof.last_chrome = $lastChrome
        $proof.page_focus = $focus
        if ($lastChrome.name -cne 'Switch Space. Current Space: Personal Draft' -or
            $focus.surface -cne 'page' -or $focus.native_child_hwnd -ne $page.viewport_hwnd -or
            $focus.focus_class -cne 'Chrome_RenderWidgetHostHWND' -or $focus.uia_pid -ne $browserPid -or
            $focus.name -cne 'Personal Draft field' -or $focus.control_type -cne 'ControlType.Edit' -or
            $focus.runtime_id -cne $page.runtime_id) {
            throw 'Island-first Tab did not reach the original Personal Edit through its native renderer child.'
        }
        $proof.page_after = Read-SidebarPage $owner 'Personal Draft field'
        $state = Fixture-State
        $proof.documents_after = @($state.loads.personal)
        $proof.requests_after = @($state.requests)
        if ($proof.page_after.runtime_id -cne $page.runtime_id -or
            $proof.page_after.viewport_hwnd -ne $page.viewport_hwnd -or $proof.page_after.value -cne '' -or
            ($state.loads.personal -join ',') -cne $proof.document -or
            ($state.requests -join '|') -cne '/personal' -or
            $state.events -ccontains "/event/retired/personal/$($proof.document)/") {
            throw 'Island-first Tab changed the draft, document or fixture requests.'
        }
        $report.processes = @(Process-Roles)
        Request-Close
        if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) {
            throw 'The Island-first browser did not quit cleanly.'
        }
        $proof.status = 'verified'
        $report.checks.Add('Native Tab from the Aven Menu reached the original Personal Edit and renderer without prior test-driven page focus.')
    }

    function Verify-PinnedPrivateSubmitFocus {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        $route = '/private-submit-focus'
        $editType = [Windows.Automation.ControlType]::Edit
        $proof = [ordered]@{ phase = 'opening_private'; tab_sent = $false; profile_retired = $false }
        $report.pinned_private_submit_focus = $proof
        Marker personal empty
        if (![AvenPinnedInput]::IsDefaultInputDesktop() -or
            [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
            [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or
            ![AvenPinnedInput]::IsWindowEnabled($owner)) {
            throw 'Private entry requires the exact visible, enabled foreground primary.'
        }
        function Read-PrivateEntryMenu([string]$Label) {
            $popups = @([AvenPinnedInput]::PageActionsPopupWindows($owner, $browserPid))
            $front = [AvenPinnedInput]::GetForegroundWindow()
            if ($front -ne $owner -and $popups -cnotcontains $front) { return }
            foreach ($surface in (@($owner) + $popups)) {
                $root = [Windows.Automation.AutomationElement]::FromHandle($surface)
                if (!$root -or $root.Current.ProcessId -ne $browserPid) { continue }
                $item = Find-Named -Root $root -Name $Label -Type ([Windows.Automation.ControlType]::MenuItem)
                $invoke = $null
                if ($item -and $item.Current.ProcessId -eq $browserPid -and $item.Current.Name -ceq $Label -and
                    $item.Current.IsEnabled -and !$item.Current.IsOffscreen -and
                    $item.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)) {
                    return [pscustomobject]@{ surface = $surface; id = ($item.GetRuntimeId() -join ','); invoke = $invoke }
                }
            }
        }
        $proof.entry = [ordered]@{ method = 'native_aven_menu'; click_returned = $false; invoked = $false }
        if (Read-PrivateEntryMenu 'New Tab') { throw 'Aven Menu was already open before the private-window check.' }
        $logo = Wait-For 'the owned visible Aven Menu button' { Sidebar-Button 'Aven Menu' }
        $id = $logo.GetRuntimeId() -join ','
        $bounds = $logo.Current.BoundingRectangle
        $frame = [AvenPinnedInput]::PrimaryFrame($owner, $browserPid)
        $dpi = [AvenPinnedInput]::GetDpiForWindow($owner)
        if (!$id -or !$logo.Current.IsEnabled -or !$dpi -or $frame.IsEmpty -or $bounds.IsEmpty -or
            $bounds.Width -lt 8 -or $bounds.Height -lt 8 -or $bounds.Left -lt $frame.Left -or
            $bounds.Right -ge ($frame.Left + $frame.Width / 3) -or $bounds.Top -lt $frame.Top -or
            $bounds.Bottom -gt ($frame.Top + [Math]::Ceiling(56 * $dpi / 96))) {
            throw 'The Aven Menu button has no verified left-title point.'
        }
        $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
        $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
        $site = [AvenPinnedInput]::IslandHit($owner, $browserPid, $x, $y)
        $current = Sidebar-Button 'Aven Menu'
        $proof.entry.logo = [ordered]@{ id = $id; x = $x; y = $y; site = Read-ActivationWindow $site }
        if ($site -eq [IntPtr]::Zero -or [AvenPinnedInput]::GetParent($site) -ne $owner -or
            !$current -or !$current.Current.IsEnabled -or ($current.GetRuntimeId() -join ',') -cne $id -or
            !$current.Current.BoundingRectangle.Equals($bounds) -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
            [AvenPinnedInput]::GetForegroundWindow() -ne $owner) {
            throw 'The exact Aven Menu Button or the foreground SiteBridge changed before click.'
        }
        [AvenPinnedInput]::ClickIsland($owner, $browserPid, $site, $x, $y)
        $proof.entry.click_returned = $true
        $item = Wait-For 'the owned Aven Menu New Private Window action' {
            if ((Read-PrivateEntryMenu 'New Tab') -and (Read-PrivateEntryMenu 'Close Window')) {
                Read-PrivateEntryMenu 'New Private Window'
            }
        }
        $current = Read-PrivateEntryMenu 'New Private Window'
        if (!$item.id -or !$current -or $current.id -cne $item.id -or $current.surface -ne $item.surface -or
            ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'The owned New Private Window action changed before invocation.'
        }
        $proof.entry.menu = [ordered]@{ runtime_id = $current.id; window = Read-ActivationWindow $current.surface }
        $current.invoke.Invoke()
        $proof.entry.invoked = $true

        $title = 'Aven ' + [char]0x2014 + ' Private Browsing'
        $proof.phase = 'private_window_created'
        $private = Wait-For 'the visible native Private Browsing window with the original primary owner' {
            $proof.entry.native_candidates = @(foreach ($candidate in [AvenPinnedInput]::PrivateWindowCandidates($browserPid)) {
                $row = Read-ActivationWindow $candidate
                $row.native_title = [AvenPinnedInput]::WindowTitle($candidate)
                $row.native_owner = [AvenPinnedInput]::ModalOwner($candidate).ToInt64()
                $row
            })
            $windows = @($proof.entry.native_candidates | Where-Object {
                $_.visible -and $_.native_title -ceq $title -and $_.native_owner -eq $owner.ToInt64()
            })
            if ($windows.Count -eq 1) { [IntPtr]$windows[0].hwnd }
        }
        $proof.phase = 'private_window_foreground'
        Wait-For 'the exact native Private Browsing window to own foreground and enable input' {
            $front = [AvenPinnedInput]::GetForegroundWindow()
            $proof.entry.foreground = Read-ActivationWindow $front
            [AvenPinnedInput]::Owner($private) -eq $browserPid -and
                [AvenPinnedInput]::ModalOwner($private) -eq $owner -and [AvenPinnedInput]::IsWindowVisible($private) -and
                [AvenPinnedInput]::IsWindowEnabled($private) -and $front -eq $private
        } | Out-Null
        $proof.private_hwnd = $private.ToInt64()
        $proof.phase = 'opening_command'
        $blank = Wait-For 'WinUI focus in the empty private window' {
            $current = Read-TabFocus $private -ObserveTransition
            if ($current -and $current.surface -ceq 'chrome') { $current }
        }
        if (@([AvenPinnedInput]::ChromiumChildren($private, $browserPid)).Count -or
            (Fixture-State).requests -ccontains $route -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'Private entry did not begin with the blank owned window and untouched route.'
        }
        [AvenPinnedInput]::PressControlL($private, $browserPid, [IntPtr]$blank.focus_hwnd)
        $query = Wait-For 'the exact focused private Command Bar Edit after Ctrl+L' {
            $current = Read-TabFocus $private -ObserveTransition
            if ($current -and $current.surface -ceq 'chrome' -and $current.uia_pid -eq $browserPid -and
                $current.control_type -ceq 'ControlType.Edit' -and $current.name -ceq 'Search or Enter URL') { $current }
        }
        $privateCommandEdit = [Windows.Automation.AutomationElement]::FocusedElement
        if (!$privateCommandEdit -or !$privateCommandEdit.Current.IsEnabled -or ($privateCommandEdit.GetRuntimeId() -join ',') -cne $query.runtime_id) {
            throw 'The owned private Command Bar changed before entering its URL.'
        }
        $url = $script:seed.origin + $route
        $privateCommandEdit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($url)
        $proof.command = Wait-For 'the same private Edit and its enabled Open URL result' {
            $current = Read-TabFocus $private
            if (!$current -or $current.runtime_id -cne $query.runtime_id -or $current.focus_hwnd -ne $query.focus_hwnd -or
                (Field-Value $privateCommandEdit) -cne $url) { return }
            $roots = @([Windows.Automation.AutomationElement]::FromHandle($private))
            $top = [Windows.Automation.AutomationElement]::RootElement
            $ownerProcess = Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) $browserPid
            foreach ($popup in $top.FindAll([Windows.Automation.TreeScope]::Children, $ownerProcess)) {
                $handle = [IntPtr]$popup.Current.NativeWindowHandle
                if ([AvenPinnedInput]::IsWindowVisible($handle) -and [AvenPinnedInput]::ModalOwner($handle) -eq $private -and
                    [AvenPinnedInput]::ClassName($handle) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge') { $roots += $popup }
            }
            foreach ($root in $roots) {
                $open = Find-Named -Root $root -Name 'Open URL' -Type ([Windows.Automation.ControlType]::Button)
                if ($open -and $open.Current.ProcessId -eq $browserPid -and
                    $open.Current.IsEnabled -and !$open.Current.IsOffscreen) { return $current }
            }
        }
        if ((Fixture-State).requests -ccontains $route -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'The private route or input desktop changed before Enter.'
        }
        $proof.phase = 'renderer_handoff'
        [AvenPinnedInput]::PressEnter($private, $browserPid, [IntPtr]$proof.command.focus_hwnd)

        $renderer = Wait-For 'automatic native focus on the committed private Chromium renderer' {
            $current = Read-TabFocus $private -ObserveTransition
            if ($current -and $current.surface -ceq 'page' -and $current.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                $current.native_child_class -ceq 'Chrome_WidgetWin_1' -and
                [AvenPinnedInput]::GetParent([IntPtr]$current.focus_hwnd) -eq [IntPtr]$current.native_child_hwnd -and
                [AvenPinnedInput]::IsWindowEnabled([IntPtr]$current.focus_hwnd) -and
                [AvenPinnedInput]::ModalOwner($private) -eq $owner) { $current }
        }
        $viewport = [IntPtr]$renderer.native_child_hwnd
        $pageRoot = [Windows.Automation.AutomationElement]::FromHandle($viewport)
        $original = Wait-For 'original visible private page Edit' {
            $field = Find-Named -Root $pageRoot -Name 'Private Submit field' -Type $editType
            if ($field -and $field.Current.ProcessId -eq $browserPid -and $field.Current.IsEnabled -and !$field.Current.IsOffscreen) { $field }
        }
        $state = Fixture-State
        $document = @($state.loads.'private-submit-focus')
        $before = @($state.requests | Where-Object { $_ -ceq $route })
        $fieldId = $original.GetRuntimeId() -join ','
        if ($document.Count -ne 1 -or $document[0] -cnotmatch '^[0-9a-f]{32}$' -or $before.Count -ne 1 -or !$fieldId -or
            (Field-Value $original) -cne '' -or $original.Current.HasKeyboardFocus -or
            @($state.events | Where-Object { $_ -cmatch '^/event/private-submit-(focus|pointer)/' }).Count -or
            ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'The automatic handoff lacks one untouched private document and Edit before page input.'
        }
        $proof.renderer_before_input = $renderer
        $proof.document = $document[0]
        $proof.field_id = $fieldId
        $proof.phase = 'first_tab'
        [AvenPinnedInput]::PressTab($private, $browserPid, [IntPtr]$renderer.focus_hwnd, $false)
        $proof.tab_sent = $true
        $proof.edit_after_tab = Wait-For 'one trusted Tab to the original private Edit and document' {
            $current = Read-TabFocus $private
            if (!$current -or $current.runtime_id -cne $fieldId -or $current.uia_pid -ne $browserPid -or
                $current.control_type -cne 'ControlType.Edit' -or $current.name -cne 'Private Submit field' -or
                $current.focus_hwnd -ne $renderer.focus_hwnd -or $current.native_child_hwnd -ne $renderer.native_child_hwnd) { return }
            $after = Fixture-State
            if (($after.loads.'private-submit-focus' -join ',') -ceq $proof.document -and
                @($after.requests | Where-Object { $_ -ceq $route }).Count -eq 1 -and
                @($after.events | Where-Object { $_ -ceq "/event/private-submit-focus/private-submit-focus/$($proof.document)/" }).Count -eq 1 -and
                $after.events -cnotcontains "/event/private-submit-pointer/private-submit-focus/$($proof.document)/" -and
                $after.events -cnotcontains "/event/retired/private-submit-focus/$($proof.document)/" -and
                (Field-Value $original) -ceq '') { $current }
        }

        $proof.phase = 'closing'
        $report.processes = @(Process-Roles)
        if ([AvenPinnedInput]::GetForegroundWindow() -ne $private -or [AvenPinnedInput]::Owner($private) -ne $browserPid -or
            [AvenPinnedInput]::ModalOwner($private) -ne $owner -or
            ![AvenPinnedInput]::PostMessage($private, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'The exact private window lost ownership before close.'
        }
        Wait-For 'private host and renderer retirement with the original regular foreground' {
            ![AvenPinnedInput]::IsWindow($private) -and ![AvenPinnedInput]::IsWindow($viewport) -and
                [AvenPinnedInput]::GetForegroundWindow() -eq $owner
        } | Out-Null
        Request-Close
        if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) {
            throw 'The regular browser did not quit cleanly after closing the private window.'
        }
        $proof.browser_exit = $script:browser.ExitCode
        $profileMention = '(?:^|[=\s"])' + [regex]::Escape($data) + '(?=$|[\\\s"])'
        Wait-For 'the disposable browser process tree to retire' {
            $active = @(Get-CimInstance Win32_Process -Filter "Name = 'chrome.exe'")
            if (@($active | Where-Object { $_.ExecutablePath -ieq $exe -and $_.CommandLine -match $profileMention }).Count) {
                return
            }
            foreach ($member in $report.processes) {
                if (@($active | Where-Object { $_.ProcessId -eq $member.pid -and $_.CreationDate -eq $member.created }).Count) {
                    return
                }
            }
            $true
        } -TimeoutSeconds 24 | Out-Null
        $proof.phase = 'verified'
        $report.checks.Add('Private Command Bar submit focused its committed renderer before page input, and one guarded Tab reached the original Edit with a trusted DOM focus event.')
    }

    function Wait-SidebarDisclosure([IntPtr]$Owner, $From, [string]$Status) {
        Wait-For "$($From.name) to remain focused when $Status" {
            $item = Sidebar-Button $From.name
            $focus = Read-TabFocus $Owner
            if ($item -and $item.Current.ItemStatus -ceq $Status -and $focus.surface -ceq 'chrome' -and
                $focus.focus_hwnd -eq $From.focus_hwnd -and $focus.runtime_id -ceq $From.runtime_id) { $focus }
        }
    }

    function Read-SidebarPage([IntPtr]$Owner, [string]$Name) {
        $field = UIA-Item $Name ([Windows.Automation.ControlType]::Edit)
        $bounds = $field.Current.BoundingRectangle
        if ($bounds.IsEmpty -or $bounds.Width -lt 4 -or $bounds.Height -lt 4) {
            throw "Missing visible page field bounds for $Name."
        }
        $viewport = [AvenPinnedInput]::PageHit($Owner, $script:browser.Id,
            [int]($bounds.Left + $bounds.Width / 2), [int]($bounds.Top + $bounds.Height / 2))
        if ($viewport -eq [IntPtr]::Zero) {
            if ($PinnedSidebarReorder -and $PinnedSidebarReorderMode -ceq 'PlacementDemo' -and $Name -ceq 'Work Draft field' -and !$report.Contains('sidebar_page_hit_failure')) {
                $hitFailure=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');failure_only=$true;non_atomic=$true}
                $report.sidebar_page_hit_failure=$hitFailure
                try {
                    $hitFailure.owner=$Owner.ToInt64();$hitFailure.expected_pid=$script:browser.Id
                    $hitFailure.owner_pid=[AvenPinnedInput]::Owner($Owner);$hitFailure.owner_enabled=[AvenPinnedInput]::IsWindowEnabled($Owner)
                    $hitFailure.bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height)
                    $hitFailure.point=@([int]($bounds.Left+$bounds.Width/2),[int]($bounds.Top+$bounds.Height/2))
                    $front=[AvenPinnedInput]::GetForegroundWindow();$hit=[AvenPinnedInput]::PhysicalHitWindow($hitFailure.point[0],$hitFailure.point[1])
                    $hitFailure.foreground=[ordered]@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front);root_owner=[AvenPinnedInput]::GetAncestor($front,3).ToInt64()}
                    $hitFailure.hit=[ordered]@{hwnd=$hit.ToInt64();pid=[AvenPinnedInput]::Owner($hit);class=[AvenPinnedInput]::ClassName($hit);parent=[AvenPinnedInput]::GetParent($hit).ToInt64();root=[AvenPinnedInput]::GetAncestor($hit,2).ToInt64()}
                    $hitFailure.gui=@([AvenPinnedInput]::ProbeGuiState($Owner))
                    $savedViewport=if($Expected -and $Expected.viewport_hwnd){[IntPtr]$Expected.viewport_hwnd}elseif($page -and $page.viewport_hwnd){[IntPtr]$page.viewport_hwnd}else{[IntPtr]::Zero}
                    if($savedViewport){$hitFailure.saved_viewport=[ordered]@{hwnd=$savedViewport.ToInt64();pid=[AvenPinnedInput]::Owner($savedViewport);parent=[AvenPinnedInput]::GetParent($savedViewport).ToInt64();visible=[AvenPinnedInput]::IsWindowVisible($savedViewport);enabled=[AvenPinnedInput]::IsWindowEnabled($savedViewport)}}
                    $hitFailure.cached_ghost=if($heldReorder -and $heldReorder.ghost_hwnd){@([long]$heldReorder.ghost_hwnd,[long]$heldReorder.ghost_generation)}elseif($sample -and $sample.ghost_hwnd){@([long]$sample.ghost_hwnd,[long]$sample.ghost_generation)}else{$null}
                } catch {
                    $type=$_.Exception.GetBaseException().GetType().FullName
                    $hitFailure.diagnostic_error_type=$type.Substring(0,[Math]::Min(128,$type.Length))
                }
            }
            throw "$Name is outside the owned Chromium viewport."
        }
        [pscustomobject]@{
            value = Field-Value $field
            runtime_id = $field.GetRuntimeId() -join ','
            viewport_hwnd = $viewport.ToInt64()
        }
    }

    function Wait-SidebarPageFocus([IntPtr]$Owner, [string]$Name) {
        Wait-For "Chromium keyboard focus on $Name" {
            $focus = Read-TabFocus $Owner
            if ($focus.surface -ceq 'page' -and $focus.name -ceq $Name) { $focus }
        }
    }

    function Assert-SidebarWorkPage([IntPtr]$Owner, $Expected, [string]$Token, [string[]]$Requests, $RetainedObservation = $null) {
        $observed = if ($null -ne $RetainedObservation) { $RetainedObservation }
            else { Read-SidebarPage $Owner 'Work Draft field' }
        $state = Fixture-State
        $navigation = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
        if ($observed.viewport_hwnd -ne $Expected.viewport_hwnd -or $observed.runtime_id -cne $Expected.runtime_id -or
            $observed.value -cne $Expected.value -or $state.loads.work[-1] -cne $Token -or
            $state.events -ccontains "/event/retired/work/$Token/" -or
            ($navigation -join ',') -cne ($Requests -join ',')) {
            throw 'Sidebar disclosure changed the Work document, draft, viewport, or navigation requests.'
        }
        $observed
    }

    function Read-OwnedKeyboardFocus([IntPtr]$Owner) {
        $pidOfBrowser = $script:browser.Id
        $foreground = [AvenPinnedInput]::GetForegroundWindow()
        $native = [AvenPinnedInput]::FocusedWindow($foreground)
        $uia = [Windows.Automation.AutomationElement]::FocusedElement
        if ([AvenPinnedInput]::Owner($foreground) -eq $pidOfBrowser -and
            [AvenPinnedInput]::GetAncestor($foreground, 3) -eq $Owner -and
            [AvenPinnedInput]::Owner($native) -eq $pidOfBrowser -and
            [AvenPinnedInput]::GetAncestor($native, 3) -eq $Owner -and
            $uia -and !$uia.Current.IsOffscreen -and $uia.Current.HasKeyboardFocus) {
            [pscustomobject]@{ foreground = $foreground.ToInt64(); focus = $native.ToInt64(); element = $uia }
        }
    }

    function Verify-PinnedPrimaryViewportPointer {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        $edit = [Windows.Automation.ControlType]::Edit
        $link = [Windows.Automation.ControlType]::Hyperlink
        $names = @('History First field', 'History Second field', 'History Third field')
        $paths = @('/history-0', '/history-1', '/history-2')
        $spaceId = $script:seed.spaces.personal.id
        $tabId = $script:seed.spaces.personal.selectedTabID
        $proof = [ordered]@{ phase = 'navigate'; owner_hwnd = $owner.ToInt64(); browser_pid = $browserPid }
        $report.pinned_primary_viewport_pointer = $proof

        function Wait-ViewportDocument([int]$Index) {
            $expectedRequests = $paths[0..$Index] -join '|'
            Wait-For "the single mounted document at $($paths[$Index])" {
                $state = Fixture-State
                $tokens = @($state.loads.("history-$Index"))
                if ($tokens.Count -ne 1 -or $tokens[0] -cnotmatch '^[a-f0-9]{32}$' -or
                    ($state.requests -join '|') -cne $expectedRequests -or
                    $state.events -cnotcontains "/event/history-shown/history-$Index/$($tokens[0])/") { return }
                $saved = Saved-Workspace
                $space = @($saved.spaces | Where-Object { $_.id -ceq $spaceId })
                if ($saved.selectedSpaceID -ceq $spaceId -and $space.Count -eq 1 -and
                    $space[0].selectedTabID -ceq $tabId -and @($space[0].tabs).Count -eq 1 -and
                    $space[0].tabs[0].id -ceq $tabId -and $space[0].tabs[0].url -ceq ($script:seed.origin + $paths[$Index])) {
                    [ordered]@{ document = $tokens[0]; page = Read-SidebarPage $owner $names[$Index]; requests = @($state.requests) }
                }
            }
        }

        function Click-ViewportItem($Item, [IntPtr]$Viewport) {
            $bounds = $Item.Current.BoundingRectangle
            if ($Item.Current.ProcessId -ne $browserPid -or !$Item.Current.IsEnabled -or
                $bounds.IsEmpty -or $bounds.Width -lt 4 -or $bounds.Height -lt 4 -or
                ![AvenPinnedInput]::ProbeInputIdle($owner, $browserPid)) { throw 'Unsafe primary viewport pointer target.' }
            $x = [int]($bounds.Left + $bounds.Width / 2)
            $y = [int]($bounds.Top + $bounds.Height / 2)
            if ([AvenPinnedInput]::PageHit($owner, $browserPid, $x, $y) -ne $Viewport) {
                throw 'The target is outside the exact mounted primary viewport.'
            }
            [AvenPinnedInput]::ClickPage($owner, $browserPid, $Viewport, $x, $y)
        }

        $first = Wait-ViewportDocument 0
        $viewport = [IntPtr]$first.page.viewport_hwnd
        foreach ($index in 1, 2) {
            Click-ViewportItem (UIA-Item "Open History $index" $link) $viewport
            $current = Wait-ViewportDocument $index
            if ($current.page.viewport_hwnd -ne $viewport.ToInt64()) { throw 'Navigation replaced the primary viewport.' }
        }
        $proof.before = $current
        $proof.phase = 'click'
        $field = UIA-Item $names[2] $edit
        $proof.native_before = Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        if (!$focused -or $focused.Current.ControlType -ne [Windows.Automation.ControlType]::Pane -or
            $focused.Current.ProcessId -ne $browserPid -or $focused.Current.NativeWindowHandle -ne $viewport.ToInt64() -or
            !$focused.Current.HasKeyboardFocus -or $proof.native_before.hwnd -ne $viewport.ToInt64() -or
            $proof.native_before.class -cne 'Chrome_WidgetWin_1' -or
            ($field.GetRuntimeId() -join ',') -cne $current.page.runtime_id -or
            $field.Current.HasKeyboardFocus -or $current.page.value -cne '' -or
            @([AvenPinnedInput]::VisibleRegularChildren($browserPid)).Count) {
            throw 'The click requires the bare foreground Chromium viewport and the untouched exact Edit.'
        }
        Click-ViewportItem $field $viewport
        $proof.click_sent = $true
        $token = $current.document
        $events = @('active', 'click', 'pointerdown', 'pointerup' | ForEach-Object {
            $detail = if ($_ -ceq 'active') { 'draft' } else { 'trusted-mouse' }
            "/event/history-entry-$_/history-2/$token/$detail"
        })
        $proof.after = Wait-For 'the trusted click and the original exact Chromium renderer and Edit' {
            $seen = Read-TabFocus $owner -ObserveTransition
            $state = Fixture-State
            $mouse = @($state.events | Where-Object { $_ -cmatch '^/event/history-entry-' } | Sort-Object)
            if ($seen.surface -ceq 'page' -and $seen.name -ceq $names[2] -and $seen.control_type -ceq 'ControlType.Edit' -and
                $seen.uia_pid -eq $browserPid -and $seen.runtime_id -ceq $current.page.runtime_id -and
                $seen.native_child_hwnd -eq $viewport.ToInt64() -and $seen.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                $field.Current.HasKeyboardFocus -and (Field-Value $field) -ceq '' -and
                ($state.loads.'history-2' -join '|') -ceq $token -and ($state.requests -join '|') -ceq ($paths -join '|') -and
                ($mouse -join '|') -ceq ($events -join '|')) {
                [ordered]@{ focus = $seen; document = $token; requests = @($state.requests); events = $mouse }
            }
        }
        $report.processes = @(Process-Roles)
        Request-Close
        if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) {
            throw 'The viewport pointer fixture did not quit cleanly.'
        }
        $proof.phase = 'verified'
        $report.checks.Add('The trusted click moved focus from the bare primary viewport to the same History Third Edit and renderer.')
    }

    function Verify-PinnedPageActions {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        $buttonType = [Windows.Automation.ControlType]::Button
        $textType = [Windows.Automation.ControlType]::Text
        $fieldName = 'Personal Draft field'
        $probeName = 'Page Actions pointer probe'
        $draft = 'page actions draft'
        $personal = $script:seed.spaces.personal
        $proof = [ordered]@{ phase = 'initial_page'; owner = $owner.ToInt64()
            tab_stops = [Collections.Generic.List[object]]::new(); zoom = [ordered]@{} }
        $report.pinned_page_actions = $proof

        function Read-ActionsOwner {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            if ($script:browser.HasExited -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                ![AvenPinnedInput]::IsWindowEnabled($owner) -or [AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                ![AvenPinnedInput]::IsWindowVisible($foreground) -or ![AvenPinnedInput]::IsWindowEnabled($foreground) -or
                ($foreground -ne $owner -and ([AvenPinnedInput]::GetAncestor($foreground, 3) -ne $owner -or
                    [AvenPinnedInput]::ClassName($foreground) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge'))) {
                $proof.rejected_foreground = Read-ActivationWindow $foreground
                throw 'Page Actions lost the exact enabled foreground browser owner.'
            }
            $foreground
        }

        function Find-ActionsControl([string]$Name, $Type) {
            $null = Read-ActionsOwner
            $roots = @($script:window)
            foreach ($popup in [AvenPinnedInput]::PageActionsPopupWindows($owner, $browserPid)) {
                $roots += [Windows.Automation.AutomationElement]::FromHandle($popup)
            }
            foreach ($root in $roots) {
                if (!$root -or $root.Current.ProcessId -ne $browserPid) { continue }
                $item = Find-Named -Root $root -Name $Name -Type $Type
                if ($item -and $item.Current.ProcessId -eq $browserPid -and !$item.Current.IsOffscreen) { return $item }
            }
        }

        function Read-ZoomViewport {
            $prefix = "/event/page-actions-viewport/personal/$document/"
            $size = (Fixture-State).events | Where-Object { $_.StartsWith($prefix, [StringComparison]::Ordinal) } |
                Select-Object -Last 1
            if ($size -and $size.Substring($prefix.Length) -cmatch '^(\d+)\|([0-9.]+)$') {
                [ordered]@{ width = [int]$Matches[1]
                    scale = [double]::Parse($Matches[2], [Globalization.CultureInfo]::InvariantCulture) }
            }
        }

        function Verify-InitialPrimaryPointer {
            $entry = [ordered]@{ phase = 'initial_frame' }
            $proof.initial_primary_pointer = $entry
            $field = UIA-Item $fieldName ([Windows.Automation.ControlType]::Edit)
            $page = Read-SidebarPage $owner $fieldName
            $state = Fixture-State
            $tokens = @($state.loads.personal)
            $bounds = $field.Current.BoundingRectangle
            $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
            $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
            $hit = [AvenPinnedInput]::PhysicalHitWindow($x, $y)
            $entry.before = $page
            $entry.native_before = Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
            $entry.hit = [ordered]@{ x = $x; y = $y; window = Read-ActivationWindow $hit }
            if ($tokens.Count -ne 1 -or $tokens[0] -cnotmatch '^[a-f0-9]{32}$' -or $page.value -cne '' -or
                (@($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join '|') -cne '/personal' -or
                $field.Current.ProcessId -ne $browserPid -or !$field.Current.IsEnabled -or
                ($field.GetRuntimeId() -join ',') -cne $page.runtime_id -or
                $bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8 -or
                [AvenPinnedInput]::PageHit($owner, $browserPid, $x, $y).ToInt64() -ne $page.viewport_hwnd -or
                $entry.hit.window.pid -ne $browserPid -or $entry.hit.window.class -cne 'Chrome_RenderWidgetHostHWND' -or
                @([AvenPinnedInput]::VisibleRegularChildren($browserPid)).Count -or
                ![AvenPinnedInput]::ProbeInputIdle($owner, $browserPid) -or [AvenPinnedInput]::FocusedWindow($owner) -ne $owner) {
                throw 'The initial physical click requires exact primary frame focus and the untouched owned Personal renderer.'
            }
            $token = $tokens[0]
            $entry.document = $token
            $readFocus = {
                $focus = Read-TabFocus $owner -ObserveTransition
                if ($focus.surface -ceq 'page' -and $focus.uia_pid -eq $browserPid -and
                    $focus.native_child_hwnd -eq $page.viewport_hwnd -and $focus.focus_hwnd -eq $hit.ToInt64() -and
                    $focus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and $focus.runtime_id -ceq $page.runtime_id -and
                    $focus.control_type -ceq 'ControlType.Edit' -and $focus.name -ceq $fieldName) { $focus }
            }
            $entry.phase = 'physical_click'
            [AvenPinnedInput]::ClickPage($owner, $browserPid, [IntPtr]$page.viewport_hwnd, $x, $y)
            $entry.click_sent = $true
            $entry.focus = Wait-For 'the original renderer and global Edit after the first page click' $readFocus
            $mouse = @('click', 'pointerdown', 'pointerup' | ForEach-Object { "/event/primary-entry-$_/personal/$token/trusted-mouse" })
            $entry.mouse = @(Wait-For 'the first Edit receives its trusted pointer sequence' {
                $events = @((Fixture-State).events | Where-Object { $_ -cmatch '^/event/primary-entry-(click|pointerdown|pointerup)/' })
                if ($events.Count -ge 3) { $events }
            })
            if ((($entry.mouse | Sort-Object) -join '|') -cne ($mouse -join '|') -or (Field-Value $field) -cne $page.value) {
                throw 'The exact first click did not preserve the draft and deliver one trusted pointer sequence.'
            }
            $expectedKeys = [Collections.Generic.List[string]]::new()
            foreach ($key in 'z', 'Backspace') {
                $entry.phase = $key
                $focus = & $readFocus
                if (!$focus -or ![AvenPinnedInput]::ProbeInputIdle($owner, $browserPid)) {
                    throw 'The original focused Edit changed before initial typing.'
                }
                $value = if ($key -ceq 'z') {
                    [AvenPinnedInput]::PressLowercase($owner, $browserPid, [IntPtr]$focus.focus_hwnd, 'z')
                    'z'
                } else {
                    [AvenPinnedInput]::PressBackspace($owner, $browserPid, [IntPtr]$focus.focus_hwnd)
                    $page.value
                }
                $expectedKeys.Add("/event/primary-entry-key/personal/$token/$key")
                $entry[$key] = Wait-For "trusted $key and exact draft in the original focused Edit" {
                    $observed = & $readFocus
                    $state = Fixture-State
                    $keys = @($state.events | Where-Object { $_.StartsWith('/event/primary-entry-key/', [StringComparison]::Ordinal) })
                    if ($observed -and ($keys -join '|') -ceq ($expectedKeys -join '|') -and (Field-Value $field) -ceq $value) {
                        [ordered]@{ focus = $observed; value = (Field-Value $field); events = $keys }
                    }
                }
            }
            $after = Fixture-State
            $entry.requests = @($after.requests | Where-Object { $_ -cne '/favicon.ico' })
            $entry.after = Read-SidebarPage $owner $fieldName
            if (($after.loads.personal -join ',') -cne $token -or $entry.requests.Count -ne 1 -or
                $entry.requests[0] -cne '/personal' -or $after.events -ccontains "/event/retired/personal/$token/" -or
                $entry.after.viewport_hwnd -ne $page.viewport_hwnd -or $entry.after.runtime_id -cne $page.runtime_id -or
                $entry.after.value -cne $page.value) { throw 'The initial pointer and typing changed the original page or draft.' }
            $entry.phase = 'verified'
            $report.checks.Add('The first physical click focused the original renderer and Edit. Trusted z and Backspace preserved the original draft and document.')
        }

        function Read-PagePointer {
            @((Fixture-State).events | Where-Object { $_ -cmatch "^/event/page-actions-(pointerdown|pointerup|click)/personal/$document/" })
        }

        function Test-DevToolsDocument($State, [string]$Token, [bool]$InspectorObserved) {
            $metadata = @($State.request_metadata)
            $requests = @($State.requests)
            $served = @($State.loads.personal)
            $storage = @($State.events | Where-Object { $_.StartsWith('/event/storage/personal/', [StringComparison]::Ordinal) })
            $retired = @($State.events | Where-Object { $_.StartsWith('/event/retired/personal/', [StringComparison]::Ordinal) })
            if (!$Token -or !$metadata.Count -or $metadata.Count -ne $requests.Count -or
                ($metadata.path -join '|') -cne ($requests -join '|') -or !$served.Count -or $served[0] -cne $Token -or
                ($storage -join '|') -cne ("/event/storage/personal/$Token/empty|empty|/event/storage/personal/$Token/Personal|Personal") -or
                $retired.Count) { return $false }

            $navigations = 0
            $personalGets = 0
            foreach ($row in $metadata) {
                if ($row.method -cne 'GET' -or !$row.PSObject.Properties['sec_fetch_user']) { return $false }
                if ($row.path -ceq '/personal') { ++$personalGets }
                if ($row.path -ceq '/personal' -and $row.sec_fetch_dest -ceq 'document' -and
                    $row.sec_fetch_mode -ceq 'navigate' -and $row.sec_fetch_site -ceq 'none' -and $row.sec_fetch_user -ceq '?1') {
                    if ($navigations -or $personalGets -ne 1) { return $false }
                    ++$navigations
                    continue
                }
                if (!$InspectorObserved -or !$navigations -or $row.sec_fetch_dest -cne 'empty' -or
                    $row.sec_fetch_site -cne 'same-origin' -or $null -ne $row.sec_fetch_user) { return $false }
                if (($row.path -cne '/personal' -or $row.sec_fetch_mode -cne 'same-origin') -and
                    ($row.path -cne '/.well-known/appspecific/com.chrome.devtools.json' -or $row.sec_fetch_mode -cne 'no-cors')) {
                    return $false
                }
            }
            return $navigations -eq 1 -and $served.Count -eq $personalGets -and
                @($served | Select-Object -Unique).Count -eq $served.Count
        }

        function Assert-ActionsPage([string]$Expected) {
            $state = Fixture-State
            $saved = Saved-Workspace
            $space = $saved.spaces | Where-Object { $_.id -ceq $personal.id }
            $field = UIA-Item $fieldName ([Windows.Automation.ControlType]::Edit)
            $foreground = Read-ActionsOwner
            $sameDocument = if ($PinnedDevTools) {
                Test-DevToolsDocument -State $state -Token $document -InspectorObserved ([bool]$report.pinned_devtools.f12.hwnd)
            } else {
                ($state.loads.personal -join ',') -ceq $document -and
                    (@($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join '|') -ceq '/personal'
            }
            if (!$sameDocument -or $state.events -ccontains "/event/retired/personal/$document/" -or
                $state.events -cnotcontains "/event/storage/personal/$document/Personal|Personal" -or
                $saved.selectedSpaceID -cne $personal.id -or $space.profileID -cne $personal.profileID -or
                $space.selectedTabID -cne $personal.tabs[0].id -or
                $field.Current.IsOffscreen -or ($field.GetRuntimeId() -join ',') -cne $original.runtime_id -or
                (Field-Value $field) -cne $Expected -or
                [AvenPinnedInput]::DirectChild($owner, $viewport) -ne $viewport -or
                [AvenPinnedInput]::Owner($viewport) -ne $browserPid) {
                $proof.failed_page = [ordered]@{ requests = @($state.requests); documents = @($state.loads.personal)
                    field_runtime_id = $field.GetRuntimeId() -join ','; draft = (Field-Value $field)
                    foreground = $foreground.ToInt64(); selected_space = $saved.selectedSpaceID }
                if ($PinnedDevTools) {
                    $proof.failed_page.request_metadata = @($state.request_metadata)
                    $proof.failed_page.personal_events = @($state.events | Where-Object {
                        $_ -cmatch '^/event/(storage|retired)/personal/'
                    })
                    throw 'DevTools changed the original Chromium document, draft, viewport, profile or requests.'
                }
                throw 'Page Actions changed the original Chromium document, draft, viewport, profile or requests.'
            }
        }

        function Read-ActionsElement($Element) {
            if (!$Element) { return }
            $current = $Element.Current
            $identity = [ordered]@{ pid = $current.ProcessId }
            if ($current.ProcessId -eq $browserPid) {
                $identity.name = $current.Name
                $identity.type = $current.ControlType.ProgrammaticName
                $identity.runtime_id = $Element.GetRuntimeId() -join ','
                $identity.hwnd = $current.NativeWindowHandle
                $identity.has_keyboard_focus = $current.HasKeyboardFocus
                $identity.offscreen = $current.IsOffscreen
                $identity.enabled = $current.IsEnabled
            }
            $identity
        }

        function Read-ActionsEscapeObservation {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $primaryFocus = [AvenPinnedInput]::FocusedWindow($owner)
            $sample = [ordered]@{
                utc = [DateTime]::UtcNow.ToString('o')
                primary = Read-ActivationWindow $owner
                primary_frame = [AvenPinnedInput]::PrimaryFrame($owner, $browserPid)
                foreground = Read-ActivationWindow $foreground
                foreground_same_browser = [AvenPinnedInput]::Owner($foreground) -eq $browserPid
                primary_focus = Read-ActivationWindow $primaryFocus
                direct_primary_focus_child = Read-ActivationWindow ([AvenPinnedInput]::DirectChild($owner, $primaryFocus))
                viewport = Read-ActivationWindow $viewport
                expected_field_runtime_id = $original.runtime_id
                expected_draft = $draft
                expected_document = $document
                last_page_tab_stop = $proof.tab_stops | Where-Object { $_.focus.surface -ceq 'page' } | Select-Object -Last 1
            }
            if ($sample.foreground_same_browser) {
                $sample.foreground_root_owner = [AvenPinnedInput]::GetAncestor($foreground, 3).ToInt64()
                $sample.foreground_native_focus = Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($foreground))
            }
            try {
                $sample.global_automation_focus = Read-ActionsElement ([Windows.Automation.AutomationElement]::FocusedElement)
            } catch { $sample.automation_error = $_.Exception.Message }
            try {
                $popupHandles = @([AvenPinnedInput]::PageActionsPopupWindows($owner, $browserPid))
                $sample.popup_windows = @(foreach ($popupHandle in $popupHandles) { Read-ActivationWindow $popupHandle })
                $sample.zoom_in = @(foreach ($rootHandle in @($owner) + $popupHandles) {
                    if ([AvenPinnedInput]::Owner($rootHandle) -ne $browserPid) { continue }
                    $root = [Windows.Automation.AutomationElement]::FromHandle($rootHandle)
                    $zoom = Find-Named -Root $root -Name 'Zoom In' -Type $buttonType
                    if ($zoom -and $zoom.Current.ProcessId -eq $browserPid) {
                        [ordered]@{ root_hwnd = $rootHandle.ToInt64(); control = Read-ActionsElement $zoom }
                    }
                })
            } catch { $sample.popup_error = $_.Exception.Message }
            try {
                if ([AvenPinnedInput]::Owner($viewport) -eq $browserPid -and
                    [AvenPinnedInput]::DirectChild($owner, $viewport) -eq $viewport) {
                    $root = [Windows.Automation.AutomationElement]::FromHandle($viewport)
                    $element = Find-Named -Root $root -Name $fieldName -Type ([Windows.Automation.ControlType]::Edit)
                    if ($element -and $element.Current.ProcessId -eq $browserPid) {
                        $sample.expected_field = Read-ActionsElement $element
                        $sample.draft = Field-Value $element
                    }
                }
            } catch { $sample.field_error = $_.Exception.Message }
            try {
                $state = Fixture-State
                $sample.requests = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
                $sample.documents = @($state.loads.personal)
                $sample.retired_original = $state.events -ccontains "/event/retired/personal/$document/"
                $sample.trusted_x_events = @($state.events | Where-Object { $_ -ceq "/event/page-actions-key/personal/$document/x" })
            } catch { $sample.fixture_error = $_.Exception.Message }
            $sample
        }

        function Read-ActionsTyping {
            $state = Fixture-State
            $focus = Read-TabFocus $owner -ObserveTransition
            $element = [Windows.Automation.AutomationElement]::FocusedElement
            $identity = Read-ActionsElement $element
            $sample = [ordered]@{ focus = $focus; automation = $identity
                trusted_x_events = @($state.events | Where-Object { $_ -ceq "/event/page-actions-key/personal/$document/x" }) }
            if ($focus.surface -ceq 'page' -and $focus.owner_hwnd -eq $owner.ToInt64() -and
                $focus.native_child_hwnd -eq $viewport.ToInt64() -and $focus.focus_hwnd -eq $first.focus_hwnd -and
                $focus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and $focus.runtime_id -ceq $original.runtime_id -and
                $identity.pid -eq $browserPid -and $identity.type -ceq 'ControlType.Edit' -and
                $identity.has_keyboard_focus -and !$identity.offscreen -and $identity.runtime_id -ceq $original.runtime_id) {
                $sample.value = Field-Value $element
            }
            $sample
        }

        function Assert-ReturnedActionsField {
            Wait-For 'Page Actions closes and restores the original Chromium Edit' {
                if (Find-ActionsControl 'Zoom In' $buttonType) { return }
                $focus = Read-TabFocus $owner -ObserveTransition
                if ($focus.surface -ceq 'page' -and $focus.native_child_hwnd -eq $viewport.ToInt64() -and
                    $focus.focus_hwnd -eq $first.focus_hwnd -and $focus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                    $focus.name -ceq $fieldName -and $focus.runtime_id -ceq $original.runtime_id) { $focus }
            }
        }

        function Advance-ActionsTabOut($From) {
            $proof.tab_out = [ordered]@{ from = $From; input_sent = $false }
            try {
                $link = UIA-Item 'Follow profile redirect' ([Windows.Automation.ControlType]::Hyperlink)
                $current = Read-TabFocus $owner
                if ((Read-ActionsOwner) -ne $owner -or
                    $link.Current.ProcessId -ne $browserPid -or !$link.Current.IsEnabled -or
                    ($link.GetRuntimeId() -join ',') -cne $From.runtime_id -or
                    $current.runtime_id -cne $From.runtime_id -or $current.surface -cne 'page' -or
                    $current.native_child_hwnd -ne $viewport.ToInt64() -or
                    $current.focus_hwnd -ne $first.focus_hwnd -or $current.focus_class -cne 'Chrome_RenderWidgetHostHWND') {
                    throw 'Tab-out requires the exact last link in the original focused renderer.'
                }
                [AvenPinnedInput]::PressTab($owner, $browserPid, [IntPtr]$current.focus_hwnd, $false)
                $proof.tab_out.input_sent = $true
                $next = Wait-For 'one Tab from the last page link to move keyboard focus into WinUI' {
                    $observed = Read-TabFocus $owner
                    if (!$observed) { return }
                    $proof.tab_out.last_focus = $observed
                    if ($observed.surface -ceq 'chrome') { return $observed }
                    if ($observed.surface -ceq 'page' -and $observed.native_child_hwnd -eq $viewport.ToInt64() -and
                        $observed.focus_hwnd -eq $first.focus_hwnd -and
                        $observed.control_type -ceq 'ControlType.Document' -and
                        $observed.runtime_id -ceq $proof.original_document_ax.runtime_id -and !$proof.tab_out.intermediate_document) {
                        $proof.tab_out.intermediate_document = $observed
                    }
                }
                $proof.tab_out.arrived = $next
                $proof.tab_stops.Add([ordered]@{ key = 'Tab'; focus = $next })
                $next
            } catch {
                $tabFailure = $_
                try { $proof.tab_out.on_failure = Read-ActionsEscapeObservation }
                catch { $proof.tab_out.on_failure_error = $_.Exception.Message }
                throw $tabFailure
            }
        }

        function Open-ActionsByKeyboard($From) {
            $origin = $From
            $visited = [Collections.Generic.HashSet[string]]::new()
            while ($origin.name -cne 'Page Actions' -or $origin.surface -cne 'chrome') {
                if (!$visited.Add($origin.runtime_id) -or $visited.Count -ge 24) {
                    throw 'Native Tab did not reach the Page Actions anchor.'
                }
                if ($origin.surface -ceq 'page' -and $origin.control_type -ceq 'ControlType.Hyperlink' -and
                    $origin.name -ceq 'Follow profile redirect') {
                    if ($proof.tab_out) { throw 'The original Page Actions opening did not stay in WinUI after Tab-out.' }
                    $origin = Advance-ActionsTabOut $origin
                } else {
                    $origin = Advance-TabFocus -Owner $owner -Reverse $false -From $origin -Steps $proof.tab_stops
                }
            }
            $anchor = Find-ActionsControl 'Page Actions' $buttonType
            if (!$anchor -or !$anchor.Current.IsEnabled -or ($anchor.GetRuntimeId() -join ',') -cne $origin.runtime_id -or
                (Read-ActionsOwner) -ne $owner) { throw 'The exact Page Actions anchor lost keyboard eligibility.' }
            [AvenPinnedInput]::PressSpace($owner, $browserPid, [IntPtr]$origin.focus_hwnd)
            Wait-ActionsOpenFocus
        }

        function Wait-ActionsOpenFocus {
            Wait-For 'native focus on the owned Zoom In control' {
                $foreground = Read-ActionsOwner
                $focus = Read-OwnedKeyboardFocus $owner
                if ($focus -and $focus.foreground -eq $foreground.ToInt64() -and
                    $focus.element.Current.ProcessId -eq $browserPid -and $focus.element.Current.IsEnabled -and
                    $focus.element.Current.ControlType -eq $buttonType -and $focus.element.Current.Name -ceq 'Zoom In') {
                    [ordered]@{ foreground = $focus.foreground; native_focus = $focus.focus
                        runtime_id = $focus.element.GetRuntimeId() -join ',' }
                }
            }
        }

        function Open-ActionsByPointer($Attempt) {
            $sourceFocus = Assert-ReturnedActionsField
            $anchor = Find-ActionsControl 'Page Actions' $buttonType
            $keyboardAnchor = $proof.tab_stops[-1].focus
            if (!$anchor -or $keyboardAnchor.name -cne 'Page Actions' -or
                ($anchor.GetRuntimeId() -join ',') -cne $keyboardAnchor.runtime_id -or !$anchor.Current.IsEnabled) {
                throw 'The original owned Page Actions anchor is unavailable for a pointer click.'
            }
            $bounds = $anchor.Current.BoundingRectangle
            $at = [Windows.Point]::new([Math]::Floor($bounds.Left + $bounds.Width / 2),
                [Math]::Floor($bounds.Top + $bounds.Height / 2))
            $site = [IntPtr]$keyboardAnchor.native_child_hwnd
            $hit = [Windows.Automation.AutomationElement]::FromPoint($at)
            $Attempt.anchor = [ordered]@{ runtime_id = $keyboardAnchor.runtime_id; bounds = $bounds; point = $at
                site_hwnd = $site.ToInt64(); source_focus = $sourceFocus; ax_hit = Read-ActionsElement $hit }
            if ($bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8 -or !$hit -or
                $hit.Current.ProcessId -ne $browserPid -or !$hit.Current.IsEnabled -or $hit.Current.IsOffscreen -or
                [AvenPinnedInput]::IslandHit($owner, $browserPid, [int]$at.X, [int]$at.Y) -ne $site) {
                throw 'The original Page Actions anchor has no verified native WinUI point.'
            }
            if (($hit.GetRuntimeId() -join ',') -cne $keyboardAnchor.runtime_id) {
                # Raw UIA can report only the exact native SiteBridge at a WinUI point.
                $hitData = $hit.Current
                $parent = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($hit)
                $windowId = $script:window.GetRuntimeId() -join ','
                if ($hitData.ControlType -ne [Windows.Automation.ControlType]::Pane -or $hitData.Name -or
                    $hitData.NativeWindowHandle -ne $site.ToInt64() -or !$parent -or
                    $parent.Current.NativeWindowHandle -ne $owner.ToInt64() -or
                    ($parent.GetRuntimeId() -join ',') -cne $windowId) {
                    throw 'A different logical control occupies the owned WinUI click point.'
                }
                $buttons = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $buttonType)) |
                    Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and
                        $_.Current.IsEnabled -and $_.Current.BoundingRectangle.Contains($at) })
                if ($buttons.Count -ne 1 -or ($buttons[0].GetRuntimeId() -join ',') -cne $keyboardAnchor.runtime_id) {
                    throw 'The Page Actions anchor is not the unique owned button at its physical point.'
                }
                $Attempt.anchor.hit = 'owned_site_bridge_and_unique_button'
            } else { $Attempt.anchor.hit = 'exact_logical_anchor' }
            $current = Find-ActionsControl 'Page Actions' $buttonType
            $liveFocus = Read-TabFocus $owner -ObserveTransition
            if (!$current -or !$current.Current.IsEnabled -or
                ($current.GetRuntimeId() -join ',') -cne $keyboardAnchor.runtime_id -or
                !$current.Current.BoundingRectangle.Equals($bounds) -or
                $liveFocus.runtime_id -cne $sourceFocus.runtime_id -or $liveFocus.focus_hwnd -ne $sourceFocus.focus_hwnd) {
                throw 'The original anchor or renderer Edit focus changed before the click.'
            }
            [AvenPinnedInput]::ClickIsland($owner, $browserPid, $site, [int]$at.X, [int]$at.Y)
            $Attempt.anchor.input_sent = $true
            $Attempt.open_focus = Wait-ActionsOpenFocus
        }

        function Send-ActionsEscape {
            $foreground = Read-ActionsOwner
            $focus = Read-OwnedKeyboardFocus $owner
            if (!$focus -or $focus.foreground -ne $foreground.ToInt64() -or
                $focus.element.Current.ProcessId -ne $browserPid -or $focus.element.Current.ControlType -ne $buttonType -or
                $focus.element.Current.Name -cnotmatch '^(Zoom In|Zoom Out|Reset Zoom, \d+%)$') {
                throw 'Escape requires the exact owned Page Actions control focus.'
            }
            [AvenPinnedInput]::PressEscape($foreground, $browserPid, [IntPtr]$focus.focus)
        }

        function Invoke-OwnedZoom([string]$Name) {
            $zoom = Wait-For "the owned native $Name button" {
                $item = Find-ActionsControl $Name $buttonType
                if ($item -and $item.Current.IsEnabled) { $item }
            }
            $identity = $zoom.GetRuntimeId() -join ','
            $item = Find-ActionsControl $Name $buttonType
            if (!$identity -or !$item -or ($item.GetRuntimeId() -join ',') -cne $identity -or !$item.Current.IsEnabled) {
                throw 'The owned zoom control changed before its action.'
            }
            $null = Read-ActionsOwner
            $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        }

        function Verify-PinnedDevTools {
            $uri = [Uri]$personal.tabs[0].url
            if ($uri.Scheme -cne 'http' -or !$uri.IsLoopback -or $uri.AbsolutePath -cne '/personal' -or $uri.Query -or $uri.Fragment) {
                throw 'The DevTools witness requires the exact loopback Personal document.'
            }
            $title = 'DevTools - ' + $uri.Authority + $uri.AbsolutePath
            $proof = [ordered]@{ phase = 'initial'; owner = $owner.ToInt64(); title = $title
                document = $document; viewport_hwnd = $viewport.ToInt64(); field_runtime_id = $original.runtime_id
                profile_id = $personal.profileID; mode = $PinnedDevToolsMode
                tab_stops = [Collections.Generic.List[object]]::new() }
            $proof.original_document_ax = $report.pinned_page_actions.original_document_ax
            $report.pinned_devtools = $proof
            $null = Browser-Identity

            function Read-DevToolsFixtureNetwork {
                $state = Fixture-State
                [ordered]@{ requests = @($state.requests); request_metadata = @($state.request_metadata)
                    personal_served_tokens = @($state.loads.personal)
                    personal_storage = @($state.events | Where-Object { $_.StartsWith('/event/storage/personal/') })
                    personal_retired = @($state.events | Where-Object { $_.StartsWith('/event/retired/personal/') }) }
            }

            function Read-ExactInspector {
                $windows = @([AvenPinnedInput]::ExactDevToolsWindows($owner, $browserPid, $title))
                if ($windows.Count -gt 1) { throw 'The same inspected document has duplicate Chromium inspector windows.' }
                if ($windows.Count -ne 1) { return }
                $tools = $windows[0]
                $root = [Windows.Automation.AutomationElement]::FromHandle($tools)
                if (!$root -or $root.Current.ProcessId -ne $browserPid -or $root.Current.NativeWindowHandle -ne $tools.ToInt64()) { return }
                foreach ($name in @('Elements', 'Console')) {
                    $section = $root.FindFirst([Windows.Automation.TreeScope]::Descendants,
                        (Property ([Windows.Automation.AutomationElement]::NameProperty) $name))
                    if ($section -and $section.Current.ProcessId -eq $browserPid -and !$section.Current.IsOffscreen) {
                        [ordered]@{ hwnd = $tools.ToInt64(); title = $title; native = Read-ActivationWindow $tools
                            window_runtime_id = $root.GetRuntimeId() -join ','; frontend = Read-ActionsElement $section }
                        return
                    }
                }
            }

            function Wait-ExactInspector([IntPtr]$Expected = [IntPtr]::Zero) {
                Wait-For 'the foreground Chromium inspector for the exact Personal page' {
                    $observed = Read-ExactInspector
                    if (!$observed) { return }
                    if ($Expected -ne [IntPtr]::Zero -and $observed.hwnd -ne $Expected.ToInt64()) {
                        throw 'Explicit F12 did not reuse the same inspector window.'
                    }
                    if ([AvenPinnedInput]::GetForegroundWindow().ToInt64() -eq $observed.hwnd) { $observed }
                }
            }

            function Activate-FixtureWindow([IntPtr]$From, [IntPtr]$To) {
                if ($From -eq $To -or [AvenPinnedInput]::GetForegroundWindow() -ne $From -or
                    ![AvenPinnedInput]::IsDefaultInputDesktop() -or [AvenPinnedInput]::Owner($From) -ne $browserPid -or
                    [AvenPinnedInput]::Owner($To) -ne $browserPid -or [AvenPinnedInput]::GetAncestor($To, 2) -ne $To -or
                    ![AvenPinnedInput]::IsWindowEnabled($To) -or ![AvenPinnedInput]::IsWindowVisible($To)) {
                    throw 'Window activation requires the two exact owned fixture roots.'
                }
                if (![AvenPinnedInput]::SetForegroundWindow($To)) { throw 'Windows refused the fixture-owned activation.' }
                Wait-For 'the exact fixture-owned target in foreground' {
                    [AvenPinnedInput]::GetForegroundWindow() -eq $To -and [AvenPinnedInput]::Owner($To) -eq $browserPid
                } | Out-Null
            }

            function Open-InspectorByF12 {
                $focus = Assert-ReturnedActionsField
                Assert-ActionsPage $draft
                [AvenPinnedInput]::PressF12($owner, $browserPid, [IntPtr]$focus.focus_hwnd)
            }

            function Close-InspectorFromCaption($Inspector) {
                $tools = [IntPtr]$Inspector.hwnd
                $current = Read-ExactInspector
                $focus = [AvenPinnedInput]::FocusedWindow($tools)
                if (!$current -or $current.hwnd -ne $Inspector.hwnd -or
                    $current.window_runtime_id -cne $Inspector.window_runtime_id -or
                    [AvenPinnedInput]::GetForegroundWindow() -ne $tools -or $focus -eq [IntPtr]::Zero -or
                    [AvenPinnedInput]::Owner($focus) -ne $browserPid -or [AvenPinnedInput]::GetAncestor($focus, 2) -ne $tools) {
                    throw 'Native Close requires exact foreground inspector and held native focus.'
                }
                $point = [AvenPinnedInput]::ClickDevToolsCaptionClose($owner, $browserPid, $tools, $title, $focus)
                Wait-For 'the exact Chromium inspector HWND was destroyed' { ![AvenPinnedInput]::IsWindow($tools) } | Out-Null
                if (@([AvenPinnedInput]::ExactDevToolsWindows($owner, $browserPid, $title)).Count) {
                    throw 'An inspector remained after the exact caption close.'
                }
                $point
            }

            function Inspect-ReturnFailure {
                try { $proof.inspector_return_focus_failure = Read-ActionsEscapeObservation }
                catch { $proof.inspector_return_sample_error = $_.Exception.Message }
                try { $proof.inspector_return_network = Read-DevToolsFixtureNetwork }
                catch { $proof.inspector_return_network_error = $_.Exception.Message }
            }

            function Assert-InspectorReturnedTyping([char]$KeyName) {
                try { $before = Assert-ReturnedActionsField }
                catch {
                    $closeFocusFailure = $_
                    Inspect-ReturnFailure
                    throw $closeFocusFailure
                }
                Assert-ActionsPage $draft
                $eventPath = "/event/page-actions-key/personal/$document/$KeyName"
                $beforeEvents = @((Fixture-State).events | Where-Object { $_ -ceq $eventPath }).Count
                if ($draft.Contains([string]$KeyName)) { throw 'The probe key is already in the draft.' }
                [AvenPinnedInput]::PressLowercase($owner, $browserPid, [IntPtr]$before.focus_hwnd, $KeyName)
                $typed = Wait-For 'one native key reaches the original linked Chromium Edit' {
                    $focus = Read-TabFocus $owner -ObserveTransition
                    $field = [Windows.Automation.AutomationElement]::FocusedElement
                    if ($focus.runtime_id -cne $original.runtime_id -or $focus.focus_hwnd -ne $first.focus_hwnd -or
                        $focus.native_child_hwnd -ne $viewport.ToInt64() -or !$field -or
                        ($field.GetRuntimeId() -join ',') -cne $original.runtime_id -or
                        $field.Current.ProcessId -ne $browserPid -or !$field.Current.HasKeyboardFocus -or $field.Current.IsOffscreen) { return }
                    $value = Field-Value $field
                    $events = @((Fixture-State).events | Where-Object { $_ -ceq $eventPath })
                    if ($events.Count -eq ($beforeEvents + 1) -and $value.Length -eq ($draft.Length + 1) -and $value.Replace([string]$KeyName,'') -ceq $draft) { $value }
                }
                Assert-ActionsPage $typed
                $focus = Assert-ReturnedActionsField
                [AvenPinnedInput]::PressBackspace($owner, $browserPid, [IntPtr]$focus.focus_hwnd)
                Wait-For 'trusted Backspace restores the exact draft' {
                    $focus = Read-TabFocus $owner -ObserveTransition
                    $field = [Windows.Automation.AutomationElement]::FocusedElement
                    $field -and $focus.runtime_id -ceq $original.runtime_id -and $focus.focus_hwnd -eq $first.focus_hwnd -and
                        $field.Current.ProcessId -eq $browserPid -and ($field.GetRuntimeId() -join ',') -ceq $original.runtime_id -and
                        (Field-Value $field) -ceq $draft
                } | Out-Null
                Assert-ActionsPage $draft
                [ordered]@{ before = $before; inserted = $typed; restored = $draft; trusted_event = $eventPath; prior_events = $beforeEvents }
            }

            function Invoke-InspectorFromPanel {
                $item = Wait-For 'the available owned Developer Tools button' {
                    $button = Find-ActionsControl 'Developer Tools' $buttonType
                    if ($button -and $button.Current.IsEnabled) { $button }
                }
                $runtimeId = $item.GetRuntimeId() -join ','
                $item = Find-ActionsControl 'Developer Tools' $buttonType
                if (!$runtimeId -or !$item -or !$item.Current.IsEnabled -or ($item.GetRuntimeId() -join ',') -cne $runtimeId) {
                    throw 'The exact Developer Tools button changed before invocation.'
                }
                $null = Read-ActionsOwner
                $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
                $runtimeId
            }

            function Click-DevToolsPrimaryButton([string]$Name) {
                if ((Read-ActionsOwner) -ne $owner) { throw 'An exact primary foreground is required for the native button.' }
                $button = Find-ActionsControl $Name $buttonType
                if (!$button -or !$button.Current.IsEnabled) { throw "The visible owned $Name button is unavailable." }
                $runtimeId = $button.GetRuntimeId() -join ','
                $bounds = $button.Current.BoundingRectangle
                if (!$runtimeId -or $bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8) {
                    throw "The owned $Name button has no usable physical point."
                }
                $at = [Windows.Point]::new([Math]::Floor($bounds.Left + $bounds.Width / 2),
                    [Math]::Floor($bounds.Top + $bounds.Height / 2))
                $site = [AvenPinnedInput]::IslandHit($owner, $browserPid, [int]$at.X, [int]$at.Y)
                $hit = [Windows.Automation.AutomationElement]::FromPoint($at)
                if ($site -eq [IntPtr]::Zero -or [AvenPinnedInput]::GetParent($site) -ne $owner -or !$hit -or
                    $hit.Current.ProcessId -ne $browserPid -or !$hit.Current.IsEnabled -or $hit.Current.IsOffscreen) {
                    throw "The owned $Name point failed its native and accessibility hit tests."
                }
                if (($hit.GetRuntimeId() -join ',') -cne $runtimeId) {
                    $parent = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($hit)
                    if ($hit.Current.ControlType -ne [Windows.Automation.ControlType]::Pane -or $hit.Current.Name -or
                        $hit.Current.NativeWindowHandle -ne $site.ToInt64() -or !$parent -or
                        $parent.Current.NativeWindowHandle -ne $owner.ToInt64() -or
                        ($parent.GetRuntimeId() -join ',') -cne ($script:window.GetRuntimeId() -join ',')) {
                        throw "An unrelated visible control occupies the owned $Name point."
                    }
                    $buttons = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,
                        (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $buttonType)) |
                        Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and
                            $_.Current.IsEnabled -and $_.Current.BoundingRectangle.Contains($at) })
                    if ($buttons.Count -ne 1 -or ($buttons[0].GetRuntimeId() -join ',') -cne $runtimeId) {
                        throw "The owned $Name button is not unique at its verified SiteBridge point."
                    }
                }
                $current = Find-ActionsControl $Name $buttonType
                if (!$current -or !$current.Current.IsEnabled -or ($current.GetRuntimeId() -join ',') -cne $runtimeId -or
                    !$current.Current.BoundingRectangle.Equals($bounds) -or (Read-ActionsOwner) -ne $owner) {
                    throw "The owned $Name button changed before native input."
                }
                $before = Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
                [AvenPinnedInput]::ClickIsland($owner, $browserPid, $site, [int]$at.X, [int]$at.Y)
                [ordered]@{ button = $Name; runtime_id = $runtimeId; site = $site.ToInt64(); point = $at
                    native_focus_before = $before; hit = Read-ActionsElement $hit; input_sent = $true }
            }

            function Wait-DevToolsBlankChild {
                Wait-For 'the exact foreground blank regular child' {
                    $children = @([AvenPinnedInput]::VisibleRegularChildren($browserPid))
                    if ($children.Count -gt 1) { throw 'Duplicate regular-child fixture witnesses.' }
                    if ($children.Count -eq 1 -and [AvenPinnedInput]::GetForegroundWindow() -eq $children[0] -and
                        [AvenPinnedInput]::Owner($children[0]) -eq $browserPid -and
                        [AvenPinnedInput]::GetAncestor($children[0], 2) -eq $children[0] -and
                        [AvenPinnedInput]::IsWindowEnabled($children[0])) { $children[0] }
                }
            }

            function Read-ChildEditFocus {
                if (![AvenPinnedInput]::IsDefaultInputDesktop() -or [AvenPinnedInput]::GetForegroundWindow() -ne $child -or
                    [AvenPinnedInput]::Owner($child) -ne $browserPid -or ![AvenPinnedInput]::IsWindowVisible($child) -or
                    ![AvenPinnedInput]::IsWindowEnabled($child) -or [AvenPinnedInput]::ClassName($child) -cne 'AvenRegularChildIslandWindow') { return }
                $focus = Read-TabFocus $child -ObserveTransition
                if ($focus.surface -ceq 'chrome' -and $focus.name -ceq 'Search or Enter URL' -and
                    $focus.control_type -ceq 'ControlType.Edit' -and $focus.uia_pid -eq $browserPid) { $focus }
            }

            function Verify-BackgroundInspectorClose {
                $current = Read-ExactInspector
                $witness = Read-ChildEditFocus
                if (!$witness -or $witness.runtime_id -cne $proof.child_before_close.runtime_id -or
                    $witness.focus_hwnd -ne $proof.child_before_close.focus_hwnd -or !$current -or
                    $current.hwnd -ne $tools.ToInt64() -or $current.window_runtime_id -cne $proof.background_inspector.window_runtime_id -or
                    [AvenPinnedInput]::GetForegroundWindow() -ne $child -or [AvenPinnedInput]::Owner($tools) -ne $browserPid -or
                    ![AvenPinnedInput]::PostMessage($tools, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
                    throw 'Exact native background close refused before input.'
                }
                $proof.background_close_posted = $true
                $proof.child_after_close = Wait-For 'the background inspector to close without transferring child focus' {
                    $witness = Read-ChildEditFocus
                    if (!$witness -or $witness.runtime_id -cne $proof.child_before_close.runtime_id -or
                        $witness.focus_hwnd -ne $proof.child_before_close.focus_hwnd) {
                        throw 'The separately owned child lost foreground or its focused Edit during background close.'
                    }
                    if (![AvenPinnedInput]::IsWindow($tools)) { $witness }
                }
                if (@([AvenPinnedInput]::OwnedDevToolsWindows($owner, $browserPid)).Count -or
                    ![AvenPinnedInput]::PostMessage($child, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
                    throw 'Fixture close requires no residual inspector and the exact blank child.'
                }
                Wait-For 'the blank child to retire and original primary to be foreground' {
                    ![AvenPinnedInput]::IsWindow($child) -and [AvenPinnedInput]::GetForegroundWindow() -eq $owner
                } | Out-Null
                Assert-ActionsPage $draft
            }

            function Finish-DevToolsFixture {
                $proof.phase = 'normal_close'
                $report.processes = @(Process-Roles)
                Request-Close
                Unload-Prompt personal Leave -DisplayedSpace personal
                if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) {
                    throw 'DevTools fixture did not close normally.'
                }
                $proof.phase = 'verified'
            }

            function Read-ExactlyOneOwnedInspector($Expected) {
                $roots = @([AvenPinnedInput]::OwnedDevToolsWindows($owner, $browserPid))
                $item = Read-ExactInspector
                if ($roots.Count -ne 1 -or $roots[0].ToInt64() -ne $Expected.hwnd -or
                    !$item -or $item.hwnd -ne $Expected.hwnd -or $item.window_runtime_id -cne $Expected.window_runtime_id) {
                    throw 'The fixture does not own exactly the same original Chromium inspector.'
                }
                $item
            }

            if (@([AvenPinnedInput]::ExactDevToolsWindows($owner, $browserPid, $title)).Count -or
                @([AvenPinnedInput]::VisibleRegularChildren($browserPid)).Count) {
                throw 'The fresh fixture must start without an inspector or child.'
            }
            if ($PinnedDevToolsMode -eq 'Docked') {
                function Read-InspectedBounds {
                    $element = UIA-Item $fieldName $editType
                    while ($element -and $element.Current.ControlType -ne [Windows.Automation.ControlType]::Document) {
                        $element = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($element)
                    }
                    if ($element -and $element.Current.ProcessId -eq $browserPid) {
                        $element.Current.BoundingRectangle
                    }
                }
                function Test-InspectorTab {
                    if ((Read-ActionsOwner) -ne $owner -or
                        @([AvenPinnedInput]::OwnedDevToolsWindows($owner, $browserPid)).Count) {
                        throw 'Docked tools must stay within the primary window.'
                    }
                    $item = Find-Named -Root $script:window -Name 'Elements' -Type ([Windows.Automation.ControlType]::TabItem)
                    return $item -and !$item.Current.IsOffscreen -and $item.Current.ProcessId -eq $browserPid
                }

                $proof.phase = 'dock_open'
                $full = Wait-For 'original document bounds' { Read-InspectedBounds }
                Open-InspectorByF12
                $proof.f12 = Wait-For 'an embedded inspector and a smaller live document' {
                    if (!(Test-InspectorTab)) { return }
                    $box = Read-InspectedBounds
                    if ($box -and $box.Width -gt 0 -and $box.Height -gt 0 -and
                        ($box.Width -lt $full.Width -or $box.Height -lt $full.Height)) {
                        [ordered]@{ hwnd = $owner.ToInt64(); page = $box.ToString(); full = $full.ToString() }
                    }
                }
                Assert-ActionsPage $draft
                function Click-DockControl($Control) {
                    if (!(Test-InspectorTab) -or $Control.Current.ProcessId -ne $browserPid -or
                        $Control.Current.IsOffscreen) { throw 'Missing docked input target.' }
                    $bounds = $Control.Current.BoundingRectangle
                    $x = [int]($bounds.Left + [Math]::Min(60, $bounds.Width / 2))
                    $y = [int]($bounds.Top + $bounds.Height / 2)
                    if ($bounds.IsEmpty -or [AvenPinnedInput]::PageHit($owner, $browserPid, $x, $y) -ne $viewport) {
                        throw 'Docked input left the fixture viewport.'
                    }
                    $hit = [AvenPinnedInput]::PhysicalHitWindow($x, $y)
                    [AvenPinnedInput]::ClickPage($owner, $browserPid, $viewport, $x, $y)
                    Wait-For 'native keyboard focus on the clicked renderer' {
                        [AvenPinnedInput]::FocusedWindow($owner) -eq $hit
                    } | Out-Null
                    return $hit
                }

                $proof.phase = 'dock_console'
                $frontend = UIA-Item 'DevTools' ([Windows.Automation.ControlType]::Document)
                $console = Find-Named -Root $frontend -Name 'Console' -Type ([Windows.Automation.ControlType]::TabItem)
                if ($console -and !$console.Current.IsOffscreen) {
                    $null = Click-DockControl $console
                } else {
                    # The Console tab can overflow in narrow docks. Open its drawer instead.
                    $elements = Find-Named -Root $frontend -Name 'Elements' -Type ([Windows.Automation.ControlType]::TabItem)
                    $toolsInput = Click-DockControl $elements
                    [AvenPinnedInput]::PressEscape($owner, $browserPid, $toolsInput)
                }
                $prompt = UIA-Item 'Console prompt' $editType
                $pageInput = Click-DockControl (UIA-Item $fieldName $editType)
                $consoleInput = Click-DockControl $prompt
                if ($pageInput -eq $consoleInput) { throw 'Inspector and page shared a keyboard endpoint.' }
                [AvenPinnedInput]::PressLowercase($owner, $browserPid, $consoleInput, 'z')
                Wait-For 'native typing in Console' { (Field-Value $prompt).Trim() -ceq 'z' } | Out-Null
                Assert-ActionsPage $draft
                [AvenPinnedInput]::PressBackspace($owner, $browserPid, $consoleInput)
                Wait-For 'Console editing' { (Field-Value $prompt).Trim() -ceq '' } | Out-Null
                $proof.console_typing = $true
                $proof.phase = 'dock_close'
                [AvenPinnedInput]::PressF12($owner, $browserPid, [AvenPinnedInput]::FocusedWindow($owner))
                Wait-For 'inspector gone and original full page restored' {
                    !(Test-InspectorTab) -and $full.Equals((Read-InspectedBounds))
                } | Out-Null
                $proof.dock_typing = Assert-InspectorReturnedTyping 'z'
                Finish-DevToolsFixture
                return
            }

            $proof.phase = 'f12_open'
            $proof.network_before_f12 = Read-DevToolsFixtureNetwork
            Open-InspectorByF12
            try { $proof.f12 = Wait-ExactInspector }
            finally { $proof.network_after_f12 = Read-DevToolsFixtureNetwork }
            if ($PinnedDevToolsMode -eq 'PanelReuse') {
                $proof.phase = 'panel_reuse_anchor'
                $tools = [IntPtr]$proof.f12.hwnd
                $proof.reuse = [ordered]@{ initial = Read-ExactlyOneOwnedInspector $proof.f12 }
                Activate-FixtureWindow $tools $owner
                Assert-ActionsPage $draft
                $proof.reuse.before_panel = Read-ExactlyOneOwnedInspector $proof.f12
                $proof.reuse.panel_anchor = Click-DevToolsPrimaryButton 'Page Actions'
                $proof.reuse.panel_focus = Wait-ActionsOpenFocus
                $proof.reuse.before_item = Read-ExactlyOneOwnedInspector $proof.f12
                $proof.phase = 'panel_reuse_reveal'
                $proof.reuse.button = Invoke-InspectorFromPanel
                $null = Wait-ExactInspector $tools
                $proof.reuse.revealed = Read-ExactlyOneOwnedInspector $proof.f12
                $proof.phase = 'panel_reuse_caption_close'
                $proof.reuse.close_point = Close-InspectorFromCaption $proof.reuse.revealed
                if (@([AvenPinnedInput]::OwnedDevToolsWindows($owner, $browserPid)).Count) { throw 'A separate inspector remained after caption close.' }
                $proof.phase = 'panel_reuse_return_focus'
                try {
                    $proof.reuse.returned = Wait-For 'the original renderer receives focus after closing the reused inspector' {
                        if ([AvenPinnedInput]::GetForegroundWindow() -ne $owner -or (Find-ActionsControl 'Zoom In' $buttonType)) { return }
                        $focus = Read-TabFocus $owner -ObserveTransition
                        if ($focus.surface -cne 'page' -or $focus.focus_class -cne 'Chrome_RenderWidgetHostHWND' -or
                            $focus.native_child_hwnd -ne $viewport.ToInt64() -or $focus.focus_hwnd -ne $first.focus_hwnd) { return }
                        if (($focus.runtime_id -ceq $original.runtime_id -and $focus.name -ceq $fieldName -and
                            $focus.control_type -ceq 'ControlType.Edit') -or
                            ($focus.runtime_id -ceq $proof.original_document_ax.runtime_id -and $focus.name -ceq $proof.original_document_ax.name -and
                            $focus.control_type -ceq 'ControlType.Document')) { $focus }
                    }
                } catch {
                    $closeFocusFailure = $_
                    Inspect-ReturnFailure
                    throw $closeFocusFailure
                }
                Assert-ActionsPage $draft
                if ($proof.reuse.returned.control_type -ceq 'ControlType.Edit') {
                    $proof.reuse.trusted_input = Assert-InspectorReturnedTyping 'x'
                }
                Finish-DevToolsFixture
                $report.checks.Add('Native Page Actions revealed the original F12 inspector without opening another inspector. Physical caption Close returned focus to the same renderer.')
                return
            }

            if ($PinnedDevToolsMode -eq 'BackgroundMenu') {
                $proof.phase = 'background_menu_primary'
                $tools = [IntPtr]$proof.f12.hwnd
                $proof.background_inspector = Read-ExactlyOneOwnedInspector $proof.f12
                Activate-FixtureWindow $tools $owner
                Assert-ActionsPage $draft
                $proof.background_menu = Click-DevToolsPrimaryButton 'Aven Menu'
                $menuType = [Windows.Automation.ControlType]::MenuItem
                $proof.phase = 'background_menu_new_window'
                $menuItem = Wait-For 'the exact owned Aven Menu New Window' {
                    $item = Find-ActionsControl 'New Window' $menuType
                    if ($item -and $item.Current.IsEnabled) { $item }
                }
                $runtimeId = $menuItem.GetRuntimeId() -join ','
                $menuItem = Find-ActionsControl 'New Window' $menuType
                if (!$runtimeId -or !$menuItem -or !$menuItem.Current.IsEnabled -or
                    ($menuItem.GetRuntimeId() -join ',') -cne $runtimeId) {
                    throw 'The exact New Window item changed before native invocation.'
                }
                $null = Read-ExactlyOneOwnedInspector $proof.f12
                $null = Read-ActionsOwner
                $menuItem.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
                $proof.background_menu.new_window_runtime_id = $runtimeId
                $child = Wait-DevToolsBlankChild
                $proof.child_initial = Wait-For 'the blank child owns its native Search Edit' { Read-ChildEditFocus }
                $proof.child_before_close = $proof.child_initial
                $proof.background_inspector = Read-ExactlyOneOwnedInspector $proof.f12
                $proof.phase = 'background_close'
                Verify-BackgroundInspectorClose
                Finish-DevToolsFixture
                $report.checks.Add('Aven Menu opened a blank child while the original F12 inspector remained open. Native background close kept the child Search Edit and foreground while preserving the original Chromium draft.')
                return
            }

            $proof.phase = 'f12_caption_close'
            $proof.f12_close_point = Close-InspectorFromCaption $proof.f12
            $proof.phase = 'f12_return_focus'
            $proof.f12_return = Assert-InspectorReturnedTyping 'x'

            $proof.phase = 'panel_keyboard'
            $proof.panel_keyboard_open = Open-ActionsByKeyboard (Assert-ReturnedActionsField)
            $proof.panel_keyboard_button = Invoke-InspectorFromPanel
            $proof.panel_keyboard = Wait-ExactInspector
            $proof.panel_keyboard_close_point = Close-InspectorFromCaption $proof.panel_keyboard
            try {
                $proof.panel_keyboard_focus = Wait-For 'inspector close restores the original Chromium Document from keyboard entry' {
                    if ([AvenPinnedInput]::GetForegroundWindow() -ne $owner -or (Find-ActionsControl 'Zoom In' $buttonType)) { return }
                    $focus = Read-TabFocus $owner -ObserveTransition
                    if ($focus.surface -ceq 'page' -and $focus.native_child_hwnd -eq $viewport.ToInt64() -and
                        $focus.focus_hwnd -eq $first.focus_hwnd -and $focus.control_type -ceq 'ControlType.Document' -and
                        $focus.runtime_id -ceq $proof.original_document_ax.runtime_id) { $focus }
                }
            } catch {
                $closeFocusFailure = $_
                Inspect-ReturnFailure
                throw $closeFocusFailure
            }
            Assert-ActionsPage $draft

            $proof.phase = 'panel_pointer'
            $field = UIA-Item $fieldName $editType
            $bounds = $field.Current.BoundingRectangle
            $editX = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
            $editY = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
            if ($field.Current.ProcessId -ne $browserPid -or ($field.GetRuntimeId() -join ',') -cne $original.runtime_id -or
                $bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8 -or
                [AvenPinnedInput]::PageHit($owner, $browserPid, $editX, $editY) -ne $viewport) {
                throw 'Pointer entry requires a hit on the original live Edit.'
            }
            [AvenPinnedInput]::ClickPage($owner, $browserPid, $viewport, $editX, $editY)
            $proof.panel_pointer_anchor = [ordered]@{}
            Open-ActionsByPointer $proof.panel_pointer_anchor
            $proof.panel_pointer_button = Invoke-InspectorFromPanel
            $proof.panel_pointer = Wait-ExactInspector
            $proof.panel_pointer_close_point = Close-InspectorFromCaption $proof.panel_pointer
            $proof.panel_pointer_return = Assert-InspectorReturnedTyping 'x'

            Finish-DevToolsFixture
            $report.checks.Add('F12 opened the Chromium inspector and physical Close returned a trusted native key to the original live Edit.')
            $report.checks.Add('The Page Actions inspector button returned to the original Chromium Document after keyboard entry and to trusted Edit input after pointer entry.')
        }

        $null = Read-ActionsOwner
        Marker personal empty
        if (!$PinnedDevTools -and !$PinnedChildPagePointer) { Verify-InitialPrimaryPointer }
        Invoke-Item 'Save Personal marker' $buttonType
        Marker personal Personal
        $original = Read-SidebarPage $owner $fieldName
        $viewport = [IntPtr]$original.viewport_hwnd
        $documents = @((Fixture-State).loads.personal)
        if ($documents.Count -ne 1 -or !$documents[0] -or $original.value) {
            throw 'Page Actions requires a single original Personal document and empty draft.'
        }
        $document = $documents[0]
        $proof.document = $document
        $proof.original = $original
        $proof.profile = $personal.profileID
        if ($PinnedDevTools -or $PinnedChildPagePointer) {
            $field = UIA-Item $fieldName ([Windows.Automation.ControlType]::Edit)
            $bounds = $field.Current.BoundingRectangle
            $editX = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
            $editY = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
            if ($field.Current.ProcessId -ne $browserPid -or ($field.GetRuntimeId() -join ',') -cne $original.runtime_id -or
                $bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8 -or
                (Read-ActionsOwner) -ne $owner -or [AvenPinnedInput]::PageHit($owner, $browserPid, $editX, $editY) -ne $viewport) {
                throw 'DevTools setup requires the exact verified physical Edit point.'
            }
            [AvenPinnedInput]::ClickPage($owner, $browserPid, $viewport, $editX, $editY)
            $draft = 'draft'
            foreach ($letter in $draft.ToCharArray()) {
                $focus = Wait-SidebarPageFocus $owner $fieldName
                if ($focus.runtime_id -cne $original.runtime_id -or $focus.native_child_hwnd -ne $viewport.ToInt64() -or
                    $focus.focus_class -cne 'Chrome_RenderWidgetHostHWND') { throw 'DevTools draft setup lost the exact Chromium Edit.' }
                [AvenPinnedInput]::PressLowercase($owner, $browserPid, [IntPtr]$focus.focus_hwnd, $letter)
            }
            Wait-For 'the original Personal Edit received the native draft' { (Field-Value $field) -ceq $draft } | Out-Null
        } else {
            $baseline = Wait-For 'unzoomed Chromium viewport from the original document' { Read-ZoomViewport }
            $proof.zoom.baseline = $baseline
            $probe = UIA-Item $probeName $buttonType
            $probeBounds = $probe.Current.BoundingRectangle
            $x = [int]($probeBounds.Left + $probeBounds.Width / 2)
            $y = [int]($probeBounds.Top + $probeBounds.Height / 2)
            if ($probeBounds.IsEmpty -or [AvenPinnedInput]::PageHit($owner, $browserPid, $x, $y) -ne $viewport) {
                throw 'The pointer probe is outside the original mounted page.'
            }
            $proof.pointer = [ordered]@{ x = $x; y = $y }
            [AvenPinnedInput]::ClickPage($owner, $browserPid, $viewport, $x, $y)
            $clicked = @(Wait-For 'native page pointerdown, pointerup and click' {
                $events = @(Read-PagePointer)
                if ($events.Count -ge 3) { $events }
            })
            $expected = @('click','pointerdown','pointerup' | ForEach-Object { "/event/page-actions-$_/personal/$document/trusted-mouse" })
            if ((($clicked | Sort-Object) -join '|') -cne ($expected -join '|')) { throw 'The exposed page did not receive the exact three trusted pointer events.' }
            $proof.pointer.exposed = $clicked
            Edit $fieldName $draft
        }
        $first = Wait-SidebarPageFocus $owner $fieldName
        if ($first.runtime_id -cne $original.runtime_id -or $first.native_child_hwnd -ne $viewport.ToInt64()) {
            throw 'Keyboard entry started in a different document or viewport.'
        }

        $editType = [Windows.Automation.ControlType]::Edit
        $edit = UIA-Item $fieldName $editType
        $doc = $edit
        for ($depth = 0; $doc -and $depth -lt 8 -and
            $doc.Current.ControlType -ne [Windows.Automation.ControlType]::Document; ++$depth) {
            $doc = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($doc)
        }
        if (($edit.GetRuntimeId() -join ',') -cne $original.runtime_id -or !$doc -or
            $doc.Current.ProcessId -ne $browserPid -or $doc.Current.Name -cne 'Personal Draft' -or
            $doc.Current.ControlType -ne [Windows.Automation.ControlType]::Document -or $doc.Current.IsOffscreen -or
            $first.focus_class -cne 'Chrome_RenderWidgetHostHWND') {
            throw 'The original draft did not identify its native renderer and accessible document.'
        }
        $proof.original_document_ax = Read-ActionsElement $doc
        if (!$proof.original_document_ax.runtime_id) { throw 'The original accessible document has no RuntimeId.' }

        if ($PinnedChildPagePointer) {
            $trial = [ordered]@{ phase = 'initial'; primary = Read-ActivationWindow $owner
                document = $document; profile_id = $personal.profileID; field_runtime_id = $first.runtime_id
                document_runtime_id = $proof.original_document_ax.runtime_id
                viewport_hwnd = $viewport.ToInt64(); renderer_hwnd = $first.focus_hwnd; draft_before = $draft }
            $report.pinned_child_page_pointer = $trial
            $origin = ([Uri]$personal.tabs[0].url).Authority
            $mousePrefix = "/event/child-page-edit-"
            $trustedMouse = @('click','pointerdown','pointerup' | ForEach-Object {
                "$mousePrefix$_/personal/$document/trusted-mouse"
            })
            $keys = "/event/child-page-edit-key/personal/$document/"
            function Read-EditMouse {
                @((Fixture-State).events | Where-Object {
                    $_ -cmatch "^/event/child-page-edit-(click|pointerdown|pointerup)/personal/$document/"
                })
            }
            function Assert-NoInspector {
                if (@([AvenPinnedInput]::ExactDevToolsWindows($owner, $browserPid, "DevTools - $origin/personal")).Count) {
                    throw 'An inspector is present in the independent child-to-primary input probe.'
                }
            }
            function Read-ProbeQueue([IntPtr]$Window) {
                $state = @([AvenPinnedInput]::ProbeGuiState($Window))
                if ($state.Count -ne 7) { return [ordered]@{ available = $false } }
                [ordered]@{ available = $true; thread = $state[0]; flags = $state[1]; active = $state[2]
                    focus = $state[3]; capture = $state[4]; menu_owner = $state[5]; move_size = $state[6] }
            }
            function Read-ProbeSurfaces([IntPtr]$Child, [int[]]$Point) {
                $front = [AvenPinnedInput]::GetForegroundWindow()
                $surface = [ordered]@{
                    foreground = Read-ActivationWindow $front
                    foreground_queue = Read-ProbeQueue ([IntPtr]::Zero)
                    primary_queue = Read-ProbeQueue $owner
                    regular_children = @([AvenPinnedInput]::VisibleRegularChildren($browserPid) | ForEach-Object { $_.ToInt64() })
                    exact_primary_idle = [AvenPinnedInput]::ProbeInputIdle($owner, $browserPid)
                }
                if ($Child -ne [IntPtr]::Zero) { $surface.child_queue = Read-ProbeQueue $Child }
                if ($Point.Count -eq 2) {
                    $surface.point = @($Point)
                    $surface.raw_hit = Read-ActivationWindow ([AvenPinnedInput]::PhysicalHitWindow($Point[0], $Point[1]))
                }
                $surface
            }
            function Read-CaptionControls {
                $root = [Windows.Automation.AutomationElement]::FromHandle($owner)
                if (!$root -or $root.Current.ProcessId -ne $browserPid) { throw 'The owned caption UI is unavailable.' }
                $types = @($buttonType, $editType, [Windows.Automation.ControlType]::MenuItem,
                    [Windows.Automation.ControlType]::Hyperlink, [Windows.Automation.ControlType]::CheckBox,
                    [Windows.Automation.ControlType]::ComboBox, [Windows.Automation.ControlType]::SplitButton,
                    [Windows.Automation.ControlType]::TabItem)
                foreach ($control in $types) {
                    $items = $root.FindAll([Windows.Automation.TreeScope]::Descendants,
                        (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $control))
                    foreach ($item in $items) {
                        $current = $item.Current
                        if ($current.ProcessId -eq $browserPid -and $current.IsEnabled -and !$current.IsOffscreen) {
                            $current.BoundingRectangle
                        }
                    }
                }
            }
            function Read-ProbeEdit {
                $native = Read-TabFocus $owner -ObserveTransition
                if ($native.surface -ceq 'page' -and $native.uia_pid -eq $browserPid -and
                    $native.native_child_hwnd -eq $viewport.ToInt64() -and $native.focus_hwnd -eq $first.focus_hwnd -and
                    $native.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and $native.runtime_id -ceq $first.runtime_id -and
                    $native.name -ceq $fieldName -and $native.control_type -ceq 'ControlType.Edit') { $native }
            }
            $child = [IntPtr]::Zero
            $diagnosticPoint = $null
            try {
                Assert-NoInspector
                Assert-ActionsPage $draft
                $positiveMouse = @(Wait-For 'the initial click reaches the exact Edit as trusted native mouse input' {
                    $events = @(Read-EditMouse)
                    if ($events.Count -ge 3) { $events }
                })
                if ((($positiveMouse | Sort-Object) -join '|') -cne ($trustedMouse -join '|')) {
                    throw 'The one-window positive control did not deliver exactly one trusted pointer sequence.'
                }
                $trial.initial_pointer_events = $positiveMouse
                $trial.phase = 'disjoint_placement'
                $trial.placement_before = Read-ProbeSurfaces $child
                if ($trial.placement_before.regular_children.Count) { throw 'An existing regular child precedes the probe.' }
                if (!$trial.placement_before.exact_primary_idle) {
                    throw 'The foreground primary did not have an owned, capture-free input queue before placement.'
                }
                $workArea = [AvenPinnedInput]::WorkArea($owner)
                $scale = [AvenPinnedInput]::GetDpiForWindow($owner) / 96
                $gap = [int][Math]::Ceiling(28 * $scale)
                $split = $workArea.Left + [int][Math]::Floor($workArea.Width * 0.55)
                $primaryFrame = [Drawing.Rectangle]::FromLTRB($workArea.Left + $gap, $workArea.Top + $gap,
                    $split - $gap, $workArea.Bottom - $gap)
                $childFrame = [Drawing.Rectangle]::FromLTRB($split + $gap, $workArea.Top + $gap,
                    $workArea.Right - $gap, $workArea.Bottom - $gap)
                if ($primaryFrame.Width -lt (560 * $scale) -or $childFrame.Width -lt (560 * $scale) -or
                    $primaryFrame.Height -lt (430 * $scale) -or $primaryFrame.IntersectsWith($childFrame)) {
                    throw 'The native work area cannot fit two disjoint test windows.'
                }
                $trial.work_area = $workArea
                $trial.primary_frame = $primaryFrame
                $trial.child_requested_frame = $childFrame
                if (![AvenPinnedInput]::SetNormalPrimaryFrame($owner, $browserPid, $primaryFrame)) {
                    throw 'The exact foreground primary could not be placed.'
                }
                Wait-For 'the original exact primary frame after fixture placement' {
                    ([AvenPinnedInput]::PrimaryFrame($owner, $browserPid)).Equals($primaryFrame)
                } | Out-Null
                $sourceFocus = Wait-For 'the original Chromium Edit before Ctrl+N' { Read-ProbeEdit }
                [AvenPinnedInput]::PressControlN($owner, $browserPid, [IntPtr]$sourceFocus.focus_hwnd)
                $child = Wait-For 'the one independent native regular child in foreground' {
                    $children = @([AvenPinnedInput]::VisibleRegularChildren($browserPid))
                    if ($children.Count -gt 1) { throw 'Unexpected duplicate regular children.' }
                    if ($children.Count -eq 1 -and [AvenPinnedInput]::IsProbeChild($children[0], $browserPid) -and
                        [AvenPinnedInput]::ProbeInputIdle($children[0], $browserPid)) { $children[0] }
                }
                $trial.child = Read-ActivationWindow $child
                if (![AvenPinnedInput]::PlaceProbeChild($owner, $child, $browserPid, $childFrame)) {
                    throw 'The exact foreground child could not be placed away from the primary.'
                }
                Wait-For 'the independent confirmed non-overlapping child frame' {
                    ([AvenPinnedInput]::ProbeChildFrame($child, $browserPid)).Equals($childFrame)
                } | Out-Null
                $trial.child_frame = [AvenPinnedInput]::ProbeChildFrame($child, $browserPid)
                $trial.child_focus = Wait-For 'the original independent blank child owns native Search focus' {
                    $native = Read-TabFocus $child -ObserveTransition
                    $focused = [Windows.Automation.AutomationElement]::FocusedElement
                    if ($native.surface -ceq 'chrome' -and $native.name -ceq 'Search or Enter URL' -and
                        $native.uia_pid -eq $browserPid -and $native.control_type -ceq 'ControlType.Edit' -and
                        $focused -and ($focused.GetRuntimeId() -join ',') -ceq $native.runtime_id -and
                        (Field-Value $focused) -ceq '') { $native }
                }

                $trial.phase = 'physical_caption'
                Assert-NoInspector
                $trial.caption_before = Read-ProbeSurfaces $child
                $controls = @(Read-CaptionControls)
                $caption = $null
                for ($y = $primaryFrame.Top + [int](10 * $scale); $y -lt $primaryFrame.Top + [int](35 * $scale) -and !$caption; $y += 5) {
                    for ($x = $primaryFrame.Left + [int](90 * $scale); $x -lt $primaryFrame.Right - [int](110 * $scale); $x += 35) {
                        $hit = [AvenPinnedInput]::ProbeCaptionHit($owner, $child, $browserPid, $primaryFrame, $childFrame, $x, $y)
                        if ($hit -ne [IntPtr]::Zero -and !@($controls | Where-Object {
                                $_.Contains([Windows.Point]::new($x, $y))
                            }).Count) {
                            $caption = [ordered]@{ x = $x; y = $y; raw = $hit }
                            break
                        }
                    }
                }
                if (!$caption) { throw 'No unobstructed, noninteractive primary caption point was qualified before input.' }
                $diagnosticPoint = @($caption.x, $caption.y)
                $trial.caption = [ordered]@{ x = $caption.x; y = $caption.y; raw_hit = Read-ActivationWindow $caption.raw
                    pre_foreground = $child.ToInt64(); capture = 0; native_hit_test = 2; same_position = $true
                    surfaces_before = Read-ProbeSurfaces $child $diagnosticPoint }
                if (@(Read-CaptionControls | Where-Object { $_.Contains([Windows.Point]::new($caption.x, $caption.y)) }).Count) {
                    throw 'A visible interactive control now intersects the selected caption point.'
                }
                [AvenPinnedInput]::ClickProbeCaption($owner, $child, $browserPid, $primaryFrame, $childFrame,
                    $caption.x, $caption.y, $caption.raw)
                $trial.caption.click_sent = $true
                Wait-For -Description 'the real caption click changes foreground from the independent child to the exact primary' -Check {
                    if ([AvenPinnedInput]::ProbeInputIdle($owner, $browserPid) -and
                        ([AvenPinnedInput]::PrimaryFrame($owner, $browserPid)).Equals($primaryFrame) -and
                        ([AvenPinnedInput]::ProbeChildFrame($child, $browserPid)).Equals($childFrame)) { $true }
                } -TimeoutSeconds 5 | Out-Null
                $trial.caption.after_foreground = [AvenPinnedInput]::GetForegroundWindow().ToInt64()
                $trial.caption.after_focus = Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
                $trial.caption.surfaces_after = Read-ProbeSurfaces $child $diagnosticPoint
                $trial.caption.physical_activation = $trial.caption.pre_foreground -ne $trial.caption.after_foreground

                $trial.phase = 'edit_pointer'
                Assert-NoInspector
                Assert-ActionsPage $draft
                $field = UIA-Item $fieldName $editType
                $bounds = $field.Current.BoundingRectangle
                $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
                $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
                $hit = [AvenPinnedInput]::PhysicalHitWindow($x, $y)
                $diagnosticPoint = @($x, $y)
                $trial.edit_before = Read-ProbeSurfaces $child $diagnosticPoint
                if ($bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8 -or
                    $field.Current.ProcessId -ne $browserPid -or !$field.Current.IsEnabled -or $field.Current.IsOffscreen -or
                    ($field.GetRuntimeId() -join ',') -cne $first.runtime_id -or
                    !$trial.edit_before.exact_primary_idle -or
                    [AvenPinnedInput]::PageHit($owner, $browserPid, $x, $y) -ne $viewport) {
                    throw 'The original Edit has no unobstructed and uncaptured Chromium hit.'
                }
                $trial.edit_click = [ordered]@{ x = $x; y = $y; raw_hit = Read-ActivationWindow $hit
                    raw_parent = [AvenPinnedInput]::GetParent($hit).ToInt64()
                    viewport = $viewport.ToInt64(); foreground = $owner.ToInt64(); capture = 0 }
                [AvenPinnedInput]::ClickProbeEdit($owner, $child, $browserPid, $primaryFrame, $childFrame, $viewport, $hit, $x, $y)
                $trial.edit_click.sent = $true
                $afterMouse = @(Wait-For 'the original Edit receives the second native mouse sequence' {
                    $events = @(Read-EditMouse)
                    $trial.pointer_events_seen = @($events | Select-Object -Skip $positiveMouse.Count)
                    $trial.actual_focus = Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
                    if ($events.Count -ge 6) { $trial.pointer_events_seen }
                })
                if ((($afterMouse | Sort-Object) -join '|') -cne ($trustedMouse -join '|')) {
                    throw 'The exact retained Edit did not receive one trusted pointerdown, pointerup, and click.'
                }
                $trial.pointer_events = $afterMouse
                $trial.phase = 'edit_focus'
                $trial.edit_focus = Wait-For 'native and global accessibility focus in the original renderer Edit' {
                    $trial.actual_focus = Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
                    Read-ProbeEdit
                }
                $trial.edit_after = Read-ProbeSurfaces $child $diagnosticPoint
                if (!$trial.edit_after.exact_primary_idle) { throw 'The Edit click did not leave the exact primary input queue idle.' }
                Assert-ActionsPage $draft

                $trial.phase = 'trusted_key'
                if (@((Fixture-State).events | Where-Object { $_.StartsWith($keys, [StringComparison]::Ordinal) }).Count) {
                    throw 'The trusted edit key control was contaminated before the probe.'
                }
                [AvenPinnedInput]::PressLowercase($owner, $browserPid, [IntPtr]$trial.edit_focus.focus_hwnd, 'x')
                $typed = Wait-For 'one trusted x in the same live Edit' {
                    $value = Field-Value $field
                    $events = @( (Fixture-State).events | Where-Object { $_.StartsWith($keys, [StringComparison]::Ordinal) })
                    if ((Read-ProbeEdit) -and $events.Count -eq 1 -and $events[0] -ceq ($keys + 'x') -and
                        $value.Length -eq ($draft.Length + 1) -and $value.Replace('x', '') -ceq $draft) { $value }
                }
                $trial.draft_typed = $typed
                Assert-ActionsPage $typed
                [AvenPinnedInput]::PressBackspace($owner, $browserPid, [IntPtr]$trial.edit_focus.focus_hwnd)
                $trial.key_events = @(Wait-For 'trusted Backspace restores the unchanged draft' {
                    $events = @((Fixture-State).events | Where-Object { $_.StartsWith($keys, [StringComparison]::Ordinal) })
                    if ((Read-ProbeEdit) -and $events.Count -eq 2 -and $events[0] -ceq ($keys + 'x') -and
                        $events[1] -ceq ($keys + 'Backspace') -and (Field-Value $field) -ceq $draft) { $events }
                })
                Assert-ActionsPage $draft
                Assert-NoInspector
                if (![AvenPinnedInput]::IsProbeChild($child, $browserPid) -or
                    !([AvenPinnedInput]::ProbeChildFrame($child, $browserPid)).Equals($childFrame)) {
                    throw 'The independent child did not remain in its verified frame through the probe.'
                }
                $trial.draft_after = Field-Value $field
                $trial.requests = @((Fixture-State).requests | Where-Object { $_ -cne '/favicon.ico' })
                $trial.phase = 'verified'
                $report.processes = @(Process-Roles)
                $report.checks.Add('Physical caption activation with a disjoint blank child retained the original trusted Chromium mouse and keyboard target.')
            } catch {
                $probeFailure = $_
                try { $trial.failure_surfaces = Read-ProbeSurfaces $child $diagnosticPoint }
                catch { $trial.failure_sample_error = [string]::Copy($_.Exception.Message) }
                throw $probeFailure
            }
            return
        }

        if ($PinnedDevTools) {
            Verify-PinnedDevTools
            return
        }

        $proof.phase = 'keyboard_open'
        $proof.open_focus = Open-ActionsByKeyboard $first
        $expectedOrigin = ([Uri]$personal.tabs[0].url).GetLeftPart([UriPartial]::Authority)
        $proof.origin = (Wait-For 'the exact committed loopback origin' { Find-ActionsControl $expectedOrigin $textType }).Current.Name
        $proof.connection = (Wait-For 'Swift HTTP connection wording' {
            Find-ActionsControl 'Connection is not secure' $textType
        }).Current.Name
        Wait-For '100 percent Reset Zoom' { Find-ActionsControl 'Reset Zoom, 100%' $buttonType } | Out-Null
        Assert-ActionsPage $draft

        $proof.phase = 'zoom'
        Invoke-OwnedZoom 'Zoom In'
        $proof.zoom.in = Wait-For 'the browser viewport to shrink on zoom-in' {
            $size = Read-ZoomViewport
            if ($size.width -lt $baseline.width -and $size.scale -gt $baseline.scale) { $size }
        }
        Invoke-OwnedZoom 'Reset Zoom, 110%'
        $proof.zoom.reset_after_in = Wait-For 'the browser viewport to reset after zoom-in' {
            $size = Read-ZoomViewport
            if ($size.width -eq $baseline.width -and $size.scale -eq $baseline.scale) { $size }
        }
        Invoke-OwnedZoom 'Zoom Out'
        $proof.zoom.out = Wait-For 'the browser viewport to expand on zoom-out' {
            $size = Read-ZoomViewport
            if ($size.width -gt $baseline.width -and $size.scale -lt $baseline.scale) { $size }
        }
        Invoke-OwnedZoom 'Reset Zoom, 90%'
        $proof.zoom.reset_after_out = Wait-For 'the browser viewport to reset after zoom-out' {
            $size = Read-ZoomViewport
            if ($size.width -eq $baseline.width -and $size.scale -eq $baseline.scale) { $size }
        }
        Wait-For '100 percent after Chromium reset' { Find-ActionsControl 'Reset Zoom, 100%' $buttonType } | Out-Null
        Assert-ActionsPage $draft

        $proof.phase = 'keyboard_escape'
        $proof.escape_observation = [ordered]@{}
        try { $proof.escape_observation.before = Read-ActionsEscapeObservation }
        catch { $proof.escape_observation.before_error = $_.Exception.Message }
        Send-ActionsEscape
        $proof.escape_observation.input_sent = $true
        try {
            $proof.keyboard_escape_focus = Wait-For 'Page Actions closes and restores the original Chromium document' {
                if (Find-ActionsControl 'Zoom In' $buttonType) { return }
                $observed = Read-TabFocus $owner -ObserveTransition
                if ($observed.surface -ceq 'page' -and $observed.native_child_hwnd -eq $viewport.ToInt64() -and
                    $observed.focus_hwnd -eq $first.focus_hwnd -and $observed.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                    $observed.name -ceq $proof.original_document_ax.name -and
                    $observed.control_type -ceq 'ControlType.Document' -and
                    $observed.runtime_id -ceq $proof.original_document_ax.runtime_id) { $observed }
            }
            Assert-ActionsPage $draft
        } catch {
            $escapeFailure = $_
            try { $proof.escape_observation.on_failure = Read-ActionsEscapeObservation }
            catch { $proof.escape_observation.on_failure_error = $_.Exception.Message }
            throw $escapeFailure
        }

        $proof.phase = 'pointer_focus_edit'
        $originalEdit = UIA-Item $fieldName $editType
        $editBounds = $originalEdit.Current.BoundingRectangle
        $editX = [int][Math]::Floor($editBounds.Left + $editBounds.Width / 2)
        $editY = [int][Math]::Floor($editBounds.Top + $editBounds.Height / 2)
        if (($originalEdit.GetRuntimeId() -join ',') -cne $original.runtime_id -or
            $editBounds.IsEmpty -or $editBounds.Width -lt 8 -or $editBounds.Height -lt 8 -or
            $probeBounds.Contains([Windows.Point]::new($editX, $editY)) -or
            [AvenPinnedInput]::PageHit($owner, $browserPid, $editX, $editY) -ne $viewport) {
            throw 'Pointer focus requires the exact original live Chromium Edit.'
        }
        [AvenPinnedInput]::ClickPage($owner, $browserPid, $viewport, $editX, $editY)
        $proof.pointer_edit_focus = Assert-ReturnedActionsField
        Assert-ActionsPage $draft

        $proof.phase = 'pointer_open_then_escape'
        $proof.pointer_escape = [ordered]@{}
        Open-ActionsByPointer $proof.pointer_escape
        Send-ActionsEscape
        $proof.pointer_escape.escape_sent = $true
        try { $returned = Assert-ReturnedActionsField }
        catch {
            $escapeFailure = $_
            try { $proof.pointer_escape.on_failure = Read-ActionsEscapeObservation }
            catch { $proof.pointer_escape.on_failure_error = $_.Exception.Message }
            throw $escapeFailure
        }
        $proof.escape_focus = $returned
        $proof.typing = [ordered]@{ phase = 'initial'; before = Read-ActionsTyping }
        try {
            if ($draft.Contains('x') -or $proof.typing.before.value -cne $draft -or
                @($proof.typing.before.trusted_x_events).Count -ne 0) {
                throw 'Typing requires the original focused draft and no prior trusted x event.'
            }
            $proof.typing.phase = 'await_x'
            $returned = Assert-ReturnedActionsField
            [AvenPinnedInput]::PressLowercase($owner, $browserPid, [IntPtr]$returned.focus_hwnd, 'x')
            $proof.typing.x_sent = $true
            $proof.typing.after_x = Wait-For 'one native x to reach the returned draft at the current caret' {
                $readback = Read-ActionsTyping
                $proof.typing.last = $readback
                if ($null -ne $readback.value -and @($readback.trusted_x_events).Count -eq 1 -and
                    $readback.value.Length -eq ($draft.Length + 1) -and
                    $readback.value.Replace('x', '') -ceq $draft) { $readback }
            }
            Assert-ActionsPage $proof.typing.after_x.value
            $proof.typing.phase = 'await_backspace'
            $returned = Assert-ReturnedActionsField
            [AvenPinnedInput]::PressBackspace($owner, $browserPid, [IntPtr]$returned.focus_hwnd)
            $proof.typing.backspace_sent = $true
            $proof.typing.after_backspace = Wait-For 'native Backspace restores the same draft' {
                $readback = Read-ActionsTyping
                $proof.typing.last = $readback
                if ($readback.value -ceq $draft -and @($readback.trusted_x_events).Count -eq 1) { $readback }
            }
            Assert-ActionsPage $draft
            $proof.typing.phase = 'verified'
            $proof.escape_key = 'trusted_x_and_backspace_restored'
        } catch {
            $typingFailure = $_
            $proof.typing.error = $_.Exception.Message
            try { $proof.typing.on_failure = Read-ActionsEscapeObservation }
            catch { $proof.typing.on_failure_error = $_.Exception.Message }
            throw $typingFailure
        }

        $proof.phase = 'outside_click'
        $proof.pointer_outside = [ordered]@{}
        Open-ActionsByPointer $proof.pointer_outside
        $proof.second_open_focus = $proof.pointer_outside.open_focus
        $scrim = Wait-For 'the owned Page Actions scrim over that exact page point' {
            $native = [AvenPinnedInput]::PageActionsScrimHit($owner, $browserPid, $x, $y)
            if ($native -ne [IntPtr]::Zero) { $native }
        }
        $proof.pointer.scrim = $scrim.ToInt64()
        [AvenPinnedInput]::ClickPageActionsScrim($owner, $browserPid, $scrim, $x, $y)
        try { $proof.pointer.returned_focus = Assert-ReturnedActionsField }
        catch {
            $pointerFailure = $_
            try { $proof.pointer_outside.on_failure = Read-ActionsEscapeObservation }
            catch { $proof.pointer_outside.on_failure_error = $_.Exception.Message }
            throw $pointerFailure
        }
        Start-Sleep -Milliseconds 300
        if (((Read-PagePointer) -join '|') -cne ($clicked -join '|') -or
            [AvenPinnedInput]::PageHit($owner, $browserPid, $x, $y) -ne $viewport) {
            throw 'The Page Actions dismissal clicked through or did not restore the original Chromium hit target.'
        }
        Assert-ActionsPage $draft
        $null = Read-ActionsOwner
        [AvenPinnedInput]::ClickPage($owner, $browserPid, $viewport, $x, $y)
        $after = @(Wait-For 'the exposed point to receive its second trusted click' {
            $events = @(Read-PagePointer)
            if ($events.Count -ge 6) { $events }
        })
        if ((($after | Sort-Object) -join '|') -cne ((($expected + $expected) | Sort-Object) -join '|')) {
            throw 'The original page did not receive exactly one further trusted pointer sequence.'
        }
        $proof.pointer.exposed_again = $after
        Assert-ActionsPage $draft

        $proof.phase = 'normal_close'
        $report.processes = @(Process-Roles)
        Request-Close
        Unload-Prompt personal Leave -DisplayedSpace personal
        if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) {
            throw 'The Page Actions browser did not quit cleanly.'
        }
        $proof.phase = 'verified'
        $report.checks.Add('Native Page Actions showed the committed origin and Swift HTTP wording, changed actual Chromium zoom in both directions and reset the same draft, renderer, document and profile.')
        $report.checks.Add('Keyboard entry and Escape restored the original native renderer and accessible document. Pointer entry and Escape restored trusted typing to the original Edit. The owned scrim dismissed and consumed an outside click.')
    }

    function Verify-PinnedSidebarRename {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        $personal = $script:seed.spaces.personal
        $work = $script:seed.spaces.work
        $root = $work.tabs | Where-Object { $_.pinnedTitle -ceq 'Sidebar Root Pin' }
        $editType = [Windows.Automation.ControlType]::Edit
        $menuType = [Windows.Automation.ControlType]::MenuItem
        $statusType = [Windows.Automation.ControlType]::Text
        $errorLabel = 'Could not rename this tab. Press Enter to retry.'
        $renameLabel = 'Rename' + [char]0x2026
        $proof = [ordered]@{ status = 'beginning'; cases = [ordered]@{}; restored = [ordered]@{}
            right_clicks = [Collections.Generic.List[object]]::new(); menu_enter_attempts = [Collections.Generic.List[object]]::new()
            last_focus = $null; last_pointer_probe = $null }
        $report.pinned_sidebar_rename = $proof
        $scenarios = @(
            [pscustomobject]@{ kind = 'ordinary'; space = $personal; tab = $personal.tabs[0]; key = 'personal'
                field = 'Personal Draft field'; marker = 'Personal'; before = 'Personal Draft'; after = 'renamed ordinary' },
            [pscustomobject]@{ kind = 'folder'; space = $work; tab = $work.tabs[0]; key = 'work'
                field = 'Work Draft field'; marker = 'Work'; before = 'Sidebar Draft Pin'; after = 'renamed folder' },
            [pscustomobject]@{ kind = 'root'; space = $work; tab = $root; key = 'shared'
                field = 'Shared Work field'; marker = 'Work'; before = 'Sidebar Root Pin'; after = 'renamed root' }
        )

        function Saved-RenameEntry($Scenario, [string]$Expected) {
            $saved = Saved-Workspace
            $space = $saved.spaces | Where-Object { $_.id -ceq $Scenario.space.id }
            $tab = $space.tabs | Where-Object { $_.id -ceq $Scenario.tab.id }
            $scope = if ($Expected -and !$Scenario.tab.pinned) { $Scenario.tab.url }
            if ($tab -and $saved.selectedSpaceID -ceq $space.id -and $space.selectedTabID -ceq $tab.id -and
                $space.profileID -ceq $Scenario.space.profileID -and $tab.url -ceq $Scenario.tab.url -and
                $tab.pinned -eq $Scenario.tab.pinned -and !$tab.essential -and
                $tab.pinnedURL -ceq $Scenario.tab.pinnedURL -and $tab.pinnedTitle -ceq $Scenario.tab.pinnedTitle -and
                $tab.folderID -ceq $Scenario.tab.folderID -and [string]$tab.customTitle -ceq $Expected -and
                $tab.customTitleURL -ceq $scope) {
                [ordered]@{ space_id = $space.id; tab_id = $tab.id; profile_id = $space.profileID
                    url = $tab.url; pinned = $tab.pinned; pinned_url = $tab.pinnedURL; folder_id = $tab.folderID
                    custom_title = $tab.customTitle; custom_title_url = $tab.customTitleURL }
            }
        }

        function Find-RenameEditor([string]$Title) {
            $element = Find-Named -Root $script:window -Name "Rename $Title" -Type $editType
            if ($element -and $element.Current.ProcessId -eq $browserPid -and !$element.Current.IsOffscreen) { $element }
        }

        function Read-RenameOwner([string]$Phase) {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $activePid = [AvenPinnedInput]::Owner($foreground)
            $rootWindow = [AvenPinnedInput]::GetAncestor($foreground, 3)
            $surface = if ($foreground -eq [IntPtr]::Zero) { 'transition' }
                       elseif ($activePid -ne $browserPid -or $rootWindow -ne $owner) { 'foreign' }
                       elseif ($foreground -eq $owner) { 'primary' }
                       else { 'owned_popup' }
            $native = [IntPtr]::Zero
            if ($surface -in @('primary', 'owned_popup')) {
                $native = [AvenPinnedInput]::FocusedWindow($foreground)
            }
            $witness = [ordered]@{ phase = $Phase; owner_hwnd = $owner.ToInt64(); browser_pid = $browserPid
                foreground = $foreground.ToInt64(); foreground_pid = $activePid; root_hwnd = $rootWindow.ToInt64()
                foreground_class = [AvenPinnedInput]::ClassName($foreground); focus_hwnd = $native.ToInt64()
                surface = $surface }
            $proof.last_focus = $witness
            if ($surface -ceq 'foreign') { throw "The exact browser lost foreground during Rename ($Phase)." }
            $witness
        }

        function Read-RenameFocus($Editor) {
            if (![AvenPinnedInput]::IsDefaultInputDesktop() -or
                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                ![AvenPinnedInput]::IsWindowEnabled($owner)) { return }
            $native = Read-RenameOwner 'verify_editor_focus'
            if ($native.surface -cne 'primary') { return }
            $focused = Read-TabFocus $owner -ObserveTransition
            if ($focused -and $focused.surface -ceq 'chrome' -and $focused.control_type -ceq 'ControlType.Edit' -and
                $focused.runtime_id -ceq $Editor.editor_id -and $focused.focus_hwnd -eq $Editor.focus.focus_hwnd) { $focused }
        }

        function Read-RenameMenuFocus([string]$Phase, [string]$MenuId, [IntPtr]$SamePopup = [IntPtr]::Zero) {
            $native = Read-RenameOwner $Phase
            if ($native.surface -ceq 'transition') { return }
            $foreground = [IntPtr]$native.foreground
            if ($SamePopup -ne [IntPtr]::Zero -and $foreground -ne $SamePopup) {
                if ($native.surface -ceq 'primary') { return }
                throw 'A different popup took foreground during the guarded Rename input retry.'
            }
            if ($SamePopup -ne [IntPtr]::Zero -and
                $native.foreground_class -cne 'Microsoft.UI.Content.PopupWindowSiteBridge') { return }
            if (![AvenPinnedInput]::IsDefaultInputDesktop() -or ![AvenPinnedInput]::IsWindowEnabled($owner) -or
                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                ![AvenPinnedInput]::IsWindowVisible($foreground) -or ![AvenPinnedInput]::IsWindowEnabled($foreground)) { return }
            $focused = Read-OwnedKeyboardFocus $owner
            if (!$focused -or $focused.foreground -ne $native.foreground -or
                $focused.element.Current.ProcessId -ne $browserPid) { return }
            $menuItem = $focused.element.Current
            if ($menuItem.Name -cne $renameLabel -or $menuItem.ControlType -ne $menuType -or
                $menuItem.IsOffscreen -or !$menuItem.IsEnabled -or !$menuItem.HasKeyboardFocus -or
                ($focused.element.GetRuntimeId() -join ',') -cne $MenuId -or
                [AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                [AvenPinnedInput]::GetAncestor($foreground, 3) -ne $owner -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $foreground) { return }
            $focus = [AvenPinnedInput]::FocusedWindow($foreground)
            if ($focus.ToInt64() -eq $focused.focus) {
                [ordered]@{ foreground = $foreground; focus = $focus; foreground_class = $native.foreground_class }
            }
        }

        function Open-RenameEditor($Scenario, $Original, [IntPtr]$Renderer, [string]$Token, [string[]]$Requests) {
            $Title = $Scenario.before
            $rowName = "$Title, selected"
            $native = Read-RenameOwner 'restore_original_page_before_right_click'
            if ($native.surface -cne 'primary') { throw 'The exact primary lost ownership before preparing the right-click.' }
            $focusBefore = Read-TabFocus $owner -ObserveTransition
            if (!$focusBefore -or $focusBefore.runtime_id -cne $Original.runtime_id -or
                $focusBefore.focus_hwnd -ne $Renderer.ToInt64()) {
                $draft = UIA-Item $Scenario.field $editType
                if (($draft.GetRuntimeId() -join ',') -cne $Original.runtime_id -or
                    [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or ![AvenPinnedInput]::IsWindowEnabled($owner)) {
                    throw 'The exact live Edit lost ownership before restoring focus for right-click.'
                }
                $draft.SetFocus()
                $focusBefore = Wait-SidebarPageFocus $owner $Scenario.field
            }
            if ($focusBefore.surface -cne 'page' -or $focusBefore.runtime_id -cne $Original.runtime_id -or
                $focusBefore.focus_hwnd -ne $Renderer.ToInt64() -or $focusBefore.native_child_hwnd -ne $Original.viewport_hwnd) {
                throw 'The right-click requires the original focused Chromium Edit and renderer.'
            }
            $null = Assert-RenamePage -Scenario $Scenario -Original $Original -Renderer $Renderer -Token $Token -Requests $Requests
            $ownerIdentity = $script:window.GetRuntimeId() -join ','
            $sameRowQuery = [Windows.Automation.AndCondition]::new(
                (Property ([Windows.Automation.AutomationElement]::NameProperty) $rowName),
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button)))
            # Restoring page focus can rebuild the selected row's Automation peer after an editor closes.
            $priorRow = [ordered]@{ runtime_id = $null; bounds = $null }
            $settled = Wait-For 'the same unique selected row on consecutive observations' {
                $previousId = $priorRow.runtime_id
                $previousBounds = $priorRow.bounds
                $priorRow.runtime_id = $null
                $priorRow.bounds = $null
                $native = Read-RenameOwner 'settle_selected_row_for_right_click'
                if ($native.surface -cne 'primary' -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or ![AvenPinnedInput]::IsWindowEnabled($owner)) { return }
                $focus = Read-TabFocus $owner -ObserveTransition
                if (!$focus -or $focus.surface -cne 'page' -or $focus.runtime_id -cne $Original.runtime_id -or
                    $focus.focus_hwnd -ne $Renderer.ToInt64() -or $focus.native_child_hwnd -ne $Original.viewport_hwnd -or
                    !(Saved-RenameEntry $Scenario '')) { return }
                $rows = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $sameRowQuery) |
                    Where-Object { $_.Current.ProcessId -eq $browserPid -and $_.Current.ItemStatus -ceq 'Selected' -and
                        !$_.Current.IsOffscreen -and $_.Current.IsEnabled })
                if ($rows.Count -ne 1) { return }
                $identity = $rows[0].GetRuntimeId() -join ','
                $rect = $rows[0].Current.BoundingRectangle
                if (!$identity -or $rect.IsEmpty -or $rect.Width -lt 2 -or $rect.Height -lt 2) { return }
                $priorRow.runtime_id = $identity
                $priorRow.bounds = $rect
                if ($identity -ceq $previousId -and $rect.Equals($previousBounds)) {
                    [ordered]@{ runtime_id = $identity; bounds = $rect; focus = $focus }
                }
            } -TimeoutSeconds 3
            $rowIdentity = $settled.runtime_id
            $bounds = $settled.bounds
            $focusBefore = $settled.focus
            $proof.last_settled_row = [ordered]@{ name = $rowName; runtime_id = $rowIdentity
                selected_tab = $Scenario.tab.id; bounds = $bounds.ToString() }
            $null = Assert-RenamePage -Scenario $Scenario -Original $Original -Renderer $Renderer -Token $Token -Requests $Requests
            $null = Read-RenameOwner 'send_right_click'
            $readPoint = {
                param([Windows.Point]$At)
                $x = [int]$At.X
                $y = [int]$At.Y
                $hitWindow = [AvenPinnedInput]::PhysicalHitWindow($x, $y)
                $hitPid = [AvenPinnedInput]::Owner($hitWindow)
                $site = [AvenPinnedInput]::IslandHit($owner, $browserPid, $x, $y)
                $targetClass = if ($hitPid -eq $browserPid) { [AvenPinnedInput]::ClassName($hitWindow) }
                $siteClass = if ($site -ne [IntPtr]::Zero) { [AvenPinnedInput]::ClassName($site) }
                $observation = [ordered]@{ x = $x; y = $y; target_hwnd = $hitWindow.ToInt64()
                    target_pid = $hitPid; island_hwnd = $site.ToInt64()
                    owned_target_class = $targetClass; island_class = $siteClass
                    ancestry = [Collections.Generic.List[object]]::new()
                    separate_row_id = $null; eligible = $false; reason = 'no_owned_island_hit' }
                if ($site -eq [IntPtr]::Zero -or ![AvenPinnedInput]::IsDefaultInputDesktop()) { return $observation }
                try {
                    $hit = [Windows.Automation.AutomationElement]::FromPoint($At)
                    $walker = [Windows.Automation.TreeWalker]::RawViewWalker
                    $observation.reason = 'exact_row_absent_from_owned_UIA_ancestry'
                    for ($depth = 0; $depth -lt 8 -and $hit -and $hit.Current.ProcessId -eq $browserPid; $depth++) {
                        $control = $hit.Current
                        $hitIdentity = $hit.GetRuntimeId() -join ','
                        $observation.ancestry.Add([ordered]@{ name = $control.Name; runtime_id = $hitIdentity
                            type = $control.ControlType.ProgrammaticName; hwnd = $control.NativeWindowHandle
                            visible = !$control.IsOffscreen; enabled = $control.IsEnabled; status = $control.ItemStatus })
                        if ($hitIdentity -ceq $rowIdentity) {
                            $observation.eligible = $control.Name -ceq $rowName -and $control.ItemStatus -ceq 'Selected' -and
                                $control.ControlType -eq [Windows.Automation.ControlType]::Button -and
                                !$control.IsOffscreen -and $control.IsEnabled -and $control.BoundingRectangle.Contains($At)
                            $observation.reason = if ($observation.eligible) { 'exact_selected_row' } else { 'exact_row_ineligible' }
                            break
                        }
                        $hit = $walker.GetParent($hit)
                    }
                    # At this boundary UIA may return only the native SiteBridge, before its logical row tree.
                    $chain = $observation.ancestry
                    if ($observation.reason -ceq 'exact_row_absent_from_owned_UIA_ancestry' -and $chain.Count -eq 2 -and
                        $hitWindow -eq $site -and $hitPid -eq $browserPid -and $ownerIdentity -and
                        $chain[0].type -ceq 'ControlType.Pane' -and !$chain[0].name -and $chain[0].visible -and
                        $chain[0].enabled -and $chain[0].hwnd -eq $site.ToInt64() -and
                        $chain[1].type -ceq 'ControlType.Window' -and $chain[1].hwnd -eq $owner.ToInt64() -and
                        $chain[1].runtime_id -ceq $ownerIdentity -and $chain[1].visible -and $chain[1].enabled) {
                        $selected = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $sameRowQuery) |
                            Where-Object { $_.Current.ProcessId -eq $browserPid -and $_.Current.ItemStatus -ceq 'Selected' -and
                                !$_.Current.IsOffscreen -and $_.Current.IsEnabled -and $_.Current.BoundingRectangle.Contains($At) })
                        $observation.reason = 'no_unique_owned_selected_row_under_site_bridge'
                        if ($selected.Count -eq 1) {
                            $observation.separate_row_id = $selected[0].GetRuntimeId() -join ','
                            if ($observation.separate_row_id -ceq $rowIdentity -and
                                $selected[0].Current.BoundingRectangle.Equals($bounds)) {
                                $observation.eligible = $true
                                $observation.reason = 'exact_site_bridge_and_owned_selected_row_bounds'
                            }
                        }
                    }
                } catch [Windows.Automation.ElementNotAvailableException] {
                    $observation.reason = 'UIA_element_retired'
                }
                $observation
            }
            $chosen = $null
            foreach ($fraction in @(0.5, 0.25, 0.4, 0.6, 0.75)) {
                $point = [Windows.Point]::new([Math]::Floor($bounds.X + $bounds.Width * $fraction),
                    [Math]::Floor($bounds.Y + $bounds.Height / 2))
                $observation = & $readPoint $point
                $proof.last_pointer_probe = $observation
                if (!$chosen -and $observation.eligible) { $chosen = $observation }
            }
            if (!$chosen) { throw 'No interior point proved exact native and UI Automation ownership of the selected row.' }
            $x = $chosen.x
            $y = $chosen.y
            $point = [Windows.Point]::new($x, $y)
            $island = [IntPtr]$chosen.island_hwnd
            $hitRow = [Func[bool]]{
                $observed = & $readPoint $point
                $proof.last_pointer_probe = $observed
                return $observed.eligible -and $observed.island_hwnd -eq $island.ToInt64()
            }
            $sent = [AvenPinnedInput]::RightClickIsland($owner, $browserPid, $island, $x, $y, $hitRow)
            $opening = [ordered]@{ input = 'native_right_click'; sent = $sent; menu = $renameLabel
                owner_hwnd = $owner.ToInt64(); island_hwnd = $island.ToInt64(); pid = $browserPid
                row = $rowName; row_runtime_id = $rowIdentity; selected_tab = $Scenario.tab.id
                x = $x; y = $y; hit_evidence = $chosen.reason; focus_before = $focusBefore }
            $proof.right_clicks.Add($opening)
            $item = Wait-For 'the owned Rename context menu item' {
                $native = Read-RenameOwner 'await_rename_menu'
                if ($native.surface -ceq 'transition') { return }
                $foreground = [IntPtr]$native.foreground
                $roots = @($script:window)
                if ($foreground -ne $owner) {
                    $roots = @([Windows.Automation.AutomationElement]::FromHandle($foreground)) + $roots
                }
                foreach ($menuRoot in $roots) {
                    if (!$menuRoot -or $menuRoot.Current.ProcessId -ne $browserPid) { continue }
                    $item = Find-Named -Root $menuRoot -Name $renameLabel -Type $menuType
                    if ($item -and $item.Current.ProcessId -eq $browserPid -and
                        $item.Current.IsEnabled -and !$item.Current.IsOffscreen) { return $item }
                }
            }
            $menuId = $item.GetRuntimeId() -join ','
            if (!$menuId) { throw 'The owned Rename item has no Automation identity.' }
            $native = Read-RenameOwner 'before_menu_item_focus'
            if ($native.surface -ceq 'transition') { throw 'The owned Rename menu lost foreground before focusing its item.' }
            $item.SetFocus()
            $menu = Wait-For 'exact native Rename menu keyboard focus' {
                Read-RenameMenuFocus 'send_menu_enter' $menuId
            }
            $attempt = [ordered]@{ kind = $Scenario.kind; item_runtime_id = $menuId; input = 'Enter'
                foreground = $menu.foreground.ToInt64(); focus_hwnd = $menu.focus.ToInt64()
                foreground_class = $menu.foreground_class; status = 'guarded' }
            $proof.menu_enter_attempts.Add($attempt)
            try {
                [AvenPinnedInput]::PressEnter($menu.foreground, $browserPid, $menu.focus)
                $attempt.status = 'sent'
            } catch [Management.Automation.MethodInvocationException] {
                $failure = $_.Exception.InnerException
                if ($failure -isnot [InvalidOperationException] -or
                    $failure.Message -cne 'The exact pinned window lost foreground or focus before key input.') { throw }
                $attempt.status = 'pre_injection_refused'
                if ($Scenario.kind -cne 'root' -or
                    $menu.foreground_class -cne 'Microsoft.UI.Content.PopupWindowSiteBridge') { throw }
                $menuRetry = Wait-For 'the same owned root Rename popup and focused item to settle' {
                    Read-RenameMenuFocus -Phase 'retry_root_menu_enter' -MenuId $menuId -SamePopup $menu.foreground
                } -TimeoutSeconds 2
                $retry = [ordered]@{ kind = $Scenario.kind; item_runtime_id = $menuId; input = 'Enter'
                    foreground = $menuRetry.foreground.ToInt64(); focus_hwnd = $menuRetry.focus.ToInt64()
                    foreground_class = $menuRetry.foreground_class; status = 'guarded_retry' }
                $proof.menu_enter_attempts.Add($retry)
                [AvenPinnedInput]::PressEnter($menuRetry.foreground, $browserPid, $menuRetry.focus)
                $retry.status = 'sent'
            }
            Wait-For "focused inline Rename $Title" {
                $native = Read-RenameOwner 'await_inline_editor_after_enter'
                if ($native.surface -cne 'primary') { return }
                $inputField = Find-RenameEditor $Title
                $focused = Read-TabFocus $owner -ObserveTransition
                if (!$inputField -or !$focused -or $focused.surface -cne 'chrome' -or
                    $focused.control_type -cne 'ControlType.Edit' -or ($inputField.GetRuntimeId() -join ',') -cne $focused.runtime_id) { return }
                $rect = $inputField.Current.BoundingRectangle
                if ($rect.IsEmpty -or !$bounds.Contains($rect) -or (Field-Value $inputField) -cne $Title) {
                    throw 'The focused editor did not keep the current title in the same row.'
                }
                [ordered]@{ label = "Rename $Title"; editor_id = $focused.runtime_id; focus = $focused
                    row_id = $rowIdentity; menu_id = $menuId; initial_value = $Title }
            }
        }

        function Send-RenameInput($Editor, [string]$Key, [string]$Text) {
            $focused = Read-RenameFocus $Editor
            if (!$focused) { throw 'The exact inline Edit lost native keyboard ownership.' }
            $nativeOwner = Read-RenameOwner "editor_input_$Key"
            if ($nativeOwner.surface -cne 'primary' -or $nativeOwner.focus_hwnd -ne $focused.focus_hwnd) {
                throw 'The exact inline Edit lost native keyboard ownership before input.'
            }
            $native = [IntPtr]$focused.focus_hwnd
            switch ($Key) {
                'text' {
                    Press '^a'
                    if (!(Read-RenameFocus $Editor)) { throw 'Selecting the title lost the exact editor.' }
                    Press $Text
                    Wait-For 'the typed text in the original WinUI Edit' {
                        $field = Find-Named -Root $script:window -Name $Editor.label -Type $editType
                        if ($field -and (Read-RenameFocus $Editor) -and (Field-Value $field) -ceq $Text) { $true }
                    } | Out-Null
                }
                'Enter' { [AvenPinnedInput]::PressEnter($owner, $browserPid, $native) }
                'Escape' { [AvenPinnedInput]::PressEscape($owner, $browserPid, $native) }
                'Tab' { [AvenPinnedInput]::PressTab($owner, $browserPid, $native, $false) }
            }
        }

        function Wait-RenameResult($Scenario, $Editor, [string]$Title, [string]$SavedTitle, [switch]$Blur) {
            Wait-For "settled selected $Title row and saved rename" {
                $native = Read-RenameOwner 'await_saved_row'
                if ($native.surface -cne 'primary' -or
                    (Find-Named -Root $script:window -Name $Editor.label -Type $editType) -or
                    (Find-Named -Root $script:window -Name $errorLabel -Type $statusType)) { return }
                $row = Sidebar-Button "$Title, selected"
                $focused = Read-TabFocus $owner -ObserveTransition
                $saved = Saved-RenameEntry $Scenario $SavedTitle
                if (!$row -or !$focused -or !$saved -or $row.Current.ItemStatus -cne 'Selected' -or
                    ($row.GetRuntimeId() -join ',') -cne $Editor.row_id) { return }
                if (($Blur -and $focused.runtime_id -notin @($Editor.editor_id, $Editor.row_id)) -or
                    (!$Blur -and $focused.surface -ceq 'chrome' -and $focused.runtime_id -ceq $Editor.row_id)) {
                    [ordered]@{ focus = $focused; saved = $saved }
                }
            }
        }

        function Assert-RenamePage($Scenario, $Original, [IntPtr]$Renderer, [string]$Token, [string[]]$Requests) {
            $same = Read-SidebarPage $owner $Scenario.field
            $state = Fixture-State
            $observed = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
            if ($same.viewport_hwnd -ne $Original.viewport_hwnd -or $same.runtime_id -cne $Original.runtime_id -or
                $same.value -cne $Original.value -or [AvenPinnedInput]::Owner($Renderer) -ne $browserPid -or
                [AvenPinnedInput]::ClassName($Renderer) -cne 'Chrome_RenderWidgetHostHWND' -or
                [AvenPinnedInput]::GetParent($Renderer) -ne [IntPtr]$Original.viewport_hwnd -or
                ![AvenPinnedInput]::IsWindowVisible($Renderer) -or ($state.loads.($Scenario.key) -join ',') -cne $Token -or
                $state.events -ccontains "/event/retired/$($Scenario.key)/$Token/" -or
                $state.events -cnotcontains "/event/storage/$($Scenario.key)/$Token/$($Scenario.marker)|$($Scenario.marker)" -or
                ($observed -join '|') -cne ($Requests -join '|')) {
                throw "Rename changed the original $($Scenario.kind) renderer, draft, document, profile marker, or requests."
            }
            [ordered]@{ page = $same; renderer_hwnd = $Renderer.ToInt64(); document = $Token; requests = $observed }
        }

        function Invoke-RenameFixtureRow([string]$RowName) {
            $row = Wait-For "the owned inactive $RowName" {
                $native = Read-RenameOwner 'find_fixture_row_setup'
                if ($native.surface -ceq 'primary') { Sidebar-Button $RowName }
            }
            $rowId = $row.GetRuntimeId() -join ','
            $current = $row.Current
            if (!$rowId -or $current.Name -cne $RowName -or
                $current.ProcessId -ne $browserPid -or $current.ControlType -ne [Windows.Automation.ControlType]::Button -or
                $current.IsOffscreen -or !$current.IsEnabled -or $current.ItemStatus -ceq 'Selected') {
                throw 'The exact inactive fixture row is not an enabled owned Button.'
            }
            $invoke = $row.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
            $visible = Sidebar-Button $RowName
            $native = Read-RenameOwner 'invoke_fixture_row_setup'
            if (!$visible -or ($visible.GetRuntimeId() -join ',') -cne $rowId -or
                !$visible.Current.IsEnabled -or $visible.Current.ItemStatus -ceq 'Selected' -or
                $native.surface -cne 'primary' -or [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                ![AvenPinnedInput]::IsWindowEnabled($owner) -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                [IntPtr]$script:window.Current.NativeWindowHandle -ne $owner -or
                $script:window.Current.ProcessId -ne $browserPid -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $owner) {
                throw 'The fixture setup Button changed owner or identity before invocation.'
            }
            $invoke.Invoke()
            [ordered]@{ method = 'owned_UIA_InvokePattern'; name = $RowName
                row_runtime_id = $rowId; owner_hwnd = $owner.ToInt64(); browser_pid = $browserPid }
        }

        foreach ($scenario in $scenarios) {
            $step = [ordered]@{}
            $proof.cases[$scenario.kind] = $step
            if ($scenario.kind -ceq 'folder') {
                Show-Space -Key work -Ordinal 2 -CurrentField 'Personal Draft field'
            } elseif ($scenario.kind -ceq 'root') {
                $step.selection_setup = Invoke-RenameFixtureRow 'Sidebar Root Pin'
            }
            $step.initial = Wait-For "initial selected $($scenario.kind) Swift placement" {
                Saved-RenameEntry $scenario ''
            }
            if ($scenario.kind -cne 'root') {
                Marker $scenario.key empty
                Invoke-Item "Save $($scenario.marker) marker" ([Windows.Automation.ControlType]::Button)
            }
            Marker $scenario.key $scenario.marker
            Edit $scenario.field 'live rename draft'
            $native = Wait-SidebarPageFocus $owner $scenario.field
            $page = Read-SidebarPage $owner $scenario.field
            $renderer = [IntPtr]$native.focus_hwnd
            $state = Fixture-State
            $token = $state.loads.($scenario.key) -join ','
            $requests = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
            if ($token -cnotmatch '^[0-9a-f]{32}$' -or $native.runtime_id -cne $page.runtime_id -or
                $native.native_child_hwnd -ne $page.viewport_hwnd -or $page.value -cne 'live rename draft' -or
                @($requests | Where-Object { $_ -ceq "/$($scenario.key)" }).Count -ne 1) {
                throw "Expected one live selected $($scenario.kind) fixture document and draft."
            }
            $step.original = Assert-RenamePage -Scenario $scenario -Original $page -Renderer $renderer -Token $token -Requests $requests

            if ($scenario.kind -ceq 'ordinary') {
                $before = Saved-Workspace -Digest
                $step.escape_editor = Open-RenameEditor -Scenario $scenario -Original $page -Renderer $renderer -Token $token -Requests $requests
                Send-RenameInput -Editor $step.escape_editor -Key text -Text 'canceled title'
                Send-RenameInput $step.escape_editor Escape
                $step.escape = Wait-RenameResult -Scenario $scenario -Editor $step.escape_editor -Title $scenario.before -SavedTitle ''
                if ((Saved-Workspace -Digest) -cne $before) { throw 'Escape wrote to the disposable Workspace.' }
                $step.escape_page = Assert-RenamePage -Scenario $scenario -Original $page -Renderer $renderer -Token $token -Requests $requests
            }

            $step.editor = Open-RenameEditor -Scenario $scenario -Original $page -Renderer $renderer -Token $token -Requests $requests
            $text = '  ' + $scenario.after + '  '
            Send-RenameInput -Editor $step.editor -Key text -Text $text
            if ($scenario.kind -ceq 'ordinary') {
                $before = Saved-Workspace -Digest
                $deny = [IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                try {
                    Send-RenameInput $step.editor Enter
                    $step.denied = Wait-For 'save failure with original focused, untrimmed rename draft' {
                        $focus = Read-RenameFocus $step.editor
                        $field = Find-RenameEditor $scenario.before
                        $status = Find-Named -Root $script:window -Name $errorLabel -Type $statusType
                        if ($focus -and $field -and $status -and $status.Current.ProcessId -eq $browserPid -and
                            !$status.Current.IsOffscreen -and (Field-Value $field) -ceq $text) {
                            [ordered]@{ label = $status.Current.Name; draft = (Field-Value $field); focus = $focus
                                workspace_sha256 = (Saved-Workspace -Digest) }
                        }
                    }
                    if ($step.denied.workspace_sha256 -cne $before -or !(Saved-RenameEntry $scenario '')) {
                        throw 'A refused rename changed the original title or Workspace bytes.'
                    }
                    $step.denied_page = Assert-RenamePage -Scenario $scenario -Original $page -Renderer $renderer -Token $token -Requests $requests
                } finally { $deny.Dispose() }
            }
            $decision = if ($scenario.kind -ceq 'root') { 'Tab' } else { 'Enter' }
            $step.decision = $decision
            Send-RenameInput $step.editor $decision
            $step.committed = Wait-RenameResult -Scenario $scenario -Editor $step.editor -Title $scenario.after -SavedTitle $scenario.after -Blur:($decision -ceq 'Tab')
            $step.retained = Assert-RenamePage -Scenario $scenario -Original $page -Renderer $renderer -Token $token -Requests $requests
            Edit $scenario.field ''
        }

        Close-PlacementRestart
        Start-Browser
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        foreach ($scenario in @($scenarios[2], $scenarios[1], $scenarios[0])) {
            $selectionSetup = $null
            if ($scenario.kind -ceq 'folder') {
                $selectionSetup = Invoke-RenameFixtureRow $scenario.after
            } elseif ($scenario.kind -ceq 'ordinary') {
                Show-Space -Key personal -Ordinal 1 -CurrentField 'Work Draft field'
            }
            Marker $scenario.key $scenario.marker
            $saved = Wait-For "restored $($scenario.kind) title scope and selected row" {
                $entry = Saved-RenameEntry $scenario $scenario.after
                $row = Sidebar-Button "$($scenario.after), selected"
                if ($entry -and $row -and $row.Current.ItemStatus -ceq 'Selected') { $entry }
            }
            $state = Fixture-State
            $documents = @($state.loads.($scenario.key))
            $page = Read-SidebarPage $owner $scenario.field
            if ($documents.Count -ne 2 -or $documents[0] -cne $proof.cases[$scenario.kind].original.document -or
                $documents[1] -ceq $documents[0] -or $page.value -cne '') {
                throw "The restored $($scenario.kind) row did not open one fresh document with an empty draft."
            }
            $restored = [ordered]@{ saved = $saved; document = $documents[1]; page = $page }
            if ($selectionSetup) { $restored.selection_setup = $selectionSetup }
            $proof.restored[$scenario.kind] = $restored
        }
        $report.processes = @(Process-Roles)
        Close-PlacementRestart
        $proof.status = 'verified'
        $report.checks.Add('Native inline Rename kept each selected live draft. Escape and a denied save preserved Workspace bytes. Enter retry, Tab blur, and relaunch verified ordinary, root and folder titles.')
    }

        function Require-PinCaptureOwner([string]$tool) {
            $file = Get-Item -LiteralPath $tool -Force
            $identity = Get-CimInstance Win32_Process -Filter "ProcessId=$browserPid"
            if ($tool.StartsWith('\\') -or $file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                (Get-FileHash -LiteralPath $tool).Hash -ine $CaptureHelperSha256 -or
                !$identity -or $identity.ExecutablePath -ine $exe -or !$identity.CommandLine.Contains($data) -or
                $script:browser.HasExited -or $script:browser.Id -ne $browserPid -or
                [AvenPinnedInput]::Owner($owner) -ne $browserPid -or [AvenPinnedInput]::GetAncestor($owner,2) -ne $owner -or
                [AvenPinnedInput]::ClassName($owner) -cne 'AvenPrimaryIslandWindow' -or
                ![AvenPinnedInput]::IsWindowVisible($owner) -or ![AvenPinnedInput]::IsWindowEnabled($owner) -or
                [AvenPinnedInput]::IsIconic($owner) -or [AvenPinnedInput]::GetForegroundWindow() -ne $owner) {
                throw 'The optional Pin capture lost its exact local helper, fixture executable, profile or visible primary owner.'
            }
        }

        function Save-PinCapture([ValidateSet('sidebar-essentials','sidebar-saved-tiff','sidebar-essential-rename','sidebar-unloaded-essential-rename','sidebar-page-refusal','sidebar-page-focus-refusal','sidebar-reorder-initial')][string]$Stem = 'sidebar-essentials') {
            if (!$CaptureHelper) { return }
            $tool = (Resolve-Path -LiteralPath $CaptureHelper).ProviderPath
            Require-PinCaptureOwner $tool
            $bmp = Join-Path $temp ($Stem+'.bmp')
            $png = Join-Path $run ($Stem+'.png')
            if ((Test-Path -LiteralPath $bmp) -or (Test-Path -LiteralPath $png)) { throw 'The optional Pin capture output is not fresh.' }
            $arguments = '{0} {1} "{2}" "{3}"' -f $owner.ToInt64(),$browserPid,$exe,$bmp
            $start = [Diagnostics.ProcessStartInfo]::new($tool,$arguments)
            $start.UseShellExecute=$false; $start.CreateNoWindow=$true
            $start.RedirectStandardOutput=$true; $start.RedirectStandardError=$true
            $capture = [Diagnostics.Process]::Start($start)
            $stdout = $capture.StandardOutput.ReadToEndAsync(); $stderr = $capture.StandardError.ReadToEndAsync()
            try {
                $capture.WaitForExit()
                $output = $stdout.GetAwaiter().GetResult(); $errors = $stderr.GetAwaiter().GetResult()
                if ($capture.ExitCode -ne 0) { throw "The optional owned Pin capture failed: $errors" }
            } finally { if (!$capture.HasExited) { $capture.WaitForExit() }; $capture.Dispose() }
            Require-PinCaptureOwner $tool
            $image = [Drawing.Bitmap]::new($bmp)
            try {
                $stream = [IO.File]::Open($png,[IO.FileMode]::CreateNew)
                try { $image.Save($stream,[Drawing.Imaging.ImageFormat]::Png) } finally { $stream.Dispose() }
            } finally { $image.Dispose() }
            [ordered]@{artifact=($Stem+'.png');sha256=(Get-FileHash -LiteralPath $png).Hash;
                owner=$owner.ToInt64();pid=$browserPid;helper_sha256=$CaptureHelperSha256;stdout=$output;input_injected=$false}
        }

        function Pin-PixelDigest([Drawing.Bitmap]$Image) {
            $locked=$null;$hash=[Security.Cryptography.SHA256]::Create()
            try {
                $locked=$Image.LockBits([Drawing.Rectangle]::new(0,0,$Image.Width,$Image.Height),
                    [Drawing.Imaging.ImageLockMode]::ReadOnly,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
                $row=[byte[]]::new($Image.Width*4)
                for($y=0;$y -lt $Image.Height;++$y){
                    [Runtime.InteropServices.Marshal]::Copy([IntPtr]::Add($locked.Scan0,$y*$locked.Stride),$row,0,$row.Length)
                    $null=$hash.TransformBlock($row,0,$row.Length,$row,0)
                }
                $null=$hash.TransformFinalBlock([byte[]]::new(0),0,0)
                ([BitConverter]::ToString($hash.Hash)).Replace('-','')
            } finally { if($locked){$Image.UnlockBits($locked)};$hash.Dispose() }
        }

        function Record-PinMotion([ValidateSet('space-work','space-personal','sidebar-hide','sidebar-show','demo-selected-b-pins','demo-background-a-essential','demo-tile-reorder','demo-page-ghost')][string]$Stem,
            [scriptblock]$Action, [switch]$OwnedDrag, [Collections.Generic.List[object]]$Clips = $proof.motion) {
            if (($Stem.StartsWith('demo-', [StringComparison]::Ordinal) -ne [bool]$OwnedDrag) -or
                ($OwnedDrag -and (!$PinnedSidebarReorder -or !$CaptureMotion))) { throw 'Owned drag recording requires its exact Reorder action and mode.' }
            $tool=(Resolve-Path -LiteralPath $CaptureHelper).ProviderPath
            Require-PinCaptureOwner $tool
            if(![AvenPinnedInput]::IsDefaultInputDesktop() -or ![Diagnostics.Stopwatch]::IsHighResolution){
                throw 'Motion requires the exact default input desktop and high-resolution counter.'
            }
            $directory=Join-Path $run ($Stem+'-motion')
            if(Test-Path -LiteralPath $directory){throw 'The owned motion directory is not fresh.'}
            $clip=[ordered]@{artifact=($Stem+'-motion');owner=$owner.ToInt64();pid=$browserPid;helper_sha256=$CaptureHelperSha256;
                status='starting';qpc_frequency=[Diagnostics.Stopwatch]::Frequency;frames=@();input_from_recorder=$false}
            $Clips.Add($clip)
            $watchCompletion = $OwnedDrag -and $PinnedSidebarReorderMode -ceq 'PlacementDemo'
            if ($watchCompletion) { $clip.action_returned_successfully=$false; $clip.owner_verified_after_action=$false }
            $capture=$null;$tail=$null;$lineTask=$null;$failure=$null
            $lines=[Collections.Generic.List[string]]::new()
            try {
                $mode=if($OwnedDrag){'--motion-owned-drag'}else{'--motion'}
                $arguments='{0} {1} "{2}" "{3}" {4}' -f $owner.ToInt64(),$browserPid,$exe,$directory,$mode
                $start=[Diagnostics.ProcessStartInfo]::new($tool,$arguments)
                $start.UseShellExecute=$false;$start.CreateNoWindow=$true
                $start.RedirectStandardOutput=$true;$start.RedirectStandardError=$true
                $capture=[Diagnostics.Process]::Start($start)
                $clip.recorder_pid=$capture.Id;$clip.started_utc=$capture.StartTime.ToUniversalTime().ToString('o')
                $stderr=$capture.StandardError.ReadToEndAsync();$lineTask=$capture.StandardOutput.ReadLineAsync()
                $startup=[Diagnostics.Stopwatch]::StartNew();$ready=$false
                while(!$ready -and $startup.ElapsedMilliseconds -lt 2000){
                    if($script:browser.HasExited -or [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or
                        ![AvenPinnedInput]::IsDefaultInputDesktop()){throw 'The exact owner lost foreground/default desktop before READY.'}
                    if($lineTask.IsCompleted){
                        $line=$lineTask.GetAwaiter().GetResult();$lineTask=$null
                        if($null -eq $line){throw 'The recorder ended before READY.'}
                        $lines.Add($line)
                        if($line -ceq 'READY'){$ready=$true}else{$lineTask=$capture.StandardOutput.ReadLineAsync()}
                    }else{Start-Sleep -Milliseconds 10}
                }
                if(!$ready){throw 'The recorder did not report READY within the startup observation budget.'}
                $clip.ready_utc=[DateTime]::UtcNow.ToString('o');$tail=$capture.StandardOutput.ReadToEndAsync()
                $timeline=Join-Path $directory 'frames.csv';$first=$null
                while(!$first -and $startup.ElapsedMilliseconds -lt 2000){
                    if($capture.HasExited -or $script:browser.HasExited -or [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or
                        ![AvenPinnedInput]::IsDefaultInputDesktop()){throw 'The same recorder or exact owned foreground became unavailable before the first complete frame.'}
                    if(Test-Path -LiteralPath $timeline -PathType Leaf){
                        $stream=[IO.File]::Open($timeline,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                        $reader=[IO.StreamReader]::new($stream)
                        try{$text=$reader.ReadToEnd()}finally{$reader.Dispose()}
                        if($text -cmatch '\Aframe,compositor_qpc_100ns,elapsed_us,width,height\r?\n0,([0-9]+),([0-9]+),([0-9]+),([0-9]+)\r?\n'){
                            $first=[ordered]@{frame=0;compositor_qpc_100ns=[long]$Matches[1];elapsed_us=[long]$Matches[2];
                                width=[int]$Matches[3];height=[int]$Matches[4]}
                        }
                    }
                    if(!$first){Start-Sleep -Milliseconds 10}
                }
                if(!$first -or $first.compositor_qpc_100ns -le 0 -or $first.width -le 0 -or $first.height -le 0){throw 'No complete before-frame arrived within the startup observation budget.'}
                $clip.before_frame=$first
                Require-PinCaptureOwner $tool
                if($capture.HasExited -or ![AvenPinnedInput]::IsDefaultInputDesktop()){
                    throw 'The same recorder or exact default input desktop became unavailable before the action.'
                }
                $clip.action_start_utc=[DateTime]::UtcNow.ToString('o')
                $clip.action_start_qpc_100ns=[long][Math]::Floor([decimal][Diagnostics.Stopwatch]::GetTimestamp()*10000000/$clip.qpc_frequency)
                $recordActionFailure=$null
                try{$clip.action=& $Action;if($watchCompletion){$clip.action_returned_successfully=$true}}
                catch{$recordActionFailure=$_;throw}
                finally{
                    $clip.action_end_qpc_100ns=[long][Math]::Floor([decimal][Diagnostics.Stopwatch]::GetTimestamp()*10000000/$clip.qpc_frequency)
                    $clip.action_end_utc=[DateTime]::UtcNow.ToString('o')
                    if($OwnedDrag){
                        try{
                            $completionDirectory=Get-Item -LiteralPath $directory -Force
                            if(!$completionDirectory.PSIsContainer -or ($completionDirectory.Attributes -band [IO.FileAttributes]::ReparsePoint)){
                                throw 'Action completion lost its plain owned directory.'
                            }
                            $completionPending=Join-Path $directory 'action-end.qpc.pending'
                            $completionPath=Join-Path $directory 'action-end.qpc'
                            $completionBytes=[Text.Encoding]::ASCII.GetBytes($clip.action_end_qpc_100ns.ToString('D',[Globalization.CultureInfo]::InvariantCulture)+"`n")
                            if($clip.action_end_qpc_100ns -le 0 -or $completionBytes.Length -lt 2 -or $completionBytes.Length -gt 20){throw 'Action completion is outside canonical positive int64 bounds.'}
                            $completionStream=[IO.File]::Open($completionPending,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                            try{$completionStream.Write($completionBytes,0,$completionBytes.Length);$completionStream.Flush($true)}finally{$completionStream.Dispose()}
                            [IO.File]::Move($completionPending,$completionPath)
                            $clip.action_completion=[ordered]@{artifact='action-end.qpc';qpc_100ns=$clip.action_end_qpc_100ns;
                                bytes=$completionBytes.Length;sha256=(Get-FileHash -LiteralPath $completionPath).Hash;published=$true}
                        }catch{
                            $clip.action_completion_error=$_.Exception.Message
                            if(!$recordActionFailure){throw}
                        }
                    }
                }
            } catch {$failure=$_;$clip.error=$_.Exception.Message;throw}
            finally {
                if($capture){
                    try {
                        $capture.WaitForExit()
                        if($lineTask){$line=$lineTask.GetAwaiter().GetResult();if($null -ne $line){$lines.Add($line)}}
                        if(!$tail){$tail=$capture.StandardOutput.ReadToEndAsync()}
                        $clip.stdout=($lines -join "`n")+"`n"+$tail.GetAwaiter().GetResult()
                        $clip.stderr=$stderr.GetAwaiter().GetResult();$clip.exit_code=$capture.ExitCode
                        $clip.terminal_utc=[DateTime]::UtcNow.ToString('o')
                        if($OwnedDrag -and $clip.exit_code -eq 5 -and $clip.stderr -cmatch 'UNVERIFIED:'){
                            $clip.status='unverified_capability'
                            throw 'Owned-secondary drag capture is unavailable on this Windows capability; no rendered ghost pass is established.'
                        }
                        Require-PinCaptureOwner $tool
                        if($watchCompletion){$clip.owner_verified_after_action=$clip.action_returned_successfully -and !$failure}
                        $directoryInfo=Get-Item -LiteralPath $directory -Force
                        if(!$directoryInfo.PSIsContainer -or ($directoryInfo.Attributes -band [IO.FileAttributes]::ReparsePoint)){
                            throw 'The owned motion directory became a reparse point or non-directory.'
                        }
                        $timeline=Join-Path $directory 'frames.csv';$rows=@(Import-Csv -LiteralPath $timeline)
                        $raw=@(Get-ChildItem -LiteralPath $directory -Filter 'frame-*.bmp' -File)
                        $frameLimit=if($OwnedDrag){128}else{48}
                        if(!$rows.Count -or $rows.Count -gt $frameLimit -or $rows.Count -ne $raw.Count){throw 'The bounded native timeline and raw-frame count differ.'}
                        $clip.timeline_sha256=(Get-FileHash -LiteralPath $timeline).Hash
                        if($OwnedDrag){
                            $scenePath=Join-Path $directory 'scenes.csv';$sceneFile=Get-Item -LiteralPath $scenePath -Force
                            if($sceneFile.PSIsContainer -or ($sceneFile.Attributes -band [IO.FileAttributes]::ReparsePoint)){
                                throw 'The owned secondary-scene manifest is not a regular file.'
                            }
                            $scenes=@(Import-Csv -LiteralPath $scenePath)
                            if($scenes.Count -ne $rows.Count -or !$clip.action.ghost_hwnd -or !$clip.action.ghost_generation){
                                throw 'The scene timeline differs from the frames or lacks its exact held ghost identity.'
                            }
                            $stable=0
                            for($i=0;$i -lt $scenes.Count;++$i){
                                $scene=$scenes[$i];$same=$true
                                if($scene.frame -cne [string]$i){throw 'Secondary-scene frame order is invalid.'}
                                foreach($moment in @('before','during','after')){
                                    $hwnd=[string]$scene.('ghost_'+$moment);$generation=[string]$scene.('generation_'+$moment)
                                    if($hwnd -cnotmatch '^[0-9]+$' -or $generation -cnotmatch '^[0-9]+$' -or
                                        (([long]$hwnd -eq 0) -ne ([long]$generation -eq 0)) -or
                                        ([long]$hwnd -ne 0 -and ([long]$hwnd -ne [long]$clip.action.ghost_hwnd -or
                                            [long]$generation -ne [long]$clip.action.ghost_generation))){
                                        throw 'The compositor frame observed a different or unqualified secondary ghost identity.'
                                    }
                                    if([long]$hwnd -eq 0){$same=$false}
                                }
                                if($same){++$stable}
                            }
                            if(!$stable){throw 'No frame had the exact held ghost in all three native scene observations.'}
                            $clip.secondary_scene_sha256=(Get-FileHash -LiteralPath $scenePath).Hash
                            $clip.secondary_scene=$scenes;$clip.stable_owned_scene_frames=$stable
                            $clip.secondary_scene_limit='Native scene observations are non-atomic; rendered ghost pixels still require review of the same WGC frames.'
                        }
                        for($i=0;$i -lt $rows.Count;++$i){
                            $row=$rows[$i]
                            if($row.frame -cne [string]$i -or [long]$row.compositor_qpc_100ns -le 0 -or
                                ($i -gt 0 -and [long]$row.compositor_qpc_100ns -le [long]$rows[$i-1].compositor_qpc_100ns)){
                                throw 'The native frame sequence or compositor timestamps are invalid.'
                            }
                            $name='frame-{0:D4}' -f $i;$bmp=Join-Path $directory ($name+'.bmp');$png=Join-Path $directory ($name+'.png')
                            $file=Get-Item -LiteralPath $bmp -Force
                            if($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'A raw motion frame is not an owned regular file.'}
                            $rawHash=(Get-FileHash -LiteralPath $bmp).Hash;$image=[Drawing.Bitmap]::new($bmp)
                            try {
                                if($image.Width -ne [int]$row.width -or $image.Height -ne [int]$row.height){throw 'Native CSV and image dimensions differ.'}
                                $pixels=Pin-PixelDigest $image
                                $stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew)
                                try{$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}
                                $decoded=[Drawing.Bitmap]::new($png)
                                try{
                                    if($decoded.Width -ne $image.Width -or $decoded.Height -ne $image.Height -or
                                        (Pin-PixelDigest $decoded) -cne $pixels){throw 'PNG compression did not retain every decoded ARGB pixel.'}
                                }finally{$decoded.Dispose()}
                            }finally{$image.Dispose()}
                            $clip.frames+=[ordered]@{raw=($name+'.bmp');raw_sha256=$rawHash;png=($name+'.png');
                                png_sha256=(Get-FileHash -LiteralPath $png).Hash;pixel_sha256=$pixels;
                                width=[int]$row.width;height=[int]$row.height;compositor_qpc_100ns=[long]$row.compositor_qpc_100ns;elapsed_us=[long]$row.elapsed_us}
                        }
                        $index=Join-Path $directory 'frames.png.json'
                        $json=[ordered]@{timeline_sha256=$clip.timeline_sha256;frames=$clip.frames}|ConvertTo-Json -Depth 8
                        $stream=[IO.File]::Open($index,[IO.FileMode]::CreateNew);$writer=[IO.StreamWriter]::new($stream)
                        try{$writer.Write($json)}finally{$writer.Dispose()}
                        $clip.index_sha256=(Get-FileHash -LiteralPath $index).Hash
                        foreach($frame in $clip.frames){
                            $bmp=Join-Path $directory $frame.raw;$file=Get-Item -LiteralPath $bmp -Force
                            if(($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                                (Get-FileHash -LiteralPath $bmp).Hash -cne $frame.raw_sha256){throw 'An owned raw frame changed before its verified cleanup.'}
                            Remove-Item -LiteralPath $bmp
                        }
                        $clip.raw_frames_removed=$true
                        $clip.before_action_frame=[long]$rows[0].compositor_qpc_100ns -lt $clip.action_start_qpc_100ns
                        $clip.after_action_frame=[long]$rows[-1].compositor_qpc_100ns -gt $clip.action_end_qpc_100ns
                        if($clip.exit_code -ne 0){throw ('The actual recorder failed with exit '+$clip.exit_code+': '+$clip.stderr)}
                        if(!$clip.before_action_frame -or !$clip.after_action_frame){throw 'The actual recording did not cover both sides of the action bracket.'}
                        $clip.status=if($failure){'action_failed_recorded'}else{'recorded'};$clip.scope='Actual compositor timestamps only; no FPS, smoothness or reduced-motion qualification.'
                    } catch {$clip.capture_error=$_.Exception.Message;if($clip.status -cne 'unverified_capability'){$clip.status='failed'};if(!$failure){throw}}
                    finally {if(!$capture.HasExited){$capture.WaitForExit()};$capture.Dispose()}
                }
            }
            $clip
        }

    function Verify-PinnedSidebarReorder {
        $placementOnly = $PinnedSidebarReorderMode -ceq 'PlacementDemo'
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        $work = $script:seed.spaces.work
        $shared = $script:seed.spaces.shared
        $seed = $script:seed.reorder
        $field = 'Work Draft field'
        $draftRow = 'Work Draft, selected'
        $menuType = [Windows.Automation.ControlType]::MenuItem
        $initial = @($seed.pin.id, $seed.first.id, $seed.draft.id, $seed.last.id)
        $menuUp = @($seed.pin.id, $seed.first.id, $seed.last.id, $seed.draft.id)
        $dragOrder = @($seed.pin.id, $seed.last.id, $seed.first.id, $seed.draft.id)
        $finalOrder = @($seed.pin.id, $seed.last.id, $seed.draft.id, $seed.first.id)
        $proof = [ordered]@{ status = 'beginning'; mode = $PinnedSidebarReorderMode
            menu_status = if ($placementOnly) { 'not_run' } else { 'pending' }
            pointer_status = if ($placementOnly) { 'full_regression_not_run' } else { 'pending' }
            owner_hwnd = $owner.ToInt64(); browser_pid = $browserPid; space_id = $work.id
            profile_id = $work.profileID; selection = $seed.draft.id; menus = [ordered]@{} }
        if ($placementOnly) {
            $proof.not_run = @('move_menu','ordinary_reorder','cancel_invalid_noop','denied_save','stripe_motion',
                'second_essential','tile_reorder','page_ghost','unpin_restore','shared_profile','relaunch','placement_matrix','split')
        }
        $report.pinned_sidebar_reorder = $proof
        $proof.original_drag_scenes = [Collections.Generic.List[object]]::new()
        if ($CaptureMotion) { $proof.drag_motion_clips = [Collections.Generic.List[object]]::new() }

        function Read-HeldSourceProperty([Windows.Automation.AutomationElement]$Source,
            [Windows.Automation.AutomationProperty]$Property, [type]$ExpectedType) {
            $value = $Source.GetCurrentPropertyValue($Property, $true)
            if ($null -eq $value -or $value.GetType() -ne $ExpectedType) {
                throw 'The held source property did not return its exact declared type.'
            }
            $value
        }
        function Reorder-Row([string]$Name) {
            Wait-For "owned reorder row $Name" { Sidebar-Button $Name }
        }
        function Reorder-Region([string[]]$Names, [string]$RuntimeId = '') {
            if ([IntPtr]$script:window.Current.NativeWindowHandle -ne $owner -or
                $script:window.Current.ProcessId -ne $browserPid -or
                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or
                ![AvenPinnedInput]::IsDefaultInputDesktop()) { throw 'The sidebar drop region lost its exact visible owner.' }
            $regions = @(foreach ($name in $Names) {
                $query = Property ([Windows.Automation.AutomationElement]::NameProperty) $name
                foreach ($item in $script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $query)) {
                    $current = $item.Current
                    $bounds = $current.BoundingRectangle
                    if ($current.ProcessId -ne $browserPid -or $current.IsOffscreen -or !$current.IsEnabled -or
                    $current.IsKeyboardFocusable -or $bounds.IsEmpty -or $bounds.Width -lt 16 -or $bounds.Height -lt 12) { continue }
                    [ordered]@{ name = $name; runtime_id = ($item.GetRuntimeId() -join ','); bounds = $bounds
                        type = $current.ControlType.ProgrammaticName }
                }
            })
            if ($regions.Count -ne 1 -or !$regions[0].runtime_id -or
                ($RuntimeId -and $regions[0].runtime_id -cne $RuntimeId)) {
                throw 'The exact named product drop region is missing, ambiguous or replaced.'
            }
            $regions[0]
        }
        function Reorder-Point($Bounds, [double]$Y = 0.5) {
            if ($Bounds.IsEmpty -or $Bounds.Width -lt 16 -or $Bounds.Height -lt 12) {
                throw 'The exact sidebar row has no usable physical bounds.'
            }
            @([int][Math]::Floor($Bounds.Left + $Bounds.Width * 0.62),
                [int][Math]::Floor($Bounds.Top + $Bounds.Height * $Y))
        }
        function Assert-ReorderPoint([int[]]$Point) {
            $hit = [AvenPinnedInput]::IslandHit($owner, $browserPid, $Point[0], $Point[1])
            if ($hit -ne $island -or $hit -eq [IntPtr]::Zero -or
                ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $owner) {
                $proof.rejected_point = [ordered]@{ phase = $proof.phase; point = $Point
                    foreground = [AvenPinnedInput]::GetForegroundWindow().ToInt64()
                    observed_site = $hit.ToInt64(); expected_site = $island.ToInt64() }
                throw 'A native reorder waypoint lost the exact owned WinUI SiteBridge.'
            }
        }
        function Assert-HeldReorderPoint([int[]]$Point, [switch]$AwaitLift) {
            if (!$heldReorder) { throw 'The held sidebar point lacks its gesture source identity.' }
            $read = {
                $ghost = @([AvenPinnedInput]::SidebarDragGhost($owner, $browserPid))
                $queue = [AvenPinnedInput]::ProbeGuiState($owner)
                $usedId = $heldReorder.source.GetRuntimeId() -join ','
                $usedPid = $usedCount = $usedActive = $usedCapture = $usedCaptureChild = 'UNOBSERVED'
                $failedClause = ''
                if ($usedId -cne $heldReorder.id) { $failedClause = 'source_runtime_id' }
                elseif (($usedPid = (Read-HeldSourceProperty -Source $heldReorder.source -Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) -ExpectedType ([int]))) -ne $browserPid) { $failedClause = 'source_process_id' }
                elseif (($usedCount = $queue.Count) -ne 7) { $failedClause = 'queue_count' }
                elseif (($usedActive = $queue[2]) -ne $owner.ToInt64()) { $failedClause = 'queue_active_owner' }
                elseif (($usedCapture = $queue[4]) -ne 0 -and
                    ($usedCaptureChild = [AvenPinnedInput]::DirectChild($owner, [IntPtr]$usedCapture)) -ne $island) {
                    $failedClause = 'capture_direct_child'
                }
                if ($failedClause) {
                    $proof.held_guard_refusal = [ordered]@{ diagnostic=$true;timing_qualified=$false;
                        phase=$proof.phase;point=$Point;await_lift=[bool]$AwaitLift;first_failed_clause=$failedClause;
                        source_runtime_id_used=$usedId;expected_source_runtime_id=$heldReorder.id;
                        source_pid_used=$usedPid;expected_pid=$browserPid;queue_count_used=$usedCount;
                        active_used=$usedActive;expected_owner=$owner.ToInt64();capture_used=$usedCapture;
                        capture_child_used=$(if($usedCaptureChild -is [IntPtr]){$usedCaptureChild.ToInt64()}else{$usedCaptureChild});
                        expected_island=$island.ToInt64();original_queue_sample=@($queue);original_ghost_sample=@($ghost) }
                    throw 'The held gesture source or native owner/capture changed.'
                }
                if ($heldReorder.canceled) {
                    if ($ghost.Count -or !(Read-HeldSourceProperty -Source $heldReorder.source -Property ([Windows.Automation.AutomationElement]::IsControlElementProperty) -ExpectedType ([bool])) -or !(Read-HeldSourceProperty -Source $heldReorder.source -Property ([Windows.Automation.AutomationElement]::IsContentElementProperty) -ExpectedType ([bool]))) { return }
                    Assert-ReorderPoint $Point
                    return $true
                }
                if (!$heldReorder.ghost_hwnd -and !$ghost.Count) {
                    if ($AwaitLift) { return }
                    Assert-ReorderPoint $Point
                    return $true
                }
                if ($ghost.Count -ne 2 -or (Read-HeldSourceProperty -Source $heldReorder.source -Property ([Windows.Automation.AutomationElement]::IsControlElementProperty) -ExpectedType ([bool])) -or (Read-HeldSourceProperty -Source $heldReorder.source -Property ([Windows.Automation.AutomationElement]::IsContentElementProperty) -ExpectedType ([bool]))) { return }
                if (!$heldReorder.ghost_hwnd) {
                    $heldReorder.ghost_hwnd=$ghost[0];$heldReorder.ghost_generation=$ghost[1]
                    $heldReorder.focus=$queue[3];$heldReorder.capture=$queue[4]
                }
                if ($ghost[0] -ne $heldReorder.ghost_hwnd -or $ghost[1] -ne $heldReorder.ghost_generation -or
                    $queue[3] -ne $heldReorder.focus -or $queue[4] -ne $heldReorder.capture) {
                    throw 'The original held ghost generation, focus or native capture changed.'
                }
                $hit=[AvenPinnedInput]::ObserveHeldReorderPoint($owner,$browserPid,$island,
                    [IntPtr]$heldReorder.ghost_hwnd,[long]$heldReorder.ghost_generation,$Point[0],$Point[1])
                if ($hit.Count -ne 3 -or $hit[1] -ne $island.ToInt64()) { throw 'The held point left its exact native sidebar region.' }
                $heldReorder.last_hit=[ordered]@{actual_hit=$hit[0];underlay=$hit[1];owned_ghost_hit=($hit[2] -eq 1)}
                $true
            }
            if ($AwaitLift -or $heldReorder.canceled) {
                try {
                    $null=Wait-For 'the same held source/ghost or the explicitly canceled source restoration' $read -TimeoutSeconds 2
                } catch {
                    if ($AwaitLift -and $_.Exception.Message -ceq 'Timed out waiting for the same held source/ghost or the explicitly canceled source restoration.') {
                        $seen=[ordered]@{basis='AFTER original timeout, before pointer release; observation only';timing_qualified=$false;
                            expected_runtime_id=$heldReorder.id;expected_pid=$browserPid;owner=$owner.ToInt64();island=$island.ToInt64();
                            visited=0;matched_count=0;matches=[Collections.Generic.List[object]]::new();truncated=$false;unavailable_nodes=0}
                        $proof.held_timeout_raw_view=$seen
                        try {
                            $life=[ordered]@{expected_pid=$browserPid;has_exited='UNOBSERVED';exit_code='UNOBSERVED'}
                            $seen.lifecycle=$life
                            try {
                                $retained=@($script:sidebarPublishStderr | Where-Object {[object]::ReferenceEquals($_.process,$script:browser)})
                                if ($retained.Count -ne 1) {throw 'No unique retained fixture process identity.'}
                                $life.pid=$script:browser.Id;$life.recorded_creation_ticks=$retained[0].creation_ticks
                                $life.current_creation_ticks=$script:browser.StartTime.ToUniversalTime().Ticks.ToString([Globalization.CultureInfo]::InvariantCulture)
                                $life.identity_matches=$life.pid -eq $browserPid -and $life.pid -eq $retained[0].pid -and
                                    $life.current_creation_ticks -ceq $life.recorded_creation_ticks
                                $life.has_exited=$script:browser.HasExited
                                if ($life.has_exited) {$life.exit_code=$script:browser.get_ExitCode()}
                            } catch {$life.error_type=$_.Exception.GetBaseException().GetType().FullName}
                            $seen.native=[Collections.Generic.List[object]]::new()
                            foreach ($surface in @(@{role='owner';handle=$owner},@{role='island';handle=$island})) {
                                $nativePid=0;$thread=[AvenPinnedInput]::GetWindowThreadProcessId($surface.handle,[ref]$nativePid)
                                $seen.native.Add([ordered]@{role=$surface.role;hwnd=$surface.handle.ToInt64();pid=$nativePid;thread=$thread;
                                    exists=[AvenPinnedInput]::IsWindow($surface.handle);visible=[AvenPinnedInput]::IsWindowVisible($surface.handle);
                                    enabled=[AvenPinnedInput]::IsWindowEnabled($surface.handle);class=[AvenPinnedInput]::ClassName($surface.handle)})
                            }
                            $seen.foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64()
                            $seen.queue=@([AvenPinnedInput]::ProbeGuiState($owner))
                            try {$seen.ghost=@([AvenPinnedInput]::SidebarDragGhost($owner,$browserPid))}
                            catch {$seen.ghost_error_type=$_.Exception.GetBaseException().GetType().FullName}
                            if ([AvenPinnedInput]::Owner($owner) -ne $browserPid -or
                                [AvenPinnedInput]::Owner($island) -ne $browserPid -or
                                [AvenPinnedInput]::DirectChild($owner,$island) -ne $island -or
                                [AvenPinnedInput]::ClassName($island) -cne 'Microsoft.UI.Content.DesktopChildSiteBridge' -or
                                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                                [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
                                throw 'The timeout observation lost its exact owned native island.'
                            }
                            $root=[Windows.Automation.AutomationElement]::FromHandle($island)
                            if ((Read-HeldSourceProperty -Source $root -Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) -ExpectedType ([int])) -ne $browserPid -or
                                (Read-HeldSourceProperty -Source $root -Property ([Windows.Automation.AutomationElement]::NativeWindowHandleProperty) -ExpectedType ([int])) -ne $island.ToInt64()) {
                                throw 'The timeout RawView root did not match its exact native island.'
                            }
                            $walker=[Windows.Automation.TreeWalker]::RawViewWalker
                            $pending=[Collections.Generic.Stack[object]]::new();$pending.Push(@{element=$root;depth=0})
                            $clock=[Diagnostics.Stopwatch]::StartNew()
                            while ($pending.Count -and $seen.visited -lt 256 -and $clock.ElapsedMilliseconds -lt 750) {
                                $entry=$pending.Pop();$node=$entry.element;++$seen.visited
                                $id=$node.GetRuntimeId() -join ','
                                if ($id -ceq $heldReorder.id) {
                                    ++$seen.matched_count
                                    $match=[ordered]@{runtime_id=$id;depth=$entry.depth;properties=[ordered]@{}}
                                    $seen.matches.Add($match)
                                    foreach ($property in @(@('pid',[Windows.Automation.AutomationElement]::ProcessIdProperty,[int]),
                                        @('control',[Windows.Automation.AutomationElement]::IsControlElementProperty,[bool]),
                                        @('content',[Windows.Automation.AutomationElement]::IsContentElementProperty,[bool]))) {
                                        try {$match.properties[$property[0]]=[ordered]@{value=(Read-HeldSourceProperty -Source $node -Property $property[1] -ExpectedType $property[2]);status='read'}}
                                        catch {$match.properties[$property[0]]=[ordered]@{status='unavailable';exception=$_.Exception.GetType().FullName;
                                            inner_exception=$(if($_.Exception.InnerException){$_.Exception.InnerException.GetType().FullName}else{$null})}}
                                    }
                                }
                                if ($entry.depth -gt 0) {
                                    $next=$walker.GetNextSibling($node)
                                    if ($next) {$pending.Push(@{element=$next;depth=$entry.depth})}
                                }
                                try {$nodePid=Read-HeldSourceProperty -Source $node -Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) -ExpectedType ([int])}
                                catch {++$seen.unavailable_nodes;$seen.truncated=$true;continue}
                                if ($nodePid -ne $browserPid) {$seen.truncated=$true;continue}
                                if ($entry.depth -ge 24) {$seen.truncated=$true;continue}
                                $child=$walker.GetFirstChild($node)
                                if ($child) {$pending.Push(@{element=$child;depth=($entry.depth+1)})}
                            }
                            $seen.elapsed_ms=$clock.ElapsedMilliseconds
                            $seen.truncated=$seen.truncated -or $pending.Count -gt 0
                            $seen.status='observed'
                        } catch {$seen.status='unavailable';$seen.truncated=$true;$seen.exception=$_.Exception.GetType().FullName;
                            $seen.inner_exception=if($_.Exception.InnerException){$_.Exception.InnerException.GetType().FullName}else{$null}}
                    }
                    throw
                }
            } elseif (!(& $read)) { throw 'The held sidebar source is not currently authenticated.' }
        }
        function Move-ReorderPoint([int[]]$Point, [switch]$ShortClick, [bool]$AwaitLift = $true) {
            if ($ShortClick) {
                Assert-ReorderPoint $Point
                [AvenPinnedInput]::MoveSidebarDrag($owner, $browserPid, $Point[0], $Point[1])
                Assert-ReorderPoint $Point
            } else {
                Assert-HeldReorderPoint $Point
                if ($heldReorder.canceled) {
                    [AvenPinnedInput]::MoveHeldReorderPointer($owner,$browserPid,$island,$Point[0],$Point[1])
                } elseif (!$heldReorder.ghost_hwnd) {
                    # Zero arguments are the helper's unlatched sentinels, not observed queue handles.
                    [AvenPinnedInput]::MoveHeldReorderPointer($owner,$browserPid,$island,
                        [IntPtr]::Zero,[long]0,[IntPtr]::Zero,[IntPtr]::Zero,$Point[0],$Point[1])
                } else {
                    [AvenPinnedInput]::MoveHeldReorderPointer($owner,$browserPid,$island,
                        [IntPtr]$heldReorder.ghost_hwnd,[long]$heldReorder.ghost_generation,
                        [IntPtr]$heldReorder.capture,[IntPtr]$heldReorder.focus,$Point[0],$Point[1])
                }
                Assert-HeldReorderPoint $Point -AwaitLift:$AwaitLift
            }
        }
        function Read-ReorderPress([Windows.Automation.AutomationElement]$Source, [int[]]$Point, [string]$ExpectedId) {
            $seen = [ordered]@{basis='AFTER MoveOwnedPointer, BEFORE BeginSidebarDrag; non-atomic observation only';
                expected_id=$ExpectedId.Substring(0,[Math]::Min(512,$ExpectedId.Length));expected_id_truncated=$ExpectedId.Length -gt 512;
                point=@($Point);source=$null;ancestry=[Collections.Generic.List[object]]::new();
                logical_button=$null;ancestry_truncated=$false;started_utc=[DateTime]::UtcNow.ToString('o');
                native=[ordered]@{};errors=[ordered]@{}}
            $clock=[Diagnostics.Stopwatch]::StartNew()
            $errorName = {
                param($Failure)
                $name=$Failure.Exception.GetBaseException().GetType().Name
                $name.Substring(0,[Math]::Min(128,$name.Length))
            }
            $readNode = {
                param([Windows.Automation.AutomationElement]$Node)
                $row=[ordered]@{pid=$null;id=$null;enabled=$null;offscreen=$null;control=$null;content=$null;
                    rect=$null;type=$null;errors=[Collections.Generic.List[string]]::new()}
                try {$row.pid=Read-HeldSourceProperty -Source $Node -Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) -ExpectedType ([int])}
                catch {$row.errors.Add('pid:'+(& $errorName $_));return $row}
                if($row.pid -ne $browserPid){$row.errors.Add('scope:foreign_pid');return $row}
                try {
                    $id=$Node.GetRuntimeId()
                    if($id.Count -ge 1 -and $id.Count -le 32){$row.id=$id -join ','}else{$row.errors.Add('runtime_id:empty_or_over_32_items')}
                }catch{$row.errors.Add('runtime_id:'+(& $errorName $_))}
                foreach($property in @(@('enabled',[Windows.Automation.AutomationElement]::IsEnabledProperty,[bool]),
                    @('offscreen',[Windows.Automation.AutomationElement]::IsOffscreenProperty,[bool]),
                    @('control',[Windows.Automation.AutomationElement]::IsControlElementProperty,[bool]),
                    @('content',[Windows.Automation.AutomationElement]::IsContentElementProperty,[bool]),
                    @('rect',[Windows.Automation.AutomationElement]::BoundingRectangleProperty,[Windows.Rect]),
                    @('type',[Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]))) {
                    try {
                        $value=Read-HeldSourceProperty -Source $Node -Property $property[1] -ExpectedType $property[2]
                        $row[$property[0]]=if($property[0] -ceq 'rect'){@($value.Left,$value.Top,$value.Right,$value.Bottom)}
                            elseif($property[0] -ceq 'type'){$name=$value.ProgrammaticName;$name.Substring(0,[Math]::Min(64,$name.Length))}else{$value}
                    }catch{$row.errors.Add($property[0]+':'+(& $errorName $_))}
                }
                $row
            }
            foreach($probe in @(@('foreground',{[AvenPinnedInput]::GetForegroundWindow().ToInt64()}),
                @('owner_queue',{@([AvenPinnedInput]::ProbeGuiState($owner))}),
                @('foreground_queue',{@([AvenPinnedInput]::ProbeGuiState([IntPtr]::Zero))}),
                @('focus',{[AvenPinnedInput]::FocusedWindow($owner).ToInt64()}),
                @('hit',{[AvenPinnedInput]::PhysicalHitWindow($Point[0],$Point[1]).ToInt64()}))) {
                try {$seen.native[$probe[0]]=& $probe[1]}
                catch {$seen.errors[$probe[0]]=(& $errorName $_)}
            }
            try {
                $seen.native.owner_queue_available=@($seen.native.owner_queue).Count -eq 7
                $seen.native.foreground_queue_available=@($seen.native.foreground_queue).Count -eq 7
                $seen.native.hit_pid=[AvenPinnedInput]::Owner([IntPtr]$seen.native.hit)
                $seen.native.hit_child=[AvenPinnedInput]::DirectChild($owner,[IntPtr]$seen.native.hit).ToInt64()
                $seen.native.owned=[AvenPinnedInput]::Owner($owner) -eq $browserPid -and
                    [AvenPinnedInput]::Owner($island) -eq $browserPid -and [AvenPinnedInput]::DirectChild($owner,$island) -eq $island
                if($seen.native.owned){
                    $seen.source=& $readNode $Source
                    $seen.source_matches=$seen.source.id -ceq $ExpectedId
                }else{$seen.errors.scope='owned_source_unavailable'}
            }catch{$seen.errors.native=(& $errorName $_)}
            if($seen.native.owned -and $seen.native.hit_pid -eq $browserPid -and $seen.native.hit_child -eq $island.ToInt64()) {
                $walker=[Windows.Automation.TreeWalker]::RawViewWalker
                try {
                    $node=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($Point[0],$Point[1]))
                    for($depth=0;$depth -lt 8 -and $node;++$depth) {
                        $row=& $readNode $node;$seen.ancestry.Add($row)
                        if($row.pid -ne $browserPid){break}
                        if(!$seen.logical_button -and $row.type -ceq 'ControlType.Button'){$seen.logical_button=$row}
                        $node=$walker.GetParent($node)
                    }
                    $seen.ancestry_truncated=!!$node
                }catch{$seen.errors.point=(& $errorName $_)}
            }else{$seen.errors.point='not_read_outside_exact_owned_hit'}
            $seen.ended_utc=[DateTime]::UtcNow.ToString('o')
            $seen.elapsed_ms=$clock.ElapsedMilliseconds
            $seen
        }
        function Invoke-ReorderDrag([string]$Source, [string]$AnchorName, [bool]$After, [scriptblock]$OnHeld, [scriptblock]$OnPrepared) {
            # SidebarSpaces.h TrackDrag uses a five-DIP movement threshold.
            $liftThreshold = 5.0 * $proof.pitch.dpi / 96.0
            $proof.reorder_preparation = [ordered]@{phase=$proof.phase;source=$Source;anchor=$AnchorName;status='waiting'}
            $prepared = Wait-For 'an owned original reorder path crossing the drag threshold' {
                $dragSource = Sidebar-Button $Source
                $anchor = Sidebar-Button $AnchorName
                if (!$dragSource -or !$anchor) { return }
                $sourceBounds = $dragSource.Current.BoundingRectangle
                $targetBounds = $anchor.Current.BoundingRectangle
                $from = Reorder-Point $sourceBounds
                $at = Reorder-Point $targetBounds $(if ($After) { 0.75 } else { 0.25 })
                if ($targetBounds.Top -gt $sourceBounds.Top) { $at[1] -= $pitch }
                $dx = [double]$at[0] - $from[0]; $dy = [double]$at[1] - $from[1]
                $path = [ordered]@{phase=$proof.phase;source=$Source;anchor=$AnchorName;
                    source_id=($dragSource.GetRuntimeId() -join ',');target_id=($anchor.GetRuntimeId() -join ',');
                    source_bounds=@($sourceBounds.Left,$sourceBounds.Top,$sourceBounds.Right,$sourceBounds.Bottom,$sourceBounds.Width,$sourceBounds.Height);
                    target_bounds=@($targetBounds.Left,$targetBounds.Top,$targetBounds.Right,$targetBounds.Bottom,$targetBounds.Width,$targetBounds.Height);
                    from=@($from);target=@($at);squared_delta=($dx*$dx+$dy*$dy);lift_threshold=$liftThreshold}
                $proof.reorder_preparation = $path
                if ($path.squared_delta -lt $liftThreshold*$liftThreshold) { return }
                if ($OnPrepared -and !(& $OnPrepared $path)) { return }
                @{source=$dragSource;path=$path}
            }
            $dragSource = $prepared.source
            $heldReorder = @{source=$dragSource;id=$prepared.path.source_id;ghost_hwnd=0;canceled=$false}
            if (@([AvenPinnedInput]::SidebarDragGhost($owner,$browserPid)).Count) { throw 'An older ghost is present before this original gesture.' }
            $from = $prepared.path.from
            $at = $prepared.path.target
            Assert-ReorderPoint $from
            Assert-ReorderPoint $at
            [AvenPinnedInput]::MoveOwnedPointer($owner, $browserPid, $from[0], $from[1], $false)
            $firstStep = $null
            try {
                if ($proof.phase -ceq 'denied_save') {
                    try {$prepared.path.before_press=Read-ReorderPress -Source $dragSource -Point $from -ExpectedId $heldReorder.id}
                    catch {
                        $errorName=$_.Exception.GetBaseException().GetType().Name
                        $prepared.path.before_press=[ordered]@{error=$errorName.Substring(0,[Math]::Min(128,$errorName.Length))}
                    }
                }
                [AvenPinnedInput]::BeginSidebarDrag($owner, $browserPid, $island, $from[0], $from[1])
                Start-Sleep -Milliseconds 50
                for ($step = 1; $step -le 6; ++$step) {
                    $point = @([int]($from[0] + ($at[0] - $from[0]) * $step / 6),
                        [int]($from[1] + ($at[1] - $from[1]) * $step / 6))
                    if ($step -eq 1) { $firstStep = $point }
                    $dx = [double]$point[0] - $from[0]; $dy = [double]$point[1] - $from[1]
                    $awaitLift = $heldReorder.ghost_hwnd -ne 0 -or ($dx * $dx + $dy * $dy) -ge ($liftThreshold * $liftThreshold)
                    Move-ReorderPoint $point -AwaitLift $awaitLift
                    Start-Sleep -Milliseconds 40
                }
                Assert-HeldReorderPoint $at -AwaitLift
                if ($OnHeld) { & $OnHeld $at }
                Move-ReorderPoint $at
            } finally {
                [AvenPinnedInput]::ReleaseSidebarDrag()
                $proof.original_drag_scenes.Add([ordered]@{source_id=$heldReorder.id;ghost_hwnd=$heldReorder.ghost_hwnd;
                    from=@($from);target=@($at);first_step=$firstStep;dpi=$proof.pitch.dpi;
                    ghost_generation=$heldReorder.ghost_generation;native_focus=$heldReorder.focus;native_capture=$heldReorder.capture;
                    last_held_hit=$heldReorder.last_hit;explicit_escape=$heldReorder.canceled;preparation=$prepared.path;basis='latched during the original held gesture'})
            }
        }
        function Read-ReorderOrder([string[]]$Expected, [string[]]$Names) {
            $saved = Saved-Workspace
            $space = $saved.spaces | Where-Object { $_.id -ceq $work.id }
            $other = $saved.spaces | Where-Object { $_.id -ceq $shared.id }
            if ($saved.selectedSpaceID -cne $work.id -or $space.profileID -cne $work.profileID -or
                $other.profileID -cne $work.profileID -or $other.selectedTabID -cne $shared.tabs[0].id -or
                $space.selectedTabID -cne $seed.draft.id -or
                ($space.tabs.id -join ',') -cne ($Expected -join ',')) { return }
            foreach ($tab in $space.tabs) {
                $planned = @($seed.pin, $seed.first, $seed.draft, $seed.last) | Where-Object { $_.id -ceq $tab.id }
                $profileIdentifier = if ($tab.profileID) { $tab.profileID } else { $space.profileID }
                if ($tab.url -cne $planned.url -or $tab.pinned -ne $planned.pinned -or
                    $tab.pinnedURL -cne $planned.pinnedURL -or $tab.folderID -or $tab.essential -or
                    $profileIdentifier -cne $work.profileID) { return }
            }
            $lastTop = [double]::NegativeInfinity
            $visible = @(foreach ($name in $Names) {
                $row = Sidebar-Button $name
                if (!$row -or $row.Current.BoundingRectangle.Top -le $lastTop) { return }
                $lastTop = $row.Current.BoundingRectangle.Top
                [ordered]@{ name = $name; top = $lastTop; runtime_id = ($row.GetRuntimeId() -join ',') }
            })
            [ordered]@{ order = @($space.tabs.id); visible = $visible; selection = $space.selectedTabID
                profile = $space.profileID; sha256 = (Saved-Workspace -Digest)
                write_utc = [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') }
        }
        function Assert-ReorderUnchanged($Before, [string[]]$Expected, [string[]]$Names) {
            $same = $null
            $waitFailure = $null
            try {
                $same = Wait-For 'the unchanged saved and visible order after release' {
                    $signature = [ordered]@{ sha256 = (Saved-Workspace -Digest)
                        write_utc = [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') }
                    if ($signature.sha256 -cne $Before.sha256 -or $signature.write_utc -cne $Before.write_utc) {
                        return $signature
                    }
                    Read-ReorderOrder $Expected $Names
                }
            } catch { $waitFailure = $_ }
            if ($waitFailure -or !$same -or $same.sha256 -cne $Before.sha256 -or $same.write_utc -cne $Before.write_utc) {
                $observation = [ordered]@{ timing = 'AFTER unchanged refusal; separate reads are non-atomic'
                    expected_order = @($Expected); expected_names = @($Names); before = $Before; read_order = $same
                    saved = $null; rows = [Collections.Generic.List[object]]::new() }
                if ($waitFailure) { $observation.wait_error_type = $waitFailure.Exception.GetType().FullName }
                try {
                    $observation.saved = [ordered]@{ sha256 = (Saved-Workspace -Digest)
                        write_utc = [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o'); model = (Saved-Workspace) }
                } catch { $observation.saved_error_type = $_.Exception.GetType().FullName }
                foreach ($name in $Names) {
                    $entry = [ordered]@{ expected_name = $name }
                    try {
                        $row = Sidebar-Button $name
                        if (!$row) { $entry.status = 'unavailable' } else {
                            $current = $row.Current; $entry.process_id = $current.ProcessId
                            if ($current.ProcessId -ne $browserPid) { $entry.status = 'foreign_pid' } else {
                                $bounds = $current.BoundingRectangle
                                $entry.status = 'owned'; $entry.runtime_id = ($row.GetRuntimeId() -join ',')
                                $entry.bounds = @($bounds.Left,$bounds.Top,$bounds.Right,$bounds.Bottom,$bounds.Width,$bounds.Height)
                                $entry.offscreen = $current.IsOffscreen; $entry.enabled = $current.IsEnabled
                            }
                        }
                    } catch { $entry.error_type = $_.Exception.GetType().FullName }
                    $observation.rows.Add($entry)
                }
                $proof.unchanged_refusal = $observation
                throw 'The canceled or rejected reorder changed the saved snapshot or visible order.'
            }
        }

        function Find-OwnedMoveItem([string]$Name) {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            if ([AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                [AvenPinnedInput]::GetAncestor($foreground, 3) -ne $owner) { return }
            $roots = @($script:window)
            if ($foreground -ne $owner) {
                $roots = @([Windows.Automation.AutomationElement]::FromHandle($foreground)) + $roots
            }
            foreach ($root in $roots) {
                $item = Find-Named -Root $root -Name $Name -Type $menuType
                if ($item -and $item.Current.ProcessId -eq $browserPid -and !$item.Current.IsOffscreen) { return $item }
            }
        }
        function Choose-ReorderMenu([string]$Name, [string[]]$Expected, [string[]]$Names) {
            $witness = [ordered]@{ phase = 'source'; steps = [Collections.Generic.List[object]]::new()
                opener_sent = $false; enter_sent = $false }
            $proof.menu_input[$Name] = $witness
            $query = [Windows.Automation.AndCondition]::new(
                (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Reorder Last'),
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button)))
            $rows = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $query) |
                Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled })
            if ($rows.Count -ne 1) { throw 'Expected exactly one owned Reorder Last button.' }
            $rowId = $rows[0].GetRuntimeId() -join ','
            if (!$rowId) { throw 'The exact Reorder Last button lacks a RuntimeId.' }
            $onRow = {
                param($Observed)
                $Observed -and $Observed.surface -ceq 'chrome' -and $Observed.name -ceq 'Reorder Last' -and
                    $Observed.control_type -ceq 'ControlType.Button' -and $Observed.runtime_id -ceq $rowId -and
                    $Observed.native_child_hwnd -eq $island.ToInt64()
            }
            $source = Read-TabFocus $owner
            if ($Name -ceq 'Move Up') {
                $witness.phase = 'original_work_edit'
                if (!$source -or $source.surface -cne 'page' -or $source.runtime_id -cne $page.runtime_id -or
                    $source.focus_hwnd -ne $renderer.ToInt64() -or $source.native_child_hwnd -ne $page.viewport_hwnd) {
                    throw 'Reverse Tab requires the exact Work Edit and original Chromium renderer.'
                }
                $witness.initial = $source
                $witness.phase = 'reverse_tab'
                for ($step = 0; $step -lt 12 -and !(& $onRow $source); ++$step) {
                    $source = Advance-TabFocus -Owner $owner -Reverse $true -From $source -Steps $witness.steps
                    if ($source.surface -cne 'chrome' -or $source.native_child_hwnd -ne $island.ToInt64()) {
                        throw 'Reverse Tab left the verified WinUI sidebar before Reorder Last.'
                    }
                }
            }
            if (!(& $onRow $source)) { throw 'Reverse Tab missed the exact Reorder Last button.' }
            $witness.source = $source
            $witness.phase = 'shift_f10'
            [AvenPinnedInput]::PressContextMenu($owner, $browserPid, [IntPtr]$source.focus_hwnd)
            $witness.opener_sent = $true
            $witness.phase = 'owned_menu'
            $item = Wait-For "owned and enabled $Name" {
                $action = Find-OwnedMoveItem $Name
                if ($action -and $action.Current.IsEnabled) { $action }
            }
            $identity = $item.GetRuntimeId() -join ','
            if (!$identity) { throw 'The exact reorder MenuItem lacks a RuntimeId.' }
            $focusedMenuItem = {
                $focus = Read-OwnedKeyboardFocus $owner
                if ($focus -and $focus.element.Current.ProcessId -eq $browserPid -and
                    $focus.element.Current.Name -ceq $Name -and $focus.element.Current.ControlType -eq $menuType -and
                    $focus.element.Current.IsEnabled -and ($focus.element.GetRuntimeId() -join ',') -ceq $identity) { $focus }
            }
            $witness.menu_id = $identity
            $menuFocus = & $focusedMenuItem
            if (!$menuFocus) {
                $item.SetFocus()
                $menuFocus = Wait-For "native keyboard focus on exact $Name" $focusedMenuItem
            }
            $witness.phase = 'enter'
            $witness.enter_focus = [ordered]@{ foreground = $menuFocus.foreground; focus = $menuFocus.focus }
            try {
                [AvenPinnedInput]::PressEnter([IntPtr]$menuFocus.foreground, $browserPid, [IntPtr]$menuFocus.focus)
            } catch {
                $failure = $_.Exception.InnerException
                if ($failure -isnot [InvalidOperationException] -or
                    $failure.Message -cne 'The exact pinned window lost foreground or focus before key input.') { throw }
                $witness.enter_presend_refusal = $true
                $menuFocus = Wait-For -Description "the same owned $Name focus after native pre-send refusal" -Check $focusedMenuItem -TimeoutSeconds 2
                $witness.enter_retry_focus = [ordered]@{ foreground = $menuFocus.foreground; focus = $menuFocus.focus }
                [AvenPinnedInput]::PressEnter([IntPtr]$menuFocus.foreground, $browserPid, [IntPtr]$menuFocus.focus)
            }
            $witness.enter_sent = $true
            $witness.phase = 'settle'
            $settled = Wait-For "saved $Name and native focus on the moved row" {
                if ([AvenPinnedInput]::GetForegroundWindow() -ne $owner) { return }
                $order = Read-ReorderOrder $Expected $Names
                $row = Sidebar-Button 'Reorder Last'
                $focus = Read-OwnedKeyboardFocus $owner
                if ($order -and $row -and $focus -and $focus.foreground -eq $owner.ToInt64() -and
                    [AvenPinnedInput]::DirectChild($owner, [IntPtr]$focus.focus) -eq $island -and
                    ($row.GetRuntimeId() -join ',') -ceq ($focus.element.GetRuntimeId() -join ',')) {
                    [ordered]@{ menu = $Name; menu_id = $identity; source = $source
                        order = $order; focus = ($row.GetRuntimeId() -join ',') }
                }
            }
            $proof.menus[$Name] = $settled
            $witness.phase = 'verified'
        }

        function Read-OrdinaryClickState {
            $saved = Saved-Workspace
            $space = $saved.spaces | Where-Object { $_.id -ceq $work.id }
            $state = Fixture-State
            [ordered]@{ space = $saved.selectedSpaceID; selected_tab = $space.selectedTabID
                order = @($space.tabs.id); pins_collapsed = [bool]$space.pinsCollapsed
                foreground = [AvenPinnedInput]::GetForegroundWindow().ToInt64()
                native_focus = [AvenPinnedInput]::FocusedWindow($owner).ToInt64()
                requests = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
                first_documents = @($state.loads.'reorder-first'); work_documents = @($state.loads.work) }
        }

        function Is-OrdinaryClickControl($Properties) {
            $Properties.IsKeyboardFocusable -or $Properties.ControlType.ProgrammaticName -in @(
                'ControlType.Button', 'ControlType.Hyperlink', 'ControlType.Edit', 'ControlType.MenuItem',
                'ControlType.CheckBox', 'ControlType.RadioButton', 'ControlType.ComboBox', 'ControlType.Slider',
                'ControlType.ListItem', 'ControlType.TabItem', 'ControlType.SplitButton', 'ControlType.Thumb')
        }

        function Read-OrdinaryClickPoint([int[]]$Point, [string]$RuntimeId, [Windows.Rect]$Bounds) {
            Assert-ReorderPoint $Point
            $at = [Windows.Point]::new($Point[0], $Point[1])
            $physical = [AvenPinnedInput]::PhysicalHitWindow($Point[0], $Point[1])
            $seen = [ordered]@{ point = $Point; native_hwnd = $physical.ToInt64()
                owner_pid = [AvenPinnedInput]::Owner($physical); ancestry = [Collections.Generic.List[object]]::new()
                eligible = $false; reason = 'exact_row_not_in_point_ancestry'; overlapping_controls = @() }
            $hit = [Windows.Automation.AutomationElement]::FromPoint($at)
            $walker = [Windows.Automation.TreeWalker]::RawViewWalker
            for ($depth = 0; $depth -lt 8 -and $hit -and $hit.Current.ProcessId -eq $browserPid; ++$depth) {
                $control = $hit.Current
                $id = $hit.GetRuntimeId() -join ','
                $type = $control.ControlType.ProgrammaticName
                $seen.ancestry.Add([ordered]@{ name = $control.Name; runtime_id = $id; type = $type
                    hwnd = $control.NativeWindowHandle; visible = !$control.IsOffscreen; enabled = $control.IsEnabled })
                if ($id -ceq $RuntimeId) {
                    $seen.eligible = $control.Name -ceq 'Work Draft' -and !$control.ItemStatus -and
                        $type -ceq 'ControlType.Button' -and $control.IsEnabled -and !$control.IsOffscreen -and
                        $control.BoundingRectangle.Equals($Bounds) -and $control.BoundingRectangle.Contains($at)
                    $seen.reason = if ($seen.eligible) { 'exact_logical_row' } else { 'logical_row_ineligible' }
                    return $seen
                }
                if ($type -notin @('ControlType.Pane', 'ControlType.Window') -and (Is-OrdinaryClickControl $control)) {
                    $seen.reason = 'different_logical_control'
                    return $seen
                }
                $hit = $walker.GetParent($hit)
            }

            # UIA can return only the native SiteBridge and owner before traversing the logical sidebar.
            $chain = $seen.ancestry
            if ($chain.Count -ne 2 -or $physical -ne $island -or $seen.owner_pid -ne $browserPid -or
                $chain[0].type -cne 'ControlType.Pane' -or $chain[0].name -or !$chain[0].visible -or
                !$chain[0].enabled -or $chain[0].hwnd -ne $island.ToInt64() -or
                $chain[1].type -cne 'ControlType.Window' -or $chain[1].hwnd -ne $owner.ToInt64() -or
                $chain[1].runtime_id -cne $ownerId -or !$chain[1].visible -or !$chain[1].enabled) { return $seen }
            $candidates = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $query) |
                Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.ItemStatus -and
                    $_.Current.IsEnabled -and !$_.Current.IsOffscreen -and $_.Current.BoundingRectangle.Contains($at) })
            $seen.reason = 'no_unique_unchanged_owned_row_at_point'
            if ($candidates.Count -ne 1 -or ($candidates[0].GetRuntimeId() -join ',') -cne $RuntimeId -or
                !$candidates[0].Current.BoundingRectangle.Equals($Bounds)) { return $seen }
            $seen.overlapping_controls = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $controlQuery) |
                Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled -and
                    $_.Current.BoundingRectangle.Contains($at) -and (Is-OrdinaryClickControl $_.Current) -and
                    ($_.GetRuntimeId() -join ',') -cne $RuntimeId } |
                ForEach-Object { [ordered]@{ name = $_.Current.Name; runtime_id = ($_.GetRuntimeId() -join ',') } })
            $seen.eligible = $seen.overlapping_controls.Count -eq 0
            $seen.reason = if ($seen.eligible) { 'exact_site_bridge_and_unique_row_bounds' } else { 'overlapping_control' }
            $seen
        }

        $proof.phase = 'ordinary_click'
        $null = UIA-Item 'Reorder First field' ([Windows.Automation.ControlType]::Edit)
        $clickProof = [ordered]@{ before = Read-OrdinaryClickState }
        $proof.ordinary_click = $clickProof
        $query = [Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Work Draft'),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button))
        )
        $controls = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $query) |
            Where-Object { $_.Current.ProcessId -eq $browserPid -and $_.Current.IsEnabled -and !$_.Current.IsOffscreen })
        $clickProof.same_named_buttons = @($controls | ForEach-Object {
            $bounds = $_.Current.BoundingRectangle
            [ordered]@{ runtime_id = ($_.GetRuntimeId() -join ','); status = $_.Current.ItemStatus
                x = $bounds.Left; y = $bounds.Top; width = $bounds.Width; height = $bounds.Height }
        })
        $headings = @($controls | Where-Object {
            $_.Current.ItemStatus -ceq 'Expanded' -or $_.Current.ItemStatus -ceq 'Collapsed'
        })
        $rows = @($controls | Where-Object { !($_.Current.ItemStatus) })
        $clickProof.schema_observation = [ordered]@{basis='after original named-button lookup, before unchanged schema assertion';
            utc=[DateTime]::UtcNow.ToString('o');original_button_count=$controls.Count;original_heading_count=$headings.Count;
            original_row_count=$rows.Count;named=@();named_limit=16;named_count=0;named_truncated=$false}
        try {
            foreach ($name in @('Work Draft','Space Work Draft','Essentials','Essentials drop area')) {
                $named = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,
                    (Property ([Windows.Automation.AutomationElement]::NameProperty) $name)) |
                    Where-Object { $_.Current.ProcessId -eq $browserPid })
                $clickProof.schema_observation.named_count += $named.Count
                foreach ($item in $named) {
                    if ($clickProof.schema_observation.named.Count -eq $clickProof.schema_observation.named_limit) {
                        $clickProof.schema_observation.named_truncated=$true;break
                    }
                    $current=$item.Current;$status=[string]$current.ItemStatus
                    $clickProof.schema_observation.named += [ordered]@{name=$name;type=$current.ControlType.ProgrammaticName;
                        runtime_id=($item.GetRuntimeId() -join ',');status=$status.Substring(0,[Math]::Min(64,$status.Length));
                        status_truncated=($status.Length -gt 64);bounds=$current.BoundingRectangle;enabled=$current.IsEnabled;
                        offscreen=$current.IsOffscreen;focusable=$current.IsKeyboardFocusable;control=$current.IsControlElement;content=$current.IsContentElement}
                }
            }
        } catch { $clickProof.schema_observation.error_type=$_.Exception.GetBaseException().GetType().FullName }
        try {
            $proof.initial_owner_capture=[ordered]@{scope='Static diagnostic only before initial ordinary-click schema assertion; no input';
                observed_utc=[DateTime]::UtcNow.ToString('o');capture=(Save-PinCapture 'sidebar-reorder-initial')}
        } catch { $clickProof.schema_observation.capture_error_type=$_.Exception.GetBaseException().GetType().FullName }
        if ($controls.Count -ne 2 -or $headings.Count -ne 1 -or $rows.Count -ne 1 -or
            $rows[0].Current.BoundingRectangle.Top -lt $headings[0].Current.BoundingRectangle.Bottom -or
            $clickProof.before.space -cne $work.id -or $clickProof.before.selected_tab -cne $seed.first.id -or
            ($clickProof.before.order -join ',') -cne ($initial -join ',') -or
            ($clickProof.before.requests -join '|') -cne '/reorder-first' -or
            $clickProof.before.first_documents.Count -ne 1 -or $clickProof.before.work_documents.Count) {
            throw 'The exact ordinary Work Draft row and single original Work Space document were not established.'
        }
        $rowId = $rows[0].GetRuntimeId() -join ','
        $ownerId = $script:window.GetRuntimeId() -join ','
        if (!$rowId -or !$ownerId) { throw 'Missing the ordinary Work Draft button or primary window identity.' }
        $controlQuery = Property ([Windows.Automation.AutomationElement]::IsControlElementProperty) $true
        $rowBounds = $rows[0].Current.BoundingRectangle
        $click = Reorder-Point $rowBounds
        $near = @(($click[0] + 2), $click[1])
        $island = [AvenPinnedInput]::IslandHit($owner, $browserPid, $click[0], $click[1])
        $clickProof.path = [ordered]@{ press = $click; move = $near; site = $island.ToInt64()
            press_sent = $false; move_while_down_verified = $false; release_sent = $false }
        $clickProof.path.row_runtime_id = $rowId
        $clickProof.path.press_row = Read-OrdinaryClickPoint -Point $click -RuntimeId $rowId -Bounds $rowBounds
        $clickProof.path.move_row = Read-OrdinaryClickPoint -Point $near -RuntimeId $rowId -Bounds $rowBounds
        if (!$clickProof.path.press_row.eligible -or !$clickProof.path.move_row.eligible) {
            throw 'Both physical points must resolve to the independently verified ordinary Work Draft button.'
        }
        [AvenPinnedInput]::MoveOwnedPointer($owner, $browserPid, $click[0], $click[1], $false)
        $clickProof.path.before_down = Read-OrdinaryClickPoint -Point $click -RuntimeId $rowId -Bounds $rowBounds
        if (!$clickProof.path.before_down.eligible) { throw 'The exact ordinary row stopped owning the press point.' }
        try {
            [AvenPinnedInput]::BeginSidebarDrag($owner, $browserPid, $island, $click[0], $click[1])
            $clickProof.path.press_sent = $true
            Start-Sleep -Milliseconds 50
            Move-ReorderPoint $near -ShortClick
            $clickProof.path.move_while_down_verified = $true
        } finally {
            [AvenPinnedInput]::ReleaseSidebarDrag()
            if ($clickProof.path.press_sent) { $clickProof.path.release_sent = $true }
        }
        try {
            Marker work empty
            Wait-For 'the exact ordinary Work Draft selection' {
                $clickProof.after = Read-OrdinaryClickState
                $clickProof.after.selected_tab -ceq $seed.draft.id -and (Sidebar-Button $draftRow)
            } | Out-Null
        } catch {
            $clickProof.after = Read-OrdinaryClickState
            throw
        }
        if ($clickProof.after.pins_collapsed -ne $clickProof.before.pins_collapsed -or
            ($clickProof.after.order -join ',') -cne ($initial -join ',')) {
            throw 'The below-threshold click changed disclosure or tab order.'
        }
        Verify-WorkPointer
        Marker work Work
        if ($placementOnly) {
            Edit -Name $field -Value 'original reorder draft' -OnTextFailure {
                param($retainedEdit)
                $seen=[ordered]@{phase='after_original_initial_edit_text_refusal';timing_qualified=$false;
                    scope='After-refusal non-atomic observations only; original input/wait/error unchanged'}
                $proof.initial_edit_refusal=$seen
                try {
                    $seen.process=[ordered]@{pid=$script:browser.Id;has_exited=$script:browser.HasExited;
                        creation_ticks=$script:browser.StartTime.ToUniversalTime().Ticks.ToString()}
                    if($seen.process.has_exited){$seen.process.exit_code=$script:browser.get_ExitCode()}
                }catch{$seen.process_error_type=$_.Exception.GetBaseException().GetType().FullName}
                try {
                    $seen.native_gui=@([AvenPinnedInput]::ProbeGuiState($owner))
                    $seen.default_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                    $seen.owner=Read-ActivationWindow $owner
                    $seen.foreground=Read-ActivationWindow ([AvenPinnedInput]::GetForegroundWindow())
                    $native=[AvenPinnedInput]::FocusedWindow($owner)
                    $seen.native_focus=Read-ActivationWindow $native
                    $seen.focus_child=Read-ActivationWindow ([AvenPinnedInput]::DirectChild($owner,$native))
                }catch{$seen.native_error_type=$_.Exception.GetBaseException().GetType().FullName}
                try {
                    $focused=[Windows.Automation.AutomationElement]::FocusedElement
                    $seen.global_ax_present=$null -ne $focused
                    if($focused){
                        $observedPid=Read-HeldSourceProperty -Source $focused -Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) -ExpectedType ([int])
                        $seen.global_ax=[ordered]@{pid=$observedPid;same_pid=($observedPid -eq $browserPid)}
                        if($observedPid -eq $browserPid){
                            $seen.global_ax.id=$focused.GetRuntimeId() -join ','
                            $seen.global_ax.name=Read-HeldSourceProperty -Source $focused -Property ([Windows.Automation.AutomationElement]::NameProperty) -ExpectedType ([string])
                            $seen.global_ax.focused=Read-HeldSourceProperty -Source $focused -Property ([Windows.Automation.AutomationElement]::HasKeyboardFocusProperty) -ExpectedType ([bool])
                        }
                    }
                }catch{$seen.global_ax_error_type=$_.Exception.GetBaseException().GetType().FullName}
                $seen.retained_edit=[ordered]@{properties=[ordered]@{}}
                try{$seen.retained_edit.id=$retainedEdit.GetRuntimeId() -join ','}
                catch{$seen.retained_edit.id_error_type=$_.Exception.GetBaseException().GetType().FullName}
                foreach($property in @(@('pid',[Windows.Automation.AutomationElement]::ProcessIdProperty,[int]),
                    @('name',[Windows.Automation.AutomationElement]::NameProperty,[string]),
                    @('focused',[Windows.Automation.AutomationElement]::HasKeyboardFocusProperty,[bool]),
                    @('offscreen',[Windows.Automation.AutomationElement]::IsOffscreenProperty,[bool]),
                    @('bounds',[Windows.Automation.AutomationElement]::BoundingRectangleProperty,[Windows.Rect]))){
                    try{$seen.retained_edit.properties[$property[0]]=[ordered]@{status='read';value=(Read-HeldSourceProperty -Source $retainedEdit -Property $property[1] -ExpectedType $property[2])}}
                    catch{$seen.retained_edit.properties[$property[0]]=[ordered]@{status='unavailable';exception_type=$_.Exception.GetBaseException().GetType().FullName}}
                }
                try{$seen.retained_edit.value=Read-HeldSourceProperty -Source $retainedEdit -Property ([Windows.Automation.ValuePattern]::ValueProperty) -ExpectedType ([string])}
                catch{$seen.retained_edit.value_error_type=$_.Exception.GetBaseException().GetType().FullName}
            }
        } else {
        Edit $field 'original reorder draft'
        }
        $focus = Wait-SidebarPageFocus $owner $field
        $renderer = [IntPtr]$focus.focus_hwnd
        $page = Read-SidebarPage $owner $field
        $token = $report.work_pointer.document
        if ($focus.focus_class -cne 'Chrome_RenderWidgetHostHWND' -or $focus.runtime_id -cne $page.runtime_id -or
            $focus.native_child_hwnd -ne $page.viewport_hwnd) { throw 'The ordinary click did not reach the live Work renderer.' }
        $requests = @((Fixture-State).requests | Where-Object { $_ -cne '/favicon.ico' })
        if (($requests -join '|') -cne '/reorder-first|/work') {
            throw 'Ordinary selection did not load exactly the original Work document before reorder.'
        }
        $proof.original = [ordered]@{ page = (Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests)
            renderer_hwnd = $renderer.ToInt64(); site_hwnd = $island.ToInt64(); requests = $requests }
        $initialNames = @('Reorder First', $draftRow, 'Reorder Last')
        $dragNames = @('Reorder Last', 'Reorder First', $draftRow)
        $finalNames = @('Reorder Last', $draftRow, 'Reorder First')
        $proof.initial = Wait-For 'the seeded visible and durable ordinary order' { Read-ReorderOrder $initial $initialNames }
        function Read-ReorderPitch {
            $pitch = [int]((Reorder-Row $draftRow).Current.BoundingRectangle.Top -
                (Reorder-Row 'Reorder First').Current.BoundingRectangle.Top)
            $dpi = [AvenPinnedInput]::GetDpiForWindow($owner)
            if ($pitch -lt 12 -or [Math]::Abs($pitch - 40 * $dpi / 96) -gt 1) {
                throw 'The owned sidebar does not have the expected measured ordinary-row pitch.'
            }
            [ordered]@{ physical = $pitch; dpi = $dpi }
        }

        function Capture-ReorderStrip([string]$Name, [int[]]$HeldPoint) {
            Start-Sleep -Milliseconds $paintWaitMs
            if ($HeldPoint) {
                Assert-HeldReorderPoint $HeldPoint
                if (![AvenPinnedInput]::HeldReorderPoint($HeldPoint[0], $HeldPoint[1])) {
                    throw 'The exact reorder point and button were not held through the paint wait.'
                }
            }
            $file = Join-Path $run "$Name.png"
            $image = if ($HeldPoint) { [AvenPinnedInput]::CaptureHeldSidebar($owner,$browserPid,$island,$area,
                [IntPtr]$heldReorder.ghost_hwnd,[long]$heldReorder.ghost_generation) }
                else { [AvenPinnedInput]::CaptureSidebar($owner, $browserPid, $island, $area) }
            try { $image.Save($file, [Drawing.Imaging.ImageFormat]::Png) } finally { $image.Dispose() }
            if ($HeldPoint -and ![AvenPinnedInput]::HeldReorderPoint($HeldPoint[0], $HeldPoint[1])) {
                throw 'The exact reorder point and button were not held through capture.'
            }
            $file
        }

        function Assert-DemonstrationEssentialGroup([string[]]$Names) {
            $essentialRegion = Reorder-Region @('Essentials')
            $essentialGroup = UIA-Item 'Essentials' ([Windows.Automation.ControlType]::Group)
            if (($essentialGroup.GetRuntimeId() -join ',') -cne $essentialRegion.runtime_id -or
                $essentialGroup.Current.ProcessId -ne $browserPid -or $essentialGroup.Current.IsKeyboardFocusable) {
                throw 'The actual nonempty Essentials region lacks its exact nonfocusable Group peer.'
            }
            $essentialButtons = @($essentialGroup.FindAll([Windows.Automation.TreeScope]::Descendants,
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button))))
            $demonstration.essential_group = [ordered]@{runtime_id=$essentialRegion.runtime_id;tiles=@()}
            foreach ($name in $Names) {
                $tile = Reorder-Row $name
                $id = $tile.GetRuntimeId() -join ','
                $matchedItems = @($essentialButtons | Where-Object { ($_.GetRuntimeId() -join ',') -ceq $id -and
                    $_.Current.ProcessId -eq $browserPid -and $_.Current.IsControlElement -and $_.Current.IsContentElement })
                if ($matchedItems.Count -ne 1) { throw 'A current Essential tile is missing or duplicated under its actual Group peer.' }
                $demonstration.essential_group.tiles += [ordered]@{name=$name;runtime_id=$id}
            }
        }

        if (!$placementOnly) {
            $proof.phase = 'native_move_menu'
            $proof.menu_input = [ordered]@{}
            Choose-ReorderMenu -Name 'Move Up' -Expected $menuUp -Names @('Reorder First', 'Reorder Last', $draftRow)
            Choose-ReorderMenu -Name 'Move Down' -Expected $initial -Names $initialNames
            $null = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
            $proof.menu_status = 'verified'
            $report.checks.Add('The owned native Move Up and Move Down commands saved both orders and restored focus to the same moved tab.')

            $proof.phase = 'physical_drag'
            $before = Read-ReorderOrder $initial $initialNames
            $proof.pitch = Read-ReorderPitch
            $pitch = [int]$proof.pitch.physical
            $dpi = [int]$proof.pitch.dpi
            $held = [ordered]@{}
            Invoke-ReorderDrag -Source 'Reorder Last' -AnchorName 'Reorder First' -After $false -OnHeld {
                param([int[]]$Release)
                $held.point = $Release
                $held.native_move = 'SendInput absolute virtual desktop'
                $held.sha256 = Saved-Workspace -Digest
                $held.write_utc = [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o')
                if ($held.sha256 -cne $before.sha256 -or $held.write_utc -cne $before.write_utc) {
                    throw 'The physical drag wrote before the held button was released.'
                }
            }
            $proof.held = $held
            $proof.drag_order = Wait-For 'the native before-drop exact saved order' { Read-ReorderOrder $dragOrder $dragNames }
            if ($proof.drag_order.sha256 -ceq $held.sha256) { throw 'The valid drop did not save a distinct order.' }

            $proof.phase = 'cancel_invalid_equivalent'
            Invoke-ReorderDrag -Source 'Reorder First' -AnchorName $draftRow -After $true -OnHeld {
                $native = [AvenPinnedInput]::FocusedWindow($owner)
                if ([AvenPinnedInput]::Owner($native) -ne $browserPid -or
                    [AvenPinnedInput]::DirectChild($owner, $native) -ne $island) {
                    throw 'The native drag Escape does not belong to the owning WinUI site.'
                }
                [AvenPinnedInput]::PressEscape($owner, $browserPid, $native)
                $heldReorder.canceled=$true
            }
            Assert-ReorderUnchanged -Before $proof.drag_order -Expected $dragOrder -Names $dragNames
            $toolbar = (Reorder-Row 'Hide Sidebar').Current.BoundingRectangle
            $railTop = (Reorder-Region @('Essentials')).bounds.Top
            if ($toolbar.Bottom -ge $railTop) { throw 'The measured toolbar target is not outside the sidebar drop rail.' }
            $proof.invalid_target = [ordered]@{ name = 'Hide Sidebar'; bounds = $toolbar; rail_top = $railTop }
            Invoke-ReorderDrag -Source 'Reorder First' -AnchorName 'Hide Sidebar' -After $false
            Assert-ReorderUnchanged -Before $proof.drag_order -Expected $dragOrder -Names $dragNames
            Invoke-ReorderDrag -Source 'Reorder Last' -AnchorName 'Reorder First' -After $false
            Assert-ReorderUnchanged -Before $proof.drag_order -Expected $dragOrder -Names $dragNames
            $proof.canceled = @('escape', 'outside_sidebar', 'equivalent')

            $proof.phase = 'denied_save'
            $statusType = Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Text)
            $denyReplace = [IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try {
                $deniedInput = [ordered]@{ input_returned = $false; held = $null; wait_failure = $null }
                $proof.denied_input = $deniedInput
                Invoke-ReorderDrag -Source 'Reorder First' -AnchorName $draftRow -After $true -OnHeld {
                    param([int[]]$Release)
                    $heldObservation = [ordered]@{ timing = 'held_before_original_release'; point = $Release
                        native_held = [AvenPinnedInput]::HeldReorderPoint($Release[0], $Release[1]) }
                    $deniedInput.held = $heldObservation
                    try {
                        Assert-HeldReorderPoint $Release
                        $heldObservation.gui_state = [AvenPinnedInput]::ProbeGuiState($owner)
                        $heldObservation.rows = @(foreach ($name in @('Reorder First', $draftRow)) {
                            $row = Sidebar-Button $name
                            if ($row) {
                                [ordered]@{ name = $name; runtime_id = ($row.GetRuntimeId() -join ',')
                                    status = $row.Current.ItemStatus; enabled = $row.Current.IsEnabled
                                    offscreen = $row.Current.IsOffscreen; bounds = $row.Current.BoundingRectangle }
                            }
                        })
                        if ($heldObservation.native_held -and $heldObservation.rows.Count -eq 2) {
                            $bounds = @($heldObservation.rows | ForEach-Object { $_.bounds })
                            $left = [int][Math]::Ceiling(($bounds.Left | Measure-Object -Minimum).Minimum)
                            $top = [int][Math]::Ceiling(($bounds.Top | Measure-Object -Minimum).Minimum)
                            $right = [int][Math]::Floor(($bounds.Right | Measure-Object -Maximum).Maximum)
                            $bottom = [int][Math]::Floor(($bounds.Bottom | Measure-Object -Maximum).Maximum)
                            $heldArea = [Drawing.Rectangle]::FromLTRB($left, $top, $right, $bottom)
                            $file = Join-Path $run 'reorder-denied-held.png'
                            if (Test-Path -LiteralPath $file) { throw 'The owned denial capture already exists.' }
                            $image = [AvenPinnedInput]::CaptureHeldSidebar($owner, $browserPid, $island, $heldArea,
                                [IntPtr]$heldReorder.ghost_hwnd,[long]$heldReorder.ghost_generation)
                            try { $image.Save($file, [Drawing.Imaging.ImageFormat]::Png) } finally { $image.Dispose() }
                            $heldObservation.capture = $file
                            $heldObservation.capture_area = $heldArea
                            $heldObservation.held_after_capture = [AvenPinnedInput]::HeldReorderPoint($Release[0], $Release[1])
                        }
                    } catch { $heldObservation.observation_error = $_.Exception.Message }
                }
                $deniedInput.input_returned = $true
                try {
                    $proof.denial = Wait-For 'the owned sidebar reorder error while atomic replacement is denied' {
                        $script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $statusType) |
                            Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and
                                $_.Current.Name -in @('Could not read or save the workspace.', 'Could not reorder the tab.') } |
                            ForEach-Object { [string]$_.Current.Name } | Select-Object -First 1
                    }
                } catch {
                    $denialFailure = $_
                    $snapshot = [ordered]@{ timing = 'after_original_denied_warning_wait_failed'; rows = @(); visible_text = @() }
                    $deniedInput.wait_failure = $snapshot
                    try {
                        $foreground = [AvenPinnedInput]::GetForegroundWindow()
                        $snapshot.foreground = [ordered]@{ hwnd = $foreground.ToInt64(); pid = [AvenPinnedInput]::Owner($foreground)
                            class = [AvenPinnedInput]::ClassName($foreground); exact_owner = ($foreground -eq $owner) }
                        $snapshot.default_input_desktop = [AvenPinnedInput]::IsDefaultInputDesktop()
                        if ([AvenPinnedInput]::Owner($owner) -ne $browserPid) { throw 'The exact fixture owner retired.' }
                        $snapshot.gui_state = [AvenPinnedInput]::ProbeGuiState($owner)
                        $saved = Saved-Workspace
                        $space = $saved.spaces | Where-Object { $_.id -ceq $work.id }
                        $snapshot.workspace_sha256 = Saved-Workspace -Digest
                        $snapshot.order = @($space.tabs.id); $snapshot.selected_tab = $space.selectedTabID
                        $tree = [Windows.Automation.AutomationElement]::FromHandle($island)
                        foreach ($name in @('Reorder First', $draftRow)) {
                            $row = Sidebar-Button $name
                            if ($row) {
                                $snapshot.rows += [ordered]@{ name = $name; runtime_id = ($row.GetRuntimeId() -join ',')
                                    status = $row.Current.ItemStatus; enabled = $row.Current.IsEnabled
                                    offscreen = $row.Current.IsOffscreen; bounds = $row.Current.BoundingRectangle }
                            }
                        }
                        $texts = @($tree.FindAll([Windows.Automation.TreeScope]::Descendants, $statusType) |
                            Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen })
                        $snapshot.text_count = $texts.Count; $snapshot.text_truncated = $texts.Count -gt 32
                        $snapshot.visible_text = @($texts | Select-Object -First 32 | ForEach-Object {
                            $text = [string]$_.Current.Name
                            [ordered]@{ text = $text.Substring(0, [Math]::Min(256, $text.Length)); truncated = $text.Length -gt 256
                                runtime_id = ($_.GetRuntimeId() -join ',') }
                        })
                    } catch { $snapshot.observation_error = $_.Exception.Message }
                    throw $denialFailure
                }
                Assert-ReorderUnchanged -Before $proof.drag_order -Expected $dragOrder -Names $dragNames
            } finally { $denyReplace.Dispose() }

            $proof.phase = 'held_motion_retry'
            $paintWaitMs = 170
            function Reorder-StripeDelta($A, $B, [int]$Y, [int]$Radius = 0) {
                $peak = 0
                foreach ($sample in ($Y - $Radius)..($Y + $Radius)) {
                    $peak = [Math]::Max($peak, [Math]::Abs([int]$A.GetPixel(7, $sample).R - $B.GetPixel(7, $sample).R))
                }
                $peak
            }
            $captureGeometry = [ordered]@{}
            $samePreparedGeometry = {
                param($Path)
                $height = 37 * $proof.pitch.dpi / 96.0
                if ([Math]::Abs(($Path.target_bounds[1] - $Path.source_bounds[1]) - $pitch) -gt 1 -or
                    [Math]::Abs($Path.source_bounds[5] - $height) -gt 1 -or
                    [Math]::Abs($Path.target_bounds[5] - $height) -gt 1) { return $false }
                foreach ($entry in @(@{name='Reorder First';id=$Path.source_id;bounds=$Path.source_bounds},
                                     @{name=$draftRow;id=$Path.target_id;bounds=$Path.target_bounds})) {
                    $row = Sidebar-Button $entry.name
                    if (!$row -or ($row.GetRuntimeId() -join ',') -cne $entry.id) { return $false }
                    $bounds = $row.Current.BoundingRectangle
                    $current = @($bounds.Left,$bounds.Top,$bounds.Right,$bounds.Bottom,$bounds.Width,$bounds.Height)
                    for ($index = 0; $index -lt $current.Count; ++$index) {
                        if ([Math]::Abs($current[$index] - $entry.bounds[$index]) -gt 1) { return $false }
                    }
                }
                $true
            }
            $capture = [ordered]@{ before = $null; upper = $null; lower = $null
                paint_wait_ms = $paintWaitMs; contexts = [ordered]@{}; geometry = $null }
            $proof.capture = $capture
            Invoke-ReorderDrag -Source 'Reorder First' -AnchorName $draftRow -After $true -OnHeld {
                param([int[]]$Release)
                $anchorBounds = $captureGeometry.anchor
                $area = $captureGeometry.area
                $contextArea = $captureGeometry.context
                $projectedTop = $captureGeometry.projected_top
                $upper = @($Release[0], [int]($projectedTop + $anchorBounds.Height / 4))
                Move-ReorderPoint $upper
                $capture.upper = Capture-ReorderStrip 'reorder-held-upper' $upper
                $contextFile = Join-Path $run 'reorder-held-upper-context.png'
                $capture.contexts.upper = [ordered]@{ file = $contextFile; point = @($upper); saved = $false }
                Assert-HeldReorderPoint $upper
                if (![AvenPinnedInput]::HeldReorderPoint($upper[0], $upper[1])) {
                    throw 'The exact reorder point and button were not held before context capture.'
                }
                $contextImage = [AvenPinnedInput]::CaptureHeldSidebar($owner,$browserPid,$island,$contextArea,
                    [IntPtr]$heldReorder.ghost_hwnd,[long]$heldReorder.ghost_generation)
                try { $contextImage.Save($contextFile, [Drawing.Imaging.ImageFormat]::Png) } finally { $contextImage.Dispose() }
                $capture.contexts.upper.saved = $true
                if (![AvenPinnedInput]::HeldReorderPoint($upper[0], $upper[1])) {
                    throw 'The exact reorder point and button were not held through context capture.'
                }
                Move-ReorderPoint $Release
                $capture.lower = Capture-ReorderStrip 'reorder-held-lower' $Release
                $contextFile = Join-Path $run 'reorder-held-lower-context.png'
                $capture.contexts.lower = [ordered]@{ file = $contextFile; point = @($Release); saved = $false }
                Assert-HeldReorderPoint $Release
                if (![AvenPinnedInput]::HeldReorderPoint($Release[0], $Release[1])) {
                    throw 'The exact reorder point and button were not held before context capture.'
                }
                $contextImage = [AvenPinnedInput]::CaptureHeldSidebar($owner,$browserPid,$island,$contextArea,
                    [IntPtr]$heldReorder.ghost_hwnd,[long]$heldReorder.ghost_generation)
                try { $contextImage.Save($contextFile, [Drawing.Imaging.ImageFormat]::Png) } finally { $contextImage.Dispose() }
                $capture.contexts.lower.saved = $true
                if (![AvenPinnedInput]::HeldReorderPoint($Release[0], $Release[1])) {
                    throw 'The exact reorder point and button were not held through context capture.'
                }
                $capture.release = $Release
                $sourceQuery = [Windows.Automation.AndCondition]::new(
                    (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Reorder First'),
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button)))
                $capture.visible_source_providers = @($script:window.FindAll(
                    [Windows.Automation.TreeScope]::Descendants, $sourceQuery) |
                    Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen }).Count
                if ($capture.visible_source_providers -gt 1) { throw 'The drag preview duplicated the accessible row.' }
                if ((Saved-Workspace -Digest) -cne $proof.drag_order.sha256 -or
                    [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') -cne $proof.drag_order.write_utc) {
                    throw 'Changing the held insertion cue wrote the Workspace before release.'
                }
            } -OnPrepared {
                param($Path)
                if (!(& $samePreparedGeometry $Path)) { return $false }
                $anchorBounds = [System.Windows.Rect]::new([double]$Path.target_bounds[0], [double]$Path.target_bounds[1],
                    [double]$Path.target_bounds[4], [double]$Path.target_bounds[5])
                $sampleX = [int]($anchorBounds.Left + 40)
                $projectedTop = [int]($anchorBounds.Top - $pitch)
                $area = [Drawing.Rectangle]::FromLTRB($sampleX - 7, $projectedTop - 9,
                    $sampleX + 8, [int]$anchorBounds.Bottom + 8)
                $contextArea = [Drawing.Rectangle]::FromLTRB([int][Math]::Floor($anchorBounds.Left), $area.Top,
                    [int][Math]::Ceiling($anchorBounds.Right), $area.Bottom)
                $captureGeometry.anchor = $anchorBounds
                $captureGeometry.area = $area
                $captureGeometry.context = $contextArea
                $captureGeometry.projected_top = $projectedTop
                $capture.geometry = [ordered]@{ anchor_bounds = @($Path.target_bounds)
                    source_id = $Path.source_id; target_id = $Path.target_id; source_bounds = @($Path.source_bounds)
                    pitch = $pitch; dpi = $dpi; projected_top = $projectedTop
                    strip = @($area.Left,$area.Top,$area.Right,$area.Bottom,$area.Width,$area.Height)
                    context = @($contextArea.Left,$contextArea.Top,$contextArea.Right,$contextArea.Bottom,$contextArea.Width,$contextArea.Height) }
                $capture.before = Capture-ReorderStrip 'reorder-before'
                if (!(& $samePreparedGeometry $Path)) {
                    throw 'The exact prepared rows moved during the baseline capture before any reorder input.'
                }
                $true
            }
            $anchorBounds = $captureGeometry.anchor
            $area = $captureGeometry.area
            $projectedTop = $captureGeometry.projected_top
            $beforeImage = [Drawing.Bitmap]::new($capture.before)
            $upperImage = [Drawing.Bitmap]::new($capture.upper)
            $lowerImage = [Drawing.Bitmap]::new($capture.lower)
            try {
                $top = $projectedTop - $area.Top
                $bottom = $top + [int]$anchorBounds.Height
                $mid = [int](($top + $bottom) / 2)
                $motion = [ordered]@{ upper_cue = (Reorder-StripeDelta -A $upperImage -B $lowerImage -Y $top -Radius 3)
                    lower_cue = (Reorder-StripeDelta -A $upperImage -B $lowerImage -Y $bottom -Radius 3)
                    shifted_top = [Math]::Abs([int]$lowerImage.GetPixel(7, $top + 5).R - $lowerImage.GetPixel(7, $top - 4).R)
                    shifted_bottom = [Math]::Abs([int]$upperImage.GetPixel(7, $bottom - 5).R - $upperImage.GetPixel(7, $bottom + 4).R)
                    old_position = (Reorder-StripeDelta -A $beforeImage -B $lowerImage -Y ($mid + $pitch))
                    settled_position = (Reorder-StripeDelta -A $upperImage -B $lowerImage -Y $mid) }
                $proof.motion = $motion
                $proof.capture = $capture
                if ($motion.upper_cue -lt 50 -or $motion.lower_cue -lt 50 -or $motion.shifted_top -lt 15 -or
                    $motion.shifted_bottom -lt 15 -or $motion.old_position -lt 15 -or $motion.settled_position -gt 4) {
                    throw 'The owned held captures do not show one-pitch vacancy and independently moving insertion edges.'
                }
            } finally { $beforeImage.Dispose(); $upperImage.Dispose(); $lowerImage.Dispose() }
            $proof.retry_order = Wait-For 'the exact off-seed order after releasing the saved retry' { Read-ReorderOrder $finalOrder $finalNames }
            $proof.live = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
            if ([AvenPinnedInput]::Owner($renderer) -ne $browserPid -or
                [AvenPinnedInput]::ClassName($renderer) -cne 'Chrome_RenderWidgetHostHWND' -or
                [AvenPinnedInput]::GetParent($renderer) -ne [IntPtr]$page.viewport_hwnd -or
                ![AvenPinnedInput]::IsWindowVisible($renderer)) {
                throw 'The original native Work renderer changed during reorder.'
            }
            $proof.pointer_status = 'verified'
            $report.checks.Add('Physical row reorder showed one-pitch motion and the held cue, left Escape and invalid or equivalent drops unchanged, and saved after the denied-write retry.')

        } else {
            $proof.pitch = Read-ReorderPitch
            $pitch = [int]$proof.pitch.physical
            $dpi = [int]$proof.pitch.dpi
            $paintWaitMs = 170
        }

        function Record-ReorderHistory([switch]$Initial) {
            $prefix = "/event/sidebar-history/work/$token/"
            $beforeEvents = @((Fixture-State).events | Where-Object { $_.StartsWith($prefix, [StringComparison]::Ordinal) })
            $control = UIA-Item 'Record sidebar history' ([Windows.Automation.ControlType]::Button)
            $bounds = $control.Current.BoundingRectangle
            $id = $control.GetRuntimeId() -join ','
            $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
            $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
            if (!$id -or $bounds.IsEmpty -or $control.Current.IsOffscreen -or !$control.Current.IsEnabled -or
                [AvenPinnedInput]::PageHit($owner, $browserPid, $x, $y) -ne [IntPtr]$page.viewport_hwnd) {
                throw 'The real history button is outside the retained Work document.'
            }
            [AvenPinnedInput]::ClickPage($owner, $browserPid, [IntPtr]$page.viewport_hwnd, $x, $y)
            $snapshot = Wait-For 'one trusted snapshot of the actual retained document history' {
                $events = @((Fixture-State).events | Where-Object { $_.StartsWith($prefix, [StringComparison]::Ordinal) })
                if ($events.Count -gt $beforeEvents.Count + 1) { throw 'The single history click recorded multiple snapshots.' }
                if ($events.Count -ne $beforeEvents.Count + 1) { return }
                $parts = $events[-1].Substring($prefix.Length) -split '\|', 4
                $historyState = if ($parts.Count -eq 4) { $parts[2] | ConvertFrom-Json }
                if ($parts.Count -ne 4 -or $parts[3] -cne $seed.draft.url -or
                    !(Test-SameWorkspaceValue $historyState ([pscustomobject]@{avenSidebarHistory=$seed.draft.url}))) {
                    throw 'The trusted history snapshot changed its real URL or owned history state.'
                }
                $beforeLength = [int]$parts[0]; $length = [int]$parts[1]
                if (($Initial -and $length -ne $beforeLength + 1) -or
                    (!$Initial -and ($beforeLength -ne $demonstration.history.length -or $length -ne $demonstration.history.length))) {
                    throw 'The history button did not push exactly once or the retained history changed.'
                }
                $back = Sidebar-Button Back; $forward = Sidebar-Button Forward
                if (!$back -or !$forward -or !$back.Current.IsEnabled -or $forward.Current.IsEnabled) { return }
                [ordered]@{ document=$token; event=$events[-1]; length=$length; state=$historyState
                    url=$parts[3]; back_enabled=$back.Current.IsEnabled; forward_enabled=$forward.Current.IsEnabled
                    button_runtime_id=$id; click=@($x,$y); focus_change='trusted history button click, then trusted original Edit click' }
            }
            $same = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
            $edit = UIA-Item $field ([Windows.Automation.ControlType]::Edit)
            $editBounds = $edit.Current.BoundingRectangle
            if (($edit.GetRuntimeId() -join ',') -cne $page.runtime_id -or $editBounds.IsEmpty) {
                throw 'The history probe lost the original Edit before explicit focus restoration.'
            }
            [AvenPinnedInput]::ClickPage($owner, $browserPid, [IntPtr]$same.viewport_hwnd,
                [int]($editBounds.Left + $editBounds.Width / 2), [int]($editBounds.Top + $editBounds.Height / 2))
            if ($placementOnly) {
                try { $snapshot.restored_focus = Wait-SidebarPageFocus $owner $field }
                catch {
                    $focusFailure=$_
                    $seen=[ordered]@{phase='after_original_post_history_focus_refusal';history_snapshot=$snapshot;
                        expected_renderer=$renderer.ToInt64();expected_edit_id=$page.runtime_id;
                        observation_scope='After-refusal, non-atomic; no admission, input or wait change'}
                    $demonstration.history_focus_refusal=$seen
                    try {
                        $seen.native_gui=@([AvenPinnedInput]::ProbeGuiState($owner))
                        $seen.default_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                        $seen.owner=Read-ActivationWindow $owner
                        $seen.foreground=Read-ActivationWindow ([AvenPinnedInput]::GetForegroundWindow())
                        $seen.native_focus=Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
                        $seen.viewport=Read-ActivationWindow ([IntPtr]$same.viewport_hwnd)
                    }catch{$seen.native_error_type=$_.Exception.GetBaseException().GetType().FullName}
                    try {
                        $focused=[Windows.Automation.AutomationElement]::FocusedElement
                        $seen.global_ax_present=$null -ne $focused
                        if($focused){
                            $focusedPid=Read-HeldSourceProperty -Source $focused -Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) -ExpectedType ([int])
                            $seen.global_ax=[ordered]@{pid=$focusedPid;same_pid=($focusedPid -eq $browserPid)}
                            if($focusedPid -eq $browserPid){
                                $seen.global_ax.id=$focused.GetRuntimeId() -join ','
                                $seen.global_ax.name=Read-HeldSourceProperty -Source $focused -Property ([Windows.Automation.AutomationElement]::NameProperty) -ExpectedType ([string])
                                $seen.global_ax.focused=Read-HeldSourceProperty -Source $focused -Property ([Windows.Automation.AutomationElement]::HasKeyboardFocusProperty) -ExpectedType ([bool])
                                $seen.global_ax.offscreen=Read-HeldSourceProperty -Source $focused -Property ([Windows.Automation.AutomationElement]::IsOffscreenProperty) -ExpectedType ([bool])
                            }
                        }
                    }catch{$seen.global_ax_error_type=$_.Exception.GetBaseException().GetType().FullName}
                    $seen.original_edit=[ordered]@{timing='Same retained Edit used by the original click, read after refusal';properties=[ordered]@{}}
                    try{$seen.original_edit.id=$edit.GetRuntimeId() -join ','}
                    catch{$seen.original_edit.id_error_type=$_.Exception.GetBaseException().GetType().FullName}
                    foreach($property in @(@('pid',[Windows.Automation.AutomationElement]::ProcessIdProperty,[int]),
                        @('name',[Windows.Automation.AutomationElement]::NameProperty,[string]),
                        @('focused',[Windows.Automation.AutomationElement]::HasKeyboardFocusProperty,[bool]),
                        @('offscreen',[Windows.Automation.AutomationElement]::IsOffscreenProperty,[bool]),
                        @('bounds',[Windows.Automation.AutomationElement]::BoundingRectangleProperty,[Windows.Rect]))){
                        try{$seen.original_edit.properties[$property[0]]=[ordered]@{status='read';value=(Read-HeldSourceProperty -Source $edit -Property $property[1] -ExpectedType $property[2])}}
                        catch{$seen.original_edit.properties[$property[0]]=[ordered]@{status='unavailable';exception_type=$_.Exception.GetBaseException().GetType().FullName}}
                    }
                    throw $focusFailure
                }
            } else {
            $snapshot.restored_focus = Wait-SidebarPageFocus $owner $field
            }
            if ($snapshot.restored_focus.runtime_id -cne $page.runtime_id -or
                $snapshot.restored_focus.focus_hwnd -ne $renderer.ToInt64()) {
                throw 'The explicit post-history click did not restore the original renderer and Edit.'
            }
            $snapshot
        }

        function Choose-PlacementMenu([string]$Name, [string]$Source) {
            $opener = Press-SidebarButton $owner $Source -OpenMenu
            $item = Wait-For "owned enabled placement menu $Name" {
                $current = Find-OwnedMoveItem $Name
                if ($current -and $current.Current.IsEnabled) { $current }
            }
            $id = $item.GetRuntimeId() -join ','
            if (!$id) { throw 'The exact placement MenuItem lacks a RuntimeId.' }
            $item.SetFocus()
            $focus = Wait-For "exact placement MenuItem focus $Name" {
                $current = Read-OwnedKeyboardFocus $owner
                if ($current -and $current.element.Current.ProcessId -eq $browserPid -and
                    $current.element.Current.Name -ceq $Name -and $current.element.Current.ControlType -eq $menuType -and
                    $current.element.Current.IsEnabled -and ($current.element.GetRuntimeId() -join ',') -ceq $id) { $current }
            }
            [AvenPinnedInput]::PressEnter([IntPtr]$focus.foreground, $browserPid, [IntPtr]$focus.focus)
            [ordered]@{ source = $Source; opener = $opener; menu_id = $id; foreground = $focus.foreground; focus = $focus.focus }
        }
        function Read-PinsEndTarget([string]$FolderId, [string]$RegionId, [switch]$Held) {
            $folder = Reorder-Row 'Reorder Placement Folder'
            if (!$FolderId -or ($folder.GetRuntimeId() -join ',') -cne $FolderId -or !$folder.Current.IsEnabled -or
                [AvenPinnedInput]::GetDpiForWindow($owner) -ne $dpi) {
                throw 'The root-Pins end region lost its exact owned folder or DPI.'
            }
            $region = Reorder-Region @('End of Pins', 'Pins drop area') $RegionId
            $point = Reorder-Point $region.bounds
            $folderBounds = $folder.Current.BoundingRectangle
            if ($folderBounds.IsEmpty -or $point[1] -le $folderBounds.Bottom -or
                !$region.bounds.Contains([Windows.Point]::new($point[0], $point[1]))) {
                throw 'The actual root-Pins append point is not below its folder.'
            }
            if ($Held) { Assert-HeldReorderPoint $point } else { Assert-ReorderPoint $point }
            [ordered]@{ point = $point; dpi = $dpi; region = $region; folder_id = $FolderId; folder_bounds = $folderBounds }
        }
        function Invoke-PlacementDrag([string]$Source, [string]$Target, [string]$Stem, [switch]$Cancel, [switch]$PinsEnd, [switch]$Noop, [switch]$PageGhost) {
            $proof.phase = $Stem
            $sourceRow = Reorder-Row $Source
            $sourceId = $sourceRow.GetRuntimeId() -join ','
            $sourceBounds = $sourceRow.Current.BoundingRectangle
            $sourceAccess = [ordered]@{control=$sourceRow.Current.IsControlElement;content=$sourceRow.Current.IsContentElement
                focusable=$sourceRow.Current.IsKeyboardFocusable}
            if ($PinsEnd) {
                $folderId = (Reorder-Row 'Reorder Placement Folder').GetRuntimeId() -join ','
                $pinsEndBefore = Read-PinsEndTarget $folderId ''
                $targetId = $pinsEndBefore.region.runtime_id
                $targetBounds = $pinsEndBefore.region.bounds
            } elseif ($Target -ceq 'Essentials') {
                $targetRegion = Reorder-Region @($Target)
                $targetId = $targetRegion.runtime_id
                $targetBounds = $targetRegion.bounds
            } else {
                $targetRow = Reorder-Row $Target
                $targetId = $targetRow.GetRuntimeId() -join ','
                $targetBounds = $targetRow.Current.BoundingRectangle
            }
            $from = Reorder-Point $sourceBounds
            $before = Saved-Workspace -Digest
            $write = [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o')
            $sample = [ordered]@{ source = $Source; source_id = $sourceId; source_bounds = $sourceBounds
                target = $Target; target_id = $targetId; target_bounds = $targetBounds; canceled = [bool]$Cancel }
            $sourceTabs = @{
                'Reorder Pin'=$seed.pin.id; 'Essential Reorder Pin'=$seed.pin.id
                'Reorder First'=$seed.first.id; 'Essential Reorder First'=$seed.first.id
                'Work Draft, selected'=$seed.draft.id; 'Essential Work Draft'=$seed.draft.id
            }
            $sample.source_tab_id = $sourceTabs[$Source]
            if (!$sample.source_tab_id) { throw 'The physical drag lacks its exact seeded source UUID.' }
            $retainedBounds = [AvenPinnedInput]::ViewportBounds($owner, $browserPid, [IntPtr]$page.viewport_hwnd)
            function Assert-PlacementHeld {
                if ((Saved-Workspace -Digest) -cne $before -or
                    [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') -cne $write) {
                    throw 'The held source changed saved identity, selection or metadata before release.'
                }
                $queue = [AvenPinnedInput]::ProbeGuiState($owner)
                if (($sourceRow.GetRuntimeId() -join ',') -cne $sourceId -or (Read-HeldSourceProperty -Source $sourceRow -Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) -ExpectedType ([int])) -ne $browserPid -or
                    (Read-HeldSourceProperty -Source $sourceRow -Property ([Windows.Automation.AutomationElement]::IsControlElementProperty) -ExpectedType ([bool])) -or (Read-HeldSourceProperty -Source $sourceRow -Property ([Windows.Automation.AutomationElement]::IsContentElementProperty) -ExpectedType ([bool])) -or $queue.Count -ne 7 -or
                    $queue[3] -ne $sample.native_focus -or $queue[4] -ne $sample.native_capture) {
                    throw 'The held drag lost its original Raw source identity, focus or native capture observation.'
                }
                $current = [AvenPinnedInput]::SidebarDragGhost($owner, $browserPid)
                if ($current.Count -ne 2 -or $current[0] -ne $sample.ghost_hwnd -or $current[1] -ne $sample.ghost_generation) {
                    throw 'The held drag lost its exact native ghost identity.'
                }
                # Read retained DOM state; the inert held ghost can cover the Edit's physical hit.
                $viewport = [IntPtr]$page.viewport_hwnd
                $retainedRoot = [Windows.Automation.AutomationElement]::FromHandle($viewport)
                $retainedEdit = Find-Named -Root $retainedRoot -Name 'Work Draft field' -Type ([Windows.Automation.ControlType]::Edit)
                if (!$retainedEdit -or $retainedEdit.Current.ProcessId -ne $browserPid -or
                    $retainedEdit.Current.IsOffscreen -or ($retainedEdit.GetRuntimeId() -join ',') -cne $page.runtime_id) {
                    throw 'The held document lost its original Edit under the exact retained viewport.'
                }
                $bounds = $retainedEdit.Current.BoundingRectangle
                $x = [int]($bounds.Left + $bounds.Width / 2)
                $y = [int]($bounds.Top + $bounds.Height / 2)
                if ($bounds.IsEmpty -or $bounds.Width -lt 4 -or $bounds.Height -lt 4 -or !$retainedBounds.Contains($x, $y)) {
                    throw 'The held document Edit left its retained viewport bounds.'
                }
                $observed = [pscustomobject]@{value = (Field-Value $retainedEdit)
                    runtime_id = ($retainedEdit.GetRuntimeId() -join ','); viewport_hwnd = $viewport.ToInt64()}
                $hit = [AvenPinnedInput]::ObserveHeldSidebarPoint($owner, $browserPid, $island,
                    $viewport, $renderer, $retainedBounds, [IntPtr]$sample.ghost_hwnd,
                    [long]$sample.ghost_generation, $x, $y)
                if ($hit.Count -ne 3 -or $hit[1] -ne $renderer.ToInt64()) {
                    throw 'The held document is not beneath its exact retained renderer or inert owned ghost.'
                }
                $null = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests -RetainedObservation $observed
            }
            function Move-PlacementPoint([int[]]$Point) {
                Assert-PlacementHeld
                [AvenPinnedInput]::MoveHeldSidebarPointer($owner, $browserPid, $island, [IntPtr]$sample.native_capture,
                    [IntPtr]$sample.native_focus, [IntPtr]$page.viewport_hwnd, $renderer, $retainedBounds, [IntPtr]$sample.ghost_hwnd,
                    [long]$sample.ghost_generation, $Point[0], $Point[1])
                Assert-PlacementHeld
            }
            $placement.captures[$Stem] = $sample
            if ($PinsEnd) { $sample.pins_end_before = $pinsEndBefore }
            $area = [Drawing.Rectangle]::FromLTRB([int][Math]::Floor([Math]::Min($sourceBounds.Left, $targetBounds.Left)),
                [int][Math]::Floor([Math]::Min($sourceBounds.Top, $targetBounds.Top)),
                [int][Math]::Ceiling([Math]::Max($sourceBounds.Right, $targetBounds.Right)),
                [int][Math]::Ceiling([Math]::Max($sourceBounds.Bottom, $targetBounds.Bottom)))
            $sample.before = Capture-ReorderStrip ($Stem + '-before')
            Assert-ReorderPoint $from
            if (!$sourceId -or !$targetId -or ($sourceRow.GetRuntimeId() -join ',') -cne $sourceId -or
                !$sourceRow.Current.BoundingRectangle.Equals($sourceBounds)) { throw 'The placement source changed before press.' }
            if ($PinsEnd) { $sample.pins_end_press = Read-PinsEndTarget $folderId $targetId }
            $sample.ghost_before_press = @([AvenPinnedInput]::SidebarDragGhost($owner, $browserPid))
            if ($sample.ghost_before_press.Count) { throw 'An older owned drag ghost is still present before the new gesture.' }
            $heldReorder=@{source=$sourceRow;id=$sourceId;ghost_hwnd=0;canceled=$false}
            [AvenPinnedInput]::MoveOwnedPointer($owner, $browserPid, $from[0], $from[1], $false)
            try {
                [AvenPinnedInput]::BeginSidebarDrag($owner, $browserPid, $island, $from[0], $from[1])
                $lift = @(($from[0] + [int][Math]::Ceiling(8 * $dpi / 96)), $from[1])
                Move-ReorderPoint $lift
                $nativeDrag = Wait-For 'the original Raw source and one fresh native drag ghost with unchanged native focus/capture' {
                    $queue = [AvenPinnedInput]::ProbeGuiState($owner)
                    $ghost = [AvenPinnedInput]::SidebarDragGhost($owner, $browserPid)
                    $raw = $sourceRow.Current
                    if ($queue.Count -ne 7 -or $queue[2] -ne $owner.ToInt64() -or
                        ($queue[4] -ne 0 -and [AvenPinnedInput]::DirectChild($owner, [IntPtr]$queue[4]) -ne $island)) {
                        throw 'The new held drag acquired foreign native capture or lost its exact owner.'
                    }
                    if ($ghost.Count -eq 2 -and $ghost[0] -eq $heldReorder.ghost_hwnd -and $ghost[1] -eq $heldReorder.ghost_generation -and
                        $queue[3] -eq $heldReorder.focus -and $queue[4] -eq $heldReorder.capture -and
                        ($sourceRow.GetRuntimeId() -join ',') -ceq $sourceId -and
                        $raw.ProcessId -eq $browserPid -and !$raw.IsControlElement -and !$raw.IsContentElement -and
                        [AvenPinnedInput]::DirectChild($owner, [IntPtr]$queue[3]) -eq $island) {
                        [ordered]@{capture=$queue[4];focus=$queue[3];ghost=$ghost}
                    }
                }
                $sample.native_capture = $nativeDrag.capture
                $sample.native_focus = $nativeDrag.focus
                $sample.ghost_hwnd = $nativeDrag.ghost[0]
                $sample.ghost_generation = $nativeDrag.ghost[1]
                $sample.retained_viewport_bounds = $retainedBounds
                if ($PageGhost) {
                    $edit = UIA-Item $field ([Windows.Automation.ControlType]::Edit)
                    $editBounds = $edit.Current.BoundingRectangle
                    $pagePoint = @([int]($editBounds.Left + $editBounds.Width / 2), [int]($editBounds.Top + $editBounds.Height / 2))
                    if (($edit.GetRuntimeId() -join ',') -cne $page.runtime_id -or $editBounds.IsEmpty -or
                        !($retainedBounds.Contains($pagePoint[0], $pagePoint[1]))) { throw 'The page ghost waypoint lost the original Edit.' }
                    Move-PlacementPoint $pagePoint
                    Start-Sleep -Milliseconds $paintWaitMs
                    Assert-PlacementHeld
                    if (![AvenPinnedInput]::HeldReorderPoint($pagePoint[0], $pagePoint[1])) { throw 'The actual page ghost waypoint was not held.' }
                    $hit = [AvenPinnedInput]::ObserveHeldSidebarPoint($owner, $browserPid, $island,
                        [IntPtr]$page.viewport_hwnd, $renderer, $retainedBounds, [IntPtr]$sample.ghost_hwnd,
                        [long]$sample.ghost_generation, $pagePoint[0], $pagePoint[1])
                    $actualHit = [AvenPinnedInput]::PhysicalHitWindow($pagePoint[0], $pagePoint[1])
                    Assert-PlacementHeld
                    if ($hit.Count -ne 3 -or $hit[0] -ne $actualHit.ToInt64() -or $hit[1] -ne $renderer.ToInt64()) {
                        throw 'The held page point lost its actual physical hit or separately authenticated retained renderer.'
                    }
                    $sample.page_ghost = [ordered]@{point=$pagePoint;page_runtime_id=$page.runtime_id;document=$token
                        ghost_hwnd=$sample.ghost_hwnd;ghost_generation=$sample.ghost_generation
                        actual_hit_hwnd=$actualHit.ToInt64();actual_hit_class=[AvenPinnedInput]::ClassName($actualHit)
                        actual_hit_pid=[AvenPinnedInput]::Owner($actualHit);actual_hit_parent=[AvenPinnedInput]::GetParent($actualHit).ToInt64()
                        actual_hit_kind=$(if($hit[2] -eq 1){'qualified_owned_ghost'}else{'retained_renderer'})
                        separately_authenticated_underlay=$hit[1];underlay_qualification='native child z-order, geometry and window region; actual hit unchanged'
                        rendering='requires owned-secondary WGC frame review'}
                }
                for ($step = 1; $step -le 6; ++$step) {
                    # The lifted source and Essential preview can move the folder and the Pins-end neighbors.
                    if ($PinsEnd) {
                        $sample.pins_end_held = Read-PinsEndTarget $folderId $targetId -Held
                        $at = $sample.pins_end_held.point
                    } else {
                        if ($Target -ceq 'Essentials') {
                            $targetBounds = (Reorder-Region @($Target) $targetId).bounds
                        } else {
                            $current = Reorder-Row $Target
                            if (($current.GetRuntimeId() -join ',') -cne $targetId) { throw 'The exact placement target changed while held.' }
                            $targetBounds = $current.Current.BoundingRectangle
                        }
                        $at = if ($Noop) { $from } else { Reorder-Point $targetBounds }
                    }
                    Move-PlacementPoint @([int]($lift[0] + ($at[0] - $lift[0]) * $step / 6),
                        [int]($lift[1] + ($at[1] - $lift[1]) * $step / 6))
                    Start-Sleep -Milliseconds 40
                }
                $sample.release = $at
                $sample.held = Capture-ReorderStrip ($Stem + '-held') $at
                if ($PinsEnd) {
                    $sample.pins_end_release = Read-PinsEndTarget $folderId $targetId -Held
                    if ($at[0] -ne $sample.pins_end_release.point[0] -or $at[1] -ne $sample.pins_end_release.point[1]) {
                        throw 'The held root-Pins release point left its exact named product region.'
                    }
                }
                if ($Target -ceq 'Essentials') {
                    $freshRegion = Reorder-Region @($Target) $targetId
                    if (!$freshRegion.bounds.Contains([Windows.Point]::new($at[0], $at[1]))) {
                        throw 'The held release point left its exact current Essentials region.'
                    }
                }
                $query = [Windows.Automation.AndCondition]::new(
                    (Property ([Windows.Automation.AutomationElement]::NameProperty) $Source),
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button)))
                $sample.visible_source_providers = @($script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $query) |
                    Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen }).Count
                $rawSource = $sourceRow.Current
                $sample.held_source_accessibility = [ordered]@{runtime_id=($sourceRow.GetRuntimeId() -join ',')
                    control=$rawSource.IsControlElement;content=$rawSource.IsContentElement;focusable=$rawSource.IsKeyboardFocusable}
                if ($sample.held_source_accessibility.runtime_id -cne $sourceId -or
                    $rawSource.IsControlElement -or $rawSource.IsContentElement) {
                    throw 'The lifted source remained in the accessibility Control/Content view.'
                }
                $ghostRoot = [Windows.Automation.AutomationElement]::FromHandle([IntPtr]$sample.ghost_hwnd)
                $ghostNodes = @($ghostRoot) + @($ghostRoot.FindAll([Windows.Automation.TreeScope]::Descendants,
                    [Windows.Automation.Condition]::TrueCondition))
                if ($ghostNodes.Count -gt 128) { throw 'The owned ghost accessibility subtree exceeded its bounded observation.' }
                $sample.ghost_accessibility = @(foreach ($node in $ghostNodes) {
                    $properties = $node.Current
                    $patterns = @($node.GetSupportedPatterns() | ForEach-Object { $_.ProgrammaticName })
                    $interactive = $properties.IsKeyboardFocusable -or @($patterns | Where-Object {
                        $_ -cin @('InvokePatternIdentifiers.Pattern','SelectionItemPatternIdentifiers.Pattern','ValuePatternIdentifiers.Pattern',
                            'RangeValuePatternIdentifiers.Pattern','TogglePatternIdentifiers.Pattern','ExpandCollapsePatternIdentifiers.Pattern',
                            'WindowPatternIdentifiers.Pattern','TransformPatternIdentifiers.Pattern','ScrollPatternIdentifiers.Pattern')
                    }).Count -gt 0
                    if ($properties.ProcessId -ne $browserPid -or
                        (($properties.IsControlElement -or $properties.IsContentElement) -and $interactive)) {
                        throw 'The actual owned ghost exposes an accessible interactive control.'
                    }
                    [ordered]@{runtime_id=($node.GetRuntimeId() -join ',');type=$properties.ControlType.ProgrammaticName
                        control=$properties.IsControlElement;content=$properties.IsContentElement;focusable=$properties.IsKeyboardFocusable;patterns=$patterns}
                })
                if ($sample.visible_source_providers -gt 1 -or (Saved-Workspace -Digest) -cne $before -or
                    [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') -cne $write) {
                    throw 'The held placement duplicated the accessible row or wrote before release.'
                }
                Assert-PlacementHeld
                $releaseHit = [AvenPinnedInput]::ObserveHeldSidebarPoint($owner, $browserPid, $island,
                    [IntPtr]$page.viewport_hwnd, $renderer, $retainedBounds, [IntPtr]$sample.ghost_hwnd,
                    [long]$sample.ghost_generation, $at[0], $at[1])
                Assert-PlacementHeld
                if ($releaseHit.Count -ne 3 -or $releaseHit[1] -ne $island.ToInt64()) {
                    throw 'The held release point lost its freshly authenticated exact sidebar surface.'
                }
                $sample.release_hit = [ordered]@{actual_hit=$releaseHit[0];underlay=$releaseHit[1];owned_ghost_hit=($releaseHit[2] -eq 1)}
                if ($Cancel) {
                    $native = [AvenPinnedInput]::FocusedWindow($owner)
                    if ([AvenPinnedInput]::Owner($native) -ne $browserPid -or
                        [AvenPinnedInput]::DirectChild($owner, $native) -ne $island) { throw 'Placement Escape lost its owning WinUI site.' }
                    [AvenPinnedInput]::PressEscape($owner, $browserPid, $native)
                }
            } finally { [AvenPinnedInput]::ReleaseSidebarDrag() }
            $sample.after = Capture-ReorderStrip ($Stem + '-after')
            if ($Cancel -or $Noop -or $Target -ceq 'Hide Sidebar') {
                $sample.restored_source_accessibility = Wait-For 'the same source accessibility peer after cancel or unchanged drop' {
                    $restored = Sidebar-Button $Source
                    if (!$restored -or ($restored.GetRuntimeId() -join ',') -cne $sourceId -or
                        $restored.Current.IsControlElement -ne $sourceAccess.control -or
                        $restored.Current.IsContentElement -ne $sourceAccess.content -or
                        $restored.Current.IsKeyboardFocusable -ne $sourceAccess.focusable) { return }
                    [ordered]@{runtime_id=$sourceId;control=$restored.Current.IsControlElement
                        content=$restored.Current.IsContentElement;focusable=$restored.Current.IsKeyboardFocusable}
                }
            }
        }

        $proof.phase = 'recorded_placement_demonstration'
        $demonstration = [ordered]@{ a_tab=$seed.first.id; b_tab=$seed.draft.id; captures=[ordered]@{} }
        $proof.demonstration = $demonstration
        if ($placementOnly) {
            $demonstration.continuity = [ordered]@{
                scope='Fresh owned unaffected control identities; bounded exposed title peers only. RuntimeId does not prove opacity/compositor continuity.'
                samples=[Collections.Generic.List[object]]::new() }
            function Read-PlacementContinuity([string]$Phase) {
                if ([AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                    [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or
                    ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    [AvenPinnedInput]::Owner($island) -ne $browserPid -or
                    [AvenPinnedInput]::DirectChild($owner,$island) -ne $island) {
                    throw 'The continuity sample lost its exact owned foreground island.'
                }
                $root = [Windows.Automation.AutomationElement]::FromHandle($island)
                if ($root.Current.ProcessId -ne $browserPid -or [IntPtr]$root.Current.NativeWindowHandle -ne $island) {
                    throw 'The continuity root is not the current native island provider.'
                }
                $sample = [ordered]@{phase=$Phase;controls=[ordered]@{}}
                $definitions = @(
                    @{role='last';name='Reorder Last';type='ControlType.Button';title=$true},
                    @{role='ordinary_first';name='Reorder First';type='ControlType.Button';geometry_only=$true},
                    @{role='pin';name='Reorder Pin';type='ControlType.Button';title=$true},
                    @{role='heading';name=$work.name;type='ControlType.Button';title=$true;heading=$true},
                    @{role='essentials';name='Essentials';type='ControlType.Group'},
                    @{role='scroll';name='Space tabs'},
                    @{role='new_tab';name='New Tab';type='ControlType.Button';title=$true;in_scroll=$true},
                    @{role='back';name='Back';type='ControlType.Button';disabled_ok=$true})
                $scroll = $null
                foreach ($definition in $definitions) {
                    if ($definition.geometry_only -and $Phase -ceq 'after_background_a_essentials') {
                        $sample.ordinary_pair=[ordered]@{status='not_applicable_first_changed_to_essential'}
                        continue
                    }
                    $queryRoot = if ($definition.in_scroll) { $scroll } else { $root }
                    if (!$queryRoot) { throw 'The continuity ScrollViewer scope was not established.' }
                    $query = Property ([Windows.Automation.AutomationElement]::NameProperty) $definition.name
                    $matchedItems = @($queryRoot.FindAll([Windows.Automation.TreeScope]::Descendants,$query) | Where-Object {
                        $state=$_.Current
                        $state.ProcessId -eq $browserPid -and !$state.IsOffscreen -and
                        ($state.IsEnabled -or $definition.disabled_ok) -and
                        (!$definition.type -or $state.ControlType.ProgrammaticName -ceq $definition.type) -and
                        (!$definition.heading -or $state.ItemStatus -cin @('Expanded','Collapsed'))
                    })
                    if ($matchedItems.Count -ne 1) { throw "The current owned continuity control is absent or ambiguous: $($definition.role)." }
                    $element = $matchedItems[0];$current = $element.Current
                    $identity = $element.GetRuntimeId() -join ','
                    if (!$identity -or $current.BoundingRectangle.IsEmpty) { throw 'A continuity peer lacks current identity/bounds.' }
                    $record = [ordered]@{name=$current.Name;runtime_id=$identity;type=$current.ControlType.ProgrammaticName
                        enabled=$current.IsEnabled;bounds=$current.BoundingRectangle}
                    if ($definition.role -ceq 'scroll') { $scroll=$element }
                    if ($definition.title) {
                        $walker=[Windows.Automation.TreeWalker]::RawViewWalker
                        $pending=[Collections.Generic.Stack[object]]::new();$pending.Push(@{element=$element;depth=0})
                        $labels=[Collections.Generic.List[object]]::new();$visited=0
                        while ($pending.Count) {
                            if (++$visited -gt 96) { throw 'The continuity title RawView subtree exceeded its node bound.' }
                            $entry=$pending.Pop();$node=$entry.element;$state=$node.Current
                            if ($state.ProcessId -ne $browserPid) { throw 'A foreign provider appeared in the owned title subtree.' }
                            if ($state.ControlType -eq [Windows.Automation.ControlType]::Text -and
                                $state.Name -ceq $definition.name -and !$state.IsOffscreen) {
                                $labelId=$node.GetRuntimeId() -join ','
                                if (!$labelId) { throw 'An exposed continuity title lacks a RuntimeId.' }
                                $labels.Add([ordered]@{runtime_id=$labelId;name=$state.Name;type=$state.ControlType.ProgrammaticName})
                            }
                            if ($entry.depth -gt 0) {
                                $next=$walker.GetNextSibling($node)
                                if ($next) { $pending.Push(@{element=$next;depth=$entry.depth}) }
                            }
                            $child=$walker.GetFirstChild($node)
                            if ($child) {
                                if ($entry.depth -ge 16) { throw 'The continuity title RawView subtree exceeded its depth bound.' }
                                $pending.Push(@{element=$child;depth=($entry.depth+1)})
                            }
                        }
                        if ($labels.Count -gt 1) { throw 'The owned continuity title Text peer is ambiguous.' }
                        $record.title_peer = [ordered]@{status=$(if($labels.Count){'exposed'}else{'unverified_not_exposed'})
                            nodes=$visited;node_limit=96;depth_limit=16;peers=@($labels.ToArray())}
                    }
                    if ($definition.geometry_only) {
                        $sample.ordinary_pair=[ordered]@{status='sampled';first=$record;last=$sample.controls.last}
                    } else { $sample.controls[$definition.role]=$record }
                }
                $sample
            }
            function Assert-OrdinaryPairGeometry($Sample) {
                $pair=$Sample.ordinary_pair
                if ($pair.status -ceq 'not_applicable_first_changed_to_essential' -and
                    $Sample.phase -ceq 'after_background_a_essentials') { return }
                if ($pair.status -cne 'sampled') { throw 'The ordinary First/Last geometry status is absent or unknown.' }
                $first=$pair.first.bounds;$last=$pair.last.bounds
                foreach ($rect in @($first,$last)) {
                    foreach ($component in @('Left','Top','Right','Bottom','Width','Height')) {
                        $value=[double]$rect.$component
                        if ([double]::IsNaN($value) -or [double]::IsInfinity($value)) {
                            throw 'A settled ordinary First/Last row has nonfinite bounds.'
                        }
                    }
                }
                if ($first.Width -le 0 -or $first.Height -le 0 -or $last.Width -le 0 -or $last.Height -le 0) {
                    throw 'A settled ordinary First/Last row has no positive area.'
                }
                $pair.overlap_width=[Math]::Min($first.Right,$last.Right)-[Math]::Max($first.Left,$last.Left)
                $pair.overlap_height=[Math]::Min($first.Bottom,$last.Bottom)-[Math]::Max($first.Top,$last.Top)
                if ($pair.overlap_width -gt 0 -and $pair.overlap_height -gt 0) {
                    throw 'Settled ordinary First/Last rows overlap with positive area.'
                }
            }
            function Assert-PlacementContinuity([string]$Phase) {
                $sample=Read-PlacementContinuity $Phase
                $demonstration.continuity.samples.Add($sample)
                foreach ($role in $continuityBaseline.controls.Keys) {
                    $before=$continuityBaseline.controls[$role];$after=$sample.controls[$role]
                    if ($after.runtime_id -cne $before.runtime_id -or $after.type -cne $before.type -or $after.name -cne $before.name) {
                        throw "An unaffected current sidebar peer was replaced: $role."
                    }
                    if ($before.title_peer) {
                        if ($before.title_peer.status -ceq 'exposed') {
                            if ($after.title_peer.status -cne 'exposed' -or
                                $after.title_peer.peers[0].runtime_id -cne $before.title_peer.peers[0].runtime_id) {
                                throw "An unaffected exposed sidebar title peer was replaced: $role."
                            }
                            $after.title_peer.continuity='same_exposed_title_peer'
                        } else { $after.title_peer.continuity='unverified_no_original_title_peer' }
                    }
                }
                if ($sample.ordinary_pair.status -ceq 'sampled' -and
                    $sample.ordinary_pair.first.runtime_id -cne $continuityBaseline.ordinary_pair.first.runtime_id) {
                    throw 'The unaffected ordinary First peer was replaced before its Essential move.'
                }
                Assert-OrdinaryPairGeometry $sample
                $sample
            }
            $continuityBaseline=Read-PlacementContinuity 'before_existing_trusted_history_push'
            $demonstration.continuity.samples.Add($continuityBaseline)
            Assert-OrdinaryPairGeometry $continuityBaseline
            if ($continuityBaseline.controls.back.enabled) { throw 'The existing history action cannot witness a Back capability change from this state.' }
        }
        $demonstration.history = Record-ReorderHistory -Initial
        if ($placementOnly) {
            $historyContinuity=Assert-PlacementContinuity 'after_existing_trusted_history_push'
            if (!$historyContinuity.controls.back.enabled) { throw 'The trusted push did not refresh the actual Back capability.' }
        }
        $demoBaseline = Saved-Workspace | ConvertTo-Json -Depth 100 -Compress
        $demoState = Fixture-State
        $aToken = @($demoState.loads.'reorder-first')
        if ($aToken.Count -ne 1 -or $aToken[0] -cnotmatch '^[0-9a-f]{32}$' -or
            @($demoState.loads.work).Count -ne 1 -or $demoState.loads.work[0] -cne $token) {
            throw 'The demonstration requires both original loaded documents, with no new selection or lazy load.'
        }
        $aToken = $aToken[0]
        $aVisibility = "/event/reorder-visibility/reorder-first/$aToken/"
        $bVisibility = "/event/reorder-visibility/work/$token/"
        $demoVisibility = Wait-For 'the original background A and visible B document visibility' {
            $events = @((Fixture-State).events)
            $a = @($events | Where-Object { $_.StartsWith($aVisibility, [StringComparison]::Ordinal) })
            $b = @($events | Where-Object { $_.StartsWith($bVisibility, [StringComparison]::Ordinal) })
            if ($a.Count -and $b.Count -and $a[-1] -ceq ($aVisibility+'hidden') -and $b[-1] -ceq ($bVisibility+'visible')) {
                [ordered]@{ a=$a; b=$b }
            }
        }
        $demoStartOrder = if ($placementOnly) { $initial } else { $finalOrder }
        $pinOrder = if ($placementOnly) {
            @($seed.pin.id, $seed.first.id, $seed.last.id, $seed.draft.id)
        } else {
            @($seed.pin.id, $seed.last.id, $seed.first.id, $seed.draft.id)
        }
        $placement = $demonstration

        function Read-DemonstrationState([string]$A, [string]$B, [string[]]$Order, [switch]$InitialState) {
            $saved = Saved-Workspace
            $expected = $demoBaseline | ConvertFrom-Json
            $expectedSpace = $expected.spaces | Where-Object { $_.id -ceq $work.id }
            foreach ($change in @(@{id=$seed.first.id;placement=$A}, @{id=$seed.draft.id;placement=$B})) {
                $entry = $expectedSpace.tabs | Where-Object { $_.id -ceq $change.id }
                $entry.pinned = $change.placement -cne 'tabs'
                foreach ($name in @('essential','folderID','pinnedURL','pinnedTitle')) { $entry.PSObject.Properties.Remove($name) }
                if ($entry.pinned) {
                    $entry | Add-Member NoteProperty pinnedURL $entry.url
                    $entry | Add-Member NoteProperty pinnedTitle $entry.title
                }
                if ($change.placement -ceq 'essentials') { $entry | Add-Member NoteProperty essential $true }
            }
            $expectedSpace.tabs = @(foreach ($id in $Order) { $expectedSpace.tabs | Where-Object { $_.id -ceq $id } })
            if (!$InitialState) {
                # The first root drop makes the previously implicit order explicit.
                # Removing B later prunes only its own entry.
                $roots = @(
                    [pscustomobject]@{tab=[pscustomobject]@{_0=$seed.pin.id}}
                    [pscustomobject]@{folder=[pscustomobject]@{_0=$seed.folder.id}}
                )
                if ($B -ceq 'pins') {
                    $roots += [pscustomobject]@{tab=[pscustomobject]@{_0=$seed.draft.id}}
                }
                $expectedSpace | Add-Member NoteProperty pinnedOrder $roots -Force
            }
            if (!(Test-SameWorkspaceValue $saved $expected)) { return }
            $aName = if ($A -ceq 'essentials') { 'Essential Reorder First' } else { 'Reorder First' }
            $bName = if ($B -ceq 'essentials') { 'Essential Work Draft' } else { $draftRow }
            $aRow = Sidebar-Button $aName; $bRow = Sidebar-Button $bName
            if (!$aRow -or !$bRow -or $aRow.Current.ItemStatus -ceq 'Selected' -or $bRow.Current.ItemStatus -cne 'Selected') { return }
            $state = Fixture-State
            $aEvents = @($state.events | Where-Object { $_.StartsWith($aVisibility, [StringComparison]::Ordinal) })
            $bEvents = @($state.events | Where-Object { $_.StartsWith($bVisibility, [StringComparison]::Ordinal) })
            if (@($state.loads.'reorder-first').Count -ne 1 -or $state.loads.'reorder-first'[0] -cne $aToken -or
                @($state.loads.work).Count -ne 1 -or $state.loads.work[0] -cne $token -or
                $state.events -ccontains "/event/retired/reorder-first/$aToken/" -or
                !(Test-SameWorkspaceValue $aEvents $demoVisibility.a) -or !(Test-SameWorkspaceValue $bEvents $demoVisibility.b)) {
                throw 'The drag selected, hid, retired or reloaded an original demonstration document.'
            }
            $same = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
            if ([AvenPinnedInput]::Owner($renderer) -ne $browserPid -or
                [AvenPinnedInput]::GetParent($renderer) -ne [IntPtr]$same.viewport_hwnd -or
                ![AvenPinnedInput]::IsWindowVisible($renderer)) { throw 'The demonstration replaced the original selected renderer.' }
            [ordered]@{ a=$A; b=$B; order=$Order; selection=$seed.draft.id; a_document=$aToken; b_document=$token
                page=$same; requests=@($state.requests | Where-Object { $_ -cne '/favicon.ico' })
                a_runtime_id=($aRow.GetRuntimeId() -join ','); b_runtime_id=($bRow.GetRuntimeId() -join ',')
                sha256=(Saved-Workspace -Digest); write_utc=[IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') }
        }

        if ($placementOnly) {
            $recordFocused = {
                param([string]$Stem,[scriptblock]$Action)
                try {
                    $null = Record-PinMotion $Stem $Action -OwnedDrag -Clips $proof.drag_motion_clips
                } catch {
                    $recordingFailure = $_
                    $failed = @($proof.drag_motion_clips | Where-Object {$_.artifact -ceq ($Stem+'-motion')})
                    if ($failed.Count -ne 1 -or !$failed[0].action_returned_successfully -or
                        !$failed[0].owner_verified_after_action -or $failed[0].error -or !$failed[0].capture_error) { throw }
                    $demonstration.recording_failure = [ordered]@{artifact=$Stem;status=$failed[0].status;
                        error=$recordingFailure.Exception.Message;capture_error=$failed[0].capture_error;
                        scope='Recorder finalization after successful action and post-action exact owner proof; overall result stays failed'}
                    $outcome = [ordered]@{status='beginning';recording_verified=$false}
                    $demonstration.functional_after_recording_failure = $outcome
                    try {
                        if ($Stem -ceq 'demo-selected-b-pins') {
                            $demonstration.b_pinned = Wait-For 'selected B pinned without replacing its live document' {
                                Read-DemonstrationState -A tabs -B pins -Order $pinOrder
                            }
                        } elseif ($Stem -ceq 'demo-background-a-essential') {
                            $demonstration.a_essential = Wait-For 'background loaded A in Essentials while B stays selected and visible' {
                                Read-DemonstrationState -A essentials -B pins -Order $finalOrder
                            }
                            $demonstration.history_after_background_placement = Record-ReorderHistory
                            $null = Read-DemonstrationState -A essentials -B pins -Order $finalOrder
                            $demonstration.final = Wait-For 'the focused two-gesture retained state and original documents' {
                                Read-DemonstrationState -A essentials -B pins -Order $finalOrder
                            }
                            Assert-DemonstrationEssentialGroup @('Essential Reorder First')
                            $outcome.essential_group_verified=$true
                        } else { throw 'Unknown focused recording outcome.' }
                        $outcome.status='verified'
                    } catch {
                        $outcome.status='failed';$outcome.error=$_.Exception.Message
                        $outcome.error_type=$_.Exception.GetBaseException().GetType().FullName
                    }
                    throw $recordingFailure
                }
            }
            $returnFocusedPointer = {
                param($Gesture)
                $returned = [ordered]@{scope='Separate unheld pointer return after the second release, before the recording tail';
                    point=$entryPoint;input='one native pointer move, no click, keys or focus call'}
                $demonstration.post_gesture_pointer_return=$returned
                $returned.page_before = & $entryGuard
                [AvenPinnedInput]::RequireIdleMouse($false)
                $null = Wait-For 'retirement of the same released ghost before the unheld page return' {
                    $ghost=@([AvenPinnedInput]::SidebarDragGhost($owner,$browserPid))
                    if (!$ghost.Count) { return $true }
                    if ($ghost.Count -ne 2 -or $ghost[0] -ne $Gesture.ghost_hwnd -or $ghost[1] -ne $Gesture.ghost_generation) {
                        throw 'A different ghost appeared before the unheld page return.'
                    }
                } -TimeoutSeconds 2
                $returned.page_before_move = & $entryGuard
                $returned.queue_before=@([AvenPinnedInput]::ProbeGuiState($owner))
                if ($returned.queue_before.Count -ne 7 -or $returned.queue_before[2] -ne $owner.ToInt64() -or
                    $returned.queue_before[4] -ne 0) { throw 'The released gesture retained capture or lost its owner before page return.' }
                [AvenPinnedInput]::MoveOwnedPointer($owner,$browserPid,$entryPoint[0],$entryPoint[1],$false)
                $returned.page_after = & $entryGuard
                $returned.queue_after=@([AvenPinnedInput]::ProbeGuiState($owner))
                if ($returned.queue_after.Count -ne 7 -or $returned.queue_after[2] -ne $owner.ToInt64() -or
                    $returned.queue_after[4] -ne 0 -or @([AvenPinnedInput]::SidebarDragGhost($owner,$browserPid)).Count) {
                    throw 'The unheld page return acquired capture, a ghost or a different owner.'
                }
                $returned.status='same_original_page_unheld_pointer_returned'
                $Gesture
            }
        }
        $demonstration.before = Wait-For 'original ordinary A and selected ordinary B' { Read-DemonstrationState -A tabs -B tabs -Order $demoStartOrder -InitialState }
        if ($CaptureMotion) {
            if ($placementOnly) {
                & $recordFocused 'demo-selected-b-pins' { Invoke-PlacementDrag -Source $draftRow -Target 'End of Pins' -Stem 'demo-selected-b-pins' -PinsEnd; $demonstration.captures['demo-selected-b-pins'] }
            } else {
            $null = Record-PinMotion 'demo-selected-b-pins' { Invoke-PlacementDrag -Source $draftRow -Target 'End of Pins' -Stem 'demo-selected-b-pins' -PinsEnd; $demonstration.captures['demo-selected-b-pins'] } -OwnedDrag -Clips $proof.drag_motion_clips
            }
        } else { Invoke-PlacementDrag -Source $draftRow -Target 'End of Pins' -Stem 'demo-selected-b-pins' -PinsEnd }
        $demonstration.b_pinned = Wait-For 'selected B pinned without replacing its live document' { Read-DemonstrationState -A tabs -B pins -Order $pinOrder }
        if ($placementOnly) { $null=Assert-PlacementContinuity 'after_selected_b_pins' }
        if ($CaptureMotion) {
            $entryEdit = UIA-Item $field ([Windows.Automation.ControlType]::Edit)
            $entryBounds = $entryEdit.Current.BoundingRectangle
            $entryId = $entryEdit.GetRuntimeId() -join ','
            $entryPoint = @([int][Math]::Floor($entryBounds.Left + $entryBounds.Width / 2),
                [int][Math]::Floor($entryBounds.Top + $entryBounds.Height / 2))
            $entry = [ordered]@{ scope='Unheld preparation before the second recorder, separate from both drag gestures';
                point=$entryPoint;edit_runtime_id=$entryId;bounds=$entryBounds;input='one native pointer move, no click or keys';
                popup_content='unknown';before_popup_handles=@();after_popup_handles=@();observed_empty_ms=0 }
            $demonstration.recording_entry = $entry
            $entryGuard = {
                $same = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
                if ($entryId -cne $page.runtime_id -or ($entryEdit.GetRuntimeId() -join ',') -cne $entryId -or
                    (Read-HeldSourceProperty -Source $entryEdit -Property ([Windows.Automation.AutomationElement]::ProcessIdProperty) -ExpectedType ([int])) -ne $browserPid -or
                    !$entryEdit.Current.BoundingRectangle.Equals($entryBounds) -or $entryBounds.IsEmpty -or
                    $entryBounds.Width -lt 2 -or $entryBounds.Height -lt 2 -or
                    [AvenPinnedInput]::PageHit($owner,$browserPid,$entryPoint[0],$entryPoint[1]) -ne [IntPtr]$page.viewport_hwnd -or
                    [AvenPinnedInput]::Owner($renderer) -ne $browserPid -or
                    [AvenPinnedInput]::GetParent($renderer) -ne [IntPtr]$page.viewport_hwnd -or
                    ![AvenPinnedInput]::IsWindowVisible($renderer) -or
                    [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                    [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
                    throw 'The unheld recording preparation lost its exact original Edit, page or native owner.'
                }
                $same
            }
            $entry.page_before = & $entryGuard
            $entry.before_popup_handles = @([AvenPinnedInput]::PageActionsPopupWindows($owner,$browserPid) |
                ForEach-Object {$_.ToInt64()})
            if ($entry.before_popup_handles.Count -gt 8) { throw 'The owned popup preparation observation exceeded its bound.' }
            [AvenPinnedInput]::MoveOwnedPointer($owner,$browserPid,$entryPoint[0],$entryPoint[1],$false)
            $entry.page_after_move = & $entryGuard
            $quiet = @{clock=$null}
            $null = Wait-For 'the exact original page and observed owned-popup retirement before the second recorder' {
                $entry.page_during_retirement = & $entryGuard
                $entry.after_popup_handles = @([AvenPinnedInput]::PageActionsPopupWindows($owner,$browserPid) |
                    ForEach-Object {$_.ToInt64()})
                if ($entry.after_popup_handles.Count -gt 8) { throw 'The owned popup retirement observation exceeded its bound.' }
                if ($entry.after_popup_handles.Count) {$quiet.clock=$null;$entry.observed_empty_ms=0;return}
                if (!$quiet.clock) {$quiet.clock=[Diagnostics.Stopwatch]::StartNew()}
                $entry.observed_empty_ms=$quiet.clock.ElapsedMilliseconds
                $entry.observed_empty_ms -ge 300
            } -TimeoutSeconds 2
            $entry.page_after = & $entryGuard
            $entry.status = 'same_original_page_and_observed_owned_popup_retirement'
            if ($placementOnly) {
                & $recordFocused 'demo-background-a-essential' {
                    Invoke-PlacementDrag -Source 'Reorder First' -Target 'Essentials' -Stem 'demo-background-a-essential'
                    & $returnFocusedPointer $demonstration.captures['demo-background-a-essential']
                }
            } else {
            $null = Record-PinMotion 'demo-background-a-essential' { Invoke-PlacementDrag -Source 'Reorder First' -Target 'Essentials' -Stem 'demo-background-a-essential'; $demonstration.captures['demo-background-a-essential'] } -OwnedDrag -Clips $proof.drag_motion_clips
            }
        } else { Invoke-PlacementDrag -Source 'Reorder First' -Target 'Essentials' -Stem 'demo-background-a-essential' }
        $demonstration.a_essential = Wait-For 'background loaded A in Essentials while B stays selected and visible' { Read-DemonstrationState -A essentials -B pins -Order $finalOrder }
        if ($placementOnly) { $null=Assert-PlacementContinuity 'after_background_a_essentials' }
        $demonstration.history_after_background_placement = Record-ReorderHistory
        $null = Read-DemonstrationState -A essentials -B pins -Order $finalOrder

        if ($placementOnly) {
            $demonstration.final = Wait-For 'the focused two-gesture retained state and original documents' {
                Read-DemonstrationState -A essentials -B pins -Order $finalOrder
            }
            Assert-DemonstrationEssentialGroup @('Essential Reorder First')
            if ($proof.drag_motion_clips.Count -ne 2 -or
                @($proof.drag_motion_clips | Where-Object { $_.status -cne 'recorded' }).Count) {
                throw 'PlacementDemo requires exactly its two completed owned-secondary WGC recordings.'
            }
            $proof.live = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
            $report.processes = @(Process-Roles)
            $report.checks.Add('PlacementDemo only: selected B moved to Pins and background loaded A moved to Essentials through the recorded physical drags. Both original documents, the B draft/history/selection and exact Workspace IDs were retained; broader regressions were not run.')
            $report.checks.Add('Fresh unaffected row/heading/Essentials/scroll/New Tab identities survived the existing trusted Back capability refresh and both moves. Exposed original title peers were checked individually; absent title peers remain unverified, and RuntimeId does not prove paint continuity.')
            $proof.phase = 'placement_demo_cleanup'
            # Clear only this known disposable fixture's draft after evidence.
            Edit $field ''
            Close-PlacementRestart
            $proof.phase = 'complete'
            $proof.pointer_status = 'placement_demo_verified'
            $proof.status = 'verified'
            return
        }

        Invoke-PlacementDrag -Source $draftRow -Target 'Essentials' -Stem 'demo-second-essential'
        $demonstration.two_tiles = Wait-For 'the same two live documents as Essentials' { Read-DemonstrationState -A essentials -B essentials -Order $pinOrder }
        Assert-DemonstrationEssentialGroup @('Essential Reorder First','Essential Work Draft')
        $null = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
        if ($CaptureMotion) {
            $null = Record-PinMotion 'demo-tile-reorder' { Invoke-PlacementDrag -Source 'Essential Reorder First' -Target 'Essential Work Draft' -Stem 'demo-tile-reorder'; $demonstration.captures['demo-tile-reorder'] } -OwnedDrag -Clips $proof.drag_motion_clips
        } else { Invoke-PlacementDrag -Source 'Essential Reorder First' -Target 'Essential Work Draft' -Stem 'demo-tile-reorder' }
        $demonstration.reordered = Wait-For 'existing Essential A reordered after B by pointer' { Read-DemonstrationState -A essentials -B essentials -Order $finalOrder }
        foreach ($trial in @('noop','escape','invalid')) {
            if ($trial -ceq 'noop') { Invoke-PlacementDrag -Source 'Essential Reorder First' -Target 'Essentials' -Stem 'demo-tile-noop' -Noop }
            elseif ($trial -ceq 'escape') { Invoke-PlacementDrag -Source 'Essential Reorder First' -Target 'End of Pins' -Stem 'demo-tile-escape' -PinsEnd -Cancel }
            else { Invoke-PlacementDrag -Source 'Essential Reorder First' -Target 'Hide Sidebar' -Stem 'demo-tile-invalid' }
            $unchanged = Read-DemonstrationState -A essentials -B essentials -Order $finalOrder
            if (!$unchanged -or $unchanged.sha256 -cne $demonstration.reordered.sha256 -or
                $unchanged.write_utc -cne $demonstration.reordered.write_utc) {
                throw 'The Essential no-op, Escape or invalid drop changed saved bytes, order or the retained documents.'
            }
            $demonstration[$trial] = $unchanged
        }
        if ($CaptureMotion) {
            $null = Record-PinMotion 'demo-page-ghost' {
                Invoke-PlacementDrag -Source 'Essential Reorder First' -Target 'Essentials' -Stem 'demo-page-ghost' -Noop -PageGhost
                $demonstration.captures['demo-page-ghost']
            } -OwnedDrag -Clips $proof.drag_motion_clips
        } else { Invoke-PlacementDrag -Source 'Essential Reorder First' -Target 'Essentials' -Stem 'demo-page-ghost' -Noop -PageGhost }
        $demonstration.page_ghost = Read-DemonstrationState -A essentials -B essentials -Order $finalOrder
        if (!$demonstration.page_ghost -or $demonstration.page_ghost.sha256 -cne $demonstration.reordered.sha256 -or
            $demonstration.page_ghost.write_utc -cne $demonstration.reordered.write_utc) {
            throw 'The whole-page ghost excursion changed placement, selection or retained documents.'
        }
        Invoke-PlacementDrag -Source 'Essential Work Draft' -Target 'End of Pins' -Stem 'demo-b-back-to-pins' -PinsEnd
        $demonstration.b_returned = Wait-For 'selected B returns to Pins without changing A or its live page' { Read-DemonstrationState -A essentials -B pins -Order $pinOrder }
        $demonstration.a_unpin_menu = Choose-PlacementMenu 'Remove Pin' 'Essential Reorder First'
        $demonstration.a_unpinned = Wait-For 'background loaded A unpinned without activation' { Read-DemonstrationState -A tabs -B pins -Order $finalOrder }
        $demonstration.b_unpin_menu = Choose-PlacementMenu 'Remove Pin' $draftRow
        $null = Wait-For 'selected B restored to ordinary placement' { Read-DemonstrationState -A tabs -B tabs -Order $pinOrder }
        Invoke-ReorderDrag -Source $draftRow -AnchorName 'Reorder First' -After $false
        $demonstration.restored = Wait-For 'the original final order with both documents retained' { Read-DemonstrationState -A tabs -B tabs -Order $finalOrder }
        $demonstration.history_after_restore = Record-ReorderHistory
        $report.checks.Add('Owned physical drags pinned selected B, then made background loaded A an Essential without selecting it or replacing either document. Real history state and native Back/Forward survived; Essential reorder, no-op, Escape and invalid drops retained the same draft and saved only intended placement changes.')

        $proof.phase = 'shared_profile'
        Show-Space -Key shared -Ordinal 3 -CurrentField $field
        Marker shared Work
        $sharedToken = (Fixture-State).loads.shared -join ','
        Show-Space -Key work -Ordinal 2 -CurrentField 'Shared Work field'
        $roundTripRequests = @((Fixture-State).requests | Where-Object { $_ -cne '/favicon.ico' })
        if (($roundTripRequests -join '|') -cne '/reorder-first|/work|/shared' -or $sharedToken -cnotmatch '^[a-f0-9]{32}$' -or
            $work.profileID -cne $shared.profileID) {
            throw 'The shared Work profile setup loaded an unexpected document.'
        }
        $proof.shared_profile = [ordered]@{ work_profile = $work.profileID; shared_profile = $shared.profileID
            work_document = $token; shared_document = $sharedToken; storage = 'Work|Work' }
        $proof.shared_profile.returned_page = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $roundTripRequests
        if (![AvenPinnedInput]::IsWindowVisible($renderer) -or
            [AvenPinnedInput]::GetParent($renderer) -ne [IntPtr]$page.viewport_hwnd) {
            throw 'The shared-profile round trip did not retain the original Work renderer.'
        }

        $proof.phase = 'normal_relaunch'
        Edit $field ''
        Close-PlacementRestart
        Start-Browser
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        Marker work Work
        $proof.restored = Wait-For 'the distinct saved order and selection after clean relaunch' { Read-ReorderOrder $finalOrder $finalNames }
        $restoredPage = Read-SidebarPage $owner $field
        $documents = @((Fixture-State).loads.work)
        if ($restoredPage.value -or $documents.Count -ne 2 -or $documents[0] -cne $token -or $documents[1] -ceq $token) {
            throw 'Clean relaunch did not restore the selected Work tab once with the same profile and an empty form.'
        }
        Show-Space -Key shared -Ordinal 3 -CurrentField $field
        Marker shared Work
        $state = Fixture-State
        if ((@($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join '|') -cne '/reorder-first|/work|/shared|/work|/shared' -or
            @($state.loads.shared).Count -ne 2 -or $state.loads.shared[0] -cne $sharedToken) {
            throw 'Normal relaunch or shared-profile verification loaded an unexpected document.'
        }
        $proof.restored_documents = [ordered]@{ work = $documents; shared = $state.loads.shared; storage = 'Work|Work' }

        $proof.phase = 'same_space_placement'
        Show-Space -Key work -Ordinal 2 -CurrentField 'Shared Work field'
        Edit $field 'retained placement draft'
        $page = Read-SidebarPage $owner $field
        $focus = Wait-SidebarPageFocus $owner $field
        $renderer = [IntPtr]$focus.focus_hwnd
        $token = $documents[-1]
        $requests = @((Fixture-State).requests | Where-Object { $_ -cne '/favicon.ico' })
        $dpi = [AvenPinnedInput]::GetDpiForWindow($owner)
        if (!$dpi) { throw 'The restored placement owner has no actual window DPI.' }
        $pinBounds = (Reorder-Row 'Reorder Pin').Current.BoundingRectangle
        $point = Reorder-Point $pinBounds
        $island = [AvenPinnedInput]::IslandHit($owner, $browserPid, $point[0], $point[1])
        Assert-ReorderPoint $point
        if ($focus.focus_class -cne 'Chrome_RenderWidgetHostHWND' -or $focus.runtime_id -cne $page.runtime_id -or
            $focus.native_child_hwnd -ne $page.viewport_hwnd -or $page.value -cne 'retained placement draft') {
            throw 'Same-Space placement did not retain the restored Work renderer and draft.'
        }
        $placementBaseline = Saved-Workspace | ConvertTo-Json -Depth 100 -Compress
        $placementOrder = @($seed.last.id, $seed.draft.id, $seed.first.id, $seed.pin.id)
        $placement = [ordered]@{ tab = $seed.pin.id; folder = $seed.folder.id
            original_order = $finalOrder; placement_order = $placementOrder; captures = [ordered]@{}
            root_pins_restoration = 'pointer; named root-Pins append region after the folder' }
        $proof.placement = $placement

        function Read-PlacementState([bool]$Essential, [string]$Folder = '') {
            $saved = Saved-Workspace
            $space = @($saved.spaces | Where-Object { $_.id -ceq $work.id })
            $entry = @($space.tabs | Where-Object { $_.id -ceq $seed.pin.id })
            $name = if ($Essential) { 'Essential Reorder Pin' } else { 'Reorder Pin' }
            $row = Sidebar-Button $name
            if ($space.Count -ne 1 -or $entry.Count -ne 1 -or !$row -or !$row.Current.IsEnabled -or
                $row.Current.ItemStatus -ceq 'Selected' -or $saved.selectedSpaceID -cne $work.id -or
                $space.selectedTabID -cne $seed.draft.id -or $space.profileID -cne $work.profileID -or
                ($space.tabs.id -join ',') -cne ($placementOrder -join ',') -or
                !$entry.pinned -or [bool]$entry.essential -ne $Essential -or [string]$entry.folderID -cne $Folder) { return }
            $expected = $placementBaseline | ConvertFrom-Json
            $expectedSpace = $expected.spaces | Where-Object { $_.id -ceq $work.id }
            $expectedSpace.tabs = @(foreach ($id in $placementOrder) { $expectedSpace.tabs | Where-Object { $_.id -ceq $id } })
            $roots = @([pscustomobject]@{folder=[pscustomobject]@{_0=$seed.folder.id}})
            if (!$Essential -and !$Folder) {
                $roots += [pscustomobject]@{tab=[pscustomobject]@{_0=$seed.pin.id}}
            }
            $expectedSpace | Add-Member NoteProperty pinnedOrder $roots -Force
            foreach ($copy in @($saved, $expected)) {
                $item = ($copy.spaces | Where-Object { $_.id -ceq $work.id }).tabs | Where-Object { $_.id -ceq $seed.pin.id }
                $item.PSObject.Properties.Remove('essential'); $item.PSObject.Properties.Remove('folderID')
            }
            if (!(Test-SameWorkspaceValue $saved $expected)) {
                throw 'Same-Space placement changed saved data beyond the intended pin order, Essential flag and folder.'
            }
            $state = Fixture-State
            if (@($state.loads.'reorder-pin').Count -or $state.requests -ccontains '/reorder-pin') {
                throw 'Moving the inactive pin loaded its document.'
            }
            $null = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
            if ([AvenPinnedInput]::Owner($renderer) -ne $browserPid -or
                [AvenPinnedInput]::ClassName($renderer) -cne 'Chrome_RenderWidgetHostHWND' -or
                [AvenPinnedInput]::GetParent($renderer) -ne [IntPtr]$page.viewport_hwnd -or
                ![AvenPinnedInput]::IsWindowVisible($renderer)) { throw 'Placement replaced the original Work renderer.' }
            [ordered]@{ essential = $Essential; folder = $Folder; order = $placementOrder
                row_id = ($row.GetRuntimeId() -join ','); bounds = $row.Current.BoundingRectangle
                sha256 = (Saved-Workspace -Digest); write_utc = [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') }
        }
        function Assert-PlacementUnchanged($Before) {
            $current = Read-PlacementState $false
            if (!$current -or $current.sha256 -cne $Before.sha256 -or $current.write_utc -cne $Before.write_utc) {
                throw 'Canceled or denied placement changed saved bytes, write time, placement or the retained page.'
            }
        }
        $placement.essential_menu = Choose-PlacementMenu 'Add to Essentials' 'Reorder Pin'
        $placement.menu_essential = Wait-For 'the same inactive pin in Essentials after its real menu' { Read-PlacementState $true }
        $placement.pins_menu = Choose-PlacementMenu 'Move to Pins' 'Essential Reorder Pin'
        $placement.root = Wait-For 'the same inactive Essential returned to root Pins' { Read-PlacementState $false }
        Invoke-PlacementDrag -Source 'Reorder Pin' -Target 'Essentials' -Stem 'placement-cancel' -Cancel
        Assert-PlacementUnchanged $placement.root
        $denyReplace = [IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            Invoke-PlacementDrag -Source 'Reorder Pin' -Target 'Essentials' -Stem 'placement-denied'
            $placement.denial = Wait-For 'the exact placement save refusal' {
                $script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $statusType) |
                    Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and
                        $_.Current.Name -ceq 'Could not read or save the workspace.' } |
                    ForEach-Object { [string]$_.Current.Name } | Select-Object -First 1
            }
            Assert-PlacementUnchanged $placement.root
        } finally { $denyReplace.Dispose() }
        Invoke-PlacementDrag -Source 'Reorder Pin' -Target 'Essentials' -Stem 'placement-essential'
        $placement.essential = Wait-For 'pointer placement in Essentials after the save retry' { Read-PlacementState $true }
        Invoke-PlacementDrag -Source 'Essential Reorder Pin' -Target 'Reorder Placement Folder' -Stem 'placement-folder'
        $placement.folder_pin = Wait-For 'the same inactive pin under the exact folder header' { Read-PlacementState $false $seed.folder.id }
        Invoke-PlacementDrag -Source 'Reorder Pin' -Target 'Essentials' -Stem 'placement-folder-essential'
        $placement.folder_essential = Wait-For 'the inactive folder pin dragged back to Essentials' { Read-PlacementState $true }
        Invoke-PlacementDrag -Source 'Essential Reorder Pin' -Target 'End of Pins' -Stem 'placement-pins-end' -PinsEnd
        $placement.restored_pin = Wait-For 'the same inactive Essential pointer-dropped into root Pins after its folder' { Read-PlacementState $false }
        $placement.live = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
        $report.checks.Add('Same-Space pointer drags moved the inactive pin through Essentials and its folder, then restored root Pins through the actual named append region after folders. Escape and denied save preserved bytes and the same live Work page. Real menu actions were also checked; held captures await visual review.')
        $report.processes = @(Process-Roles)
        Close-PlacementRestart
        $proof.phase = 'complete'
        $proof.status = 'verified'
        $report.checks.Add('The same live renderer and draft survived all changes. Normal relaunch restored the distinct UUID order and selection, and both Work Spaces retained shared cookies and local storage.')
    }

    function Verify-PinnedSidebarPin {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        $personal = $script:seed.spaces.personal
        $tab = $personal.tabs[0]
        $field = 'Personal Draft field'
        $rowName = 'Personal Draft, selected'
        $menuType = [Windows.Automation.ControlType]::MenuItem
        $proof = [ordered]@{ scenario = if ($ExpectPinnedSidebarPinUnavailable) { 'unavailable' } else { 'available' } }
        $report.pinned_sidebar_pin = $proof

        function Saved-PinPlacement([bool]$Pinned, [bool]$Essential = $false) {
            $saved = Saved-Workspace
            $space = $saved.spaces | Where-Object { $_.id -ceq $personal.id }
            $entry = $space.tabs[0]
            if ($saved.selectedSpaceID -ceq $personal.id -and $space.selectedTabID -ceq $tab.id -and
                $space.profileID -ceq $personal.profileID -and @($space.tabs).Count -eq 1 -and
                $entry.id -ceq $tab.id -and $entry.url -ceq $tab.url -and $entry.pinned -eq $Pinned -and
                !$entry.folderID -and [bool]$entry.essential -eq $Essential -and
                (($Pinned -and $entry.pinnedURL -ceq $tab.url -and $entry.pinnedTitle -ceq $tab.title) -or
                 (!$Pinned -and !$entry.pinnedURL -and !$entry.pinnedTitle))) {
                [ordered]@{ space_id = $space.id; tab_id = $entry.id; profile_id = $space.profileID
                    pinned = $entry.pinned; essential = [bool]$entry.essential; pinned_url = $entry.pinnedURL; folder_id = $entry.folderID
                    selected_tab = $space.selectedTabID }
            }
        }

        function Find-PinMenuItem([string]$Name, $Type = $menuType) {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            if ([AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                [AvenPinnedInput]::GetAncestor($foreground, 3) -ne $owner) { return }
            $roots = @($script:window)
            foreach ($popup in [AvenPinnedInput]::PageActionsPopupWindows($owner, $browserPid)) {
                if ([AvenPinnedInput]::Owner($popup) -eq $browserPid -and
                    [AvenPinnedInput]::GetAncestor($popup, 3) -eq $owner -and
                    [AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                    [AvenPinnedInput]::IsWindowVisible($popup) -and [AvenPinnedInput]::IsWindowEnabled($popup)) {
                    $roots += [Windows.Automation.AutomationElement]::FromHandle($popup)
                }
            }
            $query = [Windows.Automation.AndCondition]::new(
                (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name),
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $Type))
            $identities = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            $foundItems = [Collections.Generic.List[object]]::new()
            foreach ($root in $roots) {
                foreach ($item in $root.FindAll([Windows.Automation.TreeScope]::Descendants, $query)) {
                    $current = $item.Current
                    $bounds = $current.BoundingRectangle
                    if ($current.ProcessId -ne $browserPid -or $current.IsOffscreen -or $bounds.IsEmpty -or
                        $bounds.Width -le 0 -or $bounds.Height -le 0) { continue }
                    $identity = $item.GetRuntimeId() -join ','
                    if ($identity -and $identities.Add($identity)) { $foundItems.Add($item) }
                }
            }
            if ($foundItems.Count -gt 1) { throw "The owned $Name menu lookup found multiple eligible control identities." }
            if ($foundItems.Count -eq 1) { $foundItems[0] }
        }

        function Invoke-PinMenuItem([string]$Name, [string]$SourceName = $rowName) {
            $attempt = [ordered]@{name=$Name;source_name=$SourceName;phase='source_menu'}
            if (!$proof.menu_attempts) { $proof.menu_attempts = [Collections.Generic.List[object]]::new() }
            $proof.menu_attempts.Add($attempt)
            try { $attempt.before_source_focus=Read-TabFocus $owner }
            catch { $attempt.before_source_focus_error=$_.Exception.Message }
            $source = Press-SidebarButton $owner $SourceName -OpenMenu
            $attempt.source = $source
            $attempt.phase = 'find_item'
            try {
                $item = Wait-For "the owned $Name menu item" { Find-PinMenuItem $Name }
            } catch {
                $menuFailure=$_
                $observation=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');timing='after_menu_wait_failure';expected_name=$Name;
                    source_name=$SourceName;source_runtime_id=$source.row_runtime_id;expected_root_runtime_id=$source.owner_runtime_id;
                    roots=@();source_rows=@();errors=@()}
                $attempt.menu_wait_failure=$observation
                $foreground=[IntPtr]::Zero
                $lookupForeground=$false
                try {
                    $foreground=[AvenPinnedInput]::GetForegroundWindow()
                    $observation.foreground=[ordered]@{hwnd=$foreground.ToInt64();pid=[AvenPinnedInput]::Owner($foreground);
                        class=[AvenPinnedInput]::ClassName($foreground);root=[AvenPinnedInput]::GetAncestor($foreground,2).ToInt64();
                        root_owner=[AvenPinnedInput]::GetAncestor($foreground,3).ToInt64();
                        visible=[AvenPinnedInput]::IsWindowVisible($foreground);enabled=[AvenPinnedInput]::IsWindowEnabled($foreground)}
                    $observation.default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                    $lookupForeground=$observation.foreground.pid -eq $browserPid -and
                        $observation.foreground.root_owner -eq $owner.ToInt64()
                    $observation.lookup_foreground_guard=$lookupForeground
                } catch { $observation.errors+=('foreground: '+$_.Exception.GetType().Name) }
                $roots=@([ordered]@{scope='owner';hwnd=$owner.ToInt64();in_current_lookup_scope=$lookupForeground})
                try {
                    $popups=@([AvenPinnedInput]::PageActionsPopupWindows($owner,$browserPid))
                    $observation.visible_owned_popup_count=$popups.Count
                    $observation.popup_list_truncated=$popups.Count -gt 4
                    foreach($popup in ($popups | Select-Object -First 4)){
                        $roots+=[ordered]@{scope='owned_popup';hwnd=$popup.ToInt64();
                            in_current_lookup_scope=($lookupForeground -and [AvenPinnedInput]::IsWindowEnabled($popup))}
                    }
                } catch { $observation.errors+=('popups: '+$_.Exception.GetType().Name) }
                foreach($root in $roots){
                    $observation.roots+=$root
                    try {
                        $handle=[IntPtr]$root.hwnd
                        $root.pid=[AvenPinnedInput]::Owner($handle);$root.class=[AvenPinnedInput]::ClassName($handle)
                        $root.root_owner=[AvenPinnedInput]::GetAncestor($handle,3).ToInt64()
                        $root.visible=[AvenPinnedInput]::IsWindowVisible($handle);$root.enabled=[AvenPinnedInput]::IsWindowEnabled($handle)
                        if($root.pid -ne $browserPid -or $root.root_owner -ne $owner.ToInt64()){
                            throw 'The observed menu root no longer belongs to the exact fixture owner.'
                        }
                        $tree=if($root.scope -ceq 'owner'){$script:window}else{[Windows.Automation.AutomationElement]::FromHandle($handle)}
                        $root.runtime_id=$tree.GetRuntimeId() -join ','
                        if($root.scope -ceq 'owned_popup'){
                            $current=$tree.Current
                            $root.name=$current.Name;$root.control_type=$current.ControlType.ProgrammaticName;$root.bounds=$current.BoundingRectangle
                            $controls=@($tree.FindAll([Windows.Automation.TreeScope]::Descendants,
                                (Property ([Windows.Automation.AutomationElement]::IsControlElementProperty) $true)) |
                                Where-Object { $_.Current.ProcessId -eq $browserPid })
                            $root.control_count=$controls.Count;$root.controls_truncated=$controls.Count -gt 64
                            $root.controls=@($controls | Select-Object -First 64 | ForEach-Object {
                                $current=$_.Current
                                [ordered]@{name=$current.Name;type=$current.ControlType.ProgrammaticName;runtime_id=($_.GetRuntimeId() -join ',');
                                    enabled=$current.IsEnabled;offscreen=$current.IsOffscreen;bounds=$current.BoundingRectangle}
                            })
                        }
                        $items=@($tree.FindAll([Windows.Automation.TreeScope]::Descendants,
                            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $menuType)) |
                            Where-Object { $_.Current.ProcessId -eq $browserPid })
                        $root.menu_item_count=$items.Count;$root.menu_items_truncated=$items.Count -gt 32
                        $root.menu_items=@($items | Select-Object -First 32 | ForEach-Object {
                            $current=$_.Current
                            [ordered]@{name=$current.Name;runtime_id=($_.GetRuntimeId() -join ',');enabled=$current.IsEnabled;
                                offscreen=$current.IsOffscreen;bounds=$current.BoundingRectangle;matches_expected_name=($current.Name -ceq $Name)}
                        })
                    } catch { $root.observation_error=$_.Exception.GetType().Name }
                }
                try {
                    $rows=@($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,
                        (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button))) |
                        Where-Object { $_.Current.ProcessId -eq $browserPid -and
                            ($_.Current.Name -ceq $SourceName -or ($_.GetRuntimeId() -join ',') -ceq $source.row_runtime_id) })
                    $observation.source_row_count=$rows.Count;$observation.source_rows_truncated=$rows.Count -gt 4
                    $observation.source_rows=@($rows | Select-Object -First 4 | ForEach-Object {
                        $current=$_.Current
                        [ordered]@{name=$current.Name;status=$current.ItemStatus;runtime_id=($_.GetRuntimeId() -join ',');
                            enabled=$current.IsEnabled;offscreen=$current.IsOffscreen;bounds=$current.BoundingRectangle}
                    })
                } catch { $observation.errors+=('source: '+$_.Exception.GetType().Name) }
                $observation.popup_capture=[ordered]@{status='not_requested';input_injected=$false}
                if($CaptureHelper){
                    $snapshot=@($observation.roots | Where-Object {$_.scope -ceq 'owned_popup'})
                    if($observation.visible_owned_popup_count -eq 1 -and $snapshot.Count -eq 1){
                        $captureProof=$observation.popup_capture;$captureProof.status='attempting'
                        try {
                            $popup=[IntPtr]$snapshot[0].hwnd;$popupId=$snapshot[0].runtime_id
                            $tool=(Resolve-Path -LiteralPath $CaptureHelper).ProviderPath;$file=Get-Item -LiteralPath $tool -Force
                            $browserIdentity=Get-CimInstance Win32_Process -Filter "ProcessId=$browserPid"
                            if($tool.StartsWith('\\') -or $file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                                (Get-FileHash -LiteralPath $tool).Hash -ine $CaptureHelperSha256 -or !$browserIdentity -or
                                $browserIdentity.ExecutablePath -ine $exe -or !$browserIdentity.CommandLine.Contains($data)){
                                throw 'The diagnostic helper or exact fixture executable/profile changed.'
                            }
                            $samePopup={
                                $current=@([AvenPinnedInput]::PageActionsPopupWindows($owner,$browserPid))
                                $front=[AvenPinnedInput]::GetForegroundWindow()
                                !$script:browser.HasExited -and $script:browser.Id -eq $browserPid -and $popupId -and
                                    [AvenPinnedInput]::IsDefaultInputDesktop() -and ($front -eq $owner -or $front -eq $popup) -and
                                    [AvenPinnedInput]::IsWindowEnabled($owner) -and $current.Count -eq 1 -and $current[0] -eq $popup -and
                                    [AvenPinnedInput]::Owner($popup) -eq $browserPid -and [AvenPinnedInput]::GetAncestor($popup,3) -eq $owner -and
                                    [AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                                    [AvenPinnedInput]::IsWindowVisible($popup) -and [AvenPinnedInput]::IsWindowEnabled($popup) -and
                                    ![AvenPinnedInput]::IsIconic($popup) -and
                                    ([Windows.Automation.AutomationElement]::FromHandle($popup).GetRuntimeId() -join ',') -ceq $popupId
                            }
                            if(!(& $samePopup)){throw 'The sole exact owned diagnostic popup is no longer available.'}
                            $stem='pin-menu-wait-'+$proof.menu_attempts.Count+'-popup'
                            $bmp=Join-Path $temp ($stem+'.bmp');$png=Join-Path $run ($stem+'.png')
                            if((Test-Path -LiteralPath $bmp) -or (Test-Path -LiteralPath $png)){throw 'The diagnostic popup capture output is not fresh.'}
                            $captureProof.hwnd=$popup.ToInt64();$captureProof.runtime_id=$popupId;$captureProof.pid=$browserPid
                            $captureProof.helper_sha256=$CaptureHelperSha256;$captureProof.started_utc=[DateTime]::UtcNow.ToString('o')
                            $arguments='{0} {1} "{2}" "{3}"' -f $popup.ToInt64(),$browserPid,$exe,$bmp
                            $start=[Diagnostics.ProcessStartInfo]::new($tool,$arguments)
                            $start.UseShellExecute=$false;$start.CreateNoWindow=$true
                            $start.RedirectStandardOutput=$true;$start.RedirectStandardError=$true
                            $capture=[Diagnostics.Process]::Start($start)
                            try {
                                $stdout=$capture.StandardOutput.ReadToEndAsync();$stderr=$capture.StandardError.ReadToEndAsync()
                                $capture.WaitForExit()
                                $captureProof.stdout=$stdout.GetAwaiter().GetResult();$captureProof.stderr=$stderr.GetAwaiter().GetResult()
                                $captureProof.exit_code=$capture.ExitCode;$captureProof.terminal_utc=[DateTime]::UtcNow.ToString('o')
                                if($capture.ExitCode -ne 0 -or !(& $samePopup)){throw 'The optional exact-popup capture failed or its ownership changed.'}
                            } finally {if(!$capture.HasExited){$capture.WaitForExit()};$capture.Dispose()}
                            $image=[Drawing.Bitmap]::new($bmp)
                            try {
                                $stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew)
                                try{$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}
                            }finally{$image.Dispose()}
                            $captureProof.artifact=$stem+'.png';$captureProof.sha256=(Get-FileHash -LiteralPath $png).Hash;$captureProof.status='captured'
                        }catch{$captureProof.status='failed';$captureProof.error=$_.Exception.Message}
                    }else{$observation.popup_capture.status='not_one_visible_owned_popup'}
                }
                throw $menuFailure
            }
            $identity = $item.GetRuntimeId() -join ','
            if (!$identity -or !$item.Current.IsEnabled) { throw "The exact $Name menu item was unavailable." }
            $attempt.menu_id = $identity
            $attempt.phase = 'focus_item'
            $item.SetFocus()
            $focusedMenuItem = {
                $current = Read-OwnedKeyboardFocus $owner
                if ($current -and $current.element.Current.ProcessId -eq $browserPid -and
                    ($current.element.GetRuntimeId() -join ',') -ceq $identity) { $current }
            }
            $focus = Wait-For "owned $Name menu focus" $focusedMenuItem
            $attempt.phase = 'menu_enter'
            $attempt.expected = [ordered]@{foreground=$focus.foreground;focus=$focus.focus;pid=$browserPid}
            try {
                [AvenPinnedInput]::PressEnter([IntPtr]$focus.foreground, $browserPid, [IntPtr]$focus.focus)
            } catch [Management.Automation.MethodInvocationException] {
                $presendFailure = $_
                $failure = $_.Exception.InnerException
                if ($failure -isnot [InvalidOperationException] -or
                    $failure.Message -cne 'The exact pinned window lost foreground or focus before key input.') { throw }
                $foreground = [AvenPinnedInput]::GetForegroundWindow()
                $native = [AvenPinnedInput]::FocusedWindow($foreground)
                $attempt.pre_send_refusal = [ordered]@{observed_utc=[DateTime]::UtcNow.ToString('o');
                    foreground=$foreground.ToInt64();foreground_pid=[AvenPinnedInput]::Owner($foreground);
                    foreground_class=[AvenPinnedInput]::ClassName($foreground);focus=$native.ToInt64();
                    focus_pid=[AvenPinnedInput]::Owner($native);focus_class=[AvenPinnedInput]::ClassName($native);
                    expected_owner_pid=[AvenPinnedInput]::Owner([IntPtr]$focus.foreground);
                    expected_owner_focus=[AvenPinnedInput]::FocusedWindow([IntPtr]$focus.foreground).ToInt64();
                    default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()}
                if ($attempt.pre_send_refusal.foreground_pid -ne $browserPid -or
                    [AvenPinnedInput]::GetAncestor($foreground,3) -ne $owner -or
                    !$attempt.pre_send_refusal.default_input_desktop) { throw $presendFailure }
                $attempt.phase = 'same_menu_presend_retry'
                try {
                    $focus = Wait-For "the same owned $Name menu item after native pre-send refusal" {
                        $foreground = [AvenPinnedInput]::GetForegroundWindow()
                        if ([AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                            [AvenPinnedInput]::GetAncestor($foreground,3) -ne $owner -or
                            ![AvenPinnedInput]::IsDefaultInputDesktop()) { throw 'The original menu lost its owned foreground.' }
                        $current = & $focusedMenuItem
                        if ($current -and $current.element.Current.Name -ceq $Name -and
                            $current.element.Current.ControlType -eq $menuType -and $current.element.Current.IsEnabled) { $current }
                    } -TimeoutSeconds 2
                } catch { $attempt.retry_observation_error = $_.Exception.Message; throw $presendFailure }
                $attempt.retry_expected = [ordered]@{foreground=$focus.foreground;focus=$focus.focus;pid=$browserPid}
                [AvenPinnedInput]::PressEnter([IntPtr]$focus.foreground, $browserPid, [IntPtr]$focus.focus)
            }
            $attempt.phase = 'sent'
            [ordered]@{ source = $source; menu_id = $identity; menu_focus_hwnd = $focus.focus }
        }

        function Wait-PinRowFocus {
            $wait=[ordered]@{expected_owner=$owner.ToInt64();expected_pid=$browserPid;expected_row=$rowName;latest_sample=$null}
            $proof.row_focus_wait=$wait
            try {
                Wait-For 'the visible selected row to own native focus after the menu closes' {
                    $sample=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');timing='original_predicate_evaluation';
                        foreground=$null;row_exists=$null;focus=$null;row_status=$null;row_runtime_id=$null;
                        focus_call_completed=$false;row_status_evaluated=$false;row_runtime_id_evaluated=$false}
                    $wait.latest_sample=$sample
                    $foreground=[AvenPinnedInput]::GetForegroundWindow();$sample.foreground=$foreground.ToInt64()
                    if ($foreground -ne $owner) { return }
                    $row = Sidebar-Button $rowName
                    $sample.row_exists=[bool]$row
                    $focus = Read-TabFocus $owner
                    $sample.focus=$focus;$sample.focus_call_completed=$true
                    if (!$row -or $focus.surface -cne 'chrome') { return }
                    $sample.row_status=$row.Current.ItemStatus;$sample.row_status_evaluated=$true
                    if ($sample.row_status -cne 'Selected') { return }
                    $sample.row_runtime_id=$row.GetRuntimeId() -join ',';$sample.row_runtime_id_evaluated=$true
                    if ($sample.row_runtime_id -ceq $focus.runtime_id) { $focus }
                }
            } catch {
                $focusFailure=$_
                $later=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');timing='later_after_original_row_focus_wait_failed';errors=@()}
                $wait.failure_observation=$later
                try {
                    $front=[AvenPinnedInput]::GetForegroundWindow();$native=[AvenPinnedInput]::FocusedWindow($owner)
                    $later.foreground=[ordered]@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front);
                        root=[AvenPinnedInput]::GetAncestor($front,2).ToInt64();root_owner=[AvenPinnedInput]::GetAncestor($front,3).ToInt64()}
                    $later.native_focus=[ordered]@{hwnd=$native.ToInt64();pid=[AvenPinnedInput]::Owner($native);class=[AvenPinnedInput]::ClassName($native);
                        parent=[AvenPinnedInput]::GetParent($native).ToInt64();root=[AvenPinnedInput]::GetAncestor($native,2).ToInt64();
                        root_owner=[AvenPinnedInput]::GetAncestor($native,3).ToInt64();owner_child=[AvenPinnedInput]::DirectChild($owner,$native).ToInt64()}
                    $later.gui=[AvenPinnedInput]::ProbeGuiState($owner)
                    $later.default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                    $focusedElement=[Windows.Automation.AutomationElement]::FocusedElement
                    if($focusedElement){
                        $current=$focusedElement.Current
                        $later.global_ax_focus=[ordered]@{pid=$current.ProcessId;type=$current.ControlType.ProgrammaticName}
                        if($current.ProcessId -eq $browserPid){
                            $later.global_ax_focus.name=$current.Name;$later.global_ax_focus.runtime_id=$focusedElement.GetRuntimeId() -join ','
                            $later.global_ax_focus.has_keyboard_focus=$current.HasKeyboardFocus
                            $later.global_ax_focus.enabled=$current.IsEnabled;$later.global_ax_focus.offscreen=$current.IsOffscreen
                        }
                    }
                }catch{$later.errors+=('native_or_global_focus: '+$_.Exception.GetType().Name)}
                try {
                    $row=Sidebar-Button $rowName
                    if($row){
                        $current=$row.Current
                        $later.selected_row=[ordered]@{name=$current.Name;status=$current.ItemStatus;runtime_id=($row.GetRuntimeId() -join ',');
                            enabled=$current.IsEnabled;offscreen=$current.IsOffscreen;bounds=$current.BoundingRectangle}
                    }
                }catch{$later.errors+=('selected_row: '+$_.Exception.GetType().Name)}
                throw $focusFailure
            }
        }

        function Assert-PinPage {
            try { $same = Read-SidebarPage $owner $field }
            catch {
                $pageFailure = $_
                $snapshot = [ordered]@{ phase='after_original_page_read_refusal'; expected_page=$page
                    expected_renderer=$renderer.ToInt64(); windows=@(); controls=@(); truncated=$false }
                $proof.page_refusal = $snapshot
                try {
                    $snapshot.fixture = Fixture-State
                    $snapshot.default_desktop = [AvenPinnedInput]::IsDefaultInputDesktop()
                    $snapshot.foreground = [AvenPinnedInput]::GetForegroundWindow().ToInt64()
                    $snapshot.native_gui = @([AvenPinnedInput]::ProbeGuiState($owner))
                    foreach ($handle in @($owner,[IntPtr]$page.viewport_hwnd,$renderer)) {
                        $snapshot.windows += [ordered]@{ hwnd=$handle.ToInt64(); pid=[AvenPinnedInput]::Owner($handle)
                            class=[AvenPinnedInput]::ClassName($handle); parent=[AvenPinnedInput]::GetParent($handle).ToInt64()
                            visible=[AvenPinnedInput]::IsWindowVisible($handle); enabled=[AvenPinnedInput]::IsWindowEnabled($handle) }
                    }
                    $snapshot.owner_bounds = [AvenPinnedInput]::PrimaryFrame($owner,$browserPid)
                    $snapshot.viewport_bounds = [AvenPinnedInput]::ViewportBounds($owner,$browserPid,[IntPtr]$page.viewport_hwnd)
                    $condition = [Windows.Automation.OrCondition]::new(
                        (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Edit)),
                        (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Document)))
                    $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                    foreach ($handle in @($owner,[IntPtr]$page.viewport_hwnd,$renderer)) {
                        if ([AvenPinnedInput]::Owner($handle) -ne $browserPid) { continue }
                        $root = [Windows.Automation.AutomationElement]::FromHandle($handle)
                        foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)) {
                            $current=$node.Current; $id=$node.GetRuntimeId() -join ','
                            if ($current.ProcessId -ne $browserPid -or !$id -or !$ids.Add($id)) { continue }
                            if ($snapshot.controls.Count -ge 12) { $snapshot.truncated=$true; break }
                            $snapshot.controls += [ordered]@{ name=$current.Name; type=$current.ControlType.ProgrammaticName
                                id=$id; offscreen=$current.IsOffscreen; enabled=$current.IsEnabled; bounds=$current.BoundingRectangle
                                original_edit=($id -ceq $page.runtime_id) }
                        }
                    }
                } catch { $snapshot.observation_error=$_.Exception.GetBaseException().GetType().Name }
                try { $snapshot.capture = Save-PinCapture 'sidebar-page-refusal' }
                catch { $snapshot.capture_error=$_.Exception.GetBaseException().GetType().Name }
                throw $pageFailure
            }
            $state = Fixture-State
            if ($same.viewport_hwnd -ne $page.viewport_hwnd -or $same.runtime_id -cne $page.runtime_id -or
                $same.value -cne $page.value -or [AvenPinnedInput]::Owner($renderer) -ne $browserPid -or
                [AvenPinnedInput]::ClassName($renderer) -cne 'Chrome_RenderWidgetHostHWND' -or
                [AvenPinnedInput]::GetParent($renderer) -ne [IntPtr]$page.viewport_hwnd -or
                ![AvenPinnedInput]::IsWindowVisible($renderer) -or ($state.loads.personal -join ',') -cne $token -or
                $state.events -ccontains "/event/retired/personal/$token/" -or
                $state.events -cnotcontains "/event/storage/personal/$token/Personal|Personal" -or
                (($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join '|') -cne '/personal') {
                throw 'Pin action changed the original renderer, Personal document, draft, profile marker, or request.'
            }
            [ordered]@{ page = $same; renderer_hwnd = $renderer.ToInt64(); document = $token; requests = @($state.requests) }
        }

        Marker personal empty
        Invoke-Item 'Save Personal marker' ([Windows.Automation.ControlType]::Button)
        Marker personal Personal
        Edit $field 'original live pin draft'
        $focus = Wait-SidebarPageFocus $owner $field
        $page = Read-SidebarPage $owner $field
        $renderer = [IntPtr]$focus.focus_hwnd
        $token = (Fixture-State).loads.personal -join ','
        if ($token -cnotmatch '^[0-9a-f]{32}$' -or $focus.runtime_id -cne $page.runtime_id -or
            $focus.native_child_hwnd -ne $page.viewport_hwnd -or $page.value -cne 'original live pin draft') {
            throw 'Pin requires the one original Personal draft in the focused viewport.'
        }
        $proof.original = Assert-PinPage
        $proof.ordinary = Wait-For 'the original ordinary Swift tab and Personal profile' { Saved-PinPlacement $false }
        # Favicon metadata is a separate Chromium event. Finish its real save
        # before the denied-replacement byte-identity control takes its baseline.
        $proof.favicon = Wait-For 'the original tab saved favicon' {
            $saved = Saved-Workspace
            $sameSpace = $saved.spaces | Where-Object { $_.id -ceq $personal.id }
            $entry = $sameSpace.tabs | Where-Object { $_.id -ceq $tab.id }
            if ($entry.faviconData -and (Saved-PinPlacement $false)) {
                $bytes = [Convert]::FromBase64String($entry.faviconData)
                if ($bytes.Length -gt 0 -and $bytes.Length -le 1048576) {
                    [ordered]@{tab_id=$entry.id;byte_count=$bytes.Length}
                }
            }
        }
        $metadata = [pscustomobject]@{ digest=(Saved-Workspace -Digest); watch=[Diagnostics.Stopwatch]::StartNew() }
        Wait-For 'settled original tab metadata before denied replacement' {
            $digest = Saved-Workspace -Digest
            if ($digest -cne $metadata.digest) {
                $metadata.digest = $digest
                $metadata.watch.Restart()
            }
            if ($metadata.watch.ElapsedMilliseconds -ge 500) { $digest }
        } | Out-Null
        $before = Saved-Workspace -Digest

        if ($ExpectPinnedSidebarPinUnavailable) {
            $proof.compatibility_menu = Press-SidebarButton $owner $rowName -OpenMenu
            $observation = [Diagnostics.Stopwatch]::StartNew()
            do {
                $foreground = [AvenPinnedInput]::GetForegroundWindow()
                if ([AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                    [AvenPinnedInput]::GetAncestor($foreground, 3) -ne $owner) {
                    throw 'The exact browser lost foreground during the capability control.'
                }
                if ((Find-PinMenuItem Pin) -or (Find-PinMenuItem 'Remove Pin')) {
                    throw 'An unbound browser advertised the Pin capability.'
                }
                Start-Sleep -Milliseconds 120
            } while ($observation.ElapsedMilliseconds -lt 1200)
            $current = Read-OwnedKeyboardFocus $owner
            if ($current -and $current.element.Current.ProcessId -eq $browserPid -and
                $current.element.Current.ControlType -eq $menuType) {
                [AvenPinnedInput]::PressEscape([IntPtr]$current.foreground, $browserPid, [IntPtr]$current.focus)
            }
            $proof.compatibility_focus = Wait-PinRowFocus
            if ((Saved-Workspace -Digest) -cne $before -or !(Saved-PinPlacement $false)) {
                throw 'The unbound menu changed the original ordinary placement.'
            }
            $proof.compatibility_page = Assert-PinPage
            $report.processes = @(Process-Roles)
            Edit $field ''
            Close-PlacementRestart
            $proof.status = 'verified'
            return
        }

        $statusType = Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Text)
        $denyReplace = [IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $proof.denied_menu = Invoke-PinMenuItem Pin
            $proof.denied_status = Wait-For 'owned sidebar error for the denied Pin save' {
                $script:window.FindAll([Windows.Automation.TreeScope]::Descendants, $statusType) |
                    Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and
                        $_.Current.Name.StartsWith('Could not pin the tab. ', [StringComparison]::Ordinal) } |
                    ForEach-Object { [string]$_.Current.Name } | Select-Object -First 1
            }
            $proof.denied_sha256 = Saved-Workspace -Digest
            if ($proof.denied_sha256 -cne $before -or !(Saved-PinPlacement $false)) {
                throw 'Denied replacement changed the original Workspace or ordinary placement.'
            }
            $proof.denied_page = Assert-PinPage
        } finally { $denyReplace.Dispose() }

        $proof.pin_menu = Invoke-PinMenuItem Pin
        $proof.root_pin = Wait-For 'the original Swift tab as a selected root pin' { Saved-PinPlacement $true }
        $proof.pinned_focus = Wait-PinRowFocus
        $proof.pinned_page = Assert-PinPage

        $proof.remove_menu = Invoke-PinMenuItem 'Remove Pin'
        $proof.removed = Wait-For 'the original Swift tab back in ordinary placement' { Saved-PinPlacement $false }
        $proof.removed_focus = Wait-PinRowFocus
        $proof.removed_page = Assert-PinPage

        $proof.essential_pin_menu = Invoke-PinMenuItem Pin
        $null = Wait-For 'the original tab pinned before Essentials placement' { Saved-PinPlacement $true }
        $proof.essential_menu = Invoke-PinMenuItem 'Add to Essentials'
        $proof.essential = Wait-For 'the same saved tab rendered as an actual Essentials tile' {
            $saved = Saved-PinPlacement $true $true
            $tile = Sidebar-Button 'Essential Personal Draft'
            if ($saved -and $tile -and $tile.Current.IsEnabled -and !$tile.Current.BoundingRectangle.IsEmpty) {
                [ordered]@{ saved = $saved; tile_id = ($tile.GetRuntimeId() -join ','); bounds = $tile.Current.BoundingRectangle }
            }
        }
        $proof.essential_page = Assert-PinPage
        if ($CaptureHelper) {
            $layout=[ordered]@{initial_bounds=$proof.essential.bounds;bounds=$proof.essential.bounds;stable_since_ms=$null;
                stable_ms=[long]0;minimum_stable_ms=160;timeout_seconds=2;samples=0;bounds_changes=0}
            $proof.essential.capture_layout=$layout
            $captureRoot=$script:window.GetRuntimeId() -join ','
            $tileQuery=[Windows.Automation.AndCondition]::new(
                (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Essential Personal Draft'),
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button)))
            $layoutClock=[Diagnostics.Stopwatch]::StartNew()
            $null=Wait-For 'the same selected Essential tile geometry to settle before its still capture' {
                if($script:browser.HasExited -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or [AvenPinnedInput]::Owner($owner) -ne $browserPid -or
                    [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or ![AvenPinnedInput]::IsWindowEnabled($owner)){
                    throw 'The exact Essential capture owner became unavailable before geometry settled.'
                }
                try{
                    if([IntPtr]$script:window.Current.NativeWindowHandle -ne $owner -or
                        $script:window.Current.ProcessId -ne $browserPid -or
                        ($script:window.GetRuntimeId() -join ',') -cne $captureRoot){throw 'The exact Essential capture root changed.'}
                    $tiles=@($script:window.FindAll([Windows.Automation.TreeScope]::Descendants,$tileQuery) |
                        Where-Object { $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled })
                    if($tiles.Count -ne 1 -or ($tiles[0].GetRuntimeId() -join ',') -cne $proof.essential.tile_id -or
                        $tiles[0].Current.ItemStatus -cne 'Selected'){throw 'The exact selected Essential capture tile changed.'}
                    $bounds=$tiles[0].Current.BoundingRectangle
                }catch [Windows.Automation.ElementNotAvailableException]{throw 'The exact Essential capture root or tile retired.'}
                if($bounds.IsEmpty -or $bounds.Width -le 0 -or $bounds.Height -le 0){throw 'The Essential capture tile lost usable bounds.'}
                $elapsed=$layoutClock.ElapsedMilliseconds;++$layout.samples
                if(!$bounds.Equals($layout.bounds)){
                    $layout.bounds=$bounds;$layout.stable_since_ms=$elapsed;++$layout.bounds_changes
                }
                if($null -eq $layout.stable_since_ms){$layout.stable_since_ms=$elapsed}
                $layout.stable_ms=$elapsed-$layout.stable_since_ms
                if($layout.stable_ms -ge $layout.minimum_stable_ms){$true}
            } -TimeoutSeconds 2
            $proof.essential.capture = Save-PinCapture
            $proof.essential_page_after_capture = Assert-PinPage
        }
        $rename = [ordered]@{ attempts = [Collections.Generic.List[object]]::new() }
        $proof.essential_rename = $rename
        $renameLabel = 'Rename' + [char]0x2026
        $renameError = 'Could not rename this tab. Press Enter to retry.'
        $editType = [Windows.Automation.ControlType]::Edit
        $renameBaseline = Saved-Workspace | ConvertTo-Json -Depth 100 -Compress
        foreach ($attempt in @(
            @{ before = 'Personal Draft'; draft = 'canceled Essential title'; title = 'Personal Draft'; saved = ''; key = 'Escape' },
            @{ before = 'Personal Draft'; draft = '  Renamed Essential  '; title = 'Renamed Essential'; saved = 'Renamed Essential'; key = 'Enter'; deny = $true },
            @{ before = 'Renamed Essential'; draft = 'Personal Draft'; title = 'Personal Draft'; saved = 'Personal Draft'; key = 'Enter' }
        )) {
            $step = [ordered]@{ before_title = $attempt.before; draft = $attempt.draft; decision = $attempt.key
                workspace_before = (Saved-Workspace -Digest) }
            $rename.attempts.Add($step)
            $tile = Sidebar-Button ('Essential ' + $attempt.before)
            if (!$tile -or $tile.Current.ProcessId -ne $browserPid -or !$tile.Current.IsEnabled -or
                $tile.Current.IsOffscreen -or $tile.Current.ItemStatus -cne 'Selected' -or
                ($tile.GetRuntimeId() -join ',') -cne $proof.essential.tile_id) {
                throw 'Essential Rename lost the original selected tile before opening its menu.'
            }
            $tileBounds = $tile.Current.BoundingRectangle
            if ($tileBounds.IsEmpty -or $tileBounds.Width -le 0 -or $tileBounds.Height -le 0) {
                throw 'Essential Rename requires the actual rendered tile bounds.'
            }
            $step.geometry=[ordered]@{before_menu=$tileBounds;settled=$null;source_runtime_id=$null;editor=$null}
            $step.menu = Invoke-PinMenuItem $renameLabel ('Essential ' + $attempt.before)
            $step.geometry.source_runtime_id=$step.menu.source.row_runtime_id
            if($step.geometry.source_runtime_id -cne $proof.essential.tile_id){throw 'Essential Rename menu targeted a different tile.'}
            $tileBounds=$step.menu.source.bounds;$step.geometry.settled=$tileBounds
            if(!$tileBounds -or $tileBounds.IsEmpty -or $tileBounds.Width -le 0 -or $tileBounds.Height -le 0){
                throw 'Essential Rename menu did not retain usable settled tile bounds.'
            }
            $label = 'Rename ' + $attempt.before
            $editorId = $null
            $editorFocus = 0
            $readEditor = {
                if (![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                    ![AvenPinnedInput]::IsWindowEnabled($owner)) { return }
                $inputField = Find-Named -Root $script:window -Name $label -Type $editType
                $native = Read-TabFocus $owner -ObserveTransition
                if (!$inputField -or !$native -or $native.surface -cne 'chrome' -or
                    $native.uia_pid -ne $browserPid -or $native.name -cne $label -or
                    $native.control_type -cne 'ControlType.Edit' -or
                    !$inputField.Current.IsEnabled -or $inputField.Current.IsOffscreen -or
                    $inputField.Current.ProcessId -ne $browserPid -or
                    ($inputField.GetRuntimeId() -join ',') -cne $native.runtime_id -or
                    ($editorId -and $native.runtime_id -cne $editorId) -or
                    ($editorFocus -and $native.focus_hwnd -ne $editorFocus)) { return }
                $bounds = $inputField.Current.BoundingRectangle
                $step.geometry.editor=$bounds
                if ($bounds.IsEmpty -or $bounds.Width -le 0 -or $bounds.Height -le 0 -or !$tileBounds.Contains($bounds)) {
                    throw 'The native Essential editor is not contained in its original tile.'
                }
                [ordered]@{ editor_id = $native.runtime_id; value = (Field-Value $inputField)
                    focus = $native; bounds = $bounds; tile_id = $proof.essential.tile_id; tile_bounds = $tileBounds }
            }
            $step.editor = Wait-For 'the focused rendered Essential title editor in the same tile' {
                $current = & $readEditor
                if ($current -and $current.value -ceq $attempt.before) { $current }
            }
            $editorId = $step.editor.editor_id
            $editorFocus = $step.editor.focus.focus_hwnd
            $native = & $readEditor
            if (!$native) { throw 'The original Essential editor lost native focus before selection.' }
            [AvenPinnedInput]::PressControlA($owner, $browserPid, [IntPtr]$editorFocus)
            $step.typed_events = [AvenPinnedInput]::TypeOwnedText($owner, $browserPid, [IntPtr]$editorFocus,
                $attempt.draft, [Func[bool]]{ [bool](& $readEditor) })
            if ($step.typed_events -ne (2 * $attempt.draft.Length)) { throw 'Essential Rename did not inject the complete owned text.' }
            $step.typed = Wait-For 'the exact untrimmed text in the same focused Essential editor' {
                $current = & $readEditor
                if ($current -and $current.value -ceq $attempt.draft) { $current }
            }
            $step.page_while_editing = Assert-PinPage
            if ($CaptureHelper -and $attempt.key -ceq 'Escape') {
                $step.capture = Save-PinCapture 'sidebar-essential-rename'
                $current = & $readEditor
                if (!$current -or $current.value -cne $attempt.draft) { throw 'The optional capture changed the Essential editor.' }
            }
            if ($attempt.deny) {
                $denyRename = [IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                try {
                    if (!(& $readEditor)) { throw 'The Essential editor lost focus before the denied save.' }
                    [AvenPinnedInput]::PressEnter($owner, $browserPid, [IntPtr]$editorFocus)
                    $step.denied = Wait-For 'denied Essential save retains the same untrimmed focused editor' {
                        $current = & $readEditor
                        $status = Find-Named -Root $script:window -Name $renameError -Type ([Windows.Automation.ControlType]::Text)
                        if ($current -and $current.value -ceq $attempt.draft -and $status -and
                            $status.Current.ProcessId -eq $browserPid -and !$status.Current.IsOffscreen) { $current }
                    }
                    if ((Saved-Workspace -Digest) -cne $step.workspace_before -or !(Saved-PinPlacement $true $true)) {
                        throw 'Denied Essential Rename changed the original Workspace bytes or placement.'
                    }
                    $step.denied_page = Assert-PinPage
                } finally { $denyRename.Dispose() }
            }
            if (!(& $readEditor)) { throw 'The original Essential editor lost focus before its decision.' }
            if ($attempt.key -ceq 'Escape') {
                [AvenPinnedInput]::PressEscape($owner, $browserPid, [IntPtr]$editorFocus)
            } else {
                [AvenPinnedInput]::PressEnter($owner, $browserPid, [IntPtr]$editorFocus)
            }
            $step.result = Wait-For 'Essential Rename settles the same selected tile and only the expected saved title' {
                if ((Find-Named -Root $script:window -Name $label -Type $editType) -or
                    (Find-Named -Root $script:window -Name $renameError -Type ([Windows.Automation.ControlType]::Text))) { return }
                $sameTile = Sidebar-Button ('Essential ' + $attempt.title)
                $native = Read-TabFocus $owner -ObserveTransition
                if (!$sameTile -or !$native -or $native.surface -cne 'chrome' -or
                    $native.runtime_id -cne $proof.essential.tile_id -or $sameTile.Current.ItemStatus -cne 'Selected' -or
                    ($sameTile.GetRuntimeId() -join ',') -cne $proof.essential.tile_id -or
                    !(Saved-PinPlacement $true $true)) { return }
                $saved = Saved-Workspace
                $space = $saved.spaces | Where-Object { $_.id -ceq $personal.id }
                $entry = $space.tabs | Where-Object { $_.id -ceq $tab.id }
                if ([string]$entry.customTitle -cne $attempt.saved -or $null -ne $entry.customTitleURL) { return }
                $expected = $renameBaseline | ConvertFrom-Json
                $expectedEntry = ($expected.spaces | Where-Object { $_.id -ceq $personal.id }).tabs[0]
                foreach ($copy in @($entry, $expectedEntry)) {
                    $copy.PSObject.Properties.Remove('customTitle')
                    $copy.PSObject.Properties.Remove('customTitleURL')
                }
                if (!(Test-SameWorkspaceValue $saved $expected)) {
                    $step.saved_scope_comparison = [ordered]@{
                        expected_json = ($expected | ConvertTo-Json -Depth 100 -Compress)
                        actual_json = ($saved | ConvertTo-Json -Depth 100 -Compress)
                        fields_removed = @('customTitle', 'customTitleURL')
                    }
                    throw 'Essential Rename changed saved data beyond its custom title scope.'
                }
                [ordered]@{ title = $attempt.title; custom_title = $attempt.saved; custom_title_url = $null
                    tile_id = ($sameTile.GetRuntimeId() -join ','); focus = $native; saved = (Saved-PinPlacement $true $true) }
            }
            if ($attempt.key -ceq 'Escape' -and (Saved-Workspace -Digest) -cne $step.workspace_before) {
                throw 'Canceled Essential Rename wrote to the original Workspace.'
            }
            $step.retained_page = Assert-PinPage
        }
        $report.checks.Add('The real Essential tile editor kept the same live document and draft. Escape and denied save preserved bytes; Enter retry saved only the custom title, then restored the original visible title.')
        $proof.essential_remove_menu = Invoke-PinMenuItem 'Remove Pin' 'Essential Personal Draft'
        $proof.essential_removed = Wait-For 'the same Essentials tab returns to ordinary placement' { Saved-PinPlacement $false }
        $proof.essential_removed_focus = Wait-PinRowFocus
        $proof.essential_removed_page = Assert-PinPage

        $proof.repin_menu = Invoke-PinMenuItem Pin
        $proof.repin = Wait-For 'the original root pin persisted before closing' { Saved-PinPlacement $true }
        $proof.repin_page = Assert-PinPage
        Edit $field ''
        Close-PlacementRestart

        Start-Browser
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        Marker personal Personal
        $proof.restored = Wait-For 'the selected root pin and Personal profile after relaunch' { Saved-PinPlacement $true }
        $proof.restored_page = Read-SidebarPage $owner $field
        $state = Fixture-State
        $docs = @($state.loads.personal)
        if ($docs.Count -ne 2 -or $docs[0] -cne $token -or $docs[1] -ceq $token -or
            $state.events -cnotcontains "/event/storage/personal/$($docs[1])/Personal|Personal" -or
            (($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join '|') -cne '/personal|/personal' -or
            $proof.restored_page.value -cne '') {
            throw 'Relaunch did not restore the same root pin and Personal profile into one fresh document.'
        }
        $proof.restored_document = $docs[1]
        $proof.restored_requests = @($state.requests)

        function Click-PinSetting([string]$Name, $Type = $menuType) {
            $item = Wait-For "the exact owned Space setting $Name" { Find-PinMenuItem $Name $Type }
            $identity = $item.GetRuntimeId() -join ','
            $point = Wait-For "the same laid-out owned Space setting $Name" {
                $bounds = $item.Current.BoundingRectangle
                if (!$item.Current.IsEnabled -or $item.Current.IsOffscreen -or $bounds.IsEmpty -or
                    $bounds.Width -lt 4 -or $bounds.Height -lt 4) { return }
                $x = [int][Math]::Floor($bounds.Left + $bounds.Width/2)
                $y = [int][Math]::Floor($bounds.Top + $bounds.Height/2)
                $top = [AvenPinnedInput]::GetAncestor([AvenPinnedInput]::PhysicalHitWindow($x,$y),2)
                if (($item.GetRuntimeId() -join ',') -cne $identity -or !$item.Current.BoundingRectangle.Equals($bounds)) { return }
                if ($top -eq $owner -and [AvenPinnedInput]::IslandHit($owner,$browserPid,$x,$y)) {
                    [pscustomobject]@{x=$x;y=$y;top=$top}
                } elseif ([AvenPinnedInput]::Owner($top) -eq $browserPid -and
                    [AvenPinnedInput]::ModalOwner($top) -eq $owner -and
                    [AvenPinnedInput]::ClassName($top) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge') {
                    [pscustomobject]@{x=$x;y=$y;top=$top}
                }
            }
            if ($point.top -eq $owner) {
                [AvenPinnedInput]::ClickIsland($owner,$browserPid,
                    [AvenPinnedInput]::IslandHit($owner,$browserPid,$point.x,$point.y),$point.x,$point.y)
            } else {
                [AvenPinnedInput]::ClickExactMenu($owner,$browserPid,$point.top,$point.x,$point.y)
            }
            [ordered]@{name=$Name;id=$identity;point=@($point.x,$point.y);surface=$point.top.ToInt64()}
        }

        function Open-PinProfileMenu([string]$CurrentName) {
            $null = Click-PinSetting 'Space Settings' ([Windows.Automation.ControlType]::Button)
            $null = Click-PinSetting 'Set Profile'
            $current = Wait-For 'the actual checked profile in the Space submenu' { Find-PinMenuItem $CurrentName }
            $toggle = $null
            if (!$current.TryGetCurrentPattern([Windows.Automation.TogglePattern]::Pattern,[ref]$toggle) -or
                $toggle.Current.ToggleState -ne [Windows.Automation.ToggleState]::On) {
                throw 'The Space settings menu does not check its actual assigned Profile.'
            }
        }

        $editorDigest = Saved-Workspace -Digest
        $proof.settings_ellipsis = Click-PinSetting 'Space Settings' ([Windows.Automation.ControlType]::Button)
        $proof.settings_editor = Click-PinSetting ('Rename Space' + [char]0x2026)
        $editorFocus = Wait-For 'the visible Space editor automatically focuses its real Name field' {
            $current = Read-OwnedKeyboardFocus $owner
            if ($current -and $current.element.Current.ProcessId -eq $browserPid -and
                $current.element.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
                $current.element.Current.Name -ceq 'Name' -and (Field-Value $current.element) -ceq $personal.name -and
                (Find-PinMenuItem 'Identity' ([Windows.Automation.ControlType]::Button)) -and
                (Find-PinMenuItem 'Theme' ([Windows.Automation.ControlType]::Button))) { $current }
        }
        $proof.editor_name_id = $editorFocus.element.GetRuntimeId() -join ','
        [AvenPinnedInput]::PressEscape([IntPtr]$editorFocus.foreground,$browserPid,[IntPtr]$editorFocus.focus)
        Wait-For 'the unchanged Space editor exits through Escape' {
            !(Find-PinMenuItem 'Name' ([Windows.Automation.ControlType]::Edit)) -and
                !(Find-PinMenuItem 'Theme' ([Windows.Automation.ControlType]::Button))
        } | Out-Null
        $afterEditor = Read-SidebarPage $owner $field
        if ((Saved-Workspace -Digest) -cne $editorDigest -or
            $afterEditor.viewport_hwnd -ne $proof.restored_page.viewport_hwnd -or
            $afterEditor.runtime_id -cne $proof.restored_page.runtime_id -or $afterEditor.value -cne '') {
            throw 'Opening the real editor changed the saved Space or its retained document.'
        }

        $beforeProfiles = Saved-Workspace
        $unrelated = @($beforeProfiles.spaces | Where-Object { $_.id -cne $personal.id })
        $workProfile = $script:seed.spaces.work.profileID
        if ($script:seed.spaces.work.id -ceq $script:seed.spaces.shared.id -or
            $workProfile -cne $script:seed.spaces.shared.profileID -or $workProfile -ceq $personal.profileID) {
            throw 'Profile assignment requires two independent Spaces sharing a distinct regular Profile.'
        }
        function Read-AssignedPinProfile([string]$ProfileId, [int]$ProfileCount) {
            $saved = Saved-Workspace
            $space = @($saved.spaces | Where-Object { $_.id -ceq $personal.id })
            if ($space.Count -ne 1 -or $space[0].profileID -cne $ProfileId -or @($saved.profiles).Count -ne $ProfileCount) { return }
            $entry = $space[0].tabs[0]
            $effectiveProfile = if ($entry.profileID) { $entry.profileID } else { $space[0].profileID }
            if ($saved.selectedSpaceID -cne $personal.id -or @($saved.spaces).Count -ne @($beforeProfiles.spaces).Count -or
                $space[0].name -cne $personal.name -or $space[0].symbol -cne $personal.symbol -or
                @($space[0].tabs).Count -ne 1 -or $space[0].selectedTabID -cne $entry.id -or
                !$entry.pinned -or $entry.essential -or $entry.folderID -or $entry.url -cne $tab.url -or
                $entry.pinnedURL -cne $tab.url -or $effectiveProfile -cne $ProfileId -or
                !(Test-SameWorkspaceValue @($saved.spaces | Where-Object { $_.id -cne $personal.id }) $unrelated) -or
                !(Test-SameWorkspaceValue $saved.websiteProfiles $beforeProfiles.websiteProfiles)) {
                throw 'Profile assignment changed an unrelated Space, shared Profile assignment, pin or selection.'
            }
            foreach ($prior in $beforeProfiles.profiles) {
                $retained = @($saved.profiles | Where-Object { $_.id -ceq $prior.id })
                if ($retained.Count -ne 1 -or !(Test-SameWorkspaceValue $retained[0] $prior)) {
                    throw 'Profile assignment changed or removed an existing Profile.'
                }
            }
            $saved
        }

        Open-PinProfileMenu 'Personal'
        $proof.assign_existing_menu = Click-PinSetting 'Work'
        $assigned = Wait-For 'the same Space uses the selected existing Profile' { Read-AssignedPinProfile $workProfile (@($beforeProfiles.profiles).Count) }
        Marker personal empty
        $assignedSpace = @($assigned.spaces | Where-Object { $_.id -ceq $personal.id })[0]
        $proof.assigned_existing = @{space=$personal.id;profile=$workProfile;tab=$assignedSpace.selectedTabID}
        Invoke-Item 'Save Personal marker' ([Windows.Automation.ControlType]::Button)
        Marker personal Personal
        $beforeProfileCreateDigest = Saved-Workspace -Digest
        $beforeProfileCreate = Saved-Workspace
        $beforeProfileCreate.PSObject.Properties.Remove('profiles')
        $vetoPage = Read-SidebarPage $owner $field
        $vetoState = Fixture-State
        $vetoDocument = @($vetoState.loads.personal)[-1]
        if ($vetoPage.value -cne '' -or $vetoDocument -cnotmatch '^[a-f0-9]{32}$' -or
            $vetoState.events -ccontains "/event/retired/personal/$vetoDocument/" -or
            $vetoState.events -ccontains "/event/check/personal/$vetoDocument/") {
            throw 'Create and Stay require the current unprotected owned Personal document.'
        }
        $vetoField = UIA-Item $field ([Windows.Automation.ControlType]::Edit)
        $vetoBounds = $vetoField.Current.BoundingRectangle
        [AvenPinnedInput]::ClickPage($owner,$browserPid,[IntPtr]$vetoPage.viewport_hwnd,
            [int]($vetoBounds.Left + $vetoBounds.Width/2),[int]($vetoBounds.Top + $vetoBounds.Height/2))
        $vetoFocus = Wait-SidebarPageFocus $owner $field
        if ($vetoFocus.uia_pid -ne $browserPid -or $vetoFocus.runtime_id -cne $vetoPage.runtime_id -or
            $vetoFocus.native_child_hwnd -ne $vetoPage.viewport_hwnd -or $vetoFocus.control_type -cne 'ControlType.Edit') {
            throw 'The trusted veto input did not focus the original owned Personal Edit.'
        }
        $proof.assign_new_veto_input = [AvenPinnedInput]::TypeOwnedText($owner,$browserPid,[IntPtr]$vetoFocus.focus_hwnd,'x',[Func[bool]]{
            $current = Read-TabFocus $owner
            $current -and $current.uia_pid -eq $browserPid -and $current.runtime_id -ceq $vetoPage.runtime_id -and
                $current.native_child_hwnd -eq $vetoPage.viewport_hwnd -and $current.focus_hwnd -eq $vetoFocus.focus_hwnd
        })
        Wait-For 'the existing beforeunload draft is armed by native input in the same Edit' {
            (Field-Value $vetoField) -ceq 'x'
        } | Out-Null
        $proof.assign_new_veto_document = $vetoDocument

        function Read-UnassignedCreatedPinProfile {
            $saved = Saved-Workspace
            $catalog = @($saved.profiles)
            $extra = @($catalog | Where-Object { $_.id -cnotin @($beforeProfiles.profiles.id) })
            if ($extra.Count -ne 1 -or $extra[0].name -cne $profileName -or
                $catalog.Count -ne @($beforeProfiles.profiles).Count + 1) { return }
            if (!(Test-SameWorkspaceValue $catalog (@($beforeProfiles.profiles) + @($extra[0])))) {
                throw 'Creating the new Profile changed an existing catalog entry or its order.'
            }
            $saved.PSObject.Properties.Remove('profiles')
            if (!(Test-SameWorkspaceValue $saved $beforeProfileCreate)) {
                throw 'Creating the catalog Profile changed the old Space assignment, tab IDs, selection or unrelated Workspace state.'
            }
            $extra[0]
        }

        Open-PinProfileMenu 'Work'
        $proof.assign_new_menu = Click-PinSetting ('New Profile' + [char]0x2026)
        $nameFocus = Wait-For 'the assigned-profile dialog automatically focuses its empty Name field' {
            $current = Read-OwnedKeyboardFocus $owner
            if ($current -and $current.element.Current.ProcessId -eq $browserPid -and
                $current.element.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
                $current.element.Current.Name -ceq 'Name' -and (Field-Value $current.element) -ceq '') { $current }
        }
        $nameId = $nameFocus.element.GetRuntimeId() -join ','
        $profileName = 'Sidebar independent profile'
        $null = [AvenPinnedInput]::TypeOwnedText([IntPtr]$nameFocus.foreground,$browserPid,[IntPtr]$nameFocus.focus,$profileName,[Func[bool]]{
            $current = Read-OwnedKeyboardFocus $owner
            $current -and $current.element.Current.ProcessId -eq $browserPid -and
                $current.element.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
                ($current.element.GetRuntimeId() -join ',') -ceq $nameId -and $current.focus -eq $nameFocus.focus
        })
        Wait-For 'the same profile dialog contains the actual typed name' { (Field-Value $nameFocus.element) -ceq $profileName } | Out-Null
        if ((Saved-Workspace -Digest) -cne $beforeProfileCreateDigest) {
            throw 'Typing the fixture draft or new Profile name changed saved Workspace bytes before Create.'
        }
        $proof.assign_new_create = Click-PinSetting 'Create' ([Windows.Automation.ControlType]::Button)
        Wait-For 'beforeunload from the exact current Personal document after Create' {
            (Fixture-State).events -ccontains "/event/check/personal/$vetoDocument/"
        } | Out-Null
        Unload-Prompt -Page personal -Action Cancel -BeforeDecision {
            $proof.assign_new_pending_profile = Wait-For 'Create durably saves only the new catalog Profile before the unload decision' {
                Read-UnassignedCreatedPinProfile
            }
            $proof.assign_new_catalog_digest = Saved-Workspace -Digest
        } -DisplayedSpace personal
        Wait-For 'native Stay returns to the same enabled foreground browser owner' {
            [AvenPinnedInput]::GetForegroundWindow() -eq $owner -and
                [AvenPinnedInput]::Owner($owner) -eq $browserPid -and [AvenPinnedInput]::IsWindowEnabled($owner)
        } | Out-Null
        $retainedProfile = Read-UnassignedCreatedPinProfile
        try { $afterStay = Read-SidebarPage $owner $field }
        catch {
            $stayFailure = $_
            $seen = [ordered]@{ timing = 'AFTER original after-Stay page-read failure; separate reads are non-atomic'
                expected_field_id = $vetoPage.runtime_id; native = [ordered]@{} }
            $proof.assign_new_stay_refusal = $seen
            try {
                $seen.foreground = [AvenPinnedInput]::GetForegroundWindow().ToInt64()
                foreach ($known in @(@('owner',$owner), @('viewport',[IntPtr]$vetoPage.viewport_hwnd), @('renderer',[IntPtr]$vetoFocus.focus_hwnd))) {
                    $handle = [IntPtr]$known[1]
                    $entry = Read-ActivationWindow $handle
                    $entry.is_window = [AvenPinnedInput]::IsWindow($handle)
                    $entry.parent = [AvenPinnedInput]::GetParent($handle).ToInt64()
                    $seen.native[$known[0]] = $entry
                }
            } catch { $seen.native_error_type = $_.Exception.GetBaseException().GetType().FullName }
            try {
                $bounds = [AvenPinnedInput]::ViewportBounds($owner,$browserPid,[IntPtr]$vetoPage.viewport_hwnd)
                $seen.viewport_bounds = @($bounds.Left,$bounds.Top,$bounds.Right,$bounds.Bottom,$bounds.Width,$bounds.Height)
            } catch { $seen.viewport_bounds_error_type = $_.Exception.GetBaseException().GetType().FullName }
            try {
                $item = Find-Named -Root $script:window -Name $field -Type ([Windows.Automation.ControlType]::Edit)
                $seen.field_found = $null -ne $item
                if ($item) {
                    $current = $item.Current
                    $seen.field = [ordered]@{ pid = $current.ProcessId; same_pid = $current.ProcessId -eq $browserPid }
                    if ($current.ProcessId -eq $browserPid) {
                        $bounds = $current.BoundingRectangle
                        $seen.field.runtime_id = $item.GetRuntimeId() -join ','
                        $seen.field.offscreen = $current.IsOffscreen; $seen.field.enabled = $current.IsEnabled
                        $seen.field.bounds = @($bounds.Left,$bounds.Top,$bounds.Right,$bounds.Bottom,$bounds.Width,$bounds.Height)
                    }
                }
            } catch { $seen.field_error_type = $_.Exception.GetBaseException().GetType().FullName }
            throw $stayFailure
        }
        $afterStayState = Fixture-State
        $afterStayRequests = @($afterStayState.requests | Where-Object { $_ -cne '/favicon.ico' })
        $vetoRequests = @($vetoState.requests | Where-Object { $_ -cne '/favicon.ico' })
        if (!$retainedProfile -or !(Test-SameWorkspaceValue $retainedProfile $proof.assign_new_pending_profile) -or
            (Saved-Workspace -Digest) -cne $proof.assign_new_catalog_digest -or
            $afterStay.viewport_hwnd -ne $vetoPage.viewport_hwnd -or $afterStay.runtime_id -cne $vetoPage.runtime_id -or
            $afterStay.value -cne 'x' -or !(Test-SameWorkspaceValue $afterStayState.loads $vetoState.loads) -or
            !(Test-SameWorkspaceValue $afterStayRequests $vetoRequests) -or
            $afterStayState.events -ccontains "/event/retired/personal/$vetoDocument/") {
            throw 'Stay did not retain the new catalog Profile, old saved Workspace bytes, and same live Personal document and draft.'
        }
        $proof.assign_new_stay = [ordered]@{ profile=$retainedProfile; page=$afterStay
            document=$vetoDocument; workspace_sha256=$proof.assign_new_catalog_digest
            focus=(Read-TabFocus $owner); previous_assignment=$proof.assigned_existing }
        $vetoBounds = $vetoField.Current.BoundingRectangle
        [AvenPinnedInput]::ClickPage($owner,$browserPid,[IntPtr]$vetoPage.viewport_hwnd,
            [int]($vetoBounds.Left + $vetoBounds.Width/2),[int]($vetoBounds.Top + $vetoBounds.Height/2))
        $clearFocus = Wait-SidebarPageFocus $owner $field
        if ($clearFocus.uia_pid -ne $browserPid -or $clearFocus.runtime_id -cne $vetoPage.runtime_id -or
            $clearFocus.native_child_hwnd -ne $vetoPage.viewport_hwnd -or (Field-Value $vetoField) -cne 'x') {
            throw 'Disarming the veto requires the same owned Edit containing only the test draft.'
        }
        [AvenPinnedInput]::PressBackspace($owner,$browserPid,[IntPtr]$clearFocus.focus_hwnd)
        Wait-For 'trusted Backspace clears only the test draft and disarms its beforeunload veto' {
            (Field-Value $vetoField) -ceq ''
        } | Out-Null
        if ((Saved-Workspace -Digest) -cne $proof.assign_new_catalog_digest) {
            throw 'Clearing the test draft changed the retained catalog or saved Workspace.'
        }
        Open-PinProfileMenu 'Work'
        $proof.assign_retained_menu = Click-PinSetting $retainedProfile.name
        $created = Wait-For 'one new Profile is assigned without creating another Space' {
            $saved = Saved-Workspace
            $extra = @($saved.profiles | Where-Object { $_.id -cnotin @($beforeProfiles.profiles.id) })
            if ($extra.Count -eq 1 -and $extra[0].name -ceq $profileName) {
                Read-AssignedPinProfile $extra[0].id (@($beforeProfiles.profiles).Count + 1)
            }
        }
        Marker personal empty
        $proof.assigned_new = @($created.profiles | Where-Object { $_.id -cnotin @($beforeProfiles.profiles.id) })[0]
        if (!(Test-SameWorkspaceValue $proof.assigned_new $retainedProfile)) {
            throw 'The normal menu assignment did not use the exact Profile retained after Stay.'
        }
        $proof.shared_profile_spaces_unchanged = $true
        $report.checks.Add('Create saved one catalog Profile before native Stay. Stay kept the old assignment, tab IDs, live document and draft; clearing only the test draft allowed that same retained Profile to be assigned normally.')
        $report.checks.Add('The same live pin entered Essentials and returned to ordinary placement. Space Settings opened the visible editor, assigned an existing Profile and created one assigned Profile without merging independent Spaces or changing their shared Profile.')
        if ($PinnedSidebarSavedFavicon) {
            $target = $script:seed.saved_favicon
            $personalBefore = Read-SidebarPage $owner $field
            $stateBefore = Fixture-State
            $personalDocuments = @($stateBefore.loads.personal)
            $work = $script:seed.spaces.work
            if (!$target -or @($stateBefore.loads.work).Count -or $stateBefore.requests -ccontains $target.route) {
                throw 'Saved favicon proof requires an untouched Work selection and never-requested saved pin.'
            }
            Show-Space -Key work -Ordinal 2 -CurrentField $field
            $workPage = Read-SidebarPage $owner 'Work Draft field'
            function Read-SavedTiffPin {
                $state = Fixture-State
                $saved = Saved-Workspace
                $space = @($saved.spaces | Where-Object { $_.id -ceq $work.id })
                $entry = @($space.tabs | Where-Object { $_.id -ceq $target.tab.id })
                $loads = @($state.loads.PSObject.Properties[$target.key].Value)
                $row = Sidebar-Button 'Saved TIFF Favicon'
                if ($state.requests -ccontains $target.route -or $loads.Count) {
                    throw 'The saved TIFF pin loaded; this cannot establish the unloaded fallback.'
                }
                if ($space.Count -ne 1 -or $entry.Count -ne 1 -or @($space.tabs).Count -ne 2 -or
                    $saved.selectedSpaceID -cne $work.id -or $space.profileID -cne $target.profile -or
                    $space.selectedTabID -cne $target.selected -or $entry.url -cne $target.tab.url -or
                    $entry.pinnedURL -cne $target.tab.url -or $entry.pinnedTitle -cne $target.tab.title -or
                    !$entry.pinned -or $entry.essential -or $entry.folderID -or $entry.icon -or
                    $entry.faviconData -cne $target.tab.faviconData -or $entry.profileID -or
                    !$row -or !$row.Current.IsEnabled -or $row.Current.ItemStatus -ceq 'Selected' -or
                    $row.Current.IsOffscreen -or $row.Current.BoundingRectangle.IsEmpty -or
                    [AvenPinnedInput]::GetForegroundWindow() -ne $owner -or
                    [AvenPinnedInput]::Owner($owner) -ne $browserPid) { return }
                $image = [Convert]::FromBase64String($entry.faviconData)
                $hasher = [Security.Cryptography.SHA256]::Create()
                try { $digest = ([BitConverter]::ToString($hasher.ComputeHash($image))).Replace('-','').ToLowerInvariant() }
                finally { $hasher.Dispose() }
                if ($digest -cne $target.sha256 -or $image.Length -ne $target.bytes) { throw 'Saved TIFF bytes changed.' }
                $navigation = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
                $expected = @($stateBefore.requests | Where-Object { $_ -cne '/favicon.ico' }) + '/work'
                if (($navigation -join '|') -cne ($expected -join '|') -or @($state.loads.work).Count -ne 1) {
                    throw 'Saved favicon proof navigated a page other than the original selected Work tab.'
                }
                [ordered]@{tab_id=$entry.id;profile=$space.profileID;selected_tab=$space.selectedTabID;
                    tiff_sha256=$digest;byte_count=$image.Length;target_requests=0;target_documents=0;
                    row_id=($row.GetRuntimeId() -join ',');bounds=$row.Current.BoundingRectangle;requests=$navigation}
            }
            $proof.saved_tiff = Wait-For 'the unchanged unselected saved TIFF pin without an HTTP request' { Read-SavedTiffPin }
            $proof.saved_tiff.capture = Save-PinCapture 'sidebar-saved-tiff'
            $proof.saved_tiff.after_capture = Read-SavedTiffPin
            if (!$proof.saved_tiff.after_capture) { throw 'Saved TIFF row changed during capture.' }
            $sameWork = Read-SidebarPage $owner 'Work Draft field'
            if ($sameWork.runtime_id -cne $workPage.runtime_id -or $sameWork.viewport_hwnd -ne $workPage.viewport_hwnd -or
                $sameWork.value -cne $workPage.value) { throw 'Saved TIFF capture changed the selected Work document.' }
            Show-Space -Key personal -Ordinal 1 -CurrentField 'Work Draft field'
            try { $null = Wait-SidebarPageFocus $owner $field }
            catch {
                $focusFailure=$_
                $snapshot=[ordered]@{phase='after_original_saved_tiff_return_focus_refusal';expected_page=$personalBefore}
                $proof.saved_tiff.focus_refusal=$snapshot
                try {
                    $snapshot.tab_focus=Read-TabFocus $owner -ObserveTransition
                    $snapshot.native_gui=@([AvenPinnedInput]::ProbeGuiState($owner))
                    $snapshot.default_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                    $snapshot.foreground=Read-ActivationWindow ([AvenPinnedInput]::GetForegroundWindow())
                    $snapshot.native_focus=Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner))
                    $snapshot.viewport=Read-ActivationWindow ([IntPtr]$personalBefore.viewport_hwnd)
                    $snapshot.fixture=Fixture-State
                }catch{$snapshot.native_observation_error=$_.Exception.GetBaseException().GetType().Name}
                try {
                    $focused=[Windows.Automation.AutomationElement]::FocusedElement
                    if($focused){
                        $current=$focused.Current;$snapshot.global_ax=[ordered]@{pid=$current.ProcessId;same_pid=($current.ProcessId -eq $browserPid)}
                        if($current.ProcessId -eq $browserPid){
                            $snapshot.global_ax.name=$current.Name;$snapshot.global_ax.type=$current.ControlType.ProgrammaticName
                            $snapshot.global_ax.id=$focused.GetRuntimeId() -join ','
                            $snapshot.global_ax.offscreen=$current.IsOffscreen;$snapshot.global_ax.focused=$current.HasKeyboardFocus
                        }
                    }
                    $item=Find-Named -Root $script:window -Name $field -Type ([Windows.Automation.ControlType]::Edit)
                    if($item -and $item.Current.ProcessId -eq $browserPid){
                        $current=$item.Current;$snapshot.expected_edit=[ordered]@{id=($item.GetRuntimeId() -join ',')
                            offscreen=$current.IsOffscreen;focused=$current.HasKeyboardFocus;bounds=$current.BoundingRectangle}
                    }
                }catch{$snapshot.ax_observation_error=$_.Exception.GetBaseException().GetType().Name}
                try{$snapshot.capture=Save-PinCapture 'sidebar-page-focus-refusal'}
                catch{$snapshot.capture_error=$_.Exception.GetBaseException().GetType().Name}
                throw $focusFailure
            }
            $samePersonal = Read-SidebarPage $owner $field
            $returned = Fixture-State
            if ($samePersonal.runtime_id -cne $personalBefore.runtime_id -or
                $samePersonal.viewport_hwnd -ne $personalBefore.viewport_hwnd -or $samePersonal.value -cne $personalBefore.value -or
                ($returned.loads.personal -join '|') -cne ($personalDocuments -join '|') -or
                $returned.requests -ccontains $target.route -or
                ((@($returned.requests | Where-Object { $_ -cne '/favicon.ico' })) -join '|') -cne ($proof.saved_tiff.requests -join '|')) {
                throw 'Saved favicon proof did not return to the same Personal document without extra navigation.'
            }
            $proof.saved_tiff.returned_personal = $samePersonal
            $report.checks.Add('Captured the never-loaded saved TIFF pin in Work and returned to the same Personal document; image appearance still requires review of the owned capture.')
            $late = [ordered]@{ attempts = [Collections.Generic.List[object]]::new() }
            $proof.unloaded_essential_rename = $late
            Show-Space -Key work -Ordinal 2 -CurrentField $field
            $workFocus = Wait-SidebarPageFocus $owner 'Work Draft field'
            $workRenderer = [IntPtr]$workFocus.focus_hwnd
            $workSource = Read-SidebarPage $owner 'Work Draft field'
            $workDocuments = @((Fixture-State).loads.work)
            if ($workSource.runtime_id -cne $workPage.runtime_id -or $workSource.viewport_hwnd -ne $workPage.viewport_hwnd -or
                $workSource.value -cne $workPage.value -or $workDocuments.Count -ne 1) {
                throw 'Unloaded Rename requires the same original selected Work document.'
            }
            function Assert-UnloadedRenameScene {
                $current = Read-SidebarPage $owner 'Work Draft field'
                $state = Fixture-State
                if ($current.runtime_id -cne $workSource.runtime_id -or $current.viewport_hwnd -ne $workSource.viewport_hwnd -or
                    $current.value -cne $workSource.value -or [AvenPinnedInput]::Owner($workRenderer) -ne $browserPid -or
                    [AvenPinnedInput]::ClassName($workRenderer) -cne 'Chrome_RenderWidgetHostHWND' -or
                    [AvenPinnedInput]::GetParent($workRenderer) -ne [IntPtr]$workSource.viewport_hwnd -or
                    ![AvenPinnedInput]::IsWindowVisible($workRenderer) -or
                    ($state.loads.work -join '|') -cne ($workDocuments -join '|') -or
                    ($state.loads.personal -join '|') -cne ($personalDocuments -join '|') -or
                    @($state.loads.PSObject.Properties[$target.key].Value).Count -or $state.requests -ccontains $target.route -or
                    ((@($state.requests | Where-Object { $_ -cne '/favicon.ico' })) -join '|') -cne ($proof.saved_tiff.requests -join '|')) {
                    throw 'Unloaded Rename selected, loaded or replaced a page, renderer, draft or profile scene.'
                }
                $current
            }
            $late.before = Read-SavedTiffPin
            if (!$late.before) { throw 'The original saved TIFF pin is no longer an untouched inactive row.' }
            $placementBefore = Saved-Workspace | ConvertTo-Json -Depth 100 -Compress
            $late.placement_menu = Invoke-PinMenuItem 'Add to Essentials' 'Saved TIFF Favicon'
            function Read-UnloadedRenameState([string]$Title, [string]$CustomTitle) {
                $saved = Saved-Workspace
                $space = @($saved.spaces | Where-Object { $_.id -ceq $work.id })
                $entry = @($space.tabs | Where-Object { $_.id -ceq $target.tab.id })
                $row = Sidebar-Button ('Essential ' + $Title)
                if ($space.Count -ne 1 -or $entry.Count -ne 1 -or @($space.tabs).Count -ne 2 -or
                    $saved.selectedSpaceID -cne $work.id -or $space.profileID -cne $target.profile -or
                    $space.selectedTabID -cne $target.selected -or $entry.url -cne $target.tab.url -or
                    $entry.pinnedURL -cne $target.tab.url -or $entry.pinnedTitle -cne $target.tab.title -or
                    !$entry.pinned -or !$entry.essential -or $entry.folderID -or $entry.icon -or $entry.profileID -or
                    $entry.faviconData -cne $target.tab.faviconData -or [string]$entry.customTitle -cne $CustomTitle -or
                    $null -ne $entry.customTitleURL -or !$row -or !$row.Current.IsEnabled -or
                    $row.Current.ProcessId -ne $browserPid -or $row.Current.IsOffscreen -or
                    $row.Current.ItemStatus -ceq 'Selected' -or $row.Current.BoundingRectangle.IsEmpty) { return }
                $null = Assert-UnloadedRenameScene
                [ordered]@{ title = $Title; custom_title = $CustomTitle; row_id = ($row.GetRuntimeId() -join ',')
                    bounds = $row.Current.BoundingRectangle; tab_id = $entry.id; profile = $space.profileID
                    selected_tab = $space.selectedTabID; tiff_sha256 = $proof.saved_tiff.tiff_sha256
                    target_requests = 0; target_documents = 0 }
            }
            $late.essential = Wait-For 'the same inactive unloaded TIFF pin placed in Essentials' { Read-UnloadedRenameState 'Saved TIFF Favicon' '' }
            $placed = Saved-Workspace
            $prior = $placementBefore | ConvertFrom-Json
            foreach ($copy in @($placed, $prior)) {
                $item = ($copy.spaces | Where-Object { $_.id -ceq $work.id }).tabs | Where-Object { $_.id -ceq $target.tab.id }
                $item.PSObject.Properties.Remove('essential')
            }
            if (($placed | ConvertTo-Json -Depth 100 -Compress) -cne ($prior | ConvertTo-Json -Depth 100 -Compress)) {
                throw 'Unloaded Essentials placement changed saved data beyond the intended Essential flag.'
            }
            $renameBaseline = Saved-Workspace | ConvertTo-Json -Depth 100 -Compress
            foreach ($attempt in @(
                @{ before = 'Saved TIFF Favicon'; draft = 'canceled unloaded title'; title = 'Saved TIFF Favicon'; saved = ''; key = 'Escape' },
                @{ before = 'Saved TIFF Favicon'; draft = '  Unloaded Essential  '; title = 'Unloaded Essential'; saved = 'Unloaded Essential'; key = 'Enter' },
                @{ before = 'Unloaded Essential'; draft = 'Saved TIFF Favicon'; title = 'Saved TIFF Favicon'; saved = 'Saved TIFF Favicon'; key = 'Enter' }
            )) {
                $step = [ordered]@{ before_title = $attempt.before; draft = $attempt.draft; decision = $attempt.key
                    workspace_before = (Saved-Workspace -Digest) }
                $late.attempts.Add($step)
                $tile = Sidebar-Button ('Essential ' + $attempt.before)
                if (!$tile -or ($tile.GetRuntimeId() -join ',') -cne $late.essential.row_id -or
                    $tile.Current.ProcessId -ne $browserPid -or !$tile.Current.IsEnabled -or $tile.Current.IsOffscreen -or
                    $tile.Current.ItemStatus -ceq 'Selected') { throw 'The inactive unloaded Essential tile changed before Rename.' }
                $tileBounds = $tile.Current.BoundingRectangle
                $step.geometry=[ordered]@{before_menu=$tileBounds;settled=$null;source_runtime_id=$null;editor=$null}
                $step.menu = Invoke-PinMenuItem ('Rename' + [char]0x2026) ('Essential ' + $attempt.before)
                $step.geometry.source_runtime_id=$step.menu.source.row_runtime_id
                if($step.geometry.source_runtime_id -cne $late.essential.row_id){throw 'Unloaded Rename menu targeted a different tile.'}
                $tileBounds=$step.menu.source.bounds;$step.geometry.settled=$tileBounds
                if(!$tileBounds -or $tileBounds.IsEmpty -or $tileBounds.Width -le 0 -or $tileBounds.Height -le 0){
                    throw 'Unloaded Rename menu did not retain usable settled tile bounds.'
                }
                $label = 'Rename ' + $attempt.before
                $editorId = $null; $editorFocus = 0
                $readEditor = {
                    if (![AvenPinnedInput]::IsDefaultInputDesktop() -or [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or
                        ![AvenPinnedInput]::IsWindowEnabled($owner)) { return }
                    $inputField = Find-Named -Root $script:window -Name $label -Type ([Windows.Automation.ControlType]::Edit)
                    $native = Read-TabFocus $owner -ObserveTransition
                    if (!$inputField -or !$native -or $native.surface -cne 'chrome' -or $native.uia_pid -ne $browserPid -or
                        $native.name -cne $label -or $native.control_type -cne 'ControlType.Edit' -or
                        !$inputField.Current.IsEnabled -or $inputField.Current.IsOffscreen -or $inputField.Current.ProcessId -ne $browserPid -or
                        ($inputField.GetRuntimeId() -join ',') -cne $native.runtime_id -or
                        ($editorId -and $native.runtime_id -cne $editorId) -or ($editorFocus -and $native.focus_hwnd -ne $editorFocus)) { return }
                    $bounds = $inputField.Current.BoundingRectangle
                    $step.geometry.editor=$bounds
                    if ($tileBounds.IsEmpty -or $bounds.IsEmpty -or $bounds.Width -le 0 -or $bounds.Height -le 0 -or !$tileBounds.Contains($bounds)) {
                        throw 'The real unloaded Essential editor left its original tile.'
                    }
                    [ordered]@{ editor_id = $native.runtime_id; value = (Field-Value $inputField); focus = $native; bounds = $bounds }
                }
                $step.editor = Wait-For 'the real focused unloaded Essential editor with its canonical title' {
                    $current = & $readEditor
                    if ($current -and $current.value -ceq $attempt.before) { $current }
                }
                $editorId = $step.editor.editor_id; $editorFocus = $step.editor.focus.focus_hwnd
                if (!(& $readEditor)) { throw 'The unloaded Essential editor lost exact native keyboard focus.' }
                [AvenPinnedInput]::PressControlA($owner, $browserPid, [IntPtr]$editorFocus)
                $step.typed_events = [AvenPinnedInput]::TypeOwnedText($owner, $browserPid, [IntPtr]$editorFocus,
                    $attempt.draft, [Func[bool]]{ [bool](& $readEditor) })
                if ($step.typed_events -ne (2 * $attempt.draft.Length)) { throw 'Unloaded Rename typed incomplete text.' }
                $step.typed = Wait-For 'the exact untrimmed title in the same unloaded Essential editor' {
                    $current = & $readEditor
                    if ($current -and $current.value -ceq $attempt.draft) { $current }
                }
                $step.source_while_editing = Assert-UnloadedRenameScene
                if ($CaptureHelper -and $attempt.key -ceq 'Escape') {
                    $step.capture = Save-PinCapture 'sidebar-unloaded-essential-rename'
                    $current = & $readEditor
                    if (!$current -or $current.value -cne $attempt.draft) { throw 'Capture changed the unloaded Essential editor.' }
                }
                if (!(& $readEditor)) { throw 'The unloaded editor lost focus before its decision.' }
                if ($attempt.key -ceq 'Escape') { [AvenPinnedInput]::PressEscape($owner, $browserPid, [IntPtr]$editorFocus) }
                else { [AvenPinnedInput]::PressEnter($owner, $browserPid, [IntPtr]$editorFocus) }
                $step.result = Wait-For 'the same unloaded Essential with only the expected custom title change' {
                    if ((Find-Named -Root $script:window -Name $label -Type ([Windows.Automation.ControlType]::Edit)) -or
                        (Find-Named -Root $script:window -Name 'Could not rename this tab. Press Enter to retry.' -Type ([Windows.Automation.ControlType]::Text))) { return }
                    $state = Read-UnloadedRenameState $attempt.title $attempt.saved
                    $native = Read-TabFocus $owner -ObserveTransition
                    if (!$state -or $state.row_id -cne $late.essential.row_id -or !$native -or
                        $native.surface -cne 'chrome' -or $native.runtime_id -cne $state.row_id) { return }
                    $actual = Saved-Workspace; $expected = $renameBaseline | ConvertFrom-Json
                    foreach ($copy in @($actual, $expected)) {
                        $item = ($copy.spaces | Where-Object { $_.id -ceq $work.id }).tabs | Where-Object { $_.id -ceq $target.tab.id }
                        $item.PSObject.Properties.Remove('customTitle'); $item.PSObject.Properties.Remove('customTitleURL')
                    }
                    if (!(Test-SameWorkspaceValue $actual $expected)) {
                        $step.saved_scope_comparison = [ordered]@{
                            expected_json = ($expected | ConvertTo-Json -Depth 100 -Compress)
                            actual_json = ($actual | ConvertTo-Json -Depth 100 -Compress)
                            fields_removed = @('customTitle', 'customTitleURL')
                        }
                        throw 'Unloaded Rename changed saved data beyond the expected custom title scope.'
                    }
                    $state
                }
                if ($attempt.key -ceq 'Escape' -and (Saved-Workspace -Digest) -cne $step.workspace_before) {
                    throw 'Canceled unloaded Rename wrote to the Workspace.'
                }
                $step.source_after = Assert-UnloadedRenameScene
            }
            Show-Space -Key personal -Ordinal 1 -CurrentField 'Work Draft field'
            $null = Wait-SidebarPageFocus $owner $field
            $returnedPersonal = Read-SidebarPage $owner $field
            if ($returnedPersonal.runtime_id -cne $personalBefore.runtime_id -or
                $returnedPersonal.viewport_hwnd -ne $personalBefore.viewport_hwnd -or $returnedPersonal.value -cne $personalBefore.value -or
                ((Fixture-State).loads.personal -join '|') -cne ($personalDocuments -join '|')) {
                throw 'Unloaded Rename did not return to the same unchanged Personal document.'
            }
            $late.returned_personal = $returnedPersonal
            $report.checks.Add('The existing never-loaded TIFF pin entered Essentials and renamed without selection or HTTP/document creation. Escape preserved bytes; commit changed only custom title, and original Work/Personal pages and selections remained.')
        }
        if($CaptureMotion){
            $proof.motion=[Collections.Generic.List[object]]::new()
            $motionPages=@{personal=(Read-SidebarPage $owner $field)}
            Show-Space -Key work -Ordinal 2 -CurrentField $field
            $motionPages.work=Read-SidebarPage $owner 'Work Draft field'
            Show-Space -Key personal -Ordinal 1 -CurrentField 'Work Draft field'
            $quiet=[pscustomobject]@{digest=(Saved-Workspace -Digest);watch=[Diagnostics.Stopwatch]::StartNew()}
            $null=Wait-For 'settled mounted-page metadata before motion capture' {
                $digest=Saved-Workspace -Digest
                if($digest -cne $quiet.digest){$quiet.digest=$digest;$quiet.watch.Restart()}
                if($quiet.watch.ElapsedMilliseconds -ge 500){$digest}
            }
            $motionState=Fixture-State
            if($PinnedSidebarSavedFavicon -and $motionState.requests -ccontains $script:seed.saved_favicon.route){
                throw 'Motion setup requested the never-loaded saved TIFF target.'
            }
            $motionSaved=Saved-Workspace
            if($motionSaved.selectedSpaceID -cne $personal.id -or !$motionSaved.sidebarVisible -or !(Sidebar-Button 'Hide Sidebar')){
                throw 'Motion starts only after returning to the shown Personal sidebar.'
            }
            $motionModel=$motionSaved|ConvertTo-Json -Depth 100 -Compress
            function Read-PinMotionEndpoint([string]$Key,[bool]$Visible){
                $saved=Saved-Workspace
                $expected=$motionModel|ConvertFrom-Json
                $expected.selectedSpaceID=$script:seed.spaces.$Key.id;$expected.sidebarVisible=$Visible
                if(($saved|ConvertTo-Json -Depth 100 -Compress) -cne ($expected|ConvertTo-Json -Depth 100 -Compress)){
                    throw 'Motion changed saved data beyond the requested Space or sidebar visibility.'
                }
                $state=Fixture-State
                if(($state.requests -join '|') -cne ($motionState.requests -join '|') -or
                    ($state.loads|ConvertTo-Json -Depth 20 -Compress) -cne ($motionState.loads|ConvertTo-Json -Depth 20 -Compress)){
                    throw 'Motion navigated or replaced a mounted fixture document.'
                }
                $label=if($Visible){'Hide Sidebar'}else{'Show Sidebar'}
                $picker='Switch Space. Current Space: '+$script:seed.spaces.$Key.name
                if(!(Sidebar-Button $label) -or [bool](Sidebar-Button $picker) -ne $Visible){return}
                $name=$script:seed.spaces.$Key.name+' field'
                $current=Read-SidebarPage $owner $name;$expectedPage=$motionPages[$Key]
                if($current.runtime_id -cne $expectedPage.runtime_id -or $current.viewport_hwnd -ne $expectedPage.viewport_hwnd -or
                    $current.value -cne $expectedPage.value){throw 'Motion replaced the mounted page, draft or viewport.'}
                [ordered]@{page=$current;selected_space=$saved.selectedSpaceID;sidebar_visible=$saved.sidebarVisible;
                    viewport_bounds=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,[IntPtr]$current.viewport_hwnd);
                    workspace_sha256=(Saved-Workspace -Digest);requests=@($state.requests);profiles=$saved.profiles}
            }
            $proof.motion_initial=Read-PinMotionEndpoint personal $true
            $clip=Record-PinMotion 'space-work' {Show-Space -Key work -Ordinal 2 -CurrentField $field}
            $clip.before=$proof.motion_initial
            $clip.after=Wait-For 'the same Work page after the recorded Space transition' {Read-PinMotionEndpoint work $true}
            $motionBefore=$clip.after
            $clip=Record-PinMotion 'space-personal' {Show-Space -Key personal -Ordinal 1 -CurrentField 'Work Draft field'}
            $clip.before=$motionBefore
            $clip.after=Wait-For 'the same Personal page after the recorded Space transition' {Read-PinMotionEndpoint personal $true}
            $motionBefore=$clip.after
            $clip=Record-PinMotion 'sidebar-hide' {Click-PinSetting 'Hide Sidebar' ([Windows.Automation.ControlType]::Button)}
            $clip.before=$motionBefore
            $clip.after=Wait-For 'the retained page and collapsed sidebar viewport after recording' {Read-PinMotionEndpoint personal $false}
            $motionBefore=$clip.after
            $clip=Record-PinMotion 'sidebar-show' {Click-PinSetting 'Show Sidebar' ([Windows.Automation.ControlType]::Button)}
            $clip.before=$motionBefore
            $clip.after=Wait-For 'the retained page and shown sidebar viewport after recording' {Read-PinMotionEndpoint personal $true}
            $proof.motion_final=$clip.after
            if(!$proof.motion_final.viewport_bounds.Equals($proof.motion_initial.viewport_bounds)){
                throw 'The recorded sidebar cycle did not restore the actual initial page bounds.'
            }
            $report.checks.Add('Recorded real Space changes and sidebar hide/show between native compositor frames, retaining the mounted documents, drafts and profiles. Visual motion review and reduced-motion-provider qualification remain separate.')
        }
        $report.processes = @(Process-Roles)
        Close-PlacementRestart
        $proof.status = 'verified'
        $report.checks.Add('Pin and Remove Pin preserved the selected live Personal tab and draft. Denied save preserved the original placement, and the root pin survived a normal relaunch.')
    }

    function Press-SidebarDockLeft([IntPtr]$Owner) {
        $pidOfBrowser = $script:browser.Id
        $menuType = [Windows.Automation.ControlType]::MenuItem
        $item = UIA-Item 'Move Sidebar Left' $menuType
        $identity = $item.GetRuntimeId() -join ','
        if ($item.Current.ProcessId -ne $pidOfBrowser) { throw 'The dock menu belongs to another process.' }
        $item.SetFocus()
        $focus = Wait-For 'owned Move Sidebar Left menu focus' {
            $observed = Read-OwnedKeyboardFocus $Owner
            if ($observed -and ($observed.element.GetRuntimeId() -join ',') -ceq $identity) { $observed }
        }
        [AvenPinnedInput]::PressEnter([IntPtr]$focus.foreground, $pidOfBrowser, [IntPtr]$focus.focus)
        [pscustomobject]@{ foreground = $focus.foreground; focus = $focus.focus; menu_id = $identity }
    }

    function Wait-SidebarPreferences([IntPtr]$Owner, $Page, [bool]$Visible, [string]$Side, $HiddenBounds) {
        $label = if ($Visible) { 'Hide Sidebar' } else { 'Show Sidebar' }
        $picker = 'Switch Space. Current Space: Work Draft'
        $seedWork = $script:seed.spaces.work
        Wait-For "$label, $Side dock and saved sidebar state" {
            $saved = Saved-Workspace
            $space = $saved.spaces | Where-Object { $_.id -ceq $seedWork.id }
            if ($saved.sidebarVisible -isnot [bool] -or $saved.sidebarVisible -ne $Visible -or
                $saved.sidebarPosition -cne $Side -or $saved.selectedSpaceID -cne $seedWork.id -or
                $space.selectedTabID -cne $seedWork.selectedTabID -or $space.profileID -cne $seedWork.profileID -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $Owner -or !(Sidebar-Button $label) -or
                [bool](Sidebar-Button $picker) -ne $Visible) { return }
            $bounds = [AvenPinnedInput]::ViewportBounds($Owner, $script:browser.Id, [IntPtr]$Page.viewport_hwnd)
            if ($HiddenBounds) {
                $left = $bounds.Left - $HiddenBounds.Left
                $right = $HiddenBounds.Right - $bounds.Right
                $vertical = [Math]::Abs($bounds.Top - $HiddenBounds.Top) -le 2 -and
                    [Math]::Abs($bounds.Bottom - $HiddenBounds.Bottom) -le 2
                if (!$vertical -or (!$Visible -and ([Math]::Abs($left) -gt 2 -or [Math]::Abs($right) -gt 2)) -or
                    ($Visible -and $Side -ceq 'left' -and ($left -le 2 -or [Math]::Abs($right) -gt 2)) -or
                    ($Visible -and $Side -ceq 'right' -and ($right -le 2 -or [Math]::Abs($left) -gt 2))) { return }
            }
            [pscustomobject]@{ visible = $Visible; position = $Side; bounds = $bounds
                workspace_sha256 = (Saved-Workspace -Digest); selected_tab = $space.selectedTabID }
        }
    }

    function Work-PointerEvidence($State, [string]$Token, [string]$EventName) {
        $prefix = "/event/$EventName/work/$Token/"
        $State.events | Where-Object { $_.StartsWith($prefix, [StringComparison]::Ordinal) } |
            ForEach-Object { $_.Substring($prefix.Length) }
    }

    function Test-InertSidebarPoint([int]$X, [int]$Y) {
        $walker = [Windows.Automation.TreeWalker]::RawViewWalker
        $element = [Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($X, $Y))
        while ($element -and $element.Current.ProcessId -eq $script:browser.Id) {
            $type = $element.Current.ControlType.ProgrammaticName
            if ($type -notin @('ControlType.Pane', 'ControlType.Group', 'ControlType.Custom')) { return $false }
            if ($element.Current.Name -ceq 'Sidebar') { return $true }
            $element = $walker.GetParent($element)
        }
        $false
    }

    function Verify-SidebarReveal([IntPtr]$Owner, $Page, $Hidden, [string]$Token, [string[]]$Requests) {
        $pidOfBrowser = $script:browser.Id
        $viewport = [IntPtr]$Page.viewport_hwnd
        $bounds = $Hidden.bounds
        $dpi = [AvenPinnedInput]::GetDpiForWindow($Owner)
        if (!$dpi -or [AvenPinnedInput]::GetDpiForWindow($viewport) -ne $dpi) { throw 'The owned Work window and viewport must agree on DPI.' }
        $probe = UIA-Item 'Work pointer routing probe' ([Windows.Automation.ControlType]::Button)
        $probeBounds = $probe.Current.BoundingRectangle
        $x = [int]($probeBounds.Left + $probeBounds.Width / 2)
        $y = [int]($probeBounds.Top + $probeBounds.Height / 2)
        $hot = $bounds.Right - [int][Math]::Ceiling(3 * $dpi / 96)
        $away = $bounds.Left + [int]($bounds.Width / 3)
        if (!$bounds.Contains($x, $y) -or $x -ge $hot -or $x -le $away) { throw 'The Work probe is not inside the expected right-side viewport band.' }
        $picker = 'Switch Space. Current Space: Work Draft'
        $field = 'Work Draft field'
        $focusWork = {
            (UIA-Item $field ([Windows.Automation.ControlType]::Edit)).SetFocus()
            $focus = Wait-SidebarPageFocus $Owner $field
            if ($focus.runtime_id -cne $Page.runtime_id -or $focus.native_child_hwnd -ne $Page.viewport_hwnd) {
                throw 'The original Work field lost its renderer focus identity.'
            }
            $focus
        }
        $reveal = {
            [AvenPinnedInput]::MoveOwnedPointer($Owner, $pidOfBrowser, $hot, $y, $false)
            Wait-For 'right sidebar owning the covered point' {
                $island = [AvenPinnedInput]::IslandHit($Owner, $pidOfBrowser, $x, $y)
                if ($island -ne [IntPtr]::Zero -and (Sidebar-Button $picker) -and
                    [AvenPinnedInput]::PageHit($Owner, $pidOfBrowser, $x, $y) -eq [IntPtr]::Zero -and
                    [AvenPinnedInput]::PageHit($Owner, $pidOfBrowser, $away, $y) -eq $viewport) { $island }
            }
        }
        $assertHidden = {
            Wait-For 'the original Work viewport hit after hiding the overlay' {
                !(Sidebar-Button $picker) -and [AvenPinnedInput]::PageHit($Owner, $pidOfBrowser, $x, $y) -eq $viewport
            } | Out-Null
            $null = Assert-SidebarWorkPage -Owner $Owner -Expected $Page -Token $Token -Requests $Requests
        }
        [AvenPinnedInput]::ClickPage($Owner, $pidOfBrowser, $viewport, $x, $y)
        $before = Wait-For 'one trusted Work probe click and its viewport size' {
            $state = Fixture-State
            if ((Work-PointerEvidence -State $state -Token $Token -EventName 'sidebar-probe') -and (Work-PointerEvidence -State $state -Token $Token -EventName 'sidebar-size')) { $state }
        }
        $click = @(Work-PointerEvidence -State $before -Token $Token -EventName 'sidebar-probe')
        if ($click.Count -ne 1 -or $click[0] -cnotmatch '^trusted-mouse\|\d+,\d+$') { throw 'The exposed Work probe did not receive one trusted primary click.' }
        $sizes = @(Work-PointerEvidence -State $before -Token $Token -EventName 'sidebar-size')
        $originalFocus = & $focusWork
        $island = & $reveal
        $revealedBounds = [AvenPinnedInput]::ViewportBounds($Owner, $pidOfBrowser, $viewport)
        $revealFocus = Read-TabFocus $Owner
        if (!$revealedBounds.Equals($bounds) -or (Saved-Workspace -Digest) -cne $Hidden.workspace_sha256 -or
            $revealFocus.runtime_id -cne $originalFocus.runtime_id -or
            $revealFocus.native_child_hwnd -ne $Page.viewport_hwnd -or !(Sidebar-Button 'Show Sidebar')) {
            throw 'Passive right reveal changed the original Work focus, geometry, or saved visibility cue.'
        }
        $null = Assert-SidebarWorkPage -Owner $Owner -Expected $Page -Token $Token -Requests $Requests
        $coveredClick = Test-InertSidebarPoint $x $y
        if ($coveredClick) { [AvenPinnedInput]::ClickIsland($Owner, $pidOfBrowser, $island, $x, $y) }
        Start-Sleep -Milliseconds 300
        $during = @(Work-PointerEvidence -State (Fixture-State) -Token $Token -EventName 'sidebar-probe')
        if (($during -join ',') -cne $click[0] -or [AvenPinnedInput]::IslandHit($Owner, $pidOfBrowser, $x, $y) -ne $island) {
            throw 'The owned WinUI reveal did not intercept the covered Work point.'
        }
        [AvenPinnedInput]::MoveOwnedPointer($Owner, $pidOfBrowser, $away, $y, $false)
        & $assertHidden
        [AvenPinnedInput]::ClickPage($Owner, $pidOfBrowser, $viewport, $x, $y)
        $after = Wait-For 'the same Work point receiving its second native click' {
            $events = @(Work-PointerEvidence -State (Fixture-State) -Token $Token -EventName 'sidebar-probe')
            if ($events.Count -ge 2) { $events }
        }
        $restoredBounds = [AvenPinnedInput]::ViewportBounds($Owner, $pidOfBrowser, $viewport)
        if (($after -join ',') -cne (($click + $click) -join ',') -or !$restoredBounds.Equals($bounds) -or
            ((Work-PointerEvidence -State (Fixture-State) -Token $Token -EventName 'sidebar-size') -join ',') -cne ($sizes -join ',') -or
            (Saved-Workspace -Digest) -cne $Hidden.workspace_sha256) {
            throw 'Transient right reveal reflowed or saved the Work page, or duplicated its probe click.'
        }

        $null = & $focusWork
        $null = & $reveal
        $pageFocus = Read-TabFocus $Owner
        if ($pageFocus.runtime_id -cne $Page.runtime_id -or $pageFocus.native_child_hwnd -ne $Page.viewport_hwnd) {
            throw 'Ctrl+L was not armed on the original revealed Work page.'
        }
        [AvenPinnedInput]::PressControlL($Owner, $pidOfBrowser, [IntPtr]$pageFocus.focus_hwnd)
        $command = Wait-For 'the owned WinUI Command Bar field after reveal' {
            $focus = Read-OwnedKeyboardFocus $Owner
            if ($focus -and $focus.element.Current.ProcessId -eq $pidOfBrowser -and
                $focus.element.Current.Name -ceq 'Search or Enter URL' -and
                $focus.element.Current.ControlType -eq [Windows.Automation.ControlType]::Edit) { $focus }
        }
        [AvenPinnedInput]::MoveOwnedPointer($Owner, $pidOfBrowser, $away, $y, $true)
        $commandId = $command.element.GetRuntimeId() -join ','
        $current = Read-OwnedKeyboardFocus $Owner
        if (!$current -or ($current.element.GetRuntimeId() -join ',') -cne $commandId -or $current.focus -ne $command.focus) {
            throw 'Escape lost the exact owned Command Bar field.'
        }
        [AvenPinnedInput]::PressEscape([IntPtr]$current.foreground, $pidOfBrowser, [IntPtr]$current.focus)
        $returned = Wait-SidebarPageFocus $Owner $field
        & $assertHidden
        if ($returned.runtime_id -cne $Page.runtime_id -or $returned.native_child_hwnd -ne $Page.viewport_hwnd -or
            (Saved-Workspace -Digest) -cne $Hidden.workspace_sha256 -or
            ((Work-PointerEvidence -State (Fixture-State) -Token $Token -EventName 'sidebar-probe') -join ',') -cne ($after -join ',')) {
            throw 'Command Bar dismissal failed to restore the original Work focus and page route.'
        }
        $report.sidebar_pointer = [ordered]@{
            dpi = $dpi; viewport_hwnd = $Page.viewport_hwnd; point = @($x, $y); corridor = @($hot, $y)
            before = $bounds; revealed = $revealedBounds; after = $restoredBounds; island_hwnd = $island.ToInt64()
            covered_click_sent = $coveredClick; click_counts = @(1, $during.Count, $after.Count)
            work_events = $after; dom_viewport_sizes = $sizes
            command_focus_hwnd = $command.focus; restored_focus = $returned; workspace_sha256 = $Hidden.workspace_sha256
        }
    }

    function Verify-SidebarDivider([IntPtr]$Owner, $Page, $Shown, [string]$Token, [string[]]$Requests) {
        $pidOfBrowser = $script:browser.Id
        $viewport = [IntPtr]$Page.viewport_hwnd
        $dpi = [AvenPinnedInput]::GetDpiForWindow($Owner)
        $bounds = $Shown.bounds
        $delta = [int][Math]::Round(36 * $dpi / 96)
        if ($bounds.Width -lt 2 * $delta + [int](160 * $dpi / 96)) { throw 'The owned fixture window lacks space for the measured divider drag.' }
        $divider = Wait-For 'the owned sidebar resize divider' {
            $item = $script:window.FindFirst([Windows.Automation.TreeScope]::Descendants,
                (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Sidebar resize divider'))
            if ($item -and !$item.Current.IsOffscreen -and $item.Current.ProcessId -eq $pidOfBrowser) { $item }
        }
        $grip = $divider.Current.BoundingRectangle
        $x = [int]($grip.Left + $grip.Width / 2)
        $y = [int]($bounds.Top + $bounds.Height / 2)
        $target = $x - $delta
        if ($grip.IsEmpty -or $y -lt $grip.Top -or $y -ge $grip.Bottom -or !$bounds.Contains($target, $y)) {
            throw 'The named WinUI divider has no safe physical drag target on the right.'
        }
        $hiddenSizes = $report.sidebar_pointer.dom_viewport_sizes
        if ($hiddenSizes[-1] -cnotmatch '^(\d+)x(\d+)$') { throw 'Missing live Work viewport size before docking.' }
        $hiddenWidth = [int]$Matches[1]
        $domHeight = [int]$Matches[2]
        $dockedWidth = $hiddenWidth - ($report.sidebar_pointer.before.Right - $bounds.Right) * 96 / $dpi
        $before = @(Wait-For 'fresh Work DOM bounds after showing the right dock' {
            $sizes = @(Work-PointerEvidence -State (Fixture-State) -Token $Token -EventName 'sidebar-size')
            if ($sizes.Count -gt $hiddenSizes.Count -and $sizes[-1] -cmatch '^(\d+)x(\d+)$' -and
                [Math]::Abs([int]$Matches[1] - $dockedWidth) -le 3 -and [int]$Matches[2] -eq $domHeight) { $sizes }
        })
        $domWidth = [int]($before[-1].Split('x')[0])
        [AvenPinnedInput]::MoveOwnedPointer($Owner, $pidOfBrowser, $x, $y, $false)
        $island = [AvenPinnedInput]::IslandHit($Owner, $pidOfBrowser, $x, $y)
        Start-Sleep -Milliseconds 100
        try {
            [AvenPinnedInput]::BeginSidebarDrag($Owner, $pidOfBrowser, $island, $x, $y)
            Start-Sleep -Milliseconds 100
            [AvenPinnedInput]::MoveSidebarDrag($Owner, $pidOfBrowser, $target, $y)
            $changed = Wait-For 'right divider resizing the same Chromium viewport while held' {
                $candidate = [AvenPinnedInput]::ViewportBounds($Owner, $pidOfBrowser, $viewport)
                if ([Math]::Abs($bounds.Right - $candidate.Right - $delta) -le 3 -and
                    $candidate.Left -eq $bounds.Left -and $candidate.Top -eq $bounds.Top -and $candidate.Bottom -eq $bounds.Bottom) { $candidate }
            }
        } finally { [AvenPinnedInput]::ReleaseSidebarDrag() }
        $live = Wait-For 'the same Work document observing the new divider width' {
            $sizes = @(Work-PointerEvidence -State (Fixture-State) -Token $Token -EventName 'sidebar-size')
            if ($sizes.Count -gt $before.Count -and $sizes[-1] -cmatch '^(\d+)x(\d+)$' -and
                [Math]::Abs($domWidth - [int]$Matches[1] - 36) -le 3 -and [int]$Matches[2] -eq $domHeight) { $sizes }
        }
        $settled = [AvenPinnedInput]::ViewportBounds($Owner, $pidOfBrowser, $viewport)
        $null = Assert-SidebarWorkPage -Owner $Owner -Expected $Page -Token $Token -Requests $Requests
        if (!$settled.Equals($changed) -or (Saved-Workspace -Digest) -cne $Shown.workspace_sha256 -or
            ((Work-PointerEvidence -State (Fixture-State) -Token $Token -EventName 'sidebar-probe') -join ',') -cne ($report.sidebar_pointer.work_events -join ',')) {
            throw 'Divider drag changed the saved preferences or sent unintended input to Work.'
        }
        $report.sidebar_pointer.divider = [ordered]@{
            start = @($x, $y); end = @($target, $y); delta_px = $delta; before = $bounds; held = $changed
            after = $settled; dom_sizes_before = $before; dom_sizes_after = $live; workspace_sha256 = $Shown.workspace_sha256
        }
        $report.checks.Add('Right sidebar reveal intercepted the Work probe without reflow. The docked divider resized the same live viewport without saving width.')
    }

    function Verify-RendererSidebarShortcut([IntPtr]$Owner, $HiddenBounds, [string]$Token, [string[]]$Requests) {
        Edit 'Work Draft field' 'shortcut draft'
        $page = Read-SidebarPage $Owner 'Work Draft field'
        $eventPath = "/event/sidebar-ctrl-s/work/$Token/"
        if ((Fixture-State).events -ccontains $eventPath) { throw 'The Work shortcut beacon was already present.' }
        $marker = UIA-Item 'Save Work marker' ([Windows.Automation.ControlType]::Button)
        $identity = $marker.GetRuntimeId() -join ','
        $marker.SetFocus()
        $focus = Wait-SidebarPageFocus $Owner 'Save Work marker'
        if ($focus.runtime_id -cne $identity -or $focus.native_child_hwnd -ne $page.viewport_hwnd) {
            throw 'Ctrl+S requires the exact non-editable Work page control and viewport.'
        }
        [AvenPinnedInput]::PressControlS($Owner, $script:browser.Id, [IntPtr]$focus.focus_hwnd)
        $hidden = Wait-SidebarPreferences -Owner $Owner -Page $page -Visible $false -Side 'left' -HiddenBounds $HiddenBounds
        $deadline = [DateTime]::UtcNow.AddMilliseconds(450)
        do {
            if ([AvenPinnedInput]::GetForegroundWindow() -ne $Owner -or ![AvenPinnedInput]::IsWindowEnabled($Owner) -or
                (Fixture-State).events -ccontains $eventPath -or (Saved-Workspace -Digest) -cne $hidden.workspace_sha256) {
                throw 'Ctrl+S opened a modal, reached Work, or changed the saved sidebar again.'
            }
            Start-Sleep -Milliseconds 60
        } while ([DateTime]::UtcNow -lt $deadline)
        $null = Assert-SidebarWorkPage -Owner $Owner -Expected $page -Token $Token -Requests $Requests
        $report.pinned_sidebar_preferences.renderer_shortcut = [ordered]@{ initial_focus = $focus; hidden = $hidden }
        Edit 'Work Draft field' ''
        $report.checks.Add('One physical Ctrl+S from the live Work page saved sidebar visibility. The page received no trusted Ctrl+S.')
    }

    function Verify-PinnedSidebarPreferences {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $field = 'Work Draft field'
        $null = UIA-Item 'Personal Draft field' ([Windows.Automation.ControlType]::Edit)
        if (!(Sidebar-Button 'Show Sidebar') -or (Sidebar-Button 'Switch Space. Current Space: Personal Draft')) {
            throw 'The first visible pinned window did not restore the hidden sidebar.'
        }
        Show-Space -Key work -Ordinal 2 -CurrentField 'Personal Draft field'
        Marker work empty
        Verify-WorkPointer
        Edit $field 'sidebar draft'
        $page = Read-SidebarPage $owner $field
        $token = $report.work_pointer.document
        if ($page.viewport_hwnd -ne $report.work_pointer.viewport_hwnd) { throw 'The Work viewport changed before saving preferences.' }
        $requests = @((Fixture-State).requests | Where-Object { $_ -cne '/favicon.ico' })
        $hidden = Wait-SidebarPreferences -Owner $owner -Page $page -Visible $false -Side 'right' -HiddenBounds $null
        $witness = [ordered]@{ owner_hwnd = $owner.ToInt64(); page = $page; document = $token
            initial_hidden = $hidden; initial_requests = $requests }
        $report.pinned_sidebar_preferences = $witness

        if ($TestSidebarPointer) { Verify-SidebarReveal -Owner $owner -Page $page -Hidden $hidden -Token $token -Requests $requests }
        $witness.show_activation = Press-SidebarButton $owner 'Show Sidebar' -UseSpace
        $witness.shown_right = Wait-SidebarPreferences -Owner $owner -Page $page -Visible $true -Side 'right' -HiddenBounds $hidden.bounds
        $witness.show_focus = Wait-SidebarPageFocus $owner $field
        $null = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
        if ($TestSidebarPointer) { Verify-SidebarDivider -Owner $owner -Page $page -Shown $witness.shown_right -Token $token -Requests $requests }

        $witness.dock_menu_anchor = Press-SidebarButton $owner 'Hide Sidebar' -OpenMenu
        $witness.dock_menu_selection = Press-SidebarDockLeft $owner
        $witness.moved_left = Wait-SidebarPreferences -Owner $owner -Page $page -Visible $true -Side 'left' -HiddenBounds $hidden.bounds
        $null = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests

        $witness.hide_activation = Press-SidebarButton $owner 'Hide Sidebar' -UseSpace
        $witness.hidden_left = Wait-SidebarPreferences -Owner $owner -Page $page -Visible $false -Side 'left' -HiddenBounds $hidden.bounds
        $witness.hide_focus = Wait-SidebarPageFocus $owner $field
        $null = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
        Edit $field ''
        $report.processes = @(Process-Roles)
        $quit = {
            Request-Close
            if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) {
                throw 'The sidebar preference fixture browser did not quit cleanly.'
            }
        }
        & $quit
        Start-Browser
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $state = Wait-For 'a new Work document in the same saved profile' {
            $observed = Fixture-State
            $documents = @($observed.loads.work)
            if ($documents.Count -eq 2 -and $documents[0] -ceq $token -and $documents[1] -cne $token -and
                $observed.events -ccontains "/event/storage/work/$($documents[1])/Work|Work") { $observed }
        }
        $restored = Read-SidebarPage $owner $field
        $witness.restored_owner_hwnd = $owner.ToInt64()
        $witness.restored_document = $state.loads.work[-1]
        $restoredRequests = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
        if (($restoredRequests -join ',') -cne (($requests + '/work') -join ',')) {
            throw 'The preference relaunch did not load exactly one new Work document.'
        }
        $witness.restored_hidden = Wait-SidebarPreferences -Owner $owner -Page $restored -Visible $false -Side 'left' -HiddenBounds $null
        $witness.restored_show_activation = Press-SidebarButton $owner 'Show Sidebar' -UseSpace
        $witness.restored_left = Wait-SidebarPreferences -Owner $owner -Page $restored -Visible $true -Side 'left' -HiddenBounds $witness.restored_hidden.bounds
        $null = Assert-SidebarWorkPage -Owner $owner -Expected $restored -Token $witness.restored_document -Requests $restoredRequests
        if ($TestRendererSidebarShortcut) {
            Verify-RendererSidebarShortcut -Owner $owner -HiddenBounds $witness.restored_hidden.bounds -Token $witness.restored_document -Requests $restoredRequests
        }
        & $quit
        $report.checks.Add('Title controls saved sidebar visibility and dock with the original Work draft and viewport. Relaunch restored hidden Left.')
    }

    function Verify-PinnedSettings {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        $field = 'Personal Draft field'
        $pickerName = 'Space Personal Draft'
        $editType = [Windows.Automation.ControlType]::Edit
        $radioType = [Windows.Automation.ControlType]::RadioButton
        $selection = [Windows.Automation.SelectionItemPattern]::Pattern
        $settingsLabel = 'Settings' + [char]0x2026
        $errorLabel = 'Could not save this setting.'
        $proof = [ordered]@{ status = 'running'; primary_hwnd = $owner.ToInt64()
            settings_tab = [Collections.Generic.List[object]]::new() }
        $report.pinned_settings = $proof

        function Find-SettingsWindow {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $candidate = [AvenPinnedInput]::GetAncestor($foreground, 2)
            if ($candidate -eq [IntPtr]::Zero -or $candidate -eq $owner -or
                [AvenPinnedInput]::Owner($candidate) -ne $browserPid -or
                [AvenPinnedInput]::ModalOwner($candidate) -ne $owner -or
                ![AvenPinnedInput]::IsWindowVisible($candidate) -or ![AvenPinnedInput]::IsWindowEnabled($candidate)) { return }
            $tree = [Windows.Automation.AutomationElement]::FromHandle($candidate)
            if ($tree.Current.Name -ceq 'Aven Settings' -and !$tree.Current.IsOffscreen) { $candidate }
        }

        function Read-SettingsFocus([IntPtr]$Settings) {
            if ((Find-SettingsWindow) -ne $Settings) { return }
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $native = [AvenPinnedInput]::FocusedWindow($foreground)
            if ([AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                [AvenPinnedInput]::GetAncestor($foreground, 2) -ne $Settings -or
                [AvenPinnedInput]::ModalOwner($Settings) -ne $owner -or
                [AvenPinnedInput]::Owner($native) -ne $browserPid -or
                [AvenPinnedInput]::GetAncestor($native, 2) -ne $Settings) { return }

            $focused = [Windows.Automation.AutomationElement]::FocusedElement
            if (!$focused) { return }
            $current = $focused.Current
            if ($current.ProcessId -ne $browserPid -or !$current.HasKeyboardFocus -or $current.IsOffscreen) { return }
            $runtimeId = $focused.GetRuntimeId() -join ','
            $tree = [Windows.Automation.AutomationElement]::FromHandle($Settings)
            $local = Find-Named -Root $tree -Name $current.Name -Type $current.ControlType
            if (!$runtimeId -or !$local -or $local.Current.ProcessId -ne $browserPid -or !$local.Current.HasKeyboardFocus -or
                ($local.GetRuntimeId() -join ',') -cne $runtimeId -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $foreground -or
                [AvenPinnedInput]::FocusedWindow($foreground) -ne $native) { return }
            [ordered]@{ name = $current.Name; type = $current.ControlType.ProgrammaticName; runtime_id = $runtimeId
                foreground_hwnd = $foreground.ToInt64(); focus_hwnd = $native.ToInt64()
                focus_class = [AvenPinnedInput]::ClassName($native); settings_hwnd = $Settings.ToInt64()
                settings_owner = $owner.ToInt64() }
        }

        function Read-SettingsNativeFocus([IntPtr]$Settings) {
            if ((Find-SettingsWindow) -ne $Settings -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $Settings -or
                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner) { return }
            $native = [AvenPinnedInput]::FocusedWindow($Settings)
            if ([AvenPinnedInput]::Owner($native) -ne $browserPid -or
                [AvenPinnedInput]::GetAncestor($native, 2) -ne $Settings -or
                [AvenPinnedInput]::ClassName($native) -cne 'InputSiteWindowClass' -or
                ![AvenPinnedInput]::IsWindowEnabled($native) -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $Settings -or
                [AvenPinnedInput]::FocusedWindow($Settings) -ne $native) { return }
            [ordered]@{ foreground_hwnd = $Settings.ToInt64(); focus_hwnd = $native.ToInt64()
                focus_class = 'InputSiteWindowClass'; settings_owner = $owner.ToInt64() }
        }

        function Read-SettingsAXFailure([IntPtr]$Settings) {
            $globalFocus = [Windows.Automation.AutomationElement]::FocusedElement
            $localFocus = if ([AvenPinnedInput]::Owner($Settings) -eq $browserPid -and
                [AvenPinnedInput]::ModalOwner($Settings) -eq $owner) {
                $tree = [Windows.Automation.AutomationElement]::FromHandle($Settings)
                $tree.FindFirst([Windows.Automation.TreeScope]::Descendants,
                    (Property ([Windows.Automation.AutomationElement]::HasKeyboardFocusProperty) $true))
            }
            $focus = [ordered]@{}
            foreach ($scope in 'global', 'local') {
                $item = if ($scope -ceq 'global') { $globalFocus } else { $localFocus }
                if (!$item) { continue }
                $current = $item.Current
                $focus[$scope] = [ordered]@{ pid = $current.ProcessId }
                if ($current.ProcessId -eq $browserPid) {
                    $focus[$scope].name = $current.Name
                    $focus[$scope].type = $current.ControlType.ProgrammaticName
                    $focus[$scope].runtime_id = $item.GetRuntimeId() -join ','
                    $focus[$scope].keyboard_focus = $current.HasKeyboardFocus
                    $focus[$scope].offscreen = $current.IsOffscreen
                    $focus[$scope].hwnd = $current.NativeWindowHandle
                }
            }
            $focus
        }

        function Read-SettingsEscapeState([IntPtr]$Settings) {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $primary = Read-ActivationWindow $owner
            [ordered]@{ expected_primary_hwnd = $owner.ToInt64(); expected_primary_pid = $browserPid
                primary = $primary; primary_has_foreground = ($foreground -eq $owner -and $primary.pid -eq $browserPid)
                foreground = (Read-ActivationWindow $foreground)
                primary_native_focus = (Read-ActivationWindow ([AvenPinnedInput]::FocusedWindow($owner)))
                settings_hwnd = $Settings.ToInt64(); settings_live = [AvenPinnedInput]::IsWindow($Settings)
                observed_primary_focus = (Read-TabFocus $owner -ObserveTransition) }
        }

        function Read-SettingsRadio([IntPtr]$Settings, [string]$Label) {
            $tree = [Windows.Automation.AutomationElement]::FromHandle($Settings)
            $item = Find-Named -Root $tree -Name $Label -Type $radioType
            if ($item -and $item.Current.ProcessId -eq $browserPid -and $item.Current.IsEnabled -and
                !$item.Current.IsOffscreen) { $item }
        }

        function Wait-SettingsSelection([IntPtr]$Settings, [string]$Side) {
            Wait-For "only the $Side sidebar radio selected" {
                if ((Find-SettingsWindow) -ne $Settings) { return }
                $left = Read-SettingsRadio $Settings Left
                $right = Read-SettingsRadio $Settings Right
                if (!$left -or !$right) { return }
                $leftSelected = $left.GetCurrentPattern($selection).Current.IsSelected
                $rightSelected = $right.GetCurrentPattern($selection).Current.IsSelected
                if ($leftSelected -eq ($Side -ceq 'Left') -and $rightSelected -eq ($Side -ceq 'Right')) {
                    [ordered]@{ left = $leftSelected; right = $rightSelected
                        left_runtime_id = ($left.GetRuntimeId() -join ','); right_runtime_id = ($right.GetRuntimeId() -join ',') }
                }
            }
        }

        function Read-SettingsRadioState([IntPtr]$Settings) {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $state = [ordered]@{ foreground_hwnd = $foreground.ToInt64()
                focus_hwnd = ([AvenPinnedInput]::FocusedWindow($foreground)).ToInt64()
                owned_focus = (Read-SettingsFocus $Settings)
                saved_side = (Saved-Workspace).sidebarPosition; workspace_sha256 = (Saved-Workspace -Digest) }
            if ([AvenPinnedInput]::VisiblePrimary($browserPid) -eq $owner) {
                $sidebar = Sidebar-Button $pickerName
                if ($sidebar) { $state.sidebar_bounds = $sidebar.Current.BoundingRectangle }
            }
            if ([AvenPinnedInput]::Owner($Settings) -ne $browserPid -or
                [AvenPinnedInput]::ModalOwner($Settings) -ne $owner -or ![AvenPinnedInput]::IsWindowVisible($Settings)) {
                return $state
            }
            $left = Read-SettingsRadio $Settings Left
            $right = Read-SettingsRadio $Settings Right
            if ($left -and $right) {
                $state.left = $left.GetCurrentPattern($selection).Current.IsSelected
                $state.right = $right.GetCurrentPattern($selection).Current.IsSelected
                $state.left_runtime_id = $left.GetRuntimeId() -join ','
                $state.right_runtime_id = $right.GetRuntimeId() -join ','
            }
            $tree = [Windows.Automation.AutomationElement]::FromHandle($Settings)
            $status = Find-Named -Root $tree -Name $errorLabel -Type ([Windows.Automation.ControlType]::Text)
            if ($status -and $status.Current.ProcessId -eq $browserPid -and !$status.Current.IsOffscreen) {
                $state.status = $status.Current.Name
            }
            $state
        }

        function Select-SettingsRight([IntPtr]$Settings, [string]$ExpectedDigest, $Attempt) {
            $Attempt.phase = 'read_owned_radio'
            $Attempt.before_click = Read-SettingsRadioState $Settings
            $choice = Read-SettingsRadio $Settings Right
            $left = Read-SettingsRadio $Settings Left
            if (!$choice -or !$left -or !$Attempt.before_click.owned_focus -or
                (Find-SettingsWindow) -ne $Settings -or
                $Attempt.before_click.left -ne $true -or $Attempt.before_click.right -ne $false -or
                $Attempt.before_click.saved_side -cne 'left' -or $Attempt.before_click.workspace_sha256 -cne $ExpectedDigest -or
                ($choice.GetRuntimeId() -join ',') -cne $proof.initial_radios.right_runtime_id -or
                ($left.GetRuntimeId() -join ',') -cne $proof.initial_radios.left_runtime_id) {
                throw 'The exact visible Right radio requires owned Settings focus and unchanged Left selection and Workspace.'
            }
            $bounds = $choice.Current.BoundingRectangle
            if ($bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8) {
                throw 'The exact Right radio has no usable physical bounds.'
            }
            $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
            $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
            $point = [Windows.Point]::new($x, $y)
            $target = [AvenPinnedInput]::SettingsHit($owner, $Settings, $browserPid, $x, $y)
            $Attempt.hit = [ordered]@{ x = $x; y = $y; right_bounds = $bounds
                target = (Read-ActivationWindow ([AvenPinnedInput]::PhysicalHitWindow($x, $y)))
                settings_hwnd = $Settings.ToInt64(); right_runtime_id = $proof.initial_radios.right_runtime_id }
            if ($target -eq [IntPtr]::Zero -or $left.Current.BoundingRectangle.Contains($point)) {
                throw 'The Right radio point does not belong exclusively to the exact foreground Settings window.'
            }
            $current = Read-SettingsRadio $Settings Right
            if (!$current -or ($current.GetRuntimeId() -join ',') -cne $proof.initial_radios.right_runtime_id -or
                !$current.Current.BoundingRectangle.Equals($bounds)) {
                throw 'The exact Right radio changed before physical input.'
            }
            $Attempt.phase = 'guarded_physical_click'
            [AvenPinnedInput]::ClickSettings($owner, $Settings, $browserPid, $target, $x, $y)
            $Attempt.mouse_sent = $true
            $Attempt.phase = 'observe_click'
            try { $Attempt.after_click = Read-SettingsRadioState $Settings }
            catch { $Attempt.after_click_error = $_.Exception.Message }
        }

        function Assert-SettingsPage([string]$Side) {
            $page = Read-SidebarPage $owner $field
            $state = Fixture-State
            $saved = Saved-Workspace
            $personal = $saved.spaces | Where-Object { $_.id -ceq $script:seed.spaces.personal.id }
            $navigation = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
            if ($page.viewport_hwnd -ne $original.viewport_hwnd -or $page.runtime_id -cne $original.runtime_id -or
                $page.value -cne $original.value -or ($state.loads.personal -join ',') -cne $document -or
                ($navigation -join '|') -cne '/personal' -or $state.events -ccontains "/event/retired/personal/$document/" -or
                $saved.sidebarVisible -ne $true -or $saved.sidebarPosition -cne $Side -or
                $saved.selectedSpaceID -cne $personal.id -or $personal.selectedTabID -cne $script:seed.spaces.personal.selectedTabID -or
                $personal.profileID -cne $script:seed.spaces.personal.profileID) {
                throw 'Settings changed the original live document, draft, viewport, selected profile or sidebar visibility.'
            }
            $page
        }

        if (![AvenPinnedInput]::IsDefaultInputDesktop() -or
            [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or [AvenPinnedInput]::GetForegroundWindow() -ne $owner) {
            throw 'Settings verification requires the exact foreground primary on the default desktop.'
        }
        Marker personal empty
        Invoke-Item 'Save Personal marker' ([Windows.Automation.ControlType]::Button)
        Marker personal Personal
        Edit $field 'settings draft'
        $original = Read-SidebarPage $owner $field
        $document = (Fixture-State).loads.personal -join ','
        if ($document -cnotmatch '^[a-f0-9]{32}$') { throw 'Expected exactly one original Personal document.' }
        $proof.document = $document
        $proof.page_before = Assert-SettingsPage left
        $proof.requests_before = @((Fixture-State).requests)
        $proof.viewport_left = [AvenPinnedInput]::ViewportBounds($owner, $browserPid, [IntPtr]$original.viewport_hwnd)
        $picker = Wait-For 'the visible docked Personal sidebar' { Sidebar-Button $pickerName }
        $initialSidebar = $picker.Current.BoundingRectangle
        if ($initialSidebar.IsEmpty -or $initialSidebar.Right -gt ($proof.viewport_left.Left + 2)) {
            throw 'The initial visible sidebar did not sit to the left of its original native viewport.'
        }
        $proof.sidebar_left = $initialSidebar

        $proof.phase = 'physical_aven_menu'
        $logo = Wait-For 'the exact visible Aven Menu button' {
            $item = Sidebar-Button 'Aven Menu'
            if ($item -and $item.Current.IsEnabled) { $item }
        }
        $logoId = $logo.GetRuntimeId() -join ','
        $logoBounds = $logo.Current.BoundingRectangle
        if (!$logoId -or $logoBounds.IsEmpty -or $logoBounds.Width -lt 8 -or $logoBounds.Height -lt 8) {
            throw 'The current Aven Menu button has no usable physical bounds.'
        }
        $logoX = [int][Math]::Floor($logoBounds.Left + $logoBounds.Width / 2)
        $logoY = [int][Math]::Floor($logoBounds.Top + $logoBounds.Height / 2)
        $site = [AvenPinnedInput]::IslandHit($owner, $browserPid, $logoX, $logoY)
        $proof.menu_click = [ordered]@{ runtime_id = $logoId; bounds = $logoBounds; x = $logoX; y = $logoY
            site = (Read-ActivationWindow $site); foreground = (Read-ActivationWindow ([AvenPinnedInput]::GetForegroundWindow()))
            mouse_sent = $false }
        if (![AvenPinnedInput]::IsDefaultInputDesktop() -or
            [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $owner -or $site -eq [IntPtr]::Zero -or
            [AvenPinnedInput]::GetParent($site) -ne $owner) {
            throw 'The Aven Menu point is outside the exact foreground primary SiteBridge.'
        }
        [AvenPinnedInput]::MoveOwnedPointer($owner, $browserPid, $logoX, $logoY, $false)
        $currentLogo = Sidebar-Button 'Aven Menu'
        if (!$currentLogo -or !$currentLogo.Current.IsEnabled -or
            ($currentLogo.GetRuntimeId() -join ',') -cne $logoId -or
            !$currentLogo.Current.BoundingRectangle.Equals($logoBounds) -or
            ![AvenPinnedInput]::IsDefaultInputDesktop() -or
            [AvenPinnedInput]::IslandHit($owner, $browserPid, $logoX, $logoY) -ne $site) {
            throw 'The Aven Menu button lost the verified click point after pointer motion.'
        }
        [AvenPinnedInput]::ClickIsland($owner, $browserPid, $site, $logoX, $logoY)
        $proof.menu_click.mouse_sent = $true
        $proof.phase = 'owned_settings_menu'
        $menu = Wait-For 'the owned Aven Menu Settings item' {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            if ([AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                [AvenPinnedInput]::GetAncestor($foreground, 3) -ne $owner) { return }
            foreach ($tree in @($script:window, [Windows.Automation.AutomationElement]::FromHandle($foreground))) {
                $item = Find-Named -Root $tree -Name $settingsLabel -Type ([Windows.Automation.ControlType]::MenuItem)
                if ($item -and $item.Current.ProcessId -eq $browserPid -and $item.Current.IsEnabled -and
                    !$item.Current.IsOffscreen) { return $item }
            }
        }
        $menuId = $menu.GetRuntimeId() -join ','
        $proof.menu_click.menu_item_runtime_id = $menuId
        $proof.menu_click.menu_foreground = Read-ActivationWindow ([AvenPinnedInput]::GetForegroundWindow())
        $menu.SetFocus()
        $menuFocus = Wait-For 'exact owned native Settings menu item focus' {
            $native = Read-OwnedKeyboardFocus $owner
            if ($native -and $native.element.Current.ProcessId -eq $browserPid -and
                ($native.element.GetRuntimeId() -join ',') -ceq $menuId) { $native }
        }
        [AvenPinnedInput]::PressEnter([IntPtr]$menuFocus.foreground, $browserPid, [IntPtr]$menuFocus.focus)
        $settings = Wait-For 'foreground Aven Settings from the actual Aven Menu' { Find-SettingsWindow }
        $proof.menu_opened_hwnd = $settings.ToInt64()
        $proof.phase = 'owned_settings_open'
        $proof.initial_radios = Wait-SettingsSelection $settings Left
        $proof.initial_general_focus = Wait-For 'the initial General row has exact owned Settings focus' {
            $initialFocus = Read-SettingsFocus $settings
            if ($initialFocus -and $initialFocus.name -ceq 'General' -and
                $initialFocus.type -ceq 'ControlType.ListItem') { $initialFocus }
        }
        $settingsTree = [Windows.Automation.AutomationElement]::FromHandle($settings)
        $descendants = [Windows.Automation.TreeScope]::Descendants
        $nameProperty = [Windows.Automation.AutomationElement]::NameProperty
        if (!(Find-Named -Root $settingsTree -Name 'General' -Type ([Windows.Automation.ControlType]::ListItem)) -or
            !$settingsTree.FindFirst($descendants, (Property $nameProperty 'Sidebar position'))) {
            throw 'The owned Settings window did not expose General and its accessible Sidebar position group.'
        }
        foreach ($unsupported in @('Links', 'Shift-click opens Quick View', ('Website Profiles' + [char]0x2026))) {
            if ($settingsTree.FindFirst($descendants, (Property $nameProperty $unsupported))) {
                throw "Pinned General Settings exposed the unsupported control $unsupported."
            }
        }

        if ((Find-SettingsWindow) -ne $settings -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
            ![AvenPinnedInput]::SetForegroundWindow($owner)) {
            throw 'Could not return from the exact owned Settings window to its primary for Ctrl+comma.'
        }
        Wait-For 'foreground primary with the first Settings HWND still open' {
            [AvenPinnedInput]::GetForegroundWindow() -eq $owner -and
            [AvenPinnedInput]::ModalOwner($settings) -eq $owner -and [AvenPinnedInput]::IsWindowVisible($settings)
        } | Out-Null
        $liveField = UIA-Item $field $editType
        if (($liveField.GetRuntimeId() -join ',') -cne $original.runtime_id) { throw 'Ctrl+comma requires the original live field.' }
        $liveField.SetFocus()
        $proof.shortcut_source = Wait-SidebarPageFocus $owner $field
        if ($proof.shortcut_source.native_child_hwnd -ne $original.viewport_hwnd -or
            $proof.shortcut_source.runtime_id -cne $original.runtime_id -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'Ctrl+comma requires the original focused viewport and Edit on the default desktop.'
        }
        [AvenPinnedInput]::PressControlComma($owner, $browserPid, [IntPtr]$proof.shortcut_source.focus_hwnd)
        $reused = Wait-For 'foreground Aven Settings reactivated from the live page Ctrl+comma' { Find-SettingsWindow }
        $proof.shortcut_opened_hwnd = $reused.ToInt64()
        if ($reused -ne $settings) { throw 'Aven Menu and Ctrl+comma opened different Settings windows.' }

        $focus = Wait-For 'owned Settings native and automation focus' { Read-SettingsFocus $settings }
        $visited = [Collections.Generic.HashSet[string]]::new()
        do {
            $previous = $focus
            if (!$previous.runtime_id -or $visited.Count -ge 8 -or !$visited.Add($previous.runtime_id) -or
                ![AvenPinnedInput]::IsDefaultInputDesktop()) {
                throw 'Native Tab did not reach the selected Settings radio in a short owned traversal.'
            }
            [AvenPinnedInput]::PressTab([IntPtr]$previous.foreground_hwnd, $browserPid, [IntPtr]$previous.focus_hwnd, $false)
            $focus = Wait-For 'native Tab advancing within the exact Settings window' {
                $current = Read-SettingsFocus $settings
                if ($current -and $current.runtime_id -cne $previous.runtime_id) { $current }
            }
            $proof.settings_tab.Add($focus)
        } until ($focus.runtime_id -ceq $proof.initial_radios.left_runtime_id -and $focus.type -ceq 'ControlType.RadioButton')

        $digest = Saved-Workspace -Digest
        $proof.radio_attempts = [ordered]@{ denied = [ordered]@{ mouse_sent = $false }
            retry = [ordered]@{ mouse_sent = $false } }
        $deny = [IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            Select-SettingsRight -Settings $settings -ExpectedDigest $digest -Attempt $proof.radio_attempts.denied
            $proof.denied_focus = Wait-For 'owned native Settings focus and the accessible save refusal' {
                $active = Read-SettingsNativeFocus $settings
                $errorText = Find-Named -Root $settingsTree -Name $errorLabel -Type ([Windows.Automation.ControlType]::Text)
                if ($active -and $errorText -and !$errorText.Current.IsOffscreen -and
                    $errorText.Current.ProcessId -eq $browserPid) { $active }
            }
            $proof.denied_radios = Wait-SettingsSelection $settings Left
            $proof.denied_digest = Saved-Workspace -Digest
            $proof.denied_sidebar = (Sidebar-Button $pickerName).Current.BoundingRectangle
            if ($proof.denied_digest -cne $digest -or (Saved-Workspace).sidebarPosition -cne 'left' -or
                !$proof.denied_sidebar.Equals($initialSidebar)) {
                throw 'The refused atomic write changed saved bytes or moved the live sidebar.'
            }

            $attempt = $proof.radio_attempts.denied
            $attempt.phase = 'tab_after_denied_rollback'
            $previous = Read-SettingsFocus $settings
            $native = Read-SettingsNativeFocus $settings
            if (!$native -or $native.focus_hwnd -ne $proof.denied_focus.focus_hwnd) {
                throw 'The exact native Settings InputSite lost focus before Tab.'
            }
            $proof.denied_tab_source = $native
            [AvenPinnedInput]::PressTab([IntPtr]$native.foreground_hwnd, $browserPid, [IntPtr]$native.focus_hwnd, $false)
            $attempt.tab_sent = $true
            $proof.denied_tab_focus = Wait-For 'an owned logical Settings control focused after the native Tab' {
                $active = Read-SettingsFocus $settings
                if ($active -and (!$previous -or $active.runtime_id -cne $previous.runtime_id) -and
                    ($active.type -in @('ControlType.Button', 'ControlType.ListItem', 'ControlType.RadioButton') -or
                     ($active.name -ceq 'Show full URL in the address bar' -and $active.type -ceq 'ControlType.CheckBox'))) { $active }
            }
            if ((Saved-Workspace -Digest) -cne $digest) { throw 'Tab after refused rollback changed the Workspace.' }
        } catch {
            try { $proof.radio_attempts.denied.on_failure = Read-SettingsRadioState $settings }
            catch { $proof.radio_attempts.denied.observation_error = $_.Exception.Message }
            try { $proof.radio_attempts.denied.failure_ax = Read-SettingsAXFailure $settings }
            catch { $proof.radio_attempts.denied.ax_error = $_.Exception.Message }
            throw
        } finally { $deny.Dispose() }

        try {
            Select-SettingsRight -Settings $settings -ExpectedDigest $digest -Attempt $proof.radio_attempts.retry
            $proof.saved_radios = Wait-SettingsSelection $settings Right
            $closeFocus = Wait-For 'owned native Settings focus with Swift Right saved and the refusal cleared' {
                $active = Read-SettingsNativeFocus $settings
                $errorText = Find-Named -Root $settingsTree -Name $errorLabel -Type ([Windows.Automation.ControlType]::Text)
                if ($active -and (!$errorText -or $errorText.Current.IsOffscreen) -and
                    (Saved-Workspace).sidebarPosition -ceq 'right') { $active }
            }
            $proof.accepted_focus = $closeFocus
            $proof.accepted_digest = Saved-Workspace -Digest
            if ($proof.accepted_digest -ceq $digest) { throw 'The accepted Right dock did not change the Workspace digest.' }
            $native = Read-SettingsNativeFocus $settings
            if (!$native -or $native.focus_hwnd -ne $closeFocus.focus_hwnd) {
                throw 'The exact native Settings InputSite lost focus before Escape.'
            }
            $proof.escape = [ordered]@{ before = (Read-SettingsEscapeState $settings)
                expected_field_runtime_id = $original.runtime_id; expected_viewport_hwnd = $original.viewport_hwnd }
            [AvenPinnedInput]::PressEscape([IntPtr]$native.foreground_hwnd, $browserPid, [IntPtr]$native.focus_hwnd)
            $proof.escape.key_sent = $true
            $proof.escape.primary_observed_after = Wait-For 'Escape retired only Settings and restored the primary foreground' {
                if (![AvenPinnedInput]::IsWindow($settings) -and !$script:browser.HasExited -and
                    [AvenPinnedInput]::GetForegroundWindow() -eq $owner) {
                    $observation = Read-SettingsEscapeState $settings
                    if ($observation.primary_has_foreground -and !$observation.settings_live) { $observation }
                }
            }
            $proof.restored_focus = Wait-For 'the original Personal renderer Edit after Settings Escape' {
                $focus = Read-TabFocus $owner -ObserveTransition
                if ($focus -and $focus.surface -ceq 'page' -and $focus.name -ceq $field -and
                    $focus.control_type -ceq 'ControlType.Edit' -and $focus.owner_pid -eq $browserPid -and
                    $focus.owner_hwnd -eq $owner.ToInt64() -and $focus.native_child_hwnd -eq $original.viewport_hwnd -and
                    $focus.runtime_id -ceq $original.runtime_id) { $focus }
            }
        } catch {
            try { $proof.radio_attempts.retry.on_failure = Read-SettingsRadioState $settings }
            catch { $proof.radio_attempts.retry.observation_error = $_.Exception.Message }
            try { $proof.radio_attempts.retry.failure_ax = Read-SettingsAXFailure $settings }
            catch { $proof.radio_attempts.retry.ax_error = $_.Exception.Message }
            if ($proof.escape) {
                $proof.escape.failure_reason = $_.Exception.Message
                try { $proof.escape.on_failure = Read-SettingsEscapeState $settings }
                catch { $proof.escape.observation_error = $_.Exception.Message }
            }
            throw
        }
        $proof.page_after = Assert-SettingsPage right
        $proof.requests_after = @((Fixture-State).requests)
        $proof.viewport_right = [AvenPinnedInput]::ViewportBounds($owner, $browserPid, [IntPtr]$original.viewport_hwnd)
        $proof.sidebar_right = (Sidebar-Button $pickerName).Current.BoundingRectangle
        if ($proof.restored_focus.native_child_hwnd -ne $original.viewport_hwnd -or
            $proof.restored_focus.runtime_id -cne $original.runtime_id -or $proof.sidebar_right.IsEmpty -or
            $proof.sidebar_right.Left -lt ($proof.viewport_right.Right - 2) -or
            $proof.viewport_right.Left -ge ($proof.viewport_left.Left - 2) -or
            [Math]::Abs($proof.viewport_right.Width - $proof.viewport_left.Width) -gt 2 -or
            $proof.viewport_right.Top -ne $proof.viewport_left.Top -or $proof.viewport_right.Bottom -ne $proof.viewport_left.Bottom) {
            throw 'Right docking did not move the original viewport and return keyboard focus to the original edit.'
        }

        function Read-ExactSettingsClosePageFocus {
            if ($script:browser.HasExited) {
                throw "The original Chromium process exited ($($script:browser.ExitCode))."
            }
            $focus = Read-TabFocus $owner -ObserveTransition
            if ($focus -and [AvenPinnedInput]::IsDefaultInputDesktop() -and
                $focus.surface -ceq 'page' -and $focus.name -ceq $field -and
                $focus.control_type -ceq 'ControlType.Edit' -and $focus.owner_pid -eq $browserPid -and
                $focus.owner_hwnd -eq $owner.ToInt64() -and $focus.native_child_hwnd -eq $original.viewport_hwnd -and
                $focus.runtime_id -ceq $original.runtime_id -and
                $focus.focus_hwnd -eq $proof.shortcut_source.focus_hwnd) { $focus }
        }

        $proof.additional_closes = [ordered]@{}
        foreach ($closeKind in 'ctrl_w', 'native_caption') {
            $closeAttempt = [ordered]@{ phase = 'renderer_reopen'; input_sent = $false }
            $proof.additional_closes[$closeKind] = $closeAttempt
            $closingSettings = [IntPtr]::Zero
            try {
                $closeAttempt.source = Wait-For 'the original focused renderer before Settings reopen' {
                    Read-ExactSettingsClosePageFocus
                }
                [AvenPinnedInput]::PressControlComma($owner, $browserPid, [IntPtr]$closeAttempt.source.focus_hwnd)
                $closingSettings = Wait-For 'reopened foreground Aven Settings' { Find-SettingsWindow }
                $closeAttempt.settings_hwnd = $closingSettings.ToInt64()
                $closeAttempt.phase = 'guarded_input'
                $closeAttempt.owned_focus = Wait-For 'the exact reopened Settings native InputSite' {
                    Read-SettingsNativeFocus $closingSettings
                }
                $inputSite = [IntPtr]$closeAttempt.owned_focus.focus_hwnd
                if ($closeKind -ceq 'ctrl_w') {
                    [AvenPinnedInput]::PressControlW($closingSettings, $browserPid, $inputSite)
                } else {
                    $point = [AvenPinnedInput]::ClickSettingsCaptionClose($owner, $closingSettings, $browserPid, $inputSite)
                    $closeAttempt.caption_hit = [ordered]@{ x = $point.X; y = $point.Y; native_hit = 'HTCLOSE' }
                }
                $closeAttempt.input_sent = $true
                $closeAttempt.phase = 'retirement_and_focus'
                $closeAttempt.restored_focus = Wait-For "the original focused renderer after Settings $closeKind" {
                    if ($script:browser.HasExited -or ![AvenPinnedInput]::IsWindow($owner)) {
                        throw 'The original primary or Chromium process retired with Settings.'
                    }
                    if (![AvenPinnedInput]::IsWindow($closingSettings)) { Read-ExactSettingsClosePageFocus }
                }
                $closeAttempt.settings_retired = ![AvenPinnedInput]::IsWindow($closingSettings)
                $closeAttempt.page = Assert-SettingsPage right
                $closeAttempt.workspace_sha256 = Saved-Workspace -Digest
                if (!$closeAttempt.settings_retired -or $closeAttempt.workspace_sha256 -cne $proof.accepted_digest -or
                    !$proof.sidebar_right.Equals((Sidebar-Button $pickerName).Current.BoundingRectangle)) {
                    throw 'Settings close changed the accepted Workspace or sidebar layout.'
                }
                $closeAttempt.phase = 'verified'
            } catch {
                $closeAttempt.error = $_.Exception.Message
                $closeAttempt.chromium_exited = $script:browser.HasExited
                if ($closeAttempt.chromium_exited) { $closeAttempt.chromium_exit_code = $script:browser.ExitCode }
                try { $closeAttempt.on_failure = Read-SettingsEscapeState $closingSettings }
                catch { $closeAttempt.observation_error = $_.Exception.Message }
                throw
            }
        }

        Edit $field ''
        Close-PlacementRestart
        Start-Browser
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $browserPid = $script:browser.Id
        Marker personal Personal
        $state = Fixture-State
        $fresh = Read-SidebarPage $owner $field
        $bounds = [AvenPinnedInput]::ViewportBounds($owner, $browserPid, [IntPtr]$fresh.viewport_hwnd)
        $restoredSidebar = (Sidebar-Button $pickerName).Current.BoundingRectangle
        $saved = Saved-Workspace
        $personal = $saved.spaces | Where-Object { $_.id -ceq $script:seed.spaces.personal.id }
        $proof.relaunch = [ordered]@{ document = $state.loads.personal[-1]; page = $fresh; viewport = $bounds
            sidebar = $restoredSidebar; position = $saved.sidebarPosition; requests = @($state.requests)
            space_id = $saved.selectedSpaceID; tab_id = $personal.selectedTabID; profile_id = $personal.profileID }
        if (@($state.loads.personal).Count -ne 2 -or $state.loads.personal[0] -cne $document -or
            $proof.relaunch.document -ceq $document -or
            (($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join '|') -cne '/personal|/personal' -or
            $fresh.value -cne '' -or $saved.sidebarPosition -cne 'right' -or $saved.sidebarVisible -ne $true -or
            $restoredSidebar.IsEmpty -or $restoredSidebar.Left -lt ($bounds.Right - 2) -or
            $saved.selectedSpaceID -cne $personal.id -or $personal.selectedTabID -cne $script:seed.spaces.personal.selectedTabID -or
            $personal.profileID -cne $script:seed.spaces.personal.profileID) {
            throw 'The normal relaunch did not restore the saved right dock and original Personal tab/profile.'
        }
        $report.processes = @(Process-Roles)
        Close-PlacementRestart
        $proof.status = 'verified'
        $report.checks.Add('The owned Settings window reused the Aven Menu and Ctrl+comma entry, kept the original draft and viewport through dock moves, rejected a locked save, restored focus after Escape, and persisted Right through relaunch.')
    }

    function Verify-PinnedSpaceEditor {
        $work = $script:seed.spaces.work
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $name = $work.name
        $field = "$name field"
        $button = [Windows.Automation.ControlType]::Button
        $group = [Windows.Automation.ControlType]::Group
        $checkBox = [Windows.Automation.ControlType]::CheckBox
        $slider = [Windows.Automation.ControlType]::Slider
        $toggle = [Windows.Automation.TogglePattern]::Pattern
        $range = [Windows.Automation.RangeValuePattern]::Pattern

        function Editor-Control([string]$Label, $Type, [switch]$AllowOffscreen) {
            $pidOfBrowser = $script:browser.Id
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            if ([AvenPinnedInput]::Owner($foreground) -ne $pidOfBrowser -or
                [AvenPinnedInput]::GetAncestor($foreground, 3) -ne $owner) { return }
            $roots = @($script:window)
            if ($foreground -ne $owner) { $roots = @([Windows.Automation.AutomationElement]::FromHandle($foreground)) + $roots }
            foreach ($root in $roots) {
                $item = Find-Named -Root $root -Name $Label -Type $Type
                if ($item -and $item.Current.ProcessId -eq $pidOfBrowser -and
                    ($AllowOffscreen -or !$item.Current.IsOffscreen)) { return $item }
            }
        }

        function Press-EditorControl([string]$Label, $Type, [switch]$UseEnter) {
            $item = Wait-For $Label { Editor-Control $Label $Type -AllowOffscreen }
            $identity = $item.GetRuntimeId() -join ','
            $item.SetFocus()
            $focus = Wait-For "owned $Label keyboard focus" {
                $current = Read-OwnedKeyboardFocus $owner
                if ($current -and $current.element.Current.ProcessId -eq $script:browser.Id -and
                    ($current.element.GetRuntimeId() -join ',') -ceq $identity) { $current }
            }
            if ($UseEnter) {
                [AvenPinnedInput]::PressEnter([IntPtr]$focus.foreground, $script:browser.Id, [IntPtr]$focus.focus)
            } else {
                [AvenPinnedInput]::PressSpace([IntPtr]$focus.foreground, $script:browser.Id, [IntPtr]$focus.focus)
            }
        }

        function Open-PinnedSpaceEditor {
            $heading = Press-SidebarButton $owner $name -OpenMenu
            Press-EditorControl ('Rename Space' + [char]0x2026) ([Windows.Automation.ControlType]::MenuItem) -UseEnter
            Wait-For 'the owned Name field with the saved Space name selected' {
                $focus = Read-OwnedKeyboardFocus $owner
                if (!$focus -or $focus.element.Current.ProcessId -ne $script:browser.Id -or
                    $focus.element.Current.Name -cne 'Name' -or
                    $focus.element.Current.ControlType -ne [Windows.Automation.ControlType]::Edit -or
                    (Field-Value $focus.element) -cne $name) { return }
                $text = $null
                $supported = $focus.element.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern, [ref]$text)
                $selected = $null
                if ($supported) {
                    $selections = @($text.GetSelection())
                    if ($selections.Count -ne 1) { return }
                    $selected = $selections[0].GetText(-1)
                    if ($selected -cne $name) { return }
                }
                [ordered]@{ heading = $heading; foreground_hwnd = $focus.foreground; name_hwnd = $focus.focus
                    name_runtime_id = $focus.element.GetRuntimeId() -join ','; name = $name
                    text_pattern = $supported; selected_text = $selected }
            }
        }

        function Editor-SavedStyle([string]$Appearance, [bool]$ExplicitOpacity) {
            $saved = Saved-Workspace
            $space = $saved.spaces | Where-Object { $_.id -ceq $work.id }
            $gradient = $space.theme.gradient
            $seed = $work.theme
            $opacity = $space.theme.PSObject.Properties['opacity']
            if ($saved.selectedSpaceID -ceq $work.id -and $space.selectedTabID -ceq $work.selectedTabID -and
                $space.profileID -ceq $work.profileID -and $space.name -ceq $name -and $space.symbol -ceq $work.symbol -and
                $space.tabs.Count -eq 1 -and $space.tabs[0].id -ceq $work.tabs[0].id -and $space.tabs[0].url -ceq $work.tabs[0].url -and
                !$space.themeColor -and $space.theme.appearance -ceq $Appearance -and $space.theme.grain -eq $seed.grain -and
                $gradient.hasThirdColor -is [bool] -and $gradient.hasThirdColor -and $gradient.hue -eq $seed.gradient.hue -and
                $gradient.spread -eq $seed.gradient.spread -and $gradient.primarySaturation -eq $seed.gradient.primarySaturation -and
                $saved.backgroundOpacity -eq 0.42 -and
                (($ExplicitOpacity -and $opacity -and $opacity.Value -eq $seed.opacity) -or (!$ExplicitOpacity -and !$opacity))) {
                [ordered]@{ space_id = $space.id; tab_id = $space.selectedTabID; profile_id = $space.profileID
                    name = $space.name; symbol = $space.symbol; theme = $space.theme; background_opacity = $saved.backgroundOpacity }
            }
        }

        function Editor-Opacity([bool]$Explicit, [double]$Value = -1) {
            $custom = Editor-Control 'Custom opacity' $checkBox -AllowOffscreen
            $opacity = Editor-Control 'Background opacity' $slider -AllowOffscreen
            $expected = if ($Explicit) { [Windows.Automation.ToggleState]::On } else { [Windows.Automation.ToggleState]::Off }
            if ($custom -and $custom.Current.IsEnabled -and $opacity -and $opacity.Current.IsEnabled -and
                $custom.GetCurrentPattern($toggle).Current.ToggleState -eq $expected) {
                $percent = $opacity.GetCurrentPattern($range).Current.Value
                if ($Value -lt 0 -or [Math]::Abs($percent - $Value) -lt 0.01) {
                    [ordered]@{ custom = $Explicit; percent = $percent }
                }
            }
        }

        function Wait-EditorHeading($Heading) {
            Wait-For 'closed editor and focus restored to the same Space heading' {
                $foreground = [AvenPinnedInput]::GetForegroundWindow()
                if ($foreground -eq [IntPtr]::Zero) { return }
                if ([AvenPinnedInput]::Owner($foreground) -ne $script:browser.Id -or
                    [AvenPinnedInput]::GetAncestor($foreground, 3) -ne $owner) {
                    throw 'A foreign window took foreground during Space editor dismissal.'
                }
                if ($foreground -ne $owner -or ![AvenPinnedInput]::IsWindowEnabled($owner) -or
                    (Editor-Control 'Edit Space' $group)) { return }
                $focus = Read-TabFocus $owner
                if ($focus.surface -ceq 'chrome' -and
                    $focus.runtime_id -ceq $Heading.runtime_id -and $focus.native_child_hwnd -eq $Heading.native_child_hwnd) { $focus }
            }
        }

        function Close-EditorBrowser {
            $processes = @(Process-Roles)
            Request-Close
            if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) { throw 'The Space editor fixture browser did not quit cleanly.' }
            Wait-For 'the Space editor fixture browser and Chromium children to retire' {
                foreach ($proc in $processes) {
                    $remaining = Get-CimInstance Win32_Process -Filter "ProcessId = $($proc.pid)"
                    if ($remaining -and $remaining.CreationDate -eq $proc.created) { return }
                }
                $true
            } | Out-Null
            [ordered]@{ exit = $script:browser.ExitCode; processes = $processes }
        }

        Show-Space -Key work -Ordinal 2 -CurrentField 'Personal Draft field'
        Marker work empty
        Edit $field 'retained during Space editor autosave'
        $page = Read-SidebarPage $owner $field
        $state = Fixture-State
        $token = $state.loads.work[-1]
        $requests = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
        if (!$token -or @($state.loads.work).Count -ne 1) { throw 'The Space editor requires one original Work document.' }
        $witness = [ordered]@{ document = $token; page = $page; requests = $requests }
        $report.pinned_space_editor = $witness
        $witness.initial_style = Wait-For 'saved Dark Space style' { Editor-SavedStyle 'dark' $true }
        $witness.initial_open = Open-PinnedSpaceEditor
        Press-EditorControl 'Theme' $button
        $witness.explicit_opacity = Wait-For 'explicit 63% opacity' { Editor-Opacity $true 63 }
        $before = Saved-Workspace -Digest
        Press-EditorControl 'Light' $button
        $witness.light_style = Wait-For 'Swift autosave of Light with editor still open' {
            if ((Editor-Control 'Light' $button).Current.ItemStatus -ceq 'Selected') { Editor-SavedStyle 'light' $true }
        }
        $witness.light_workspace_sha256 = Saved-Workspace -Digest
        if ($witness.light_workspace_sha256 -ceq $before) { throw 'The Light style did not change the Workspace digest.' }

        # Deliberately block atomic replacement on this fixture-owned Workspace only.
        $denyReplace = [IO.File]::Open($workspace, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            Press-EditorControl 'Custom opacity' $checkBox
            $witness.rejected_draft = Wait-For 'owned editor save failure and retained opacity draft' {
                if ((Editor-Control 'The Space could not be saved.' ([Windows.Automation.ControlType]::Text)) -and
                    (Editor-Control 'Retry Save' $button)) { Editor-Opacity $false }
            }
            $state = Fixture-State
            $witness.rejected_workspace_sha256 = Saved-Workspace -Digest
            if ($witness.rejected_workspace_sha256 -cne $witness.light_workspace_sha256 -or !(Editor-SavedStyle 'light' $true) -or
                [AvenPinnedInput]::Owner([IntPtr]$page.viewport_hwnd) -ne $script:browser.Id -or
                [AvenPinnedInput]::GetAncestor([IntPtr]$page.viewport_hwnd, 3) -ne $owner -or
                ($state.loads.work -join ',') -cne $token -or $state.events -ccontains "/event/retired/work/$token/" -or
                (($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join ',') -cne ($requests -join ',')) {
                throw 'The rejected save changed the original Workspace, Work document or navigation requests.'
            }
        } finally { $denyReplace.Dispose() }

        Press-EditorControl 'Retry Save' $button
        $witness.recovered_focus = Wait-EditorHeading $witness.initial_open.heading
        $witness.recovered_style = Wait-For 'Swift save of inherited opacity' { Editor-SavedStyle 'light' $false }
        $witness.recovered_workspace_sha256 = Saved-Workspace -Digest
        if ($witness.recovered_workspace_sha256 -ceq $witness.rejected_workspace_sha256) { throw 'Retry did not commit the opacity draft.' }
        $witness.recovered_page = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
        Edit $field ''
        $witness.first_exit = Close-EditorBrowser

        Start-Browser
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $restored = Wait-For 'one fresh Work document after clean restart' {
            $after = Fixture-State
            if (@($after.loads.work).Count -eq 2 -and $after.loads.work[0] -ceq $token -and $after.loads.work[1] -cne $token -and
                (($after.requests | Where-Object { $_ -cne '/favicon.ico' }) -join ',') -ceq (($requests + '/work') -join ',')) { $after }
        }
        $witness.restored_document = $restored.loads.work[-1]
        $witness.restored_style = Wait-For 'persisted Light Space with inherited opacity' { Editor-SavedStyle 'light' $false }
        $witness.restored_open = Open-PinnedSpaceEditor
        Press-EditorControl 'Theme' $button
        $witness.inherited_opacity = Wait-For 'restored Light and 42% inherited opacity' {
            if ((Editor-Control 'Light' $button).Current.ItemStatus -ceq 'Selected') { Editor-Opacity $false 42 }
        }
        $focus = Read-OwnedKeyboardFocus $owner
        if (!$focus -or $focus.element.Current.ProcessId -ne $script:browser.Id -or $focus.element.Current.Name -cne 'Theme') {
            throw 'The owned Theme field lost focus before Escape.'
        }
        [AvenPinnedInput]::PressEscape([IntPtr]$focus.foreground, $script:browser.Id, [IntPtr]$focus.focus)
        $witness.restored_focus = Wait-EditorHeading $witness.restored_open.heading
        $witness.second_exit = Close-EditorBrowser
        $report.checks.Add('Native Space Editor autosave and retry persisted Light, retained grain and gradient, and restored inherited opacity after a clean restart.')
    }

    function Read-PinnedReturnTab {
        $expected = $script:seed.spaces.work
        $saved = Saved-Workspace
        $space = $saved.spaces | Where-Object { $_.id -ceq $expected.id }
        $tab = $space.tabs | Where-Object { $_.id -ceq $expected.tabs[0].id }
        $profileIdentifier = if ($tab.profileID) { $tab.profileID } else { $space.profileID }
        if ($saved.selectedSpaceID -cne $expected.id -or $space.selectedTabID -cne $expected.tabs[0].id -or
            @($space.tabs).Count -ne 1 -or !$tab.pinned -or $tab.essential -or $tab.folderID -or
            $profileIdentifier -cne $expected.profileID -or $tab.pinnedURL -cne $expected.tabs[0].pinnedURL) {
            throw 'Pinned Return changed the selected pin identity, placement, saved destination, or Work profile.'
        }
        $tab
    }

    function Verify-PinnedReturn {
        $awayField = 'Work Draft field'
        $homeField = 'Pinned Return Home field'
        $arrow = 'Back to pinned URL'
        $seedWork = $script:seed.spaces.work
        $away = $seedWork.tabs[0].url
        $pinDestination = $seedWork.tabs[0].pinnedURL
        $homePath = ([Uri]$pinDestination).AbsolutePath
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        Show-Space -Key work -Ordinal 2 -CurrentField 'Personal Draft field'
        Marker work empty
        Verify-WorkPointer
        Edit $awayField 'retained pin draft'
        $page = Read-SidebarPage $owner $awayField
        $token = $report.work_pointer.document
        $eventPath = "/event/check/work/$token/"
        $sessionPrefix = "/event/return-session/work/$token/"
        $initial = Wait-For 'the original Work session marker' {
            $state = Fixture-State
            if ($state.events | Where-Object { $_.StartsWith($sessionPrefix, [StringComparison]::Ordinal) }) { $state }
        }
        $sessionEvent = @($initial.events | Where-Object { $_.StartsWith($sessionPrefix, [StringComparison]::Ordinal) })
        if ($sessionEvent.Count -ne 1 -or (Read-PinnedReturnTab).url -cne $away -or $initial.return_released -ne $false -or
            $initial.requests -ccontains $homePath) {
            throw 'Pinned Return requires the settled original Work document and an unreleased destination.'
        }
        $session = $sessionEvent[0].Substring($sessionPrefix.Length)
        if ($session -cnotmatch '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$') { throw 'Invalid Work tab session marker.' }
        $requests = @($initial.requests | Where-Object { $_ -cne '/favicon.ico' })
        $digest = Saved-Workspace -Digest
        $lastWrite = [IO.File]::GetLastWriteTimeUtc($workspace)
        $report.pinned_return = [ordered]@{
            tab_id = $seedWork.tabs[0].id; profile_id = $seedWork.profileID; document = $token; session = $session
            away_url = $away; pinned_url = $pinDestination; viewport_hwnd = $page.viewport_hwnd
            initial_workspace_sha256 = $digest; initial_workspace_write_utc = $lastWrite.ToString('o'); initial_requests = $requests
            snapshots = [ordered]@{}; activations = [Collections.Generic.List[object]]::new()
        }
        $assertSource = {
            param([string]$Phase, [string[]]$ExpectedRequests, [int]$CheckCount, $Modal)
            $state = Fixture-State
            $navigation = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
            $snapshot = [ordered]@{
                utc = [DateTime]::UtcNow.ToString('o'); sha256 = (Saved-Workspace -Digest)
                write_utc = [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o')
                url = (Read-PinnedReturnTab).url; requests = $navigation; released = $state.return_released
                checks = @($state.events | Where-Object { $_ -ceq $eventPath }).Count
                document_retired = $state.events -ccontains "/event/retired/work/$token/"
            }
            if ($Modal) {
                $snapshot.dialog_hwnd = $Modal.hwnd.ToInt64()
                $snapshot.page_label = $Modal.page_label
            }
            $report.pinned_return.snapshots[$Phase] = $snapshot
            if ($snapshot.sha256 -cne $digest -or $snapshot.write_utc -cne $lastWrite.ToString('o') -or
                $snapshot.url -cne $away -or $snapshot.released -ne $false -or
                $snapshot.checks -ne $CheckCount -or $snapshot.document_retired -or ($state.loads.work -join ',') -cne $token -or
                ($navigation -join ',') -cne ($ExpectedRequests -join ',')) {
                throw "Pinned Return changed the source or request order during $Phase."
            }
        }
        $waitForOwner = {
            Wait-For 'foreground owner after the unload decision' {
                [AvenPinnedInput]::GetForegroundWindow() -eq $owner -and [AvenPinnedInput]::IsWindowEnabled($owner)
            } | Out-Null
        }
        & $assertSource 'ready' $requests 0
        $report.pinned_return.activations.Add((Press-SidebarButton $owner $arrow -UseSpace))
        Unload-Prompt -Page work -Action Cancel -BeforeDecision {
            param($modal)
            Wait-For 'the original Work document unload check' { (Fixture-State).events -ccontains $eventPath } | Out-Null
            & $assertSource 'cancel_prompt' $requests 1 $modal
        }
        & $waitForOwner
        $report.pinned_return.after_cancel = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
        & $assertSource 'after_cancel' $requests 1

        $heldRequests = $requests + $homePath
        try {
            $report.pinned_return.activations.Add((Press-SidebarButton $owner $arrow -UseSpace))
            Unload-Prompt -Page work -Action Leave -BeforeDecision {
                param($modal)
                Wait-For 'the repeated Work unload check' {
                    @((Fixture-State).events | Where-Object { $_ -ceq $eventPath }).Count -ge 2
                } | Out-Null
                & $assertSource 'leave_prompt' $requests 2 $modal
            }
            Wait-For 'the approved destination GET with its response held' { (Fixture-State).requests -ccontains $homePath } | Out-Null
            & $waitForOwner
            $report.pinned_return.held_page = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $heldRequests
            & $assertSource 'held_response' $heldRequests 2
        } finally {
            Invoke-WebRequest -UseBasicParsing -Method Post -Uri ($script:seed.origin + '/release-pinned-return') -TimeoutSec 2 | Out-Null
        }

        $homeEvent = "/event/return-home/$session/Work|Work"
        Wait-For 'the committed pinned address and live Work session on the destination' {
            (Read-PinnedReturnTab).url -ceq $pinDestination -and (Fixture-State).events -ccontains $homeEvent
        } | Out-Null
        $committed = Read-SidebarPage $owner $homeField
        $state = Fixture-State
        if ($committed.viewport_hwnd -ne $page.viewport_hwnd -or !$state.return_released -or
            (@($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join ',') -cne ($heldRequests -join ',') -or
            (Sidebar-Button $arrow)) {
            throw 'The committed destination changed viewport, duplicated navigation, or still offers Return.'
        }
        $report.pinned_return.committed = [ordered]@{ url = $pinDestination; workspace_sha256 = (Saved-Workspace -Digest)
            viewport = $committed; session_event = $homeEvent; requests = $state.requests }

        $previousSessions = @($state.events | Where-Object { $_ -clike "/event/return-session/work/*/$session" }).Count
        Wait-For 'enabled native Back' { (Sidebar-Button Back).Current.IsEnabled } | Out-Null
        $report.pinned_return.back_activation = Press-SidebarButton $owner 'Back'
        $restored = Wait-For 'native Back to the previous address and same Work tab session' {
            $state = Fixture-State
            $sessions = @($state.events | Where-Object { $_ -clike "/event/return-session/work/*/$session" })
            if ((Read-PinnedReturnTab).url -ceq $away -and $sessions.Count -gt $previousSessions -and
                $sessions[-1] -ceq "/event/return-session/work/$($state.loads.work[-1])/$session" -and
                (Sidebar-Button $arrow)) { $state }
        }
        $back = Read-SidebarPage $owner $awayField
        if ($back.viewport_hwnd -ne $page.viewport_hwnd -or @($restored.requests | Where-Object { $_ -ceq $homePath }).Count -ne 1) {
            throw 'Back replaced the Work viewport or repeated the destination request.'
        }
        $report.pinned_return.back = [ordered]@{ url = $away; workspace_sha256 = (Saved-Workspace -Digest)
            viewport = $back; document = $restored.loads.work[-1]; requests = $restored.requests }
        if ($back.value) {
            $field = UIA-Item $awayField ([Windows.Automation.ControlType]::Edit)
            $field.SetFocus()
            $null = Wait-SidebarPageFocus $owner $awayField
            Press '^a'
            Press '{DELETE}'
            Wait-For 'cleared Work draft before final quit' { (Field-Value $field) -ceq '' } | Out-Null
        }
        $report.processes = @(Process-Roles)
        Request-Close
        if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) { throw 'Pinned Return browser did not quit cleanly.' }
        $report.checks.Add('Pinned Return kept the original draft and Workspace on Cancel, saved only after the held response committed, and kept tab history and Work profile.')
    }

    function Verify-PinnedSidebar {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $seedWork = $script:seed.spaces.work
        $draft = $seedWork.tabs[0].id
        $root = ($seedWork.tabs | Where-Object { $_.pinnedTitle -ceq 'Sidebar Root Pin' }).id
        $token = $report.work_pointer.document
        $report.pinned_sidebar = [ordered]@{ space_id = $seedWork.id; folder_id = $seedWork.folders[0].id
            draft_id = $draft; root_id = $root; original_document = $token }
        $null = Wait-PinnedSidebarState -Selected $draft -PinsCollapsed $false -FolderCollapsed $false
        $names = @('Essential Sidebar Essential', 'Work Draft', 'Sidebar Root Pin', 'Sidebar Reading Folder',
            'Sidebar Draft Pin, selected', 'New Tab')
        $report.pinned_sidebar.expanded_order = @(foreach ($name in $names) {
            $item = Wait-For $name { Sidebar-Button $name }
            [pscustomobject]@{ name = $name; top = $item.Current.BoundingRectangle.Top; status = $item.Current.ItemStatus }
        })
        $rows = $report.pinned_sidebar.expanded_order
        if (($rows | Sort-Object top).name -join ',' -cne ($names -join ',') -or
            $rows[1].status -cne 'Expanded' -or $rows[3].status -cne 'Expanded' -or $rows[4].status -cne 'Selected') {
            throw 'The expanded sidebar did not expose the expected row order, selection and disclosure states.'
        }

        $before = Fixture-State
        $null = Press-SidebarButton $owner 'Sidebar Root Pin'
        $null = Wait-PinnedSidebarState -Selected $root -PinsCollapsed $false -FolderCollapsed $false
        $report.pinned_sidebar.root_focus = Wait-SidebarPageFocus $owner 'Sidebar Root field'
        if ((Sidebar-Button 'Sidebar Root Pin, selected').Current.ItemStatus -cne 'Selected') {
            throw 'The selected root pin was not exposed by UI Automation.'
        }
        $null = Press-SidebarButton $owner 'Sidebar Draft Pin'
        $null = Wait-PinnedSidebarState -Selected $draft -PinsCollapsed $false -FolderCollapsed $false
        $report.pinned_sidebar.work_focus = Wait-SidebarPageFocus $owner 'Work Draft field'
        $page = Read-SidebarPage $owner 'Work Draft field'
        $after = Fixture-State
        $requests = @($after.requests | Where-Object { $_ -cne '/favicon.ico' })
        $expectedRequests = @($before.requests | Where-Object { $_ -cne '/favicon.ico' }) + '/sidebar-root-pin'
        if ($page.viewport_hwnd -ne $report.work_pointer.viewport_hwnd -or $page.value -cne 'newer draft' -or
            $report.pinned_sidebar.work_focus.runtime_id -cne $page.runtime_id -or
            $report.pinned_sidebar.work_focus.native_child_hwnd -ne $page.viewport_hwnd -or
            ($after.loads.work -join ',') -cne $token -or ($requests -join ',') -cne ($expectedRequests -join ',') -or
            $after.events -ccontains "/event/retired/work/$token/" -or
            (Sidebar-Button 'Sidebar Draft Pin, selected').Current.ItemStatus -cne 'Selected') {
            throw 'Native pin selection did not return to the original selected Work draft after one root request.'
        }
        $report.pinned_sidebar.requests_before_disclosure = $requests
        $report.pinned_sidebar.work_before_disclosure = $page

        $folder = Press-SidebarButton $owner 'Sidebar Reading Folder'
        $null = Wait-PinnedSidebarState -Selected $draft -PinsCollapsed $false -FolderCollapsed $true
        $report.pinned_sidebar.folder_focus = Wait-SidebarDisclosure -Owner $owner -From $folder -Status 'Collapsed'
        if ((Sidebar-Button 'Sidebar Draft Pin, selected') -or (Sidebar-Button 'Sidebar Draft Pin') -or
            !(Sidebar-Button 'Sidebar Root Pin')) {
            throw 'Folder disclosure did not hide only its selected leaf.'
        }
        $report.pinned_sidebar.work_after_folder = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests

        $heading = Press-SidebarButton $owner 'Work Draft'
        $null = Wait-PinnedSidebarState -Selected $draft -PinsCollapsed $true -FolderCollapsed $true
        $report.pinned_sidebar.heading_focus = Wait-SidebarDisclosure -Owner $owner -From $heading -Status 'Collapsed'
        if ((Sidebar-Button 'Sidebar Root Pin') -or (Sidebar-Button 'Sidebar Reading Folder') -or
            (Sidebar-Button 'Sidebar Draft Pin, selected') -or (Sidebar-Button 'Sidebar Draft Pin') -or
            !(Sidebar-Button 'Essential Sidebar Essential') -or
            !(Sidebar-Button 'New Tab')) { throw 'Space disclosure did not hide pins while leaving Essentials and New Tab visible.' }
        $report.pinned_sidebar.work_after_heading = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $token -Requests $requests
        $report.checks.Add('Native pin selection and both disclosures preserved the Work draft, and collapse retained native focus.')
    }

    function Verify-RestoredPinnedSidebar {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $draft = $script:seed.spaces.work.selectedTabID
        $original = $report.pinned_sidebar.original_document
        $null = Wait-PinnedSidebarState -Selected $draft -PinsCollapsed $true -FolderCollapsed $true
        $state = Wait-For 'a newly rendered Work document with the saved Work marker' {
            $state = Fixture-State
            $tokens = @($state.loads.work)
            if ($tokens.Count -eq 2 -and $tokens[0] -ceq $original -and $tokens[1] -cne $original -and
                $state.events -ccontains "/event/storage/work/$($tokens[1])/Work|Work") { $state }
        }
        $page = Read-SidebarPage $owner 'Work Draft field'
        $heading = Wait-For 'restored collapsed Work heading' {
            $item = Sidebar-Button 'Work Draft'
            if ($item -and $item.Current.ItemStatus -ceq 'Collapsed') { $item }
        }
        if ((Sidebar-Button 'Sidebar Root Pin') -or (Sidebar-Button 'Sidebar Reading Folder') -or
            (Sidebar-Button 'Sidebar Draft Pin, selected') -or (Sidebar-Button 'Sidebar Draft Pin') -or
            !(Sidebar-Button 'Essential Sidebar Essential') -or
            !(Sidebar-Button 'New Tab')) { throw 'The relaunched sidebar did not restore its hidden pin rows.' }
        $report.pinned_sidebar.restored_heading = $heading.Current.ItemStatus
        $report.pinned_sidebar.restored_document = $state.loads.work[-1]
        $requests = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
        $focus = Press-SidebarButton $owner 'Work Draft'
        $null = Wait-PinnedSidebarState -Selected $draft -PinsCollapsed $false -FolderCollapsed $true
        $report.pinned_sidebar.reopened_heading_focus = Wait-SidebarDisclosure -Owner $owner -From $focus -Status 'Expanded'
        if (!(Sidebar-Button 'Sidebar Root Pin') -or !(Sidebar-Button 'New Tab') -or
            (Sidebar-Button 'Sidebar Reading Folder').Current.ItemStatus -cne 'Collapsed' -or
            (Sidebar-Button 'Sidebar Draft Pin, selected') -or (Sidebar-Button 'Sidebar Draft Pin')) {
            throw 'Reopening Work did not restore the folder still collapsed.'
        }
        $report.pinned_sidebar.restored_page = Assert-SidebarWorkPage -Owner $owner -Expected $page -Token $state.loads.work[-1] -Requests $requests
        $report.checks.Add('Relaunch restored both saved disclosure states, and reopening Work kept the folder collapsed and current page live.')
    }

    function Show-Space([string]$Key, [int]$Ordinal, [string]$CurrentField) {
        # The pinned Chromium page handles this shortcut independently of the Island.
        $page = UIA-Item $CurrentField ([Windows.Automation.ControlType]::Edit)
        $page.SetFocus()
        Wait-For "$CurrentField focus" { $page.Current.HasKeyboardFocus } | Out-Null
        Press "%$Ordinal"
        Wait-For "$Key committed Space" { (Saved-Workspace).selectedSpaceID -eq $script:seed.spaces.$Key.id } | Out-Null
        UIA-Item "$($script:seed.spaces.$Key.name) field" ([Windows.Automation.ControlType]::Edit) | Out-Null
    }

    function Marker([string]$Key, [string]$Value) {
        Wait-For "$Key cookie and localStorage marker $Value" {
            $state = Fixture-State
            $loads = @($state.loads.$Key)
            $loads.Count -and $state.events -ccontains "/event/storage/$Key/$($loads[-1])/$Value|$Value"
        } | Out-Null
    }

    function Browser-Identity {
        $id = $script:browser.Id
        $native = Get-CimInstance Win32_Process -Filter "ProcessId = $id"
        $dataFlag = '(?:^|\s)"?--user-data-dir="?' + [regex]::Escape($data) + '"?(?:\s|$)'
        if (!$native -or $native.ExecutablePath -ine $exe -or
            $native.CommandLine -notmatch '(?:^|\s)--aven-desktop(?:\s|$)' -or
            $native.CommandLine -notmatch '(?:^|\s)--aven-winui-island(?:\s|$)' -or
            $native.CommandLine -notmatch '(?:^|\s)--aven-desktop-swift(?:\s|$)' -or
            $native.CommandLine -notmatch $dataFlag -or $native.CommandLine -match '(?:^|\s)--type=') {
            throw 'The fixture PID is not the expected pinned browser.'
        }
        $modules = @($script:browser.Modules | ForEach-Object FileName)
        $report.browser_modules = @(foreach ($name in $browserModules) {
            $path = Join-Path $stage $name
            if ($modules -inotcontains $path) { throw "Could not verify the app-local mapping for $name." }
            $path
        })
        $native
    }

    function Process-Roles {
        $id = $script:browser.Id
        $native = Browser-Identity
        $all = @(Get-CimInstance Win32_Process -Filter "Name = 'chrome.exe'")
        $owned = [Collections.Generic.HashSet[int]]::new()
        $owned.Add($id) | Out-Null
        $roles = @([pscustomobject]@{ pid = $id; role = 'browser'; created = $native.CreationDate })
        do {
            $previous = $owned.Count
            foreach ($proc in $all) {
                if ($proc.ExecutablePath -ine $exe -or !$owned.Contains([int]$proc.ParentProcessId) -or
                    $proc.CreationDate -lt $native.CreationDate -or !$owned.Add([int]$proc.ProcessId)) { continue }
                $role = if ($proc.CommandLine -match '(?:^|\s)--type=([^\s"]+)') { $Matches[1] } else { 'other' }
                $roles += [pscustomobject]@{ pid = $proc.ProcessId; role = $role; created = $proc.CreationDate }
            }
        } while ($owned.Count -ne $previous)
        if ($roles.role -notcontains 'renderer') { throw 'No fixture-owned renderer process was found.' }
        $roles
    }

    function Close-PlacementRestart {
        $owned = @(Process-Roles)
        Request-Close
        if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) {
            throw 'The relaunched placement browser did not quit cleanly.'
        }
        foreach ($proc in $owned) {
            $remaining = Get-CimInstance Win32_Process -Filter "ProcessId = $($proc.pid)"
            if ($remaining -and $remaining.CreationDate -eq $proc.created) { throw "Fixture process $($proc.pid) remained." }
        }
    }

    function Verify-PinnedRegularChild {
        $proof = $report.pinned_regular_child
        $primary = [AvenPinnedInput]::VisiblePrimary($script:browser.Id)
        $browserPid = $script:browser.Id
        $primaryThread = [AvenPinnedInput]::GetWindowThreadProcessId($primary, [ref]$browserPid)
        if (!$primaryThread -or $browserPid -ne $script:browser.Id -or
            $primary -ne [IntPtr]$script:window.Current.NativeWindowHandle) {
            throw 'The blank regular-child test requires the exact pinned primary.'
        }
        $personal = 'Personal Draft field'
        $edit = [Windows.Automation.ControlType]::Edit
        $menuType = [Windows.Automation.ControlType]::MenuItem
        Edit $personal 'original regular child draft'
        $pageFocus = Wait-SidebarPageFocus $primary $personal
        $page = Read-SidebarPage $primary $personal
        $regularChildOriginalViewport = [IntPtr]$page.viewport_hwnd
        $originalField = UIA-Item $personal $edit
        $before = Fixture-State
        $requests = @($before.requests | Where-Object { $_ -cne '/favicon.ico' })
        if (@($before.loads.personal).Count -ne 1 -or $requests.Count -ne 1 -or
            $requests[0] -cne '/personal' -or $pageFocus.runtime_id -cne $page.runtime_id -or
            $pageFocus.native_child_hwnd -ne $page.viewport_hwnd -or
            $pageFocus.focus_class -cne 'Chrome_RenderWidgetHostHWND' -or
            $originalField.Current.ProcessId -ne $pageFocus.uia_pid -or
            ($originalField.GetRuntimeId() -join ',') -cne $page.runtime_id) {
            throw 'The regular-child test requires one original Personal document in the focused primary.'
        }
        $document = $before.loads.personal[0]
        $unloadCheck = "/event/check/personal/$document/"
        $digest = Saved-Workspace -Digest
        $proof.original = [ordered]@{ primary_hwnd = $primary.ToInt64(); pid = $browserPid
            ui_thread = $primaryThread; page = $page; document = $document
            requests = $requests; workspace_sha256 = $digest; focus = $pageFocus }

        function Assert-RegularChildBaseline([switch]$Parked) {
            $state = Fixture-State
            $navigation = @($state.requests | Where-Object { $_ -cne '/favicon.ico' })
            $viewport = $regularChildOriginalViewport
            $attached = if ($Parked) {
                [AvenPinnedInput]::IsWindow($viewport) -and
                ![AvenPinnedInput]::IsWindowVisible($viewport) -and
                [AvenPinnedInput]::GetParent($viewport) -eq $primary -and
                [AvenPinnedInput]::Owner($viewport) -eq $browserPid -and
                [AvenPinnedInput]::ClassName($viewport) -ceq $pageFocus.native_child_class
            } else {
                [AvenPinnedInput]::DirectChild($primary, $viewport) -eq $viewport
            }
            if ((Saved-Workspace -Digest) -cne $digest -or
                ($navigation -join "`n") -cne ($requests -join "`n") -or
                ($state.loads.personal -join ',') -cne $document -or
                $state.events -ccontains "/event/retired/personal/$document/" -or
                !$attached) {
                throw 'Regular-child activity changed the original document, viewport, requests, or Workspace bytes.'
            }
        }

        function Wait-RegularChild([IntPtr]$Expected = [IntPtr]::Zero) {
            Wait-For 'one foreground regular-child Island on the pinned UI thread' {
                $children = @([AvenPinnedInput]::VisibleRegularChildren($browserPid))
                if ($children.Count -gt 1) { throw 'The pinned browser opened duplicate regular children.' }
                if ($children.Count -ne 1) { return }
                $child = $children[0]
                $childPid = 0
                if ($child -eq $primary -or
                    [AvenPinnedInput]::GetWindowThreadProcessId($child, [ref]$childPid) -ne $primaryThread -or
                    $childPid -ne $browserPid -or
                    ($Expected -ne [IntPtr]::Zero -and $child -ne $Expected)) {
                    throw 'The regular-child owner, thread, or reactivated HWND differs.'
                }
                if ([AvenPinnedInput]::GetForegroundWindow() -eq $child -and [AvenPinnedInput]::IsWindowEnabled($child)) {
                    $child
                }
            }
        }

        function Wait-RegularChildField([IntPtr]$Child, [string]$Value) {
            Wait-For 'the child-owned focused Search or Enter URL Edit and exact input' {
                if ([AvenPinnedInput]::GetForegroundWindow() -ne $Child) { return }
                $focus = Read-TabFocus $Child
                if (!$focus -or $focus.surface -cne 'chrome' -or $focus.name -cne 'Search or Enter URL' -or
                    $focus.control_type -cne 'ControlType.Edit') { return }
                $root = [Windows.Automation.AutomationElement]::FromHandle($Child)
                $field = Find-Named -Root $root -Name 'Search or Enter URL' -Type $edit
                if ($field -and $field.Current.HasKeyboardFocus -and
                    ($field.GetRuntimeId() -join ',') -ceq $focus.runtime_id -and
                    (Field-Value $field) -ceq $Value) { $focus }
            }
        }

        function Find-RegularChildMenuItem([string]$Name) {
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            if ([AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                [AvenPinnedInput]::GetAncestor($foreground, 3) -ne $primary) { return }
            $roots = @($script:window)
            if ($foreground -ne $primary) {
                $roots = @([Windows.Automation.AutomationElement]::FromHandle($foreground)) + $roots
            }
            foreach ($root in $roots) {
                $item = Find-Named -Root $root -Name $Name -Type $menuType
                if ($item -and !$item.Current.IsOffscreen -and $item.Current.ProcessId -eq $browserPid) { return $item }
            }
        }

        function Invoke-RegularChildMenuItem($Item) {
            $identity = $Item.GetRuntimeId() -join ','
            $label = $Item.Current.Name
            $settingsLabel = 'Settings' + [char]0x2026
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $root = [Windows.Automation.AutomationElement]::FromHandle($primary)
            if (!$identity -or !$root -or $root.Current.ProcessId -ne $browserPid -or
                ($label -cne 'New Window' -and $label -cne $settingsLabel)) {
                throw 'Expected an exact visible New Window or Settings item under the primary.'
            }
            $current = Find-Named -Root $root -Name $label -Type $menuType
            $invoke = $null
            if (!$current -or $current.Current.ProcessId -ne $browserPid -or
                !$current.Current.IsEnabled -or $current.Current.IsOffscreen -or
                ($current.GetRuntimeId() -join ',') -cne $identity -or
                !$current.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$invoke)) {
                throw 'The exact primary menu item changed before invocation.'
            }
            $popups = @(foreach ($handle in [AvenPinnedInput]::PageActionsPopupWindows($primary, $browserPid)) {
                if (![AvenPinnedInput]::IsWindowEnabled($handle)) { continue }
                $popupRoot = [Windows.Automation.AutomationElement]::FromHandle($handle)
                if (!$popupRoot -or $popupRoot.Current.ProcessId -ne $browserPid) { continue }
                $copy = Find-Named -Root $popupRoot -Name $label -Type $menuType
                if ($copy -and $copy.Current.ProcessId -eq $browserPid -and
                    $copy.Current.IsEnabled -and !$copy.Current.IsOffscreen -and
                    ($copy.GetRuntimeId() -join ',') -ceq $identity) { $handle }
            })
            if ($popups.Count -ne 1 -or ($foreground -ne $primary -and $foreground -ne $popups[0]) -or
                $script:browser.HasExited -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $primary -or ![AvenPinnedInput]::IsWindowEnabled($primary) -or
                ![AvenPinnedInput]::IsWindowEnabled($popups[0]) -or
                [AvenPinnedInput]::PageActionsPopupWindows($primary, $browserPid) -notcontains $popups[0] -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $foreground) {
                throw 'The exact primary and owned menu popup changed before invocation.'
            }
            $invoke.Invoke()
            [ordered]@{ runtime_id = $identity; foreground_hwnd = $foreground.ToInt64()
                popup_hwnd = $popups[0].ToInt64(); method = 'uia_invoke' }
        }

        function Close-RegularChild([IntPtr]$Child, [switch]$FromPark) {
            if ([AvenPinnedInput]::GetForegroundWindow() -ne $Child -or
                [AvenPinnedInput]::Owner($Child) -ne $browserPid -or
                [AvenPinnedInput]::ClassName($Child) -cne 'AvenRegularChildIslandWindow' -or
                ![AvenPinnedInput]::PostMessage($Child, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
                throw 'Could not request native close on the exact regular child.'
            }
            Wait-For 'child HWND retirement and original primary foreground' {
                ![AvenPinnedInput]::IsWindow($Child) -and
                [AvenPinnedInput]::GetForegroundWindow() -eq $primary -and
                [AvenPinnedInput]::IsWindowVisible($primary) -and
                [AvenPinnedInput]::IsWindowEnabled($primary)
            } | Out-Null
            $focus = Wait-SidebarPageFocus $primary $personal
            if ($focus.native_child_hwnd -ne $page.viewport_hwnd -or
                $focus.focus_hwnd -ne $pageFocus.focus_hwnd -or
                (!$FromPark -and $focus.runtime_id -cne $page.runtime_id) -or
                ($FromPark -and $focus.control_type -cne 'ControlType.Edit')) {
                throw 'The closed child did not return focus to the original primary field and viewport.'
            }
            Assert-RegularChildBaseline
            $restored = Read-SidebarPage $primary $personal
            if ($restored.value -cne $page.value -or $restored.runtime_id -cne $focus.runtime_id -or
                $restored.viewport_hwnd -ne $page.viewport_hwnd) { throw 'The original primary draft did not survive.' }
            if ($FromPark -and (Fixture-State).events -ccontains $unloadCheck) {
                throw 'Restoring the parked primary started unload.'
            }
            [ordered]@{ retired_hwnd = $Child.ToInt64(); restored_focus = $focus
                original_runtime_id = $page.runtime_id; restored_runtime_id = $restored.runtime_id
                page = $restored; workspace_sha256 = (Saved-Workspace -Digest) }
        }

        function Read-RegularChildAvenMenuButton {
            $root = [Windows.Automation.AutomationElement]::FromHandle($primary)
            if (!$root -or $root.Current.ProcessId -ne $browserPid) { return }
            $type = [Windows.Automation.AutomationElement]::ControlTypeProperty
            $name = [Windows.Automation.AutomationElement]::NameProperty
            $condition = [Windows.Automation.AndCondition]::new(
                (Property $type ([Windows.Automation.ControlType]::Button)), (Property $name 'Aven Menu'))
            $items = @($root.FindAll([Windows.Automation.TreeScope]::Descendants, $condition) | Where-Object {
                $_.Current.ProcessId -eq $browserPid -and $_.Current.IsEnabled -and !$_.Current.IsOffscreen
            })
            if ($items.Count -eq 1) {
                [pscustomobject]@{ runtime_id = ($items[0].GetRuntimeId() -join ',')
                    bounds = $items[0].Current.BoundingRectangle }
            }
        }

        function Click-RegularChildAvenMenu([string]$Witness) {
            $proof[$Witness] = [ordered]@{ status = 'before_physical_click'; button_name = 'Aven Menu'
                point = $null; site = $null; foreground = $null; runtime_id = $null; click_sent = $false }
            $click = $proof[$Witness]
            if ([AvenPinnedInput]::GetForegroundWindow() -ne $primary -or
                [AvenPinnedInput]::VisiblePrimary($browserPid) -ne $primary -or
                ![AvenPinnedInput]::IsDefaultInputDesktop() -or (Find-RegularChildMenuItem 'New Window')) {
                throw 'The original primary does not own the closed Aven Menu before the physical click.'
            }
            $logo = Read-RegularChildAvenMenuButton
            $frame = [AvenPinnedInput]::PrimaryFrame($primary, $browserPid)
            $dpi = [AvenPinnedInput]::GetDpiForWindow($primary)
            if (!$logo -or !$logo.runtime_id -or !$dpi -or $frame.IsEmpty -or $logo.bounds.IsEmpty -or
                $logo.bounds.Width -lt 8 -or $logo.bounds.Height -lt 8 -or $logo.bounds.Left -lt $frame.Left -or
                $logo.bounds.Right -ge ($frame.Left + $frame.Width / 3) -or $logo.bounds.Top -lt $frame.Top -or
                $logo.bounds.Bottom -gt ($frame.Top + [Math]::Ceiling(56 * $dpi / 96))) {
                throw 'The exact Aven Menu Button has no positive left-title geometry.'
            }
            $x = [int][Math]::Floor($logo.bounds.Left + $logo.bounds.Width / 2)
            $y = [int][Math]::Floor($logo.bounds.Top + $logo.bounds.Height / 2)
            $site = [AvenPinnedInput]::IslandHit($primary, $browserPid, $x, $y)
            $click.point = [ordered]@{ x = $x; y = $y }
            $click.site = Read-ActivationWindow $site
            $click.foreground = Read-ActivationWindow ([AvenPinnedInput]::GetForegroundWindow())
            $click.runtime_id = $logo.runtime_id
            $currentLogo = Read-RegularChildAvenMenuButton
            if (!$site -or [AvenPinnedInput]::GetParent($site) -ne $primary -or !$currentLogo -or
                $currentLogo.runtime_id -cne $logo.runtime_id -or !$currentLogo.bounds.Equals($logo.bounds) -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $primary -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                [AvenPinnedInput]::IslandHit($primary, $browserPid, $x, $y) -ne $site) {
                throw 'The Aven Menu point lost the exact foreground WinUI SiteBridge.'
            }
            [AvenPinnedInput]::ClickIsland($primary, $browserPid, $site, $x, $y)
            $click.click_sent = $true
            $click.status = 'physical_click_completed'
        }

        [AvenPinnedInput]::PressControlN($primary, $browserPid, [IntPtr]$pageFocus.focus_hwnd)
        $child = Wait-RegularChild
        $blank = Wait-RegularChildField $child ''
        $query = 'avennativechilddraft'
        foreach ($letter in $query.ToCharArray()) {
            [AvenPinnedInput]::PressLowercase($child, $browserPid, [IntPtr]$blank.focus_hwnd, $letter)
        }
        $typed = Wait-RegularChildField $child $query
        if ($typed.runtime_id -cne $blank.runtime_id -or $typed.focus_hwnd -ne $blank.focus_hwnd) {
            throw 'The typed value did not land in the original child Command Bar Edit.'
        }
        $proof.openings.Add([ordered]@{ trigger = 'Ctrl+N'; hwnd = $child.ToInt64(); blank = $blank; typed = $typed; query = $query })
        Assert-RegularChildBaseline
        if ($script:browser.HasExited -or [AvenPinnedInput]::GetForegroundWindow() -ne $child -or
            [AvenPinnedInput]::Owner($child) -ne $browserPid -or [AvenPinnedInput]::Owner($primary) -ne $browserPid) {
            throw 'The exact fixture child lost foreground before returning to its primary.'
        }
        if (![AvenPinnedInput]::SetForegroundWindow($primary)) {
            throw 'Windows did not allow the fixture to reactivate its known primary.'
        }
        Wait-For 'the original primary foreground for the Aven menu' {
            [AvenPinnedInput]::GetForegroundWindow() -eq $primary
        } | Out-Null
        Click-RegularChildAvenMenu 'reuse_menu'
        $new = Wait-For 'owned Aven Menu New Window' { Find-RegularChildMenuItem 'New Window' }
        $proof.reused = Invoke-RegularChildMenuItem $new
        $same = Wait-RegularChild $child
        $proof.reused.hwnd = $same.ToInt64()
        $proof.first_child_close = Close-RegularChild $same

        Click-RegularChildAvenMenu 'post_close_menu'
        $new = Wait-For 'owned Aven Menu after child retirement' { Find-RegularChildMenuItem 'New Window' }
        $settings = Find-RegularChildMenuItem ('Settings' + [char]0x2026)
        if ($settings -and $settings.Current.IsEnabled) {
            $proof.settings = Invoke-RegularChildMenuItem $settings
            $settingsOwner = Wait-For 'foreground Aven Settings owned by the primary' {
                $foreground = [AvenPinnedInput]::GetForegroundWindow()
                if ($foreground -eq $primary -or [AvenPinnedInput]::Owner($foreground) -ne $browserPid -or
                    [AvenPinnedInput]::ModalOwner($foreground) -ne $primary) { return }
                $root = [Windows.Automation.AutomationElement]::FromHandle($foreground)
                if ($root.Current.Name -ceq 'Aven Settings' -and !$root.Current.IsOffscreen) { $foreground }
            }
            $settingsFocus = [AvenPinnedInput]::FocusedWindow($settingsOwner)
            if (!$settingsFocus -or [AvenPinnedInput]::Owner($settingsFocus) -ne $browserPid) {
                throw 'The Settings window did not own keyboard focus.'
            }
            [AvenPinnedInput]::PressControlN($settingsOwner, $browserPid, $settingsFocus)
            for ($sample = 0; $sample -lt 8; $sample++) {
                if ([AvenPinnedInput]::GetForegroundWindow() -ne $settingsOwner -or
                    @([AvenPinnedInput]::VisibleRegularChildren($browserPid)).Count) {
                    throw 'Ctrl+N while Settings was active changed foreground or opened a regular child.'
                }
                Start-Sleep -Milliseconds 100
            }
            $proof.settings.hwnd = $settingsOwner.ToInt64()
            $proof.settings.result = 'Ctrl+N remained in Settings'
            if (![AvenPinnedInput]::PostMessage($settingsOwner, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
                throw 'Could not close the exact fixture Settings window.'
            }
            Wait-For 'Settings retirement and original primary foreground' {
                ![AvenPinnedInput]::IsWindow($settingsOwner) -and [AvenPinnedInput]::GetForegroundWindow() -eq $primary
            } | Out-Null
            Click-RegularChildAvenMenu 'post_settings_menu'
            $new = Wait-For 'New Window after Settings closed' { Find-RegularChildMenuItem 'New Window' }
        } else {
            $proof.settings = [ordered]@{ result = 'Settings unavailable in this pinned shell' }
        }

        $menu = Invoke-RegularChildMenuItem $new
        $fresh = Wait-RegularChild
        $field = Wait-RegularChildField $fresh ''
        $proof.openings.Add([ordered]@{ trigger = 'Aven Menu New Window'; hwnd = $fresh.ToInt64(); blank = $field; menu = $menu })
        $parkedQuery = 'parkedchild'
        foreach ($letter in $parkedQuery.ToCharArray()) {
            [AvenPinnedInput]::PressLowercase($fresh, $browserPid, [IntPtr]$field.focus_hwnd, $letter)
        }
        $beforePark = Wait-RegularChildField $fresh $parkedQuery
        if ($beforePark.runtime_id -cne $field.runtime_id -or $beforePark.focus_hwnd -ne $field.focus_hwnd) {
            throw 'The park fixture did not type into the original child Edit.'
        }
        if ((Fixture-State).events -ccontains $unloadCheck) { throw 'The primary started unload before park.' }
        if ($script:browser.HasExited -or [AvenPinnedInput]::GetForegroundWindow() -ne $fresh -or
            [AvenPinnedInput]::Owner($fresh) -ne $browserPid -or
            [AvenPinnedInput]::ClassName($fresh) -cne 'AvenRegularChildIslandWindow' -or
            [AvenPinnedInput]::Owner($primary) -ne $browserPid -or
            [AvenPinnedInput]::ClassName($primary) -cne 'AvenPrimaryIslandWindow' -or
            ![AvenPinnedInput]::IsWindowVisible($primary) -or
            ![AvenPinnedInput]::PostMessage($primary, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'Could not request park of the exact visible primary while its child held foreground.'
        }
        Wait-For 'original primary hidden and alive with the child still foreground' {
            if ($script:browser.HasExited -or ![AvenPinnedInput]::IsWindow($primary) -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $fresh) {
                throw 'Primary park destroyed the window or took foreground from its child.'
            }
            ![AvenPinnedInput]::IsWindowVisible($primary)
        } | Out-Null
        $hiddenProvider = [ordered]@{ runtime_id = $null; value = $null
            runtime_id_error = $null; value_error = $null }
        try { $hiddenProvider.runtime_id = ($originalField.GetRuntimeId() -join ',') }
        catch { $hiddenProvider.runtime_id_error = $_.Exception.GetBaseException().GetType().FullName }
        try { $hiddenProvider.value = Field-Value $originalField }
        catch { $hiddenProvider.value_error = $_.Exception.GetBaseException().GetType().FullName }
        $duringPark = Wait-RegularChildField $fresh $parkedQuery
        $unloadStarted = (Fixture-State).events -ccontains $unloadCheck
        $primaryVisible = [AvenPinnedInput]::IsWindowVisible($primary)
        $proof.primary_park = [ordered]@{ primary_hwnd = $primary.ToInt64(); visible = $primaryVisible
            viewport_hwnd = $page.viewport_hwnd; document = $document; hidden_provider = $hiddenProvider
            requests = $requests; workspace_sha256 = (Saved-Workspace -Digest); unload_started = $unloadStarted
            child_hwnd = $fresh.ToInt64(); child_query = $parkedQuery; before = $beforePark; parked = $duringPark }
        Assert-RegularChildBaseline -Parked
        if ($duringPark.runtime_id -cne $beforePark.runtime_id -or $duringPark.focus_hwnd -ne $beforePark.focus_hwnd -or
            ($null -ne $hiddenProvider.value -and $hiddenProvider.value -cne $page.value) -or
            $unloadStarted -or ![AvenPinnedInput]::IsWindow($primary) -or
            $primaryVisible -or [AvenPinnedInput]::GetForegroundWindow() -ne $fresh) {
            throw 'Primary park changed the draft, started unload, or disturbed the child Edit or foreground.'
        }
        $proof.second_child_close = Close-RegularChild $fresh -FromPark
        $report.processes = @(Process-Roles)
        Request-Close
        Wait-For 'beforeunload on the exact retained Personal document' {
            (Fixture-State).events -ccontains "/event/check/personal/$document/"
        } | Out-Null
        Unload-Prompt -Page personal -Action Leave -BeforeDecision { Assert-RegularChildBaseline } -DisplayedSpace personal
        if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) {
            throw 'The pinned browser did not quit after the fresh child and approved primary close.'
        }
        foreach ($proc in $report.processes) {
            $remaining = Get-CimInstance Win32_Process -Filter "ProcessId = $($proc.pid)"
            if ($remaining -and $remaining.CreationDate -eq $proc.created) { throw "Fixture process $($proc.pid) remained." }
        }
        $proof.approved_exit = $script:browser.ExitCode
        $report.checks.Add('Ctrl+N and New Window opened or reactivated one exact blank child without changing the primary draft, requests or Workspace.')
        $report.checks.Add('Closing the primary parked its original viewport and document without unload, while the child kept foreground and its Edit. Closing the child restored the visible primary, original draft and renderer focus.')
        $report.checks.Add('Both child owners retired independently with foreground restored, and the approved primary close retired the browser and renderer.')
    }

    if ($PinnedCase) {
        if (@(Get-Process -Name nvda, Narrator -ErrorAction SilentlyContinue).Count) {
            throw 'Run the quiet pinned case without a speech reader.'
        }
        $report.pinned_case = $PinnedCase
        $report.dock = $Dock
        $report.schema_version = 1
        $report.pinned_regular_child = [ordered]@{}
        if ($CaptureHelper) {
            $CaptureHelper = (Resolve-Path -LiteralPath $CaptureHelper).ProviderPath
            $captureTool = Get-Item -LiteralPath $CaptureHelper -Force
            if ($CaptureHelper.StartsWith('\\') -or $captureTool.PSIsContainer -or
                ($captureTool.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                (Get-FileHash -LiteralPath $CaptureHelper).Hash -ine $CaptureHelperSha256) {
                throw 'The caller-provided local owned-window capture helper differs.'
            }
        }
        if (!$SelfTest) {
            $receiptPath = (Resolve-Path -LiteralPath $PinnedStageReceipt).ProviderPath
            $report.stage_before = Read-RegularChildStage -ReceiptPath $receiptPath -StageRoot $stage -ExpectedArchitecture $Architecture -ExpectedDigest $PinnedStageReceiptSha256
            if ($PinnedCase -ceq 'SplitDrag') {
                . (Join-Path $PSScriptRoot 'pinned_split_drag.ps1')
                $report.split_drag_admission = Read-PinnedSplitDragAdmission $report.stage_before $receiptPath $SplitMetadataReceipt
            }
            if ($PinnedCase -ceq 'SidebarSplitJoin') {
                . (Join-Path $PSScriptRoot 'pinned_split_drag.ps1')
                $report.sidebar_split_join_admission = Read-PinnedSplitDragAdmission $report.stage_before $receiptPath $SplitMetadataReceipt
            }
        }
        if ($PinnedCase -ceq 'Private') {
            . (Join-Path $PSScriptRoot 'pinned_private.ps1')
            Invoke-PinnedPrivateWitness
            if (!$SelfTest) {
                $report.stage_after = Read-RegularChildStage -ReceiptPath $receiptPath -StageRoot $stage -ExpectedArchitecture $Architecture -ExpectedDigest $PinnedStageReceiptSha256
                if ($report.stage_after.receipt_sha256 -cne $report.stage_before.receipt_sha256 -or
                    $report.stage_after.files -ne $report.stage_before.files) { throw 'The runtime receipt changed during the case.' }
            }
            return
        }
        $caseFixtureName = if ($PinnedCase -ceq 'Library') { 'pinned_library_fixture.py' } else { 'pinned_child_fixture.py' }
        $caseServer = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot $caseFixtureName)).ProviderPath
        $pythonPath = (Get-Command $Python -CommandType Application | Select-Object -First 1).Source
        $caseFixtureKind = if ($PinnedCase -ceq 'SplitDrag') { 'MultiWindow' } else { $PinnedCase }
        $caseArguments = @('-I', '-B', ('"' + $caseServer + '"'), ('"' + $fixtureModule + '"'),
            ('"' + $temp + '"'), $Dock, $caseFixtureKind)
        if ($caseArguments.Count -ne 7 -or $caseArguments[0] -cne '-I' -or $caseArguments[1] -cne '-B' -or
            $caseArguments[2] -cne ('"' + $caseServer + '"') -or
            $caseArguments[3] -cne ('"' + $fixtureModule + '"') -or
            $caseArguments[4] -cne ('"' + $temp + '"') -or
            $caseArguments[5] -cne $Dock -or $caseArguments[6] -cne $caseFixtureKind) {
            throw 'The case fixture must receive exactly seven packed command-line arguments.'
        }
        $caseStdout = Join-Path $temp 'fixture.stdout.txt'
        $caseStderr = Join-Path $temp 'fixture.stderr.txt'
        $fixture = Start-Process -FilePath $pythonPath -ArgumentList $caseArguments -WorkingDirectory $temp -PassThru `
            -RedirectStandardOutput $caseStdout -RedirectStandardError $caseStderr
        $script:seed = Wait-For 'the disposable pinned case seed' {
            if ($fixture.HasExited) {
                $details = @(foreach ($path in @($caseStdout, $caseStderr)) {
                    if (Test-Path -LiteralPath $path) {
                        $reader = $null
                        try {
                            $reader = [IO.StreamReader]::new($path)
                            $buffer = [char[]]::new(1024)
                            $count = $reader.Read($buffer, 0, $buffer.Length)
                            [string]::new($buffer, 0, $count)
                        } catch { "Unavailable fixture output: $($_.Exception.GetBaseException().GetType().Name)" }
                        finally { if ($reader) { $reader.Dispose() } }
                    }
                })
                throw "Case fixture exited ($($fixture.ExitCode)). Bounded fixture output: $($details -join ' | ')"
            }
            $ready = Join-Path $temp 'seed.json'
            if (Test-Path -LiteralPath $ready) { [IO.File]::ReadAllText($ready) | ConvertFrom-Json }
        }
        if ($SelfTest) {
            $saved = Saved-Workspace
            $expectedSpaces = if ($PinnedCase -ceq 'Normal') { 1 } elseif ($PinnedCase -ceq 'SpaceEditor') { 3 } else { 2 }
            if (@($saved.spaces).Count -ne $expectedSpaces -or $saved.sidebarPosition -cne $Dock -or
                !$saved.sidebarVisible -or @($saved.profiles).Count -ne 2) {
                throw 'The pinned case seed has the wrong dock, Space or profile projection.'
            }
            $route = if ($PinnedCase -ceq 'Normal') { '/normal-child' }
                elseif ($PinnedCase -cin @('Creation','SaveRecovery','SelectedClose','Security','Settings','Library','QuickView','MultiWindow','SplitDrag','SidebarSplitJoin','SpaceEditor')) { '/feature-page' }
                else { '/child-personal' }
            if ($PinnedCase -cin @('Creation','SaveRecovery','SelectedClose','Security','Settings','Library','QuickView','MultiWindow','SplitDrag','SidebarSplitJoin','SpaceEditor') -and
                $script:seed.feature_case -cne $caseFixtureKind) { throw 'The feature seed identifies a different case.' }
            if ($PinnedCase -cin @('MultiWindow','SplitDrag','SidebarSplitJoin')) { $route='/feature-page?multi=primary' }
            $page = Invoke-WebRequest -UseBasicParsing -Uri ($script:seed.origin + $route) -TimeoutSec 2
            if (!$page.Content.Contains('isTrusted') -or !$page.Content.Contains('draft')) {
                throw 'The pinned case page lost its real-input witness.'
            }
            if ($PinnedCase -ceq 'QuickView') {
                if (!$script:seed.quick_view -or !$page.Content.Contains('Preview same-profile page')) {
                    throw 'Quick View lost its actual hyperlink or fixture seed.'
                }
                $preview = Invoke-WebRequest -UseBasicParsing -Uri ($script:seed.origin + '/quick-view-preview?owner=primary') -TimeoutSec 2
                if (!$preview.Content.Contains('Quick View draft') -or !$preview.Content.Contains('isTrusted')) {
                    throw 'Quick View lost its actual preview document witness.'
                }
            }
            if ($PinnedCase -ceq 'MultiWindow') {
                if (!$script:seed.multi_window -or !$page.Content.Contains('Multiwindow profile state')) {
                    throw 'MultiWindow lost its profile witness or exact seed.'
                }
                foreach ($role in @('middle','last')) {
                    $extra=Invoke-WebRequest -UseBasicParsing -Uri $script:seed.multi_window.$role -TimeoutSec 2
                    if (!$extra.Content.Contains('isTrusted') -or !$extra.Content.Contains('Multiwindow profile state')) {
                        throw 'MultiWindow lost a real-input/profile document.'
                    }
                }
            }
            $mock = Join-Path $temp 'case-stage'
            $null = New-Item -ItemType Directory -Path $mock
            $mockFiles = @(foreach ($name in @('chrome.exe') + $browserModules + @('extra.txt')) {
                $path = Join-Path $mock $name
                [IO.File]::WriteAllBytes($path, [byte[]]@(1, 2, 3))
                @{ path = $name; size = 3; sha256 = (Get-FileHash -LiteralPath $path).Hash
                    machine = $(if ($Architecture -ceq 'ARM64') { 'AA64' } else { '8664' }) }
            })
            $mockReceipt = Join-Path $temp 'case-stage.json'
            $mockRecord = @{ status = 'staged'; target = '//chrome:chrome'; architecture = $Architecture
                stage = $mock; files = $mockFiles; portable_bytes = 3 * $mockFiles.Count
                plan_sha256 = '0' * 64; reader_sha256 = '0' * 64 }
            $mockRecord | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $mockReceipt -Encoding UTF8
            $mockDigest = (Get-FileHash -LiteralPath $mockReceipt).Hash
            $checkedMock = Read-RegularChildStage -ReceiptPath $mockReceipt -StageRoot $mock -ExpectedArchitecture $Architecture -ExpectedDigest $mockDigest
            if ($checkedMock.files -ne (2 + $browserModules.Count)) { throw 'The case verifier must use the actual receipt file count.' }
            $rejected = $false
            try { $null = Read-RegularChildStage -ReceiptPath $mockReceipt -StageRoot $mock -ExpectedArchitecture $Architecture -ExpectedDigest ('1' * 64) }
            catch { $rejected = $_.Exception.Message -ceq 'The stage receipt digest changed.' }
            if (!$rejected) { throw 'The case verifier accepted a different receipt digest.' }
            [IO.File]::WriteAllBytes((Join-Path $mock 'AvenWinUI.dll'), [byte[]]@(1, 2, 4))
            $rejected = $false
            try { $null = Read-RegularChildStage -ReceiptPath $mockReceipt -StageRoot $mock -ExpectedArchitecture $Architecture -ExpectedDigest $mockDigest }
            catch { $rejected = $_.Exception.Message -ceq 'Staged closure differs at AvenWinUI.dll.' }
            if (!$rejected) { throw 'The case verifier accepted changed runtime bytes.' }
            [IO.File]::WriteAllBytes((Join-Path $mock 'AvenWinUI.dll'), [byte[]]@(1, 2, 3))
            $mockRecord.files = @($mockFiles) + @($mockFiles[0])
            $mockRecord | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $mockReceipt -Encoding UTF8
            $rejected = $false
            try {
                $null = Read-RegularChildStage -ReceiptPath $mockReceipt -StageRoot $mock -ExpectedArchitecture $Architecture -ExpectedDigest (Get-FileHash -LiteralPath $mockReceipt).Hash
            } catch { $rejected = $_.Exception.Message -ceq 'The staged closure contains a missing or duplicate path or digest.' }
            if (!$rejected) { throw 'The case verifier accepted duplicate runtime paths.' }
            $mockRecord.files = @($mockFiles)
            $mockRecord.files[0].path = '../escape.dll'
            $mockRecord | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $mockReceipt -Encoding UTF8
            $rejected = $false
            try {
                $null = Read-RegularChildStage -ReceiptPath $mockReceipt -StageRoot $mock -ExpectedArchitecture $Architecture -ExpectedDigest (Get-FileHash -LiteralPath $mockReceipt).Hash
            } catch { $rejected = $_.Exception.Message -ceq 'The staged closure contains a missing or duplicate path or digest.' }
            if (!$rejected) { throw 'The case verifier accepted an escaping runtime path.' }
            Write-Output "Pinned $PinnedCase fixture setup passed without launching Chromium."
            return
        }
        if ($PinnedCase -cin @('Creation','SaveRecovery','SelectedClose','Security','Settings','Library','QuickView','MultiWindow','SplitDrag','SidebarSplitJoin','SpaceEditor')) {
            . (Join-Path $PSScriptRoot 'pinned_features.ps1')
            Start-Browser
            Invoke-PinnedFeatureWitness
        } elseif ($PinnedCase -ceq 'Normal') {
            . (Join-Path $PSScriptRoot 'pinned_child_normal.ps1')
            Invoke-PinnedChildNormal
        } else {
            . (Join-Path $PSScriptRoot 'pinned_child.ps1')
            Start-Browser
            Invoke-PinnedChildFooterWitness
        }
        $report.stage_after = Read-RegularChildStage -ReceiptPath $receiptPath -StageRoot $stage -ExpectedArchitecture $Architecture -ExpectedDigest $PinnedStageReceiptSha256
        if ($report.stage_after.receipt_sha256 -cne $report.stage_before.receipt_sha256 -or
            $report.stage_after.files -ne $report.stage_before.files) { throw 'The runtime receipt changed during the case.' }
        $report.status = 'passed'
        if ($PinnedCase -ceq 'MultiWindow' -and $report.features.multi_window.pending.Count) {
            $report.status = 'inconclusive'
        }
        if ($PinnedCase -ceq 'SplitDrag' -and $report.features.split_drag.pending.Count) {
            $report.status = 'inconclusive'
        }
        if ($PinnedCase -ceq 'SpaceEditor' -and $report.features.space_editor.pending.Count) {
            $report.status = 'inconclusive'
        }
        if ($PinnedCase -ceq 'QuickView' -and $report.features.quick_view.pending.Count) {
            $report.status = 'inconclusive'
        }
        if ($PinnedCase -ceq 'Settings' -and $SettingsCapability -ceq 'NativeSearch' -and
            $report.features.settings.native_search.pending.Count) {
            $report.status = 'inconclusive'
        }
        return
    }

    $pythonPath = (Get-Command $Python -CommandType Application | Select-Object -First 1).Source
    $origins = if ($BeforeUnloadPageOrigin) { 'distinct' } else { 'same' }
    $fixtureArgs = @('"' + $fixtureHost + '"', '"' + $fixtureModule + '"', '"' + $temp + '"', $origins)
    if ($PinnedSidebar) { $fixtureArgs += 'sidebar' }
    if ($PinnedSidebarRename) { $fixtureArgs += @('sidebar', 'sidebar-rename') }
    if ($PinnedReturn) { $fixtureArgs += 'return' }
    if ($PinnedSidebarPreferences) { $fixtureArgs += 'sidebar-preferences' }
    if ($PinnedSettings) { $fixtureArgs += 'settings' }
    if ($TestRendererSidebarShortcut) { $fixtureArgs += 'renderer-sidebar-shortcut' }
    if ($TestSidebarPointer) { $fixtureArgs += 'sidebar-pointer' }
    if ($PinnedSpaceEditor) { $fixtureArgs += 'space-editor' }
    if ($PinnedSidebarReorder) { $fixtureArgs += 'sidebar-reorder' }
    if ($PinnedPageActions) { $fixtureArgs += 'page-actions' }
    if ($PinnedPrimaryViewportPointer) { $fixtureArgs += 'viewport-pointer' }
    if ($PinnedChildPagePointer) { $fixtureArgs += 'child-page-pointer' }
    if ($PinnedDevTools) {
        $fixtureArgs += 'devtools-network-witness'
        if ($PinnedDevToolsMode -ne 'Docked') { $fixtureArgs += 'devtools-undocked' }
    }
    if ($PinnedPrivateSubmitFocus) { $fixtureArgs += 'private-submit-focus' }
    if ($PinnedSidebarSavedFavicon) {
        $tiff = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'fixtures\sidebar-favicon.tiff')).ProviderPath
        $fixtureArgs += ('"saved-favicon='+$tiff+'"')
    }
    $fixture = Start-Process -FilePath $pythonPath -ArgumentList $fixtureArgs -WorkingDirectory $temp -PassThru
    $script:seed = Wait-For 'loopback fixture to generate the private Workspace' {
        if ($fixture.HasExited) { throw "Fixture process exited ($($fixture.ExitCode))." }
        $ready = Join-Path $temp 'ready.json'
        if (Test-Path -LiteralPath $ready) { Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json }
    }
    if ($PinnedDevTools) {
        $personalPreferences = Join-Path $data ("Profile " + $script:seed.spaces.personal.profileID + "\Preferences")
        if ($PinnedDevToolsMode -eq 'Docked') {
            if (Test-Path -LiteralPath $personalPreferences) { throw 'Docked must use fresh Chromium defaults.' }
        } else {
            $prefs = Get-Content -LiteralPath $personalPreferences -Raw | ConvertFrom-Json
            if ($prefs.devtools.preferences.currentDockState -cne '"undocked"') {
                throw 'The disposable profile must request a separate DevTools window.'
            }
        }
        $report.checks.Add("Verified $PinnedDevToolsMode DevTools profile setup.")
    }
    if ($SelfTest) {
        if ($PinnedSidebarSavedFavicon) {
            $target = $script:seed.saved_favicon
            $saved = Saved-Workspace
            $work = @($saved.spaces | Where-Object { $_.id -ceq $script:seed.spaces.work.id })
            $personal = @($saved.spaces | Where-Object { $_.id -ceq $script:seed.spaces.personal.id })
            if (!$target -or $target.sha256 -cne '0bad7401d849d9432d3eea203acd3f5ba00f78aa4c36a4ab3eb9b645420b4f94' -or
                $target.bytes -ne 896 -or @($work.tabs).Count -ne 2 -or @($personal.tabs).Count -ne 1 -or
                $work.selectedTabID -cne $target.selected -or $target.selected -ceq $target.tab.id -or
                $work.profileID -cne $target.profile -or $saved.selectedSpaceID -cne $personal.id -or
                ($work.tabs | Where-Object { $_.id -ceq $target.tab.id }).faviconData -cne $target.tab.faviconData -or
                (Fixture-State).requests -ccontains $target.route) { throw 'The optional saved TIFF seed changed its original selections or image authority.' }
        }
        $pePath = Join-Path $temp 'test-header.bin'
        $header = [byte[]]::new(70)
        $header[0] = 0x4D
        $header[1] = 0x5A
        $header[0x3C] = 64
        $header[64] = 0x50
        $header[65] = 0x45
        foreach ($machine in $machines.Keys) {
            [BitConverter]::GetBytes([uint16]$machine).CopyTo($header, 68)
            [IO.File]::WriteAllBytes($pePath, $header)
            if ((Format-Architecture (Read-PeMachine $pePath)) -cne $machines[$machine]) {
                throw 'The pinned Windows PE machine reader returned the wrong architecture.'
            }
        }
        $header[0x3C] = 65
        [IO.File]::WriteAllBytes($pePath, $header)
        $rejected = $false
        try { $null = Read-PeMachine $pePath } catch [IO.InvalidDataException] { $rejected = $true }
        if (!$rejected) { throw 'The pinned Windows PE machine reader accepted a truncated header.' }
        Write-Output "Windows architecture preflight passed. Native $($report.host_architecture), OS $($report.os)."

        $saved = Saved-Workspace
        $initialSpace = if ($PinnedSidebarReorder) { $script:seed.spaces.work } else { $script:seed.spaces.personal }
        if ($saved.spaces.Count -ne 3 -or $saved.profiles.Count -ne 2 -or
            $saved.selectedSpaceID -ne $initialSpace.id -or
            $script:seed.spaces.personal.profileID -eq $script:seed.spaces.work.profileID -or
            $script:seed.spaces.shared.profileID -ne $script:seed.spaces.work.profileID -or
            $saved.websiteProfiles.localhost -ne $script:seed.spaces.work.profileID) {
            throw 'The pinned Windows fixture seed is invalid.'
        }
        if ($PinnedSidebarReorder) {
            $reorder = $script:seed.reorder
            $savedWork = $saved.spaces | Where-Object { $_.id -ceq $initialSpace.id }
            if (!$reorder.pin.pinned -or $reorder.first.pinned -or $reorder.draft.pinned -or $reorder.last.pinned -or
                @($savedWork.folders).Count -ne 1 -or $savedWork.folders[0].id -cne $reorder.folder.id -or
                $savedWork.folders[0].name -cne 'Reorder Placement Folder' -or $savedWork.folders[0].collapsed -or
                @($savedWork.tabs | Where-Object { $_.folderID }).Count -ne 0 -or
                $savedWork.selectedTabID -cne $reorder.first.id -or
                ($savedWork.tabs.id -join ',') -cne (@($reorder.pin.id, $reorder.first.id, $reorder.draft.id, $reorder.last.id) -join ',')) {
                throw 'The ordinary reorder seed does not contain the exact pin and three ordinary Work tabs.'
            }
            $firstPage = Invoke-WebRequest -UseBasicParsing -Uri $reorder.first.url -TimeoutSec 2
            if (!$firstPage.Content.Contains('Reorder First field')) { throw 'Missing the seeded first ordinary loopback page.' }
        }
        foreach ($key in @('personal', 'shared', 'work')) {
            $tab = if ($PinnedSidebarReorder -and $key -ceq 'work') { $script:seed.reorder.draft } else { $script:seed.spaces.$key.tabs[0] }
            $uri = [Uri]$tab.url
            $usesAlternatePort = $BeforeUnloadPageOrigin -and $key -ceq 'personal'
            if ($uri.Host -cne '127.0.0.1' -or
                (($uri.GetLeftPart([UriPartial]::Authority) -cne $script:seed.origin) -ne $usesAlternatePort)) {
                throw "Unexpected $key loopback origin."
            }
            $page = Invoke-WebRequest -UseBasicParsing -Uri $uri -TimeoutSec 2
            $viewportSeed = $PinnedPrimaryViewportPointer -and $key -ceq 'personal'
            $pageTitle = if ($viewportSeed) { 'History First' } else { $script:seed.spaces.$key.name }
            if (!$page.Content.Contains($pageTitle)) { throw "Missing $key fixture page." }
            if ($viewportSeed -and ($uri.AbsolutePath -cne '/history-0' -or
                !$page.Content.Contains('href="/history-1"') -or !$page.Content.Contains("record('history-entry-' + type"))) {
                throw 'The isolated primary viewport pointer fixture is missing its first link or trust witness.'
            }
            if ($PinnedRegularChild -and $key -ceq 'personal' -and !$page.Content.Contains('Personal Draft field')) {
                throw 'The regular-child fixture is missing its live primary draft field.'
            }
            if ($page.Content.Contains("record('child-page-edit-key'") -ne ($PinnedChildPagePointer -and $key -ceq 'personal')) {
                throw 'The isolated child-to-primary input witness does not match the selected fixture.'
            }
            if ($page.Content.Contains('Page Actions pointer probe') -ne ($PinnedPageActions -and $key -ceq 'personal') -or
                $page.Content.Contains("record('page-actions-viewport'") -ne ($PinnedPageActions -and $key -ceq 'personal')) {
                throw "Unexpected Page Actions instrumentation on $key."
            }
            $expectsPrimaryEntry = $PinnedPageActions -and !$PinnedDevTools -and !$PinnedChildPagePointer -and $key -ceq 'personal'
            if ($page.Content.Contains("record('primary-entry-key'") -ne $expectsPrimaryEntry) {
                throw "Unexpected initial primary pointer instrumentation on $key."
            }
            if ($page.Content.Contains("record('save-' + type") -ne ($key -ceq 'work')) {
                throw "Unexpected Work pointer reporting on $key."
            }
            if ($PinnedSidebarPreferences -and
                $page.Content.Contains("record('sidebar-ctrl-s')") -ne ($TestRendererSidebarShortcut -and $key -ceq 'work')) {
                throw "Unexpected renderer shortcut reporting on $key."
            }
            if ($TestSidebarPointer -and
                ($page.Content.Contains("record('sidebar-probe',") -ne ($key -ceq 'work') -or
                 $page.Content.Contains("record('sidebar-size',") -ne ($key -ceq 'work'))) {
                throw "Unexpected owned sidebar pointer reporting on $key."
            }
        }
        $state = Fixture-State
        if ($PinnedSidebarReorder) {
            if (($state.requests -join '|') -cne '/reorder-first|/personal|/shared|/work' -or
                @($state.loads.personal).Count -ne 1) {
                throw 'The live reorder fixture did not record the four test requests in order.'
            }
        } elseif ($PinnedPrimaryViewportPointer) {
            if (($state.requests -join '|') -cne '/history-0|/shared|/work' -or
                @($state.loads.'history-0').Count -ne 1) {
                throw 'The primary viewport fixture did not record its three setup requests.'
            }
        } elseif (@($state.requests).Count -ne 3 -or @($state.loads.personal).Count -ne 1) {
            throw 'The live fixture report did not record the three test requests.'
        }
        if ($PinnedSidebar) {
            $space = (Saved-Workspace).spaces | Where-Object { $_.id -ceq $script:seed.spaces.work.id }
            $draft, $essential, $root = $space.tabs
            if (@($space.tabs).Count -ne 3 -or $space.selectedTabID -cne $draft.id -or
                @($space.folders).Count -ne 1 -or $space.pinsCollapsed -or $space.folders[0].collapsed -or
                $draft.folderID -cne $space.folders[0].id -or !$essential.essential -or
                $root.essential -or $root.folderID -or ($space.tabs | Where-Object { !$_.pinned -or $_.url -cne $_.pinnedURL })) {
                throw 'The optional sidebar seed did not preserve Work selection and the three saved pin placements.'
            }
            $rootPage = Invoke-WebRequest -UseBasicParsing -Uri $root.url -TimeoutSec 2
            if (!$rootPage.Content.Contains("aria-label='Sidebar Root field' autofocus") -or
                (@((Fixture-State).requests) -join ',') -cne (@($state.requests) + '/sidebar-root-pin' -join ',')) {
                throw 'The optional root pin did not serve and report one distinct request.'
            }
        }
        if ($PinnedReturn) {
            $space = $saved.spaces | Where-Object { $_.id -ceq $script:seed.spaces.work.id }
            $pin = $space.tabs[0]
            if (@($space.tabs).Count -ne 1 -or $space.selectedTabID -cne $pin.id -or !$pin.pinned -or
                $pin.essential -or $pin.folderID -or $pin.pinnedURL -cne ($script:seed.origin + '/pinned-return-home') -or
                $pin.url -cne ($script:seed.origin + '/work') -or $state.return_released -ne $false -or
                (Saved-Workspace -Digest) -cne (Get-FileHash -LiteralPath $workspace -Algorithm SHA256).Hash) {
                throw 'The pinned Return seed, response gate, or Workspace digest is invalid.'
            }
            Invoke-WebRequest -UseBasicParsing -Method Post -Uri ($script:seed.origin + '/release-pinned-return') -TimeoutSec 2 | Out-Null
            $homePage = Invoke-WebRequest -UseBasicParsing -Uri $pin.pinnedURL -TimeoutSec 2
            $released = Fixture-State
            if (!$homePage.Content.Contains('Pinned Return Home field') -or !$released.return_released -or
                (@($released.requests) -join ',') -cne ((@($state.requests) + '/pinned-return-home') -join ',')) {
                throw 'The pinned Return gate did not release exactly one destination response.'
            }
        }
        if ($PinnedSidebarPreferences -and
            ($saved.sidebarVisible -isnot [bool] -or $saved.sidebarVisible -or $saved.sidebarPosition -cne 'right')) {
            throw 'The sidebar preference seed did not save hidden Right.'
        }
        if ($PinnedSettings -and
            ($saved.sidebarVisible -ne $true -or $saved.sidebarPosition -cne 'left')) {
            throw 'The Settings fixture seed did not save visible Left.'
        }
        if ($PinnedSpaceEditor) {
            $work = $saved.spaces | Where-Object { $_.id -ceq $script:seed.spaces.work.id }
            if ($saved.backgroundOpacity -ne 0.42 -or $work.theme.appearance -cne 'dark' -or
                $work.theme.opacity -ne 0.63 -or $work.theme.grain -ne 0.20 -or $work.themeColor -or
                $work.theme.gradient.hasThirdColor -isnot [bool] -or !$work.theme.gradient.hasThirdColor -or
                $work.theme.gradient.hue -ne 0.24 -or $work.theme.gradient.spread -ne 0.23 -or
                $work.theme.gradient.primarySaturation -ne 0.65 -or $saved.sidebarVisible -eq $false) {
                throw 'The optional Space editor seed did not preserve explicit opacity, inherited opacity, grain, and gradient.'
            }
        }
        if ($PinnedPrimaryPlacement) {
            $area = [Drawing.Rectangle]::new(-3424, 0, 3424, 1930)
            $frame = Placement-SeedFrame $area 192
            $default = Placement-DefaultFrame $area 192
            if (!$default.Equals([Drawing.Rectangle]::new(-2952, 145, 2480, 1640))) {
                throw 'The mirrored native default frame changed on the test work area.'
            }
            Seed-Placement $frame $true
            Seed-Placement $frame $false
        }
        if ($PinnedRegularChild) {
            $personal = $saved.spaces | Where-Object { $_.id -ceq $script:seed.spaces.personal.id }
            if (@($personal.tabs).Count -ne 1 -or $personal.selectedTabID -cne $personal.tabs[0].id) {
                throw 'The blank regular-child fixture must start with one selected primary Personal tab.'
            }
            $mock = Join-Path $temp 'regular-child-stage'
            New-Item -ItemType Directory -Path $mock | Out-Null
            $receiptPath = Join-Path $temp 'regular-child-stage.json'
            $arm64 = [BitConverter]::GetBytes([uint16]0xAA64)
            $header[0x3C] = 64
            $arm64.CopyTo($header, 68)
            $hash = '0' * 64
            $files = @(foreach ($name in @('chrome.exe') + $browserModules) {
                $mockFile = Join-Path $mock $name
                [IO.File]::WriteAllBytes($mockFile, $header)
                @{ path = $name; size = $header.Length; machine = 'AA64'
                    sha256 = (Get-FileHash -LiteralPath $mockFile -Algorithm SHA256).Hash }
            })
            @{ status = 'staged'; target = '//chrome:chrome'; architecture = 'ARM64'; stage = $mock
                files = $files; portable_bytes = $files.Count * $header.Length
                plan_sha256 = $hash; reader_sha256 = $hash } |
                ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $receiptPath -Encoding UTF8
            if ((Read-RegularChildStage $receiptPath $mock).files -ne 4) {
                throw 'The regular-child stage receipt did not verify the four mock inputs.'
            }
            $header[-1] = $header[-1] -bxor 1
            [IO.File]::WriteAllBytes((Join-Path $mock 'AvenWinUI.dll'), $header)
            $rejected = $false
            try { $null = Read-RegularChildStage $receiptPath $mock } catch {
                if ($_.Exception.Message -cne 'Staged closure differs at AvenWinUI.dll.') { throw }
                $rejected = $true
            }
            if (!$rejected) { throw 'The regular-child stage accepted changed WinUI bytes.' }
            Write-Output 'Blank regular-child setup verified the primary seed and rejects mismatched stage bytes.'
        }
        Write-Output 'Windows loopback helper, Workspace seed, and request reporting passed without launching Chromium.'
        return
    }
    if ($PinnedPrimaryPlacement) {
        $placement = $report.pinned_primary_placement
        $placementArea = [AvenPinnedInput]::WorkArea([IntPtr]::Zero)
        $placementDpi = [AvenPinnedInput]::PrimaryMonitorDpi()
        $placement.seed = Placement-SeedFrame $placementArea $placementDpi
        Seed-Placement $placement.seed $true
    }
    if ($PinnedRegularChild) {
        $receiptPath = (Resolve-Path -LiteralPath $PinnedStageReceipt).ProviderPath
        $report.pinned_regular_child.stage_before = Read-RegularChildStage $receiptPath $stage
        if ($report.pinned_regular_child.stage_before.binaries['chrome.exe'] -ine $report.executable_sha256) {
            throw 'The reviewed stage receipt does not match the verified launcher.'
        }
    }
    Start-Browser
    if ($PinnedPrimaryPlacement) {
        $first = $placement.openings[0]
        if (!$first.frame.Equals($placement.seed) -or !$first.work_area.Equals($placementArea) -or $first.dpi -ne $placementDpi) {
            throw 'The first observed visible primary did not use the saved physical frame on the fixture monitor.'
        }
        $report.checks.Add('The first observed visible primary used the saved physical frame at the measured monitor DPI.')
    }
    if ($PinnedReturn) {
        Verify-PinnedReturn
        $report.status = 'passed'
        return
    }
    if ($PinnedSidebarPreferences) {
        Verify-PinnedSidebarPreferences
        $report.status = 'passed'
        return
    }
    if ($PinnedSettings) {
        Verify-PinnedSettings
        $report.status = 'passed'
        return
    }
    if ($PinnedSpaceEditor) {
        Verify-PinnedSpaceEditor
        $report.status = 'passed'
        return
    }
    if ($PinnedRegularChild) {
        Verify-PinnedRegularChild
        $after = Read-RegularChildStage $receiptPath $stage
        if ($after.receipt_sha256 -cne $report.pinned_regular_child.stage_before.receipt_sha256) {
            throw 'The pinned stage receipt changed during the blank regular-child run.'
        }
        $report.pinned_regular_child.stage_after = $after
        $report.status = 'passed'
        return
    }
    if ($PinnedIslandFirstTab) {
        Verify-IslandFirstTab
        $report.status = 'passed'
        return
    }
    if ($PinnedPrivateSubmitFocus) {
        Verify-PinnedPrivateSubmitFocus
        $report.status = 'passed'
        return
    }
    if ($PinnedSidebarRename) {
        Verify-PinnedSidebarRename
        $report.status = 'passed'
        return
    }
    if ($PinnedSidebarPin) {
        Verify-PinnedSidebarPin
        $report.status = 'passed'
        return
    }
    if ($PinnedPrimaryViewportPointer) {
        Verify-PinnedPrimaryViewportPointer
        $report.status = 'passed'
        return
    }
    if ($PinnedPageActions) {
        Verify-PinnedPageActions
        $report.status = 'passed'
        return
    }
    if ($PinnedSidebarReorder) {
        Verify-PinnedSidebarReorder
        $report.status = 'passed'
        return
    }
    $personal = 'Personal Draft field'
    $work = 'Work Draft field'
    $shared = 'Shared Work field'
    $editType = [Windows.Automation.ControlType]::Edit
    $buttonType = [Windows.Automation.ControlType]::Button
    Edit $personal 'older draft'
    $personalLoads = (Fixture-State).loads.personal -join ','
    if (!$personalLoads) { throw 'The original Personal document was not recorded.' }
    Press '^l'
    $command = Wait-For 'command field keyboard focus after Ctrl+L' {
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        if ($focused -and $focused.Current.ProcessId -eq $script:browser.Id -and
            $focused.Current.ControlType -eq $editType -and $focused.Current.Name -ceq 'Search or Enter URL') { $focused }
    }
    $query = 'aven smoke search'
    Press '^a'
    Press $query
    Wait-For 'keyboard text in the focused WinUI command field' {
        $command.Current.HasKeyboardFocus -and (Field-Value $command) -ceq $query
    } | Out-Null
    Press '{ESC}'
    $returned = Wait-For 'live page focus after Escape' {
        $page = UIA-Item $personal $editType
        if ($page.Current.HasKeyboardFocus) { $page }
    }
    if ((Field-Value $returned) -cne 'older draft' -or
        ((Fixture-State).loads.personal -join ',') -cne $personalLoads) {
        throw 'The Command Bar changed or reloaded the original Personal draft.'
    }
    $report.checks.Add('Ctrl+L focused the pinned WinUI Command Bar, typed text reached it, and Escape returned to the same live draft.')
    Verify-TabTraversal $returned
    $report.checks.Add('Native Tab traversed the live DOM and WinUI in both directions, preserving the original draft and requests.')

    Marker personal empty
    Invoke-Item 'Save Personal marker' $buttonType
    Marker personal Personal
    Show-Space -Key work -Ordinal 2 -CurrentField $personal
    Marker work empty
    Verify-WorkPointer
    Show-Space -Key shared -Ordinal 3 -CurrentField $work
    Marker shared Work
    Show-Space -Key personal -Ordinal 1 -CurrentField $shared
    Show-Space -Key work -Ordinal 2 -CurrentField $personal
    Edit $work 'newer draft'
    if ($PinnedSidebar) { Verify-PinnedSidebar }
    $report.processes = @(Process-Roles)
    if ($PinnedPrimaryPlacement) {
        $primary = [IntPtr]$script:window.Current.NativeWindowHandle
        $placement.trusted_work = Read-SidebarPage $primary $work
        if ($placement.trusted_work.value -cne 'newer draft' -or $placement.trusted_work.viewport_hwnd -ne $report.work_pointer.viewport_hwnd) {
            throw 'The original Work field was missing before native movement.'
        }
        $workBeforeMove = Fixture-State
        $workToken = $workBeforeMove.loads.work[-1]
        $workRequests = @($workBeforeMove.requests | Where-Object { $_ -cne '/favicon.ico' })
        $placement.move = Move-PrimaryPlacement -Owner $primary -Hit 2 -DX 52 -DY 35
        $placement.resize = Move-PrimaryPlacement -Owner $primary -Hit 17 -DX 132 -DY 108
        $frame = $placement.resize.after
        $placement.cached_normal = [Drawing.Rectangle]::new(($frame.X + 32), ($frame.Y + 20), ($frame.Width + 42), ($frame.Height + 31))
        Set-PlacementCache $primary $placement.cached_normal
        if (!(Workspace-Placement (Saved-Workspace)).Equals($frame)) { throw 'Changing the live normal frame wrote geometry before close.' }
        $placement.work_after_geometry = Assert-SidebarWorkPage -Owner $primary -Expected $placement.trusted_work -Token $workToken -Requests $workRequests
        $report.checks.Add('Physical title dragging and border resizing both saved their exact frame only after release.')
    }
    $before = if ($PinnedPrimaryPlacement) { Saved-Workspace -Digest } else { [IO.File]::ReadAllText($workspace) }
    $pages = Fixture-State
    $newer = $pages.loads.work[-1]
    if ($newer -cne $report.work_pointer.document -or
        ((Work-PointerEvents $pages | Sort-Object) -join ',') -cne ($report.work_pointer.expected_events -join ',')) {
        throw 'The original Work page or one-click event count changed before unload.'
    }
    $older = $pages.loads.personal[-1]
    $newerCheck = "/event/check/work/$newer/"
    $olderCheck = "/event/check/personal/$older/"

    Request-Close
    Wait-For 'the newer page unload check' { (Fixture-State).events -ccontains $newerCheck } | Out-Null
    if ((Fixture-State).events -ccontains $olderCheck) { throw 'The hidden page checked out of order.' }
    if ($PinnedPrimaryPlacement) {
        Unload-Prompt -Page work -Action Leave -BeforeDecision { if ((Saved-Workspace -Digest) -cne $before) { throw 'Workspace changed before the Work prompt decision.' } }
    } else { Unload-Prompt work Leave }
    Wait-For 'the older page unload check' { (Fixture-State).events -ccontains $olderCheck } | Out-Null
    if ($PinnedPrimaryPlacement) {
        Unload-Prompt -Page personal -Action Cancel -BeforeDecision { if ((Saved-Workspace -Digest) -cne $before) { throw 'Workspace changed before the hidden Personal veto.' } }
    } else { Unload-Prompt personal Cancel }
    Wait-For 'browser after late veto' {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        [AvenPinnedInput]::GetForegroundWindow() -eq $owner -and [AvenPinnedInput]::IsWindowEnabled($owner)
    } | Out-Null
    $after = Fixture-State
    $afterWorkspace = if ($PinnedPrimaryPlacement) { Saved-Workspace -Digest } else { [IO.File]::ReadAllText($workspace) }
    if ($afterWorkspace -cne $before -or
        $after.events -ccontains "/event/retired/work/$newer/" -or
        $after.events -ccontains "/event/retired/personal/$older/") {
        throw 'The late veto altered the Workspace or retired a live page.'
    }
    if ((Field-Value (UIA-Item $work $editType)) -cne 'newer draft') { throw 'The newer draft did not survive.' }
    if ($PinnedPrimaryPlacement) {
        $heldFrame = [AvenPinnedInput]::PrimaryFrame($primary, $script:browser.Id)
        if (!$heldFrame.Equals($placement.cached_normal) -or !(Workspace-Placement (Saved-Workspace)).Equals($placement.resize.after)) {
            throw 'The late veto changed the live normal frame or saved placement.'
        }
        $requests = @($pages.requests | Where-Object { $_ -cne '/favicon.ico' })
        $placement.work_after_veto = Assert-SidebarWorkPage -Owner $primary -Expected $placement.trusted_work -Token $newer -Requests $requests
        $placement.veto = [ordered]@{ live_frame = $heldFrame; saved_frame = $placement.resize.after; workspace_digest = $afterWorkspace }
        $report.checks.Add('The hidden Personal veto preserved the durable frame, newer live frame and original Work viewport and draft.')
    }
    Show-Space -Key personal -Ordinal 1 -CurrentField $work
    if ((Field-Value (UIA-Item $personal $editType)) -cne 'older draft') { throw 'The older draft did not survive.' }
    Show-Space -Key work -Ordinal 2 -CurrentField $personal
    $loads = (Fixture-State).loads
    foreach ($key in @('personal', 'shared', 'work')) {
        if (($loads.$key -join ',') -cne ($pages.loads.$key -join ',')) { throw "$key reloaded during Space navigation." }
    }
    $report.checks.Add('Isolated profiles, same-profile sharing, and both drafts retained after a late veto.')

    if ($PinnedPrimaryPlacement) {
        if (![AvenPinnedInput]::MaximizePrimary($primary, $script:browser.Id)) { throw 'Could not maximize the exact fixture owner.' }
        Wait-For 'the exact primary maximized' { [AvenPinnedInput]::IsZoomed($primary) } | Out-Null
        $placement.maximized = [AvenPinnedInput]::PrimaryFrame($primary, $script:browser.Id)
        if ($placement.maximized.IsEmpty -or $placement.maximized.Equals($placement.cached_normal) -or
            !(Workspace-Placement (Saved-Workspace)).Equals($placement.resize.after)) {
            throw 'Maximize did not produce a transient frame with the previous durable placement.'
        }
    }
    Request-Close
    foreach ($page in @('work', 'personal')) {
        $pageCheck = if ($page -ceq 'work') { $newerCheck } else { $olderCheck }
        Wait-For 'the repeated unload check' { @((Fixture-State).events | Where-Object { $_ -ceq $pageCheck }).Count -ge 2 } | Out-Null
        if ($PinnedPrimaryPlacement) {
            Unload-Prompt -Page $page -Action Leave -BeforeDecision {
                if (![AvenPinnedInput]::IsZoomed($primary) -or !(Workspace-Placement (Saved-Workspace)).Equals($placement.resize.after)) {
                    throw 'The maximized browser wrote placement before all unload prompts approved.'
                }
            }
        } else { Unload-Prompt $page Leave }
    }
    if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) { throw 'Pinned browser did not quit cleanly.' }
    foreach ($proc in $report.processes) {
        $remaining = Get-CimInstance Win32_Process -Filter "ProcessId = $($proc.pid)"
        if ($remaining -and $remaining.CreationDate -eq $proc.created) { throw "Fixture process $($proc.pid) remained." }
    }
    if ($PinnedPrimaryPlacement) {
        $placement.approved_saved_frame = Workspace-Placement (Saved-Workspace)
        if (!$placement.approved_saved_frame.Equals($placement.cached_normal)) { throw 'Clean maximized quit did not save the last normal frame.' }
    }
    Start-Browser
    Marker work Work
    $saved = Saved-Workspace
    foreach ($key in @('personal', 'shared', 'work')) {
        $space = @($saved.spaces | Where-Object { $_.id -eq $script:seed.spaces.$key.id })
        if ($space.Count -ne 1 -or $space[0].selectedTabID -ne $script:seed.spaces.$key.selectedTabID) {
            throw "$key tab identity was not restored."
        }
    }
    if ($saved.selectedSpaceID -ne $script:seed.spaces.work.id) { throw 'Work selection was not restored.' }
    if ($PinnedPrimaryPlacement) {
        $reopened = $placement.openings[1]
        if (!$reopened.frame.Equals($placement.cached_normal) -or [AvenPinnedInput]::IsZoomed([IntPtr]$reopened.hwnd)) {
            throw 'The relaunched primary did not show the last normal frame restored after approved quit.'
        }
        if (@((Fixture-State).loads.work).Count -ne @($pages.loads.work).Count + 1) { throw 'The relaunched Work document did not load exactly once.' }
        Close-PlacementRestart
        $report.checks.Add('Approved quit while maximized saved the last normal frame and the next browser showed it as normal.')

        Seed-Placement $placement.seed $false
        Start-Browser
        $disabled = $placement.openings[2]
        $placement.disabled_default_frame = Placement-DefaultFrame $disabled.work_area $placementDpi
        if (!$disabled.frame.Equals($placement.disabled_default_frame) -or $disabled.frame.Equals($placement.seed) -or
            !$disabled.work_area.Equals($placementArea) -or $disabled.dpi -ne $placementDpi -or
            [AvenPinnedInput]::IsZoomed([IntPtr]$disabled.hwnd)) { throw 'Restore Session off did not use an ordinary default frame.' }
        Marker work Work
        Set-PlacementCache ([IntPtr]$disabled.hwnd) $placement.cached_normal
        if (!(Workspace-Placement (Saved-Workspace)).Equals($placement.seed)) { throw 'Restore Session off let a placement write through before quit.' }
        Close-PlacementRestart
        $placement.disabled_saved_frame = Workspace-Placement (Saved-Workspace)
        if (!$placement.disabled_saved_frame.Equals($placement.seed)) { throw 'Restore Session off replaced the saved frame on exit.' }
        $report.checks.Add('Restore Session off ignored the saved placement and left it intact after moving and quitting.')
        $report.status = 'passed'
        return
    }
    if ($PinnedSidebar) { Verify-RestoredPinnedSidebar }
    Show-Space -Key personal -Ordinal 1 -CurrentField $work
    Marker personal Personal
    $local = $script:seed.origin.Replace('127.0.0.1', 'localhost')
    Press '^t'
    Edit 'Search or Enter URL' ($local + '/must-not-reach')
    Press '{ENTER}'
    UIA-Item 'Search or Enter URL' $editType | Out-Null
    Press '{ESC}'
    Show-Space -Key work -Ordinal 2 -CurrentField $personal
    Press '^t'
    Edit 'Search or Enter URL' ($local + '/allowed')
    Press '{ENTER}'
    Wait-For 'allowed profile fixture request' { (Fixture-State).requests -ccontains '/allowed' } | Out-Null
    if ((Fixture-State).requests -ccontains '/must-not-reach') {
        throw 'The wrong-profile command made a request.'
    }
    Request-Close
    if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) { throw 'Relaunched browser did not quit cleanly.' }
    $report.checks.Add('Approved close ended the browser and children. Relaunch restored IDs and markers, and the direct profile gate blocked the wrong request.')
    $report.status = 'passed'
} catch {
    $report.error = $_.Exception.Message
    if ($PinnedCase) { $report.status = 'failed' }
    if ($PinnedSidebarReorder) {
        $phase = if ($report.pinned_sidebar_reorder) { [string]$report.pinned_sidebar_reorder.phase } else { 'startup' }
        $report.reorder_error = [ordered]@{ phase = $phase; script_line = [int]$_.InvocationInfo.ScriptLineNumber }
    }
    throw
} finally {
    $hadTestError = $report.Contains('error')
    function Stop-OwnedFixtureProcesses($Fixture, $Browser) {
        $retired = $true
        $firstError = $null
        $errors = [Collections.Generic.List[object]]::new()
        # Scriptblock callers can have a separate local $browser. Never infer
        # retirement from that null local while the retained launch is live.
        $boundBrowser = $script:retainedPinnedCaseBrowser
        if ($null -eq $boundBrowser) { $boundBrowser = $script:browser }
        if ($null -eq $Browser) { $Browser = $boundBrowser }
        foreach ($candidate in @($boundBrowser, $Browser)) {
            if ($null -eq $candidate) { continue }
            try {
                if (!$candidate.HasExited) { throw 'The retained browser is live; preserve its fixture and profile.' }
                $exit = $candidate.get_ExitCode()
                if ($null -eq $exit -or $exit.GetType().FullName -cne 'System.Int32' -or $exit -ne 0) {
                    throw 'Normal typed browser exit is unconfirmed; preserve its fixture and profile.'
                }
            } catch {
                $errors.Add(@{role='browser';error=$_.Exception.GetBaseException().Message})
                return [pscustomobject]@{retired=$false;errors=$errors.ToArray();failure=$_}
            }
        }
        # Only the retained handles created by this run are eligible for termination.
        foreach ($entry in @(@{role='fixture';process=$Fixture;wait_ms=4000},
                             @{role='browser';process=$Browser;wait_ms=5000})) {
            if ($null -eq $entry.process) { continue }
            try {
                if (!$entry.process.HasExited) {
                    if ($entry.role -ceq 'browser') { throw 'A live browser is preserved without forced termination.' }
                    $entry.process.Kill()
                }
                if (!$entry.process.WaitForExit($entry.wait_ms) -or !$entry.process.HasExited) {
                    throw ('The owned '+$entry.role+' process did not retire within its cleanup bound.')
                }
            } catch {
                $retired = $false
                if (!$firstError) { $firstError = $_ }
                $errors.Add(@{role=$entry.role;error=$_.Exception.GetBaseException().Message})
            }
        }
        [pscustomobject]@{retired=$retired;errors=$errors.ToArray();failure=$firstError}
    }
    if ($fixture -and $script:seed) {
        try { if (!$fixture.HasExited) { $report.fixture = Fixture-State } }
        catch { $report.fixture_error = $_.Exception.Message }
    }
    $ownedCleanup = Stop-OwnedFixtureProcesses $fixture $browser
    if ($PinnedCase -ceq 'MultiWindow' -and $script:multiWindowProcesses) {
        foreach ($retained in $script:multiWindowProcesses) {
            if ([object]::ReferenceEquals($retained,$browser)) { continue }
            $earlier=Stop-OwnedFixtureProcesses $null $retained
            if (!$earlier.retired) {
                $ownedCleanup.retired=$false
                $ownedCleanup.errors=@($ownedCleanup.errors)+@($earlier.errors)
                if (!$ownedCleanup.failure) { $ownedCleanup.failure=$earlier.failure }
            }
        }
    }
    if (!$ownedCleanup.retired) {
        $report.status = 'failed'
        $report.process_cleanup_errors = $ownedCleanup.errors
        $report.profile_retained = $true
        if (!$hadTestError) { $report.error = $ownedCleanup.failure.Exception.Message }
    }
    if ($PinnedCase -and !$SelfTest -and $report.stage_before -and !$report.stage_after) {
        try {
            $report.stage_after = Read-RegularChildStage -ReceiptPath $receiptPath -StageRoot $stage -ExpectedArchitecture $Architecture -ExpectedDigest $PinnedStageReceiptSha256
        } catch {
            $report.status = 'failed'
            $report.runtime_error = $_.Exception.Message
        }
    }
    $log = Join-Path $temp 'chrome_debug.log'
    if (!$PinnedCase -and (Test-Path -LiteralPath $log)) { Copy-Item -LiteralPath $log -Destination $run }
    if ($PinnedCase -ceq 'QuickView' -and !$SelfTest -and $report.Contains('error')) {
        try {
            $qvLogObservation=[ordered]@{scan_limit=262144;record_limit=32;records=@();scanned_bytes=0;
                prefix_truncated=$false;records_truncated=$false;invalid_marker_lines=0}
            $report.quick_view_admission_log=$qvLogObservation
            if(!$ownedCleanup.retired){$qvLogObservation.skipped='owned_processes_not_retired'}
            elseif(!(Test-Path -LiteralPath $log)){$qvLogObservation.skipped='log_absent'}
            else {
                $qvLogStream=[IO.File]::Open($log,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                try {
                    $qvLogOffset=[Math]::Max([long]0,$qvLogStream.Length-$qvLogObservation.scan_limit)
                    $qvLogObservation.prefix_truncated=$qvLogOffset -gt 0
                    $null=$qvLogStream.Seek($qvLogOffset,[IO.SeekOrigin]::Begin)
                    $qvLogBuffer=[byte[]]::new($qvLogObservation.scan_limit)
                    while($qvLogObservation.scanned_bytes -lt $qvLogBuffer.Length) {
                        $qvLogRead=$qvLogStream.Read($qvLogBuffer,$qvLogObservation.scanned_bytes,$qvLogBuffer.Length-$qvLogObservation.scanned_bytes)
                        if(!$qvLogRead){break}
                        $qvLogObservation.scanned_bytes+=$qvLogRead
                    }
                } finally {$qvLogStream.Dispose()}
                $qvLogLines=[Text.Encoding]::UTF8.GetString($qvLogBuffer,0,$qvLogObservation.scanned_bytes) -split '\r?\n'
                $qvLogRecords=[Collections.Generic.List[string]]::new()
                for($qvLogLineIndex=$(if($qvLogOffset -gt 0){1}else{0});$qvLogLineIndex -lt $qvLogLines.Count;$qvLogLineIndex++) {
                    $qvLogMarker=$qvLogLines[$qvLogLineIndex].IndexOf('AVEN_QV_ADMIT ')
                    if($qvLogMarker -lt 0){continue}
                    $qvLogEntry=$qvLogLines[$qvLogLineIndex].Substring($qvLogMarker)
                    if($qvLogEntry -cnotmatch '^AVEN_QV_ADMIT(?: [a-z_]+=-?[0-9]+)+$'){$qvLogObservation.invalid_marker_lines++;continue}
                    if($qvLogRecords.Count -eq $qvLogObservation.record_limit){$qvLogObservation.records_truncated=$true;break}
                    $qvLogRecords.Add($qvLogEntry)
                }
                $qvLogObservation.records=$qvLogRecords.ToArray()
            }
        } catch {
            try { $report.quick_view_admission_observation_error = $_.Exception.GetBaseException().GetType().FullName }
            catch { Write-Warning 'Could not record the Quick View admission observation failure.' -WarningAction Continue }
        }
    }
    if (($PinnedSidebarPin -or $PinnedSidebarReorder) -and !$SelfTest) {
        $dragLog = [ordered]@{diagnostic=$true;timing_qualified=$false;scan_limit=131072;record_limit=128;launches=@()}
        $report.sidebar_publication_log = $dragLog
        $dragLogRecords = 0
        foreach ($retained in $script:sidebarPublishStderr) {
            $observation = [ordered]@{pid=$retained.pid;created_utc=$retained.created_utc;creation_ticks=$retained.creation_ticks;
                leaf=$retained.leaf;identity_error_type=$retained.identity_error_type;records=@();scanned_bytes=0;prefix_truncated=$false;records_truncated=$false;producer_truncated=$false;invalid_marker_lines=0}
            $dragLog.launches += $observation
            try {
                if (!$ownedCleanup.retired) { $observation.skipped='owned_processes_not_retired';continue }
                if (!$retained.created_utc -or !$retained.creation_ticks) { $observation.skipped='launch_identity_unavailable';continue }
                if ($retained.process.Id -ne $retained.pid -or !$retained.process.HasExited -or
                    $retained.process.StartTime.ToUniversalTime().ToString('o') -cne $retained.created_utc) {
                    $observation.skipped='retained_process_identity_or_retirement_refused';continue
                }
                $observation.retained_process_retired=$true
                $stderrPath = Join-Path $temp $retained.leaf
                if (!(Test-Path -LiteralPath $stderrPath)) { $observation.skipped='log_absent';continue }
                $stderrFile = Get-Item -LiteralPath $stderrPath -Force
                if ($stderrFile -isnot [IO.FileInfo] -or ($stderrFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    $observation.skipped='log_not_plain_file';continue
                }
                $stream = [IO.File]::Open($stderrPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                try {
                    $offset=[Math]::Max([long]0,$stream.Length-$dragLog.scan_limit)
                    $observation.prefix_truncated=$offset -gt 0
                    $null=$stream.Seek($offset,[IO.SeekOrigin]::Begin)
                    $buffer=[byte[]]::new($dragLog.scan_limit)
                    while ($observation.scanned_bytes -lt $buffer.Length) {
                        $read=$stream.Read($buffer,$observation.scanned_bytes,$buffer.Length-$observation.scanned_bytes)
                        if (!$read) { break }
                        $observation.scanned_bytes+=$read
                    }
                } finally { $stream.Dispose() }
                $lines=[Text.Encoding]::UTF8.GetString($buffer,0,$observation.scanned_bytes) -split '\r?\n'
                $records=[Collections.Generic.List[string]]::new()
                for ($index=$(if($offset -gt 0){1}else{0});$index -lt ($lines.Count-1);$index++) {
                    $line=$lines[$index]
                    if (!$line.StartsWith('AVEN_SIDEBAR_PUBLISH ',[StringComparison]::Ordinal) -and
                        !$line.StartsWith('AVEN_PINNED_SIDEBAR ',[StringComparison]::Ordinal)) { continue }
                    if ($line.Length -gt 256 -or
                        ($line -cnotmatch '^AVEN_SIDEBAR_PUBLISH stage=[0-9]{1,3} kind=[0-9]{1,10} index=-?[0-9]{1,20} count=-?[0-9]{1,20}$' -and
                         $line -cnotmatch '^AVEN_PINNED_SIDEBAR stage=[0-9]{1,3} reason=[0-9]{1,3} count=[0-9]{1,20} targets=[0-9]{1,20} actions=[01] hresult=[0-9]{1,10} value=[0-9]{1,20}$')) {
                        $observation.invalid_marker_lines++;continue
                    }
                    if ($line -ceq 'AVEN_SIDEBAR_PUBLISH stage=99 kind=0 index=0 count=0' -or
                        $line -ceq 'AVEN_PINNED_SIDEBAR stage=99 reason=0 count=0 targets=0 actions=0 hresult=0 value=0') {
                        $observation.producer_truncated=$true
                    }
                    if ($dragLogRecords -eq $dragLog.record_limit) { $observation.records_truncated=$true;break }
                    $records.Add($line);$dragLogRecords++
                }
                $observation.records=$records.ToArray()
            } catch { $observation.error_type=$_.Exception.GetBaseException().GetType().FullName }
        }
    }
    $verifyPrivateProfile = ($PinnedPrivateSubmitFocus -or $PinnedCase) -and !$SelfTest -and $report.status -ceq 'passed'
    if ($PinnedCase -ceq 'Settings' -and $SettingsCapability -ceq 'NativeSearch' -and
        !$SelfTest -and $report.status -ceq 'inconclusive') { $verifyPrivateProfile = $true }
    if ($PinnedCase -ceq 'QuickView' -and !$SelfTest -and $report.status -ceq 'inconclusive') {
        $verifyPrivateProfile = $true
    }
    if ($PinnedCase -ceq 'MultiWindow' -and !$SelfTest -and $report.status -ceq 'inconclusive') {
        $verifyPrivateProfile = $true
    }
    if ($PinnedCase -ceq 'SplitDrag' -and !$SelfTest -and $report.status -ceq 'inconclusive') {
        $verifyPrivateProfile = $true
    }
    if ($PinnedCase -ceq 'SpaceEditor' -and !$SelfTest -and $report.status -ceq 'inconclusive') {
        $verifyPrivateProfile = $true
    }
    if ($PinnedCase -ceq 'Private' -and !$SelfTest) { $verifyPrivateProfile = $true }
    $privateCleanupError = $null
    if ($verifyPrivateProfile) {
        try {
            if (!$ownedCleanup.retired) { throw 'Owned process retirement is unconfirmed; the disposable profile is retained.' }
            if ($fixture -and !$fixture.WaitForExit(4000)) { throw 'The loopback fixture still owns its disposable directory.' }
            if ($PinnedCase -ceq 'Private') {
                $profileOwners = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='chrome.exe'" |
                    Where-Object { $_.ExecutablePath -ieq $exe -and $_.CommandLine -and $_.CommandLine.Contains($data) })
                if (!$report.private_fixture_disposed -or ($browser -and !$browser.HasExited) -or $profileOwners.Count) {
                    throw 'The exact private browser, profile owner or loopback fixture has not retired.'
                }
            }
            if ($PinnedCase -ceq 'MultiWindow') {
                $profileOwners=@(Get-CimInstance -ClassName Win32_Process -Filter "Name='chrome.exe'" |
                    Where-Object { $_.ExecutablePath -ieq $exe -and $_.CommandLine -and $_.CommandLine.Contains($data) })
                if ($profileOwners.Count -or @($script:multiWindowProcesses | Where-Object { !$_.HasExited }).Count) {
                    throw 'An owned MultiWindow browser/profile process has not retired.'
                }
            }
            if ($PinnedCase -ceq 'SpaceEditor') {
                $editorProfileOwners=@(Get-CimInstance -ClassName Win32_Process -Filter "Name='chrome.exe'" |
                    Where-Object { $_.ExecutablePath -ieq $exe -and $_.CommandLine -and $_.CommandLine.Contains($data) })
                if ($editorProfileOwners.Count -or ($browser -and !$browser.HasExited)) {
                    throw 'An owned SpaceEditor browser/profile process has not retired.'
                }
            }
            Remove-Item -LiteralPath $temp -Recurse -Force
            if (Test-Path -LiteralPath $temp) { throw 'The disposable private fixture profile still exists.' }
            if ($PinnedCase) { $report.profile_retired = $true }
            else { $report.pinned_private_submit_focus.profile_retired = $true }
        } catch {
            $privateCleanupError = $_
            $report.status = 'failed'
            if ($report.Contains('error')) { $report.cleanup_error = $_.Exception.Message }
            else { $report.error = $_.Exception.Message }
        }
    }
    if (!$SelfTest) {
        $report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding UTF8
    }
    if (!$verifyPrivateProfile -and $ownedCleanup.retired) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
    if (!$hadTestError) {
        if ($ownedCleanup.failure) { throw $ownedCleanup.failure }
        if ($privateCleanupError) { throw $privateCleanupError }
    }
}
