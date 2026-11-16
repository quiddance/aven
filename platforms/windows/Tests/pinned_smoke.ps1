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
    [switch]$TestRendererSidebarShortcut,
    [switch]$TestSidebarPointer,
    [switch]$PinnedSpaceEditor,
    [switch]$PinnedPrimaryPlacement,
    [switch]$PinnedRegularChild,
    [string]$PinnedStageReceipt
)

$ErrorActionPreference = 'Stop'
if ($PinnedSidebar -and $PinnedReturn) { throw 'Run the sidebar disclosure and pinned Return checks separately.' }
if ($PinnedSidebarPreferences -and ($PinnedSidebar -or $PinnedReturn)) { throw 'Run sidebar preferences in a separate invocation.' }
if ($TestRendererSidebarShortcut -and !$PinnedSidebarPreferences) { throw 'The renderer shortcut check requires -PinnedSidebarPreferences.' }
if ($TestSidebarPointer -and !$PinnedSidebarPreferences) { throw 'The sidebar pointer check requires -PinnedSidebarPreferences.' }
if ($PinnedSpaceEditor -and ($PinnedSidebar -or $PinnedReturn -or $PinnedSidebarPreferences)) {
    throw 'Run the Space editor check in a separate invocation.'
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
    ($PinnedStageReceipt -and !$PinnedRegularChild)) {
    throw 'Pass the reviewed stage receipt with -PinnedStageReceipt for the linked -PinnedRegularChild run.'
}
$fixtureModule = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\linux\Tests\pinned_smoke.py')).ProviderPath
if (!$SelfTest) {
    $run = Join-Path $OutputRoot ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff') + '-pinned')
    New-Item -ItemType Directory -Path $run | Out-Null
}
$temp = Join-Path ([IO.Path]::GetTempPath()) ('aven-pinned-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
$data = Join-Path $temp 'browser'
New-Item -ItemType Directory -Path $data | Out-Null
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
if ($PinnedSidebar) { $report.pinned_sidebar_requested = $true }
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
$browserModules = @('chrome.dll', 'AvenWinUI.dll', 'AvenCoreDesktopBridge.dll')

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
import importlib.util
import json
import sys
from contextlib import ExitStack
from pathlib import Path
from threading import Event

spec = importlib.util.spec_from_file_location("pinned_fixture", sys.argv[1])
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)
sidebar_enabled = "sidebar" in sys.argv[4:]
return_enabled = "return" in sys.argv[4:]
preferences_enabled = "sidebar-preferences" in sys.argv[4:]
shortcut_enabled = "renderer-sidebar-shortcut" in sys.argv[4:]
pointer_enabled = "sidebar-pointer" in sys.argv[4:]
editor_enabled = "space-editor" in sys.argv[4:]
home_path = "/pinned-return-home"
release_path = "/release-pinned-return"

class ReportingFixture(fixture.Fixture):
    def do_GET(self):
        if self.path == "/smoke-results":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            report = {
                "requests": self.server.requests,
                "loads": self.server.loads,
                "events": self.server.events,
            }
            if return_enabled:
                report["return_released"] = self.server.return_gate.is_set()
            self.wfile.write(json.dumps(report).encode())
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
    if return_enabled:
        server.return_gate = Event()
    origin = fixture.origin_for(server)
    personal_origin = None
    if sys.argv[3] == "distinct":
        personal = stack.enter_context(fixture.fixture_server(server))
        stack.callback(personal.shutdown)
        personal_origin = fixture.origin_for(personal)
    spaces = fixture.seed_workspace(root / "browser", origin, personal_origin=personal_origin)
    if sidebar_enabled:
        work = spaces["work"]
        folder = fixture.fixture_id()
        work["folders"] = [{"id": folder, "name": "Sidebar Reading Folder", "collapsed": False}]
        work["pinsCollapsed"] = False
        draft = work["tabs"][0]
        draft.update(pinned=True, pinnedURL=draft["url"], pinnedTitle="Sidebar Draft Pin", folderID=folder)
        for title, route, essential in (("Sidebar Essential", "/sidebar-essential", True),
                                        ("Sidebar Root Pin", "/sidebar-root-pin", False)):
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
    if sidebar_enabled or return_enabled or preferences_enabled or editor_enabled:
        snapshot = root / "browser" / "Default" / "Workspace.json"
        saved = json.loads(snapshot.read_text(encoding="utf-8"))
        saved["spaces"] = list(spaces.values())
        if preferences_enabled:
            saved.update(sidebarVisible=False, sidebarPosition="right")
        if editor_enabled:
            saved["backgroundOpacity"] = 0.42
        snapshot.write_text(json.dumps(saved), encoding="utf-8")
    ready = root / "ready.tmp"
    ready.write_text(json.dumps({"origin": origin, "spaces": spaces}), encoding="utf-8")
    ready.replace(root / "ready.json")
    server.serve_forever()
'@ | Set-Content -LiteralPath $fixtureHost -Encoding ASCII

    Add-Type -AssemblyName @('UIAutomationClient', 'UIAutomationTypes', 'System.Windows.Forms', 'System.Drawing')
    Add-Type -ReferencedAssemblies @('System.dll', 'System.Drawing.dll') -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
public static class AvenPinnedInput {
    private static bool dragHeld;
    [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool IsWow64Process2(IntPtr process, out ushort processMachine, out ushort nativeMachine);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr first, IntPtr second);
    [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint command);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr window, uint flags);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out NativeRect rect);
    [DllImport("user32.dll")] private static extern bool IsChild(IntPtr parent, IntPtr window);
    [DllImport("user32.dll")] private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, NativeInput[] inputs, int size);
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPhysicalPoint(Point point);
    [DllImport("user32.dll")] private static extern bool SetPhysicalCursorPos(int x, int y);
    [DllImport("user32.dll")] private static extern bool GetPhysicalCursorPos(out Point point);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr window, EnumWindow callback, IntPtr value);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int length);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindow callback, IntPtr value);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(Point point, uint flags);
    [DllImport("user32.dll", ExactSpelling = true)] private static extern bool GetMonitorInfoW(IntPtr monitor, ref MonitorInfo info);
    [DllImport("user32.dll")] private static extern uint GetDpiForSystem();
    [DllImport("user32.dll")] private static extern IntPtr GetWindowDpiAwarenessContext(IntPtr window);
    [DllImport("user32.dll")] private static extern bool AreDpiAwarenessContextsEqual(IntPtr first, IntPtr second);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr window, IntPtr after,
        int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll", ExactSpelling = true)] private static extern IntPtr SendMessageTimeoutW(IntPtr window, uint message,
        IntPtr first, IntPtr second, uint flags, uint timeout, out IntPtr result);
    private delegate bool EnumWindow(IntPtr window, IntPtr value);
    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfo { public int Size; public NativeRect Bounds, Work; public uint Flags; }
    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public int CaretLeft, CaretTop, CaretRight, CaretBottom;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct NativeInput { public uint Type; public InputData Data; }
    [StructLayout(LayoutKind.Explicit)]
    private struct InputData {
        [FieldOffset(0)] public MouseInput Mouse;
        [FieldOffset(0)] public KeyboardInput Keyboard;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput {
        public int X, Y;
        public uint Data, Flags, Time;
        public UIntPtr Extra;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardInput {
        public ushort Key, Scan;
        public uint Flags, Time;
        public UIntPtr Extra;
    }
    public static ushort NativeMachine() {
        ushort processMachine, nativeMachine;
        if (!IsWow64Process2(GetCurrentProcess(), out processMachine, out nativeMachine)) {
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        }
        return nativeMachine;
    }
    public static int Owner(IntPtr hwnd) {
        int pid;
        GetWindowThreadProcessId(hwnd, out pid);
        return pid;
    }
    public static IntPtr ModalOwner(IntPtr dialog) {
        return GetWindow(dialog, 4);  // GW_OWNER
    }
    public static string ClassName(IntPtr hwnd) {
        var name = new StringBuilder(128);
        return GetClassName(hwnd, name, name.Capacity) > 0 ? name.ToString() : "";
    }
    public static IntPtr FocusedWindow(IntPtr owner) {
        int pid;
        uint thread = GetWindowThreadProcessId(owner, out pid);
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        return thread != 0 && GetGUIThreadInfo(thread, ref info) ? info.Focus : IntPtr.Zero;
    }
    public static IntPtr DirectChild(IntPtr owner, IntPtr window) {
        if (!IsChild(owner, window)) return IntPtr.Zero;
        IntPtr parent = GetParent(window);
        while (parent != owner && parent != IntPtr.Zero) {
            window = parent;
            parent = GetParent(window);
        }
        return parent == owner && IsWindowVisible(window) ? window : IntPtr.Zero;
    }
    private static NativeInput Key(ushort key, bool up) {
        return new NativeInput { Type = 1, Data = new InputData {
            Keyboard = new KeyboardInput { Key = key, Flags = up ? 2u : 0u },
        } };
    }
    public static void PressTab(IntPtr owner, int pid, IntPtr focus, bool reverse) {
        PressKey(owner, pid, focus, 0x09, reverse ? (ushort)0xA0 : (ushort)0);
    }
    public static void PressEnter(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x0D, 0);
    }
    public static void PressSpace(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x20, 0);
    }
    public static void PressContextMenu(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x79, 0xA0);
    }
    public static void PressControlS(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x53, 0xA2);
    }
    public static void PressControlL(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x4C, 0xA2);
    }
    public static void PressControlN(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x4E, 0xA2);
    }
    public static void PressLowercase(IntPtr owner, int pid, IntPtr focus, char letter) {
        if (letter < 'a' || letter > 'z') throw new ArgumentException("Expected a lowercase ASCII key.");
        PressKey(owner, pid, focus, (ushort)Char.ToUpperInvariant(letter), 0);
    }
    public static void PressEscape(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x1B, 0);
    }
    private static void PressKey(IntPtr owner, int pid, IntPtr focus, ushort key, ushort modifier) {
        foreach (int held in new int[] { key, 0x10, 0x11, 0x12, 0x5B, 0x5C }) {
            if ((GetAsyncKeyState(held) & 0x8000) != 0)
                throw new InvalidOperationException("The requested key or a modifier is already held.");
        }
        var events = modifier != 0
            ? new[] { Key(modifier, false), Key(key, false), Key(key, true), Key(modifier, true) }
            : new[] { Key(key, false), Key(key, true) };
        int size = Marshal.SizeOf(typeof(NativeInput));
        if (GetForegroundWindow() != owner || Owner(owner) != pid || FocusedWindow(owner) != focus)
            throw new InvalidOperationException("The exact pinned window lost foreground or focus before key input.");
        uint sent = SendInput((uint)events.Length, events, size);
        if (sent != events.Length) {
            int error = Marshal.GetLastWin32Error();
            if (sent == (modifier != 0 ? 2u : 1u)) SendInput(1, new[] { Key(key, true) }, size);
            if (modifier != 0 && sent > 0) SendInput(1, new[] { Key(modifier, true) }, size);
            throw new InvalidOperationException("Incomplete native key input: " + sent + " events, error " + error);
        }
    }
    public static IntPtr[] ChromiumChildren(IntPtr window, int pid) {
        var children = new List<IntPtr>();
        EnumChildWindows(window, delegate(IntPtr child, IntPtr value) {
            if (Owner(child) == pid && IsWindowVisible(child) &&
                ClassName(child).StartsWith("Chrome_", StringComparison.Ordinal)) {
                children.Add(child);
            }
            return true;
        }, IntPtr.Zero);
        return children.ToArray();
    }
    private static IntPtr OwnedHit(IntPtr owner, int pid, int x, int y, bool allowPopup) {
        IntPtr foreground = GetForegroundWindow();
        if (Owner(owner) != pid || !IsWindowEnabled(foreground) ||
            (foreground != owner && (!allowPopup || Owner(foreground) != pid || GetAncestor(foreground, 3) != owner)))
            return IntPtr.Zero;
        IntPtr target = WindowFromPhysicalPoint(new Point(x, y));
        return Owner(target) == pid && GetAncestor(target, 3) == owner ? target : IntPtr.Zero;
    }
    public static IntPtr PageHit(IntPtr owner, int pid, int x, int y) {
        if (GetForegroundWindow() != owner || Owner(owner) != pid || !IsWindowEnabled(owner))
            return IntPtr.Zero;
        IntPtr target = WindowFromPhysicalPoint(new Point(x, y));
        IntPtr child = DirectChild(owner, target);
        return child != IntPtr.Zero && Owner(target) == pid && Owner(child) == pid &&
            ClassName(child).StartsWith("Chrome_", StringComparison.Ordinal) ? child : IntPtr.Zero;
    }
    public static IntPtr IslandHit(IntPtr owner, int pid, int x, int y) {
        IntPtr child = DirectChild(owner, OwnedHit(owner, pid, x, y, false));
        return child != IntPtr.Zero && Owner(child) == pid && ClassName(child) == "Microsoft.UI.Content.DesktopChildSiteBridge"
            ? child : IntPtr.Zero;
    }
    public static Rectangle ViewportBounds(IntPtr owner, int pid, IntPtr viewport) {
        IntPtr savedDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (savedDpi == IntPtr.Zero) throw new InvalidOperationException("Cannot use physical viewport coordinates.");
        try {
            NativeRect rect;
            if (GetForegroundWindow() != owner || Owner(owner) != pid || !IsWindowEnabled(owner) ||
                viewport == IntPtr.Zero || Owner(viewport) != pid || DirectChild(owner, viewport) != viewport ||
                !ClassName(viewport).StartsWith("Chrome_", StringComparison.Ordinal) || !GetWindowRect(viewport, out rect) ||
                rect.Right <= rect.Left || rect.Bottom <= rect.Top)
                throw new InvalidOperationException("Cannot read the exact owned Chromium viewport bounds.");
            return Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom);
        } finally { SetThreadDpiAwarenessContext(savedDpi); }
    }
    public static Bitmap CapturePage(IntPtr owner, int pid, IntPtr viewport, Rectangle area) {
        if (viewport == IntPtr.Zero) throw new InvalidOperationException("An owned Chromium viewport is required.");
        var points = new[] { new Point(area.Left, area.Top), new Point(area.Right - 1, area.Top),
            new Point(area.Left, area.Bottom - 1), new Point(area.Right - 1, area.Bottom - 1),
            new Point(area.Left + area.Width / 2, area.Top + area.Height / 2) };
        IntPtr savedDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (savedDpi == IntPtr.Zero) throw new InvalidOperationException("Cannot use physical capture coordinates.");
        Bitmap image = null;
        try {
            foreach (var point in points)
                if (PageHit(owner, pid, point.X, point.Y) != viewport)
                    throw new InvalidOperationException("The capture is outside the owned Chromium viewport.");
            image = new Bitmap(area.Width, area.Height);
            using (var graphics = Graphics.FromImage(image))
                graphics.CopyFromScreen(area.Location, Point.Empty, area.Size);
            foreach (var point in points)
                if (PageHit(owner, pid, point.X, point.Y) != viewport)
                    throw new InvalidOperationException("Chromium lost ownership during capture.");
            return image;
        } catch {
            if (image != null) image.Dispose();
            throw;
        } finally { SetThreadDpiAwarenessContext(savedDpi); }
    }
    private static NativeInput Mouse(uint flags) {
        return new NativeInput { Type = 0, Data = new InputData { Mouse = new MouseInput { Flags = flags } } };
    }
    private static void RequireIdleMouse() {
        foreach (int key in new int[] { 1, 2, 4, 0x10, 0x11, 0x12, 0x5B, 0x5C }) {
            if ((GetAsyncKeyState(key) & 0x8000) != 0)
                throw new InvalidOperationException("A mouse button or modifier is already held.");
        }
    }
    private static void MovePointer(IntPtr owner, int pid, int x, int y, bool allowPopup) {
        Point cursor;
        if (OwnedHit(owner, pid, x, y, allowPopup) == IntPtr.Zero || !SetPhysicalCursorPos(x, y) ||
            !GetPhysicalCursorPos(out cursor) || cursor.X != x || cursor.Y != y ||
            OwnedHit(owner, pid, x, y, allowPopup) == IntPtr.Zero)
            throw new InvalidOperationException("The exact pinned window does not own the pointer target.");
    }
    public static void MoveOwnedPointer(IntPtr owner, int pid, int x, int y, bool allowPopup) {
        RequireIdleMouse();
        MovePointer(owner, pid, x, y, allowPopup);
    }
    public static void ClickPage(IntPtr owner, int pid, IntPtr viewport, int x, int y) {
        ClickOwned(owner, pid, viewport, x, y, false);
    }
    public static void ClickIsland(IntPtr owner, int pid, IntPtr island, int x, int y) {
        ClickOwned(owner, pid, island, x, y, true);
    }
    private static void ClickOwned(IntPtr owner, int pid, IntPtr surface, int x, int y, bool island) {
        RequireIdleMouse();
        Func<IntPtr> hit = () => island ? IslandHit(owner, pid, x, y) : PageHit(owner, pid, x, y);
        Point cursor;
        if (surface == IntPtr.Zero || hit() != surface || !SetPhysicalCursorPos(x, y) ||
            !GetPhysicalCursorPos(out cursor) || cursor.X != x || cursor.Y != y || hit() != surface) {
            throw new InvalidOperationException(island ? "The exact WinUI sidebar lost the click target before input."
                : "The exact Chromium page lost the pointer target before input.");
        }
        var events = new[] { Mouse(2), Mouse(4) };
        int size = Marshal.SizeOf(typeof(NativeInput));
        uint sent = SendInput((uint)events.Length, events, size);
        if (sent != events.Length) {
            int error = Marshal.GetLastWin32Error();
            if (sent == 1) SendInput(1, new[] { Mouse(4) }, size);
            throw new InvalidOperationException("Incomplete native mouse input: " + sent + " events, error " + error);
        }
    }
    public static void BeginSidebarDrag(IntPtr owner, int pid, IntPtr island, int x, int y) {
        RequireIdleMouse();
        Point cursor;
        if (dragHeld || island == IntPtr.Zero || IslandHit(owner, pid, x, y) != island || !GetPhysicalCursorPos(out cursor) ||
            cursor.X != x || cursor.Y != y)
            throw new InvalidOperationException("The exact WinUI divider lost its pointer target before press.");
        HoldOwnedDrag();
    }
    private static void HoldOwnedDrag() {
        dragHeld = SendInput(1, new[] { Mouse(2) }, Marshal.SizeOf(typeof(NativeInput))) == 1;
        if (!dragHeld) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
    }
    public static void ReleaseOwnedDrag() {
        if (!dragHeld) return;
        var release = new[] { Mouse(4) };
        int size = Marshal.SizeOf(typeof(NativeInput));
        if (SendInput(1, release, size) != 1 && SendInput(1, release, size) != 1)
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        dragHeld = false;
    }
    public static void ReleaseSidebarDrag() { ReleaseOwnedDrag(); }
    public static void MoveSidebarDrag(IntPtr owner, int pid, int x, int y) {
        if (!dragHeld || (GetAsyncKeyState(1) & 0x8000) == 0)
            throw new InvalidOperationException("The fixture's divider drag lost its held button.");
        MovePointer(owner, pid, x, y, false);
    }

    private static bool IsPrimaryIsland(IntPtr owner, int pid) {
        return owner != IntPtr.Zero && Owner(owner) == pid && GetAncestor(owner, 2) == owner &&
            ClassName(owner) == "AvenPrimaryIslandWindow" && IsWindowVisible(owner);
    }
    public static IntPtr VisiblePrimary(int pid) {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr candidate, IntPtr unused) {
            if (!IsPrimaryIsland(candidate, pid)) return true;
            found = candidate;
            return false;
        }, IntPtr.Zero);
        return found;
    }
    public static IntPtr[] VisibleRegularChildren(int pid) {
        var found = new List<IntPtr>();
        EnumWindows(delegate(IntPtr candidate, IntPtr unused) {
            if (Owner(candidate) == pid && IsWindowVisible(candidate) &&
                ClassName(candidate) == "AvenRegularChildIslandWindow" &&
                GetAncestor(candidate, 2) == candidate) {
                found.Add(candidate);
            }
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
    private static IntPtr UsePhysicalCoordinates() {
        IntPtr saved = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (saved == IntPtr.Zero) throw new InvalidOperationException("Cannot use physical placement coordinates.");
        return saved;
    }
    public static Rectangle PrimaryFrame(IntPtr owner, int pid) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            NativeRect rect;
            if (IsPrimaryIsland(owner, pid) && GetWindowRect(owner, out rect) &&
                rect.Left < rect.Right && rect.Top < rect.Bottom)
                return Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom);
            return Rectangle.Empty;
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static Rectangle WorkArea(IntPtr owner) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            IntPtr monitor = owner == IntPtr.Zero ? MonitorFromPoint(Point.Empty, 1) : MonitorFromWindow(owner, 0);
            var info = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
            if (monitor == IntPtr.Zero || !GetMonitorInfoW(monitor, ref info))
                throw new InvalidOperationException("Cannot read the fixture monitor work area.");
            return Rectangle.FromLTRB(info.Work.Left, info.Work.Top, info.Work.Right, info.Work.Bottom);
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static uint PrimaryMonitorDpi() {
        IntPtr saved = UsePhysicalCoordinates();
        try { return GetDpiForSystem(); }
        finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static bool PrimaryIsPerMonitorV2(IntPtr owner) {
        return AreDpiAwarenessContextsEqual(GetWindowDpiAwarenessContext(owner), new IntPtr(-4));
    }
    private static bool OwnsNormalPrimary(IntPtr owner, int pid) {
        return IsPrimaryIsland(owner, pid) && GetForegroundWindow() == owner &&
            IsWindowEnabled(owner) && !IsZoomed(owner) && !IsIconic(owner);
    }
    public static int PrimaryHit(IntPtr owner, int pid, int x, int y) {
        if (!OwnsNormalPrimary(owner, pid) || x < short.MinValue || x > short.MaxValue ||
            y < short.MinValue || y > short.MaxValue)
            return 0;
        IntPtr point = new IntPtr(unchecked((int)(((uint)y << 16) | ((uint)x & 0xffff))));
        IntPtr result;
        IntPtr saved = UsePhysicalCoordinates();
        try {
            if (OwnedHit(owner, pid, x, y, false) == IntPtr.Zero) return 0;
            return SendMessageTimeoutW(owner, 0x0084, IntPtr.Zero, point, 2, 200, out result) != IntPtr.Zero
                ? result.ToInt32() : 0;
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static void BeginPlacementDrag(IntPtr owner, int pid, int x, int y, int hit) {
        RequireIdleMouse();
        if (dragHeld || (hit != 2 && hit != 17) || PrimaryHit(owner, pid, x, y) != hit)
            throw new InvalidOperationException("The primary lost the exact caption or resize target.");
        IntPtr saved = UsePhysicalCoordinates();
        try {
            MovePointer(owner, pid, x, y, false);
            if (PrimaryHit(owner, pid, x, y) != hit || !OwnsNormalPrimary(owner, pid))
                throw new InvalidOperationException("The primary nonclient target changed before press.");
            HoldOwnedDrag();
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static bool PrimaryMoving(IntPtr owner, int pid) {
        int actual;
        uint thread = GetWindowThreadProcessId(owner, out actual);
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        return thread != 0 && actual == pid && GetGUIThreadInfo(thread, ref info) && info.MoveSize == owner;
    }
    public static void MovePlacementDrag(IntPtr owner, int pid, int x, int y) {
        Point cursor;
        IntPtr saved = UsePhysicalCoordinates();
        try {
            if (!dragHeld || (GetAsyncKeyState(1) & 0x8000) == 0 || !OwnsNormalPrimary(owner, pid) ||
                !PrimaryMoving(owner, pid) || !WorkArea(owner).Contains(x, y) ||
                !SetPhysicalCursorPos(x, y) || !GetPhysicalCursorPos(out cursor) || cursor.X != x || cursor.Y != y ||
                !OwnsNormalPrimary(owner, pid) || !PrimaryMoving(owner, pid)) {
                throw new InvalidOperationException("The exact primary no longer owns the move or resize loop.");
            }
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static bool SetNormalPrimaryFrame(IntPtr owner, int pid, Rectangle frame) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            return OwnsNormalPrimary(owner, pid) && !PrimaryMoving(owner, pid) && WorkArea(owner).Contains(frame) &&
                SetWindowPos(owner, IntPtr.Zero, frame.X, frame.Y, frame.Width, frame.Height, 0x14);
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static bool MaximizePrimary(IntPtr owner, int pid) {
        return OwnsNormalPrimary(owner, pid) && !PrimaryMoving(owner, pid) &&
            PostMessage(owner, 0x0112, new IntPtr(0xF030), IntPtr.Zero);
    }
}
'@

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

    function Wait-For([string]$Description, [scriptblock]$Check) {
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        do {
            try { $result = & $Check } catch [Windows.Automation.ElementNotAvailableException] { $result = $null }
            if ($result) { return $result }
            Start-Sleep -Milliseconds 120
        } while ([DateTime]::UtcNow -lt $deadline)
        throw "Timed out waiting for $Description."
    }

    function Read-RegularChildStage([string]$ReceiptPath, [string]$StageRoot) {
        $root = [IO.Path]::GetFullPath($StageRoot).TrimEnd('\')
        $receiptHash = (Get-FileHash -LiteralPath $ReceiptPath -Algorithm SHA256).Hash
        $receipt = Get-Content -LiteralPath $ReceiptPath -Raw | ConvertFrom-Json
        if ($receipt.status -cne 'staged' -or $receipt.target -cne '//chrome:chrome' -or
            $receipt.architecture -cne 'ARM64' -or !$receipt.stage -or
            [IO.Path]::GetFullPath($receipt.stage).TrimEnd('\') -ine $root -or
            $receipt.plan_sha256 -notmatch '^[0-9a-f]{64}$' -or
            $receipt.reader_sha256 -notmatch '^[0-9a-f]{64}$') {
            throw 'The reviewed receipt does not identify this local ARM64 pinned stage.'
        }
        $records = @{}
        foreach ($record in $receipt.files) {
            if (!$record.path -or $records.ContainsKey($record.path) -or
                $record.sha256 -notmatch '^[0-9a-f]{64}$') {
                throw 'The staged closure contains a missing or duplicate path or digest.'
            }
            $records[$record.path] = $record
        }
        $binaries = [ordered]@{}
        foreach ($name in @('chrome.exe') + $browserModules) {
            $record = $records[$name]
            if (!$record -or $record.path -cne $name -or $record.machine -cne 'AA64') {
                throw "The staged receipt must identify the exact ARM64 $name."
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
            $item = Find-Named $script:window $Name $Type
            if ($item -and !$item.Current.IsOffscreen) { return $item }
            $hwnd = [IntPtr]$script:window.Current.NativeWindowHandle
            foreach ($child in [AvenPinnedInput]::ChromiumChildren($hwnd, $script:browser.Id)) {
                $root = [Windows.Automation.AutomationElement]::FromHandle($child)
                $item = Find-Named $root $Name $Type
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

    function Read-TabFocus([IntPtr]$Owner) {
        $browserPid = $script:browser.Id
        if ($script:browser.HasExited -or [AvenPinnedInput]::GetForegroundWindow() -ne $Owner -or
            [AvenPinnedInput]::Owner($Owner) -ne $browserPid) {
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

    function Advance-TabFocus([IntPtr]$Owner, [bool]$Reverse, $From) {
        $key = if ($Reverse) { 'Shift+Tab' } else { 'Tab' }
        [AvenPinnedInput]::PressTab($Owner, $script:browser.Id, [IntPtr]$From.focus_hwnd, $Reverse)
        $next = Wait-For "$key to move focus from $($From.name)" {
            $observed = Read-TabFocus $Owner
            if ($observed -and ($observed.runtime_id -cne $From.runtime_id -or
                    $observed.native_child_hwnd -ne $From.native_child_hwnd)) { $observed }
        }
        $report.tab_traversal.steps.Add([ordered]@{ key = $key; focus = $next })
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
            $focus = Advance-TabFocus $owner $false $focus
            if ($focus.surface -cne 'page' -or $focus.native_child_hwnd -ne $viewport -or
                $focus.runtime_id -cne $targetIds[$index]) {
                throw "Tab skipped the expected Personal DOM control '$($targets[$index].Current.Name)'."
            }
        }

        $focus = Advance-TabFocus $owner $false $focus
        if ($focus.surface -cne 'chrome') { throw 'Tab from the last DOM control missed native WinUI chrome.' }
        $island = $focus.native_child_hwnd
        $chromeStops = [Collections.Generic.List[string]]::new()
        do {
            if ($focus.native_child_hwnd -ne $island -or $chromeStops.Contains($focus.runtime_id) -or
                $chromeStops.Count -ge 24) { throw 'Forward native chrome traversal did not reach the page.' }
            $chromeStops.Add($focus.runtime_id)
            $focus = Advance-TabFocus $owner $false $focus
        } while ($focus.surface -ceq 'chrome')
        if ($focus.native_child_hwnd -ne $viewport -or $focus.runtime_id -cne $targetIds[0]) {
            throw 'Tab from WinUI did not return to the first DOM field in the original viewport.'
        }

        for ($index = $chromeStops.Count - 1; $index -ge 0; $index--) {
            $focus = Advance-TabFocus $owner $true $focus
            if ($focus.surface -cne 'chrome' -or $focus.native_child_hwnd -ne $island -or
                $focus.runtime_id -cne $chromeStops[$index]) {
                throw 'Shift+Tab did not retrace the witnessed native WinUI focus order.'
            }
        }
        $focus = Advance-TabFocus $owner $true $focus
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

    function Edit([string]$Name, [string]$Value) {
        $item = UIA-Item $Name ([Windows.Automation.ControlType]::Edit)
        $item.SetFocus()
        Wait-For "$Name focus" { $item.Current.HasKeyboardFocus } | Out-Null
        Press '^a'
        if ($Value) { Press $Value } else { Press '{DELETE}' }
        Wait-For "$Name entered text" { (Field-Value $item) -ceq $Value } | Out-Null
    }

    function Start-Browser {
        $options = @('--aven-desktop', '--aven-winui-island', '--aven-desktop-swift', '--force-renderer-accessibility',
            '--enable-logging', '--lang=en-US', ('--user-data-dir="' + $data + '"'),
            ('--log-file="' + (Join-Path $temp 'chrome_debug.log') + '"'))
        if ($PinnedPrimaryPlacement) { $startup = [Diagnostics.Stopwatch]::StartNew() }
        $script:browser = Start-Process -FilePath $exe -ArgumentList $options -WorkingDirectory $stage -PassThru
        if ($PinnedPrimaryPlacement) {
            $opening = Observe-PrimaryPlacement $startup
            $report.pinned_primary_placement.openings.Add($opening)
        }
        $root = [Windows.Automation.AutomationElement]::RootElement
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
        }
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
                $cancel = Find-Named $dialog Cancel $buttonType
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
                $target = if ($Action -ceq 'Cancel') { $cancel } else { Find-Named $dialog $Action $buttonType }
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
            $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::Default, $true)
            try { $content = $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $stream.Dispose() }
        $content | ConvertFrom-Json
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
        $item = Find-Named $script:window $Name ([Windows.Automation.ControlType]::Button)
        if ($item -and !$item.Current.IsOffscreen -and $item.Current.ProcessId -eq $script:browser.Id) { $item }
    }

    function Press-SidebarButton([IntPtr]$Owner, [string]$Name, [switch]$UseSpace, [switch]$OpenMenu) {
        $button = Wait-For $Name { Sidebar-Button $Name }
        $identity = $button.GetRuntimeId() -join ','
        $button.SetFocus()
        $focus = Wait-For "owned WinUI focus on $Name" {
            $observed = Read-TabFocus $Owner
            if ($observed.surface -ceq 'chrome' -and $observed.runtime_id -ceq $identity) { $observed }
        }
        if ($OpenMenu) {
            [AvenPinnedInput]::PressContextMenu($Owner, $script:browser.Id, [IntPtr]$focus.focus_hwnd)
        } elseif ($UseSpace) {
            [AvenPinnedInput]::PressSpace($Owner, $script:browser.Id, [IntPtr]$focus.focus_hwnd)
        } else {
            [AvenPinnedInput]::PressEnter($Owner, $script:browser.Id, [IntPtr]$focus.focus_hwnd)
        }
        $focus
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
        if ($viewport -eq [IntPtr]::Zero) { throw "$Name is outside the owned Chromium viewport." }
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

    function Assert-SidebarWorkPage([IntPtr]$Owner, $Expected, [string]$Token, [string[]]$Requests) {
        $observed = Read-SidebarPage $Owner 'Work Draft field'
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
            $null = Assert-SidebarWorkPage $Owner $Page $Token $Requests
        }
        [AvenPinnedInput]::ClickPage($Owner, $pidOfBrowser, $viewport, $x, $y)
        $before = Wait-For 'one trusted Work probe click and its viewport size' {
            $state = Fixture-State
            if ((Work-PointerEvidence $state $Token 'sidebar-probe') -and (Work-PointerEvidence $state $Token 'sidebar-size')) { $state }
        }
        $click = @(Work-PointerEvidence $before $Token 'sidebar-probe')
        if ($click.Count -ne 1 -or $click[0] -cnotmatch '^trusted-mouse\|\d+,\d+$') { throw 'The exposed Work probe did not receive one trusted primary click.' }
        $sizes = @(Work-PointerEvidence $before $Token 'sidebar-size')
        $originalFocus = & $focusWork
        $island = & $reveal
        $revealedBounds = [AvenPinnedInput]::ViewportBounds($Owner, $pidOfBrowser, $viewport)
        $revealFocus = Read-TabFocus $Owner
        if (!$revealedBounds.Equals($bounds) -or (Saved-Workspace -Digest) -cne $Hidden.workspace_sha256 -or
            $revealFocus.runtime_id -cne $originalFocus.runtime_id -or
            $revealFocus.native_child_hwnd -ne $Page.viewport_hwnd -or !(Sidebar-Button 'Show Sidebar')) {
            throw 'Passive right reveal changed the original Work focus, geometry, or saved visibility cue.'
        }
        $null = Assert-SidebarWorkPage $Owner $Page $Token $Requests
        $coveredClick = Test-InertSidebarPoint $x $y
        if ($coveredClick) { [AvenPinnedInput]::ClickIsland($Owner, $pidOfBrowser, $island, $x, $y) }
        Start-Sleep -Milliseconds 300
        $during = @(Work-PointerEvidence (Fixture-State) $Token 'sidebar-probe')
        if (($during -join ',') -cne $click[0] -or [AvenPinnedInput]::IslandHit($Owner, $pidOfBrowser, $x, $y) -ne $island) {
            throw 'The owned WinUI reveal did not intercept the covered Work point.'
        }
        [AvenPinnedInput]::MoveOwnedPointer($Owner, $pidOfBrowser, $away, $y, $false)
        & $assertHidden
        [AvenPinnedInput]::ClickPage($Owner, $pidOfBrowser, $viewport, $x, $y)
        $after = Wait-For 'the same Work point receiving its second native click' {
            $events = @(Work-PointerEvidence (Fixture-State) $Token 'sidebar-probe')
            if ($events.Count -ge 2) { $events }
        }
        $restoredBounds = [AvenPinnedInput]::ViewportBounds($Owner, $pidOfBrowser, $viewport)
        if (($after -join ',') -cne (($click + $click) -join ',') -or !$restoredBounds.Equals($bounds) -or
            ((Work-PointerEvidence (Fixture-State) $Token 'sidebar-size') -join ',') -cne ($sizes -join ',') -or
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
            ((Work-PointerEvidence (Fixture-State) $Token 'sidebar-probe') -join ',') -cne ($after -join ',')) {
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
            $sizes = @(Work-PointerEvidence (Fixture-State) $Token 'sidebar-size')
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
            $sizes = @(Work-PointerEvidence (Fixture-State) $Token 'sidebar-size')
            if ($sizes.Count -gt $before.Count -and $sizes[-1] -cmatch '^(\d+)x(\d+)$' -and
                [Math]::Abs($domWidth - [int]$Matches[1] - 36) -le 3 -and [int]$Matches[2] -eq $domHeight) { $sizes }
        }
        $settled = [AvenPinnedInput]::ViewportBounds($Owner, $pidOfBrowser, $viewport)
        $null = Assert-SidebarWorkPage $Owner $Page $Token $Requests
        if (!$settled.Equals($changed) -or (Saved-Workspace -Digest) -cne $Shown.workspace_sha256 -or
            ((Work-PointerEvidence (Fixture-State) $Token 'sidebar-probe') -join ',') -cne ($report.sidebar_pointer.work_events -join ',')) {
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
        $event = "/event/sidebar-ctrl-s/work/$Token/"
        if ((Fixture-State).events -ccontains $event) { throw 'The Work shortcut beacon was already present.' }
        $marker = UIA-Item 'Save Work marker' ([Windows.Automation.ControlType]::Button)
        $identity = $marker.GetRuntimeId() -join ','
        $marker.SetFocus()
        $focus = Wait-SidebarPageFocus $Owner 'Save Work marker'
        if ($focus.runtime_id -cne $identity -or $focus.native_child_hwnd -ne $page.viewport_hwnd) {
            throw 'Ctrl+S requires the exact non-editable Work page control and viewport.'
        }
        [AvenPinnedInput]::PressControlS($Owner, $script:browser.Id, [IntPtr]$focus.focus_hwnd)
        $hidden = Wait-SidebarPreferences $Owner $page $false 'left' $HiddenBounds
        $deadline = [DateTime]::UtcNow.AddMilliseconds(450)
        do {
            if ([AvenPinnedInput]::GetForegroundWindow() -ne $Owner -or ![AvenPinnedInput]::IsWindowEnabled($Owner) -or
                (Fixture-State).events -ccontains $event -or (Saved-Workspace -Digest) -cne $hidden.workspace_sha256) {
                throw 'Ctrl+S opened a modal, reached Work, or changed the saved sidebar again.'
            }
            Start-Sleep -Milliseconds 60
        } while ([DateTime]::UtcNow -lt $deadline)
        $null = Assert-SidebarWorkPage $Owner $page $Token $Requests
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
        Show-Space work 2 'Personal Draft field'
        Marker work empty
        Verify-WorkPointer
        Edit $field 'sidebar draft'
        $page = Read-SidebarPage $owner $field
        $token = $report.work_pointer.document
        if ($page.viewport_hwnd -ne $report.work_pointer.viewport_hwnd) { throw 'The Work viewport changed before saving preferences.' }
        $requests = @((Fixture-State).requests | Where-Object { $_ -cne '/favicon.ico' })
        $hidden = Wait-SidebarPreferences $owner $page $false 'right' $null
        $witness = [ordered]@{ owner_hwnd = $owner.ToInt64(); page = $page; document = $token
            initial_hidden = $hidden; initial_requests = $requests }
        $report.pinned_sidebar_preferences = $witness

        if ($TestSidebarPointer) { Verify-SidebarReveal $owner $page $hidden $token $requests }
        $witness.show_activation = Press-SidebarButton $owner 'Show Sidebar' -UseSpace
        $witness.shown_right = Wait-SidebarPreferences $owner $page $true 'right' $hidden.bounds
        $witness.show_focus = Wait-SidebarPageFocus $owner $field
        $null = Assert-SidebarWorkPage $owner $page $token $requests
        if ($TestSidebarPointer) { Verify-SidebarDivider $owner $page $witness.shown_right $token $requests }

        $witness.dock_menu_anchor = Press-SidebarButton $owner 'Hide Sidebar' -OpenMenu
        $witness.dock_menu_selection = Press-SidebarDockLeft $owner
        $witness.moved_left = Wait-SidebarPreferences $owner $page $true 'left' $hidden.bounds
        $null = Assert-SidebarWorkPage $owner $page $token $requests

        $witness.hide_activation = Press-SidebarButton $owner 'Hide Sidebar' -UseSpace
        $witness.hidden_left = Wait-SidebarPreferences $owner $page $false 'left' $hidden.bounds
        $witness.hide_focus = Wait-SidebarPageFocus $owner $field
        $null = Assert-SidebarWorkPage $owner $page $token $requests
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
        $witness.restored_hidden = Wait-SidebarPreferences $owner $restored $false 'left' $null
        $witness.restored_show_activation = Press-SidebarButton $owner 'Show Sidebar' -UseSpace
        $witness.restored_left = Wait-SidebarPreferences $owner $restored $true 'left' $witness.restored_hidden.bounds
        $null = Assert-SidebarWorkPage $owner $restored $witness.restored_document $restoredRequests
        if ($TestRendererSidebarShortcut) {
            Verify-RendererSidebarShortcut $owner $witness.restored_hidden.bounds $witness.restored_document $restoredRequests
        }
        & $quit
        $report.checks.Add('Title controls saved sidebar visibility and dock with the original Work draft and viewport. Relaunch restored hidden Left.')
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
                $item = Find-Named $root $Label $Type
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
            Press-EditorControl ('Edit Space' + [char]0x2026) ([Windows.Automation.ControlType]::MenuItem) -UseEnter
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
            if ($custom -and $opacity -and $opacity.Current.IsEnabled -eq $Explicit -and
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

        Show-Space work 2 'Personal Draft field'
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
        $witness.recovered_page = Assert-SidebarWorkPage $owner $page $token $requests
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
        $profile = if ($tab.profileID) { $tab.profileID } else { $space.profileID }
        if ($saved.selectedSpaceID -cne $expected.id -or $space.selectedTabID -cne $expected.tabs[0].id -or
            @($space.tabs).Count -ne 1 -or !$tab.pinned -or $tab.essential -or $tab.folderID -or
            $profile -cne $expected.profileID -or $tab.pinnedURL -cne $expected.tabs[0].pinnedURL) {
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
        $home = $seedWork.tabs[0].pinnedURL
        $homePath = ([Uri]$home).AbsolutePath
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        Show-Space work 2 'Personal Draft field'
        Marker work empty
        Verify-WorkPointer
        Edit $awayField 'retained pin draft'
        $page = Read-SidebarPage $owner $awayField
        $token = $report.work_pointer.document
        $event = "/event/check/work/$token/"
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
            away_url = $away; pinned_url = $home; viewport_hwnd = $page.viewport_hwnd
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
                checks = @($state.events | Where-Object { $_ -ceq $event }).Count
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
        Unload-Prompt work Cancel {
            param($modal)
            Wait-For 'the original Work document unload check' { (Fixture-State).events -ccontains $event } | Out-Null
            & $assertSource 'cancel_prompt' $requests 1 $modal
        }
        & $waitForOwner
        $report.pinned_return.after_cancel = Assert-SidebarWorkPage $owner $page $token $requests
        & $assertSource 'after_cancel' $requests 1

        $heldRequests = $requests + $homePath
        try {
            $report.pinned_return.activations.Add((Press-SidebarButton $owner $arrow -UseSpace))
            Unload-Prompt work Leave {
                param($modal)
                Wait-For 'the repeated Work unload check' {
                    @((Fixture-State).events | Where-Object { $_ -ceq $event }).Count -ge 2
                } | Out-Null
                & $assertSource 'leave_prompt' $requests 2 $modal
            }
            Wait-For 'the approved destination GET with its response held' { (Fixture-State).requests -ccontains $homePath } | Out-Null
            & $waitForOwner
            $report.pinned_return.held_page = Assert-SidebarWorkPage $owner $page $token $heldRequests
            & $assertSource 'held_response' $heldRequests 2
        } finally {
            Invoke-WebRequest -UseBasicParsing -Method Post -Uri ($script:seed.origin + '/release-pinned-return') -TimeoutSec 2 | Out-Null
        }

        $homeEvent = "/event/return-home/$session/Work|Work"
        Wait-For 'the committed pinned address and live Work session on the destination' {
            (Read-PinnedReturnTab).url -ceq $home -and (Fixture-State).events -ccontains $homeEvent
        } | Out-Null
        $committed = Read-SidebarPage $owner $homeField
        $state = Fixture-State
        if ($committed.viewport_hwnd -ne $page.viewport_hwnd -or !$state.return_released -or
            (@($state.requests | Where-Object { $_ -cne '/favicon.ico' }) -join ',') -cne ($heldRequests -join ',') -or
            (Sidebar-Button $arrow)) {
            throw 'The committed destination changed viewport, duplicated navigation, or still offers Return.'
        }
        $report.pinned_return.committed = [ordered]@{ url = $home; workspace_sha256 = (Saved-Workspace -Digest)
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
        $null = Wait-PinnedSidebarState $draft $false $false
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
        $null = Wait-PinnedSidebarState $root $false $false
        $report.pinned_sidebar.root_focus = Wait-SidebarPageFocus $owner 'Sidebar Root field'
        if ((Sidebar-Button 'Sidebar Root Pin, selected').Current.ItemStatus -cne 'Selected') {
            throw 'The selected root pin was not exposed by UI Automation.'
        }
        $null = Press-SidebarButton $owner 'Sidebar Draft Pin'
        $null = Wait-PinnedSidebarState $draft $false $false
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
        $null = Wait-PinnedSidebarState $draft $false $true
        $report.pinned_sidebar.folder_focus = Wait-SidebarDisclosure $owner $folder 'Collapsed'
        if ((Sidebar-Button 'Sidebar Draft Pin, selected') -or (Sidebar-Button 'Sidebar Draft Pin') -or
            !(Sidebar-Button 'Sidebar Root Pin')) {
            throw 'Folder disclosure did not hide only its selected leaf.'
        }
        $report.pinned_sidebar.work_after_folder = Assert-SidebarWorkPage $owner $page $token $requests

        $heading = Press-SidebarButton $owner 'Work Draft'
        $null = Wait-PinnedSidebarState $draft $true $true
        $report.pinned_sidebar.heading_focus = Wait-SidebarDisclosure $owner $heading 'Collapsed'
        if ((Sidebar-Button 'Sidebar Root Pin') -or (Sidebar-Button 'Sidebar Reading Folder') -or
            (Sidebar-Button 'Sidebar Draft Pin, selected') -or (Sidebar-Button 'Sidebar Draft Pin') -or
            !(Sidebar-Button 'Essential Sidebar Essential') -or
            !(Sidebar-Button 'New Tab')) { throw 'Space disclosure did not hide pins while leaving Essentials and New Tab visible.' }
        $report.pinned_sidebar.work_after_heading = Assert-SidebarWorkPage $owner $page $token $requests
        $report.checks.Add('Native pin selection and both disclosures preserved the Work draft, and collapse retained native focus.')
    }

    function Verify-RestoredPinnedSidebar {
        $owner = [IntPtr]$script:window.Current.NativeWindowHandle
        $draft = $script:seed.spaces.work.selectedTabID
        $original = $report.pinned_sidebar.original_document
        $null = Wait-PinnedSidebarState $draft $true $true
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
        $null = Wait-PinnedSidebarState $draft $false $true
        $report.pinned_sidebar.reopened_heading_focus = Wait-SidebarDisclosure $owner $focus 'Expanded'
        if (!(Sidebar-Button 'Sidebar Root Pin') -or !(Sidebar-Button 'New Tab') -or
            (Sidebar-Button 'Sidebar Reading Folder').Current.ItemStatus -cne 'Collapsed' -or
            (Sidebar-Button 'Sidebar Draft Pin, selected') -or (Sidebar-Button 'Sidebar Draft Pin')) {
            throw 'Reopening Work did not restore the folder still collapsed.'
        }
        $report.pinned_sidebar.restored_page = Assert-SidebarWorkPage $owner $page $state.loads.work[-1] $requests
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
        $originalField = UIA-Item $personal $edit
        $before = Fixture-State
        $requests = @($before.requests | Where-Object { $_ -cne '/favicon.ico' })
        if (@($before.loads.personal).Count -ne 1 -or $requests.Count -ne 1 -or
            $requests[0] -cne '/personal' -or $pageFocus.runtime_id -cne $page.runtime_id -or
            $pageFocus.native_child_hwnd -ne $page.viewport_hwnd -or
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
            $viewport = [IntPtr]$page.viewport_hwnd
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
                $field = Find-Named $root 'Search or Enter URL' $edit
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
                $item = Find-Named $root $Name $menuType
                if ($item -and !$item.Current.IsOffscreen -and $item.Current.ProcessId -eq $browserPid) { return $item }
            }
        }

        function Press-RegularChildMenuItem($Item) {
            $identity = $Item.GetRuntimeId() -join ','
            $Item.SetFocus()
            $focus = Wait-For 'exact owned Aven menu item focus' {
                $current = Read-OwnedKeyboardFocus $primary
                if ($current -and ($current.element.GetRuntimeId() -join ',') -ceq $identity) { $current }
            }
            [AvenPinnedInput]::PressEnter([IntPtr]$focus.foreground, $browserPid, [IntPtr]$focus.focus)
            [ordered]@{ runtime_id = $identity; focus_hwnd = $focus.focus; foreground_hwnd = $focus.foreground }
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
        $null = Press-SidebarButton $primary 'Aven Menu'
        $new = Wait-For 'owned Aven Menu New Window' { Find-RegularChildMenuItem 'New Window' }
        $proof.reused = Press-RegularChildMenuItem $new
        $same = Wait-RegularChild $child
        $proof.reused.hwnd = $same.ToInt64()
        $proof.first_child_close = Close-RegularChild $same

        $null = Press-SidebarButton $primary 'Aven Menu'
        $new = Wait-For 'owned Aven Menu after child retirement' { Find-RegularChildMenuItem 'New Window' }
        $settings = Find-RegularChildMenuItem ('Settings' + [char]0x2026)
        if ($settings -and $settings.Current.IsEnabled) {
            $proof.settings = Press-RegularChildMenuItem $settings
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
            $null = Press-SidebarButton $primary 'Aven Menu'
            $new = Wait-For 'New Window after Settings closed' { Find-RegularChildMenuItem 'New Window' }
        } else {
            $proof.settings = [ordered]@{ result = 'Settings unavailable in this pinned shell' }
        }

        $menu = Press-RegularChildMenuItem $new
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
        Unload-Prompt personal Leave { Assert-RegularChildBaseline } -DisplayedSpace personal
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

    $pythonPath = (Get-Command $Python -CommandType Application | Select-Object -First 1).Source
    $origins = if ($BeforeUnloadPageOrigin) { 'distinct' } else { 'same' }
    $fixtureArgs = @('"' + $fixtureHost + '"', '"' + $fixtureModule + '"', '"' + $temp + '"', $origins)
    if ($PinnedSidebar) { $fixtureArgs += 'sidebar' }
    if ($PinnedReturn) { $fixtureArgs += 'return' }
    if ($PinnedSidebarPreferences) { $fixtureArgs += 'sidebar-preferences' }
    if ($TestRendererSidebarShortcut) { $fixtureArgs += 'renderer-sidebar-shortcut' }
    if ($TestSidebarPointer) { $fixtureArgs += 'sidebar-pointer' }
    if ($PinnedSpaceEditor) { $fixtureArgs += 'space-editor' }
    $fixture = Start-Process -FilePath $pythonPath -ArgumentList $fixtureArgs -WorkingDirectory $temp -PassThru
    $script:seed = Wait-For 'loopback fixture to generate the private Workspace' {
        if ($fixture.HasExited) { throw "Fixture process exited ($($fixture.ExitCode))." }
        $ready = Join-Path $temp 'ready.json'
        if (Test-Path -LiteralPath $ready) { Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json }
    }
    if ($SelfTest) {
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
        if ($saved.spaces.Count -ne 3 -or $saved.profiles.Count -ne 2 -or
            $saved.selectedSpaceID -ne $script:seed.spaces.personal.id -or
            $script:seed.spaces.personal.profileID -eq $script:seed.spaces.work.profileID -or
            $script:seed.spaces.shared.profileID -ne $script:seed.spaces.work.profileID -or
            $saved.websiteProfiles.localhost -ne $script:seed.spaces.work.profileID) {
            throw 'The pinned Windows fixture seed is invalid.'
        }
        foreach ($key in @('personal', 'shared', 'work')) {
            $uri = [Uri]($script:seed.spaces.$key.tabs[0].url)
            $usesAlternatePort = $BeforeUnloadPageOrigin -and $key -ceq 'personal'
            if ($uri.Host -cne '127.0.0.1' -or
                (($uri.GetLeftPart([UriPartial]::Authority) -cne $script:seed.origin) -ne $usesAlternatePort)) {
                throw "Unexpected $key loopback origin."
            }
            $page = Invoke-WebRequest -UseBasicParsing -Uri $uri -TimeoutSec 2
            if (!$page.Content.Contains($script:seed.spaces.$key.name)) { throw "Missing $key fixture page." }
            if ($PinnedRegularChild -and $key -ceq 'personal' -and !$page.Content.Contains('Personal Draft field')) {
                throw 'The regular-child fixture is missing its live primary draft field.'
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
        if (@($state.requests).Count -ne 3 -or @($state.loads.personal).Count -ne 1) {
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
    Show-Space work 2 $personal
    Marker work empty
    Verify-WorkPointer
    Show-Space shared 3 $work
    Marker shared Work
    Show-Space personal 1 $shared
    Show-Space work 2 $personal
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
        $placement.move = Move-PrimaryPlacement $primary 2 52 35
        $placement.resize = Move-PrimaryPlacement $primary 17 132 108
        $frame = $placement.resize.after
        $placement.cached_normal = [Drawing.Rectangle]::new(($frame.X + 32), ($frame.Y + 20), ($frame.Width + 42), ($frame.Height + 31))
        Set-PlacementCache $primary $placement.cached_normal
        if (!(Workspace-Placement (Saved-Workspace)).Equals($frame)) { throw 'Changing the live normal frame wrote geometry before close.' }
        $placement.work_after_geometry = Assert-SidebarWorkPage $primary $placement.trusted_work $workToken $workRequests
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
        Unload-Prompt work Leave { if ((Saved-Workspace -Digest) -cne $before) { throw 'Workspace changed before the Work prompt decision.' } }
    } else { Unload-Prompt work Leave }
    Wait-For 'the older page unload check' { (Fixture-State).events -ccontains $olderCheck } | Out-Null
    if ($PinnedPrimaryPlacement) {
        Unload-Prompt personal Cancel { if ((Saved-Workspace -Digest) -cne $before) { throw 'Workspace changed before the hidden Personal veto.' } }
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
        $placement.work_after_veto = Assert-SidebarWorkPage $primary $placement.trusted_work $newer $requests
        $placement.veto = [ordered]@{ live_frame = $heldFrame; saved_frame = $placement.resize.after; workspace_digest = $afterWorkspace }
        $report.checks.Add('The hidden Personal veto preserved the durable frame, newer live frame and original Work viewport and draft.')
    }
    Show-Space personal 1 $work
    if ((Field-Value (UIA-Item $personal $editType)) -cne 'older draft') { throw 'The older draft did not survive.' }
    Show-Space work 2 $personal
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
        $check = if ($page -ceq 'work') { $newerCheck } else { $olderCheck }
        Wait-For 'the repeated unload check' { @((Fixture-State).events | Where-Object { $_ -ceq $check }).Count -ge 2 } | Out-Null
        if ($PinnedPrimaryPlacement) {
            Unload-Prompt $page Leave {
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
    Show-Space personal 1 $work
    Marker personal Personal
    $local = $script:seed.origin.Replace('127.0.0.1', 'localhost')
    Press '^t'
    Edit 'Search or Enter URL' ($local + '/must-not-reach')
    Press '{ENTER}'
    UIA-Item 'Search or Enter URL' $editType | Out-Null
    Press '{ESC}'
    Show-Space work 2 $personal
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
    throw
} finally {
    if ($fixture -and !$fixture.HasExited) {
        if ($script:seed) {
            try { $report.fixture = Fixture-State } catch { $report.fixture_error = $_.Exception.Message }
        }
        $fixture.Kill()
    }
    if ($browser -and !$browser.HasExited) {
        # The retained Process handle identifies only the browser this run created.
        $browser.Kill()
        $browser.WaitForExit(5000) | Out-Null
    }
    $log = Join-Path $temp 'chrome_debug.log'
    if (Test-Path -LiteralPath $log) { Copy-Item -LiteralPath $log -Destination $run }
    if (!$SelfTest) {
        $report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding UTF8
    }
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
