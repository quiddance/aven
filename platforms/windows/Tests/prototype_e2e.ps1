param(
    [Parameter(Mandatory)][string]$Executable,
    [string]$OutputRoot = (Join-Path $PSScriptRoot '..\..\..\.local\windows-e2e'),
    [switch]$TestHoverClose,
    [switch]$TestWorkspace,
    [switch]$TestRankedCommands,
    [switch]$TestLiveOverlay,
    [switch]$TestSpaceStyle,
    [switch]$TestProfiles,
    [switch]$TestNavigationShortcuts,
    [switch]$ProfilesOnly,
    [switch]$FindOnly,
    [switch]$ShortcutsOnly,
    [switch]$DownloadsOnly,
    [string]$DownloadCaptureProbe,
    [switch]$TestDownloadLibrary,
    [switch]$TestDownloadLibraryReveal,
    [switch]$TestDownloadLibraryGrouping,
    [switch]$TestLibraryRail,
    [switch]$TestSingleLibrarySection,
    [switch]$TestAbsentDownloadRepository,
    [switch]$SplitOnly,
    [switch]$OverlayMotionOnly,
    [switch]$SplitCommandOnly,
    [switch]$SpaceEditorOnly,
    [switch]$SpaceEditorAutosaveOnly,
    [switch]$TestSpaceBackdrop,
    [switch]$PrimaryPlacementOnly,
    [switch]$KeyboardFocusOnly,
    [switch]$HistoryShortcutsOnly,
    [switch]$PinnedReturnOnly,
    [switch]$TestUnloadPageOrigin,
    [ValidateSet('Current','OldSwift','OldWinUI')][string]$PinnedReturnRuntime = 'Current',
    [switch]$InlineTabRenameOnly,
    [switch]$ExpectLegacyTabRename,
    [switch]$OrdinaryReorderOnly,
    [switch]$TestRightDarkReorder,
    [switch]$QuickViewOnly,
    [switch]$TestQuickViewPromotion,
    [switch]$TestQuickViewRail,
    [switch]$RecentTabsOnly,
    [switch]$SettingsOnly,
    [switch]$WebsiteProfileSettingsOnly,
    [switch]$TitleBarOnly,
    [switch]$GlanceOnly,
    [switch]$GlanceWorkProfile,
    [switch]$TitleBarCaptionClose,
    [switch]$TitleBarCloseOnly,
    [switch]$SettingsAutomationOnly,
    [switch]$ArchiveOnly,
    [switch]$ReopenArchiveOnly,
    [switch]$ArchiveAutomationOnly,
    [switch]$UseDefaultRendererAccessibility
)

$ErrorActionPreference = 'Stop'
if ($TestSpaceBackdrop -and !$SpaceEditorAutosaveOnly) {
    throw '-TestSpaceBackdrop requires -SpaceEditorAutosaveOnly.'
}
if ($TestUnloadPageOrigin -and (!$PinnedReturnOnly -or $PinnedReturnRuntime -ne 'Current')) {
    throw '-TestUnloadPageOrigin requires -PinnedReturnOnly with the current components.'
}
$exe = (Resolve-Path -LiteralPath $Executable).Path
$run = Join-Path $OutputRoot ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff'))
New-Item -ItemType Directory -Path $run -Force | Out-Null
$fixtureProfileRoot = Join-Path ([IO.Path]::GetTempPath()) ('aven-e2e-' + [Guid]::NewGuid())
$report = [ordered]@{
    executable = $exe
    os = [Environment]::OSVersion.Version.ToString()
    architecture = $env:PROCESSOR_ARCHITECTURE
    started_utc = [DateTime]::UtcNow.ToString('o')
    status = 'failed'
    checks = [Collections.Generic.List[string]]::new()
    hover_close_enabled = $TestHoverClose.IsPresent
    workspace_enabled = $TestWorkspace.IsPresent
    ranked_commands_enabled = $TestRankedCommands.IsPresent
    live_overlay_enabled = $TestLiveOverlay.IsPresent
    space_style_enabled = $TestSpaceStyle.IsPresent -or $SpaceEditorOnly.IsPresent -or $SpaceEditorAutosaveOnly.IsPresent
    space_autosave_enabled = $SpaceEditorAutosaveOnly.IsPresent
    space_backdrop_enabled = $TestSpaceBackdrop.IsPresent
    primary_placement_enabled = $PrimaryPlacementOnly.IsPresent
    keyboard_focus_enabled = $KeyboardFocusOnly.IsPresent
    history_shortcuts_enabled = $HistoryShortcutsOnly.IsPresent
    pinned_return_enabled = $PinnedReturnOnly.IsPresent
    unload_page_origin_enabled = $TestUnloadPageOrigin.IsPresent
    pinned_return_runtime = $PinnedReturnRuntime
    inline_tab_rename_enabled = $InlineTabRenameOnly.IsPresent
    legacy_tab_rename_expected = $ExpectLegacyTabRename.IsPresent
    ordinary_reorder_enabled = $OrdinaryReorderOnly.IsPresent
    right_dark_reorder_enabled = $OrdinaryReorderOnly.IsPresent -and $TestRightDarkReorder.IsPresent
    profiles_enabled = $TestProfiles.IsPresent -or $ProfilesOnly.IsPresent
    navigation_shortcuts_enabled = $TestNavigationShortcuts.IsPresent -or $ShortcutsOnly.IsPresent
    find_enabled = $FindOnly.IsPresent
    downloads_enabled = $DownloadsOnly.IsPresent
    durable_downloads_enabled = [bool]$DownloadCaptureProbe
    download_library_enabled = $TestDownloadLibrary.IsPresent
    download_library_reveal_enabled = $TestDownloadLibraryReveal.IsPresent
    download_library_grouping_enabled = $TestDownloadLibraryGrouping.IsPresent
    library_rail_enabled = $TestLibraryRail.IsPresent
    single_library_section_expected = $TestSingleLibrarySection.IsPresent
    absent_download_repository = $TestAbsentDownloadRepository.IsPresent
    split_enabled = $SplitOnly.IsPresent
    overlay_motion_diagnostic = $OverlayMotionOnly.IsPresent
    split_command_enabled = $SplitCommandOnly.IsPresent
    quick_view_enabled = $QuickViewOnly.IsPresent
    quick_view_rail_enabled = $TestQuickViewRail.IsPresent
    quick_view_promotion_enabled = $TestQuickViewPromotion.IsPresent
    recent_tabs_enabled = $RecentTabsOnly.IsPresent
    settings_enabled = $SettingsOnly.IsPresent
    website_profile_settings_enabled = $WebsiteProfileSettingsOnly.IsPresent
    title_bar_enabled = $TitleBarOnly.IsPresent
    glance_enabled = $GlanceOnly.IsPresent
    glance_work_profile = $GlanceWorkProfile.IsPresent
    settings_automation_only = $SettingsAutomationOnly.IsPresent
    archive_enabled = $ArchiveOnly.IsPresent
    reopen_archive_enabled = $ReopenArchiveOnly.IsPresent
    archive_automation_only = $ArchiveAutomationOnly.IsPresent
    default_renderer_accessibility = $UseDefaultRendererAccessibility.IsPresent
}
$process = $null
$fixture = $null
$unloadDestinationFixture = $null
$window = $null
$exitCode = 1

try {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

public sealed class AvenTestDesktop : IDisposable {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr window, uint command);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint first, uint second, bool attach);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr wparam, IntPtr lparam);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int capacity);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindow callback, IntPtr value);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumWindow callback, IntPtr value);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int length);
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] private static extern bool GetPhysicalCursorPos(out Point point);
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")] private static extern bool GetLayeredWindowAttributes(
        IntPtr window, out uint key, out byte alpha, out uint flags);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out Rectangle rect);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern bool GetMonitorInfo(
        IntPtr monitor, ref MonitorInformation info);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern IntPtr SendMessageTimeout(
        IntPtr window, uint message, IntPtr wParam, IntPtr lParam, uint flags, uint timeout, out IntPtr answer);
    [DllImport("user32.dll")] private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);
    [DllImport("user32.dll")] private static extern bool IsChild(IntPtr parent, IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr GetParent(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr window, uint flag);
    [StructLayout(LayoutKind.Sequential)]
    public struct Point {
        public int X;
        public int Y;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct Rectangle { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInformation {
        public uint Size;
        public Rectangle Monitor, Work;
        public uint Flags;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public Rectangle CaretBounds;
    }
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr window, ref Point point);
    [DllImport("user32.dll", SetLastError=true)] private static extern uint SendInput(uint count, NativeInput[] inputs, int size);
    [DllImport("user32.dll")] private static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
    private delegate bool EnumWindow(IntPtr window, IntPtr value);
    [StructLayout(LayoutKind.Sequential)]
    private struct NativeInput { public uint Type; public InputData Data; }
    [StructLayout(LayoutKind.Explicit)]
    private struct InputData {
        [FieldOffset(0)] public NativeMouseInput Mouse;
        [FieldOffset(0)] public NativeKeyboardInput Keyboard;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct NativeMouseInput {
        public int X, Y;
        public uint Data, Flags, Time;
        public UIntPtr Extra;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct NativeKeyboardInput {
        public ushort Key, Scan;
        public uint Flags, Time;
        public UIntPtr Extra;
    }
    private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
    private readonly ConcurrentDictionary<string, int> requests = new ConcurrentDictionary<string, int>();
    private readonly ConcurrentDictionary<string, string> markers = new ConcurrentDictionary<string, string>();
    private readonly ManualResetEventSlim revealDownload = new ManualResetEventSlim(false);
    private readonly ManualResetEventSlim releasePinnedReturn = new ManualResetEventSlim(false);
    public void ReleasePinnedReturn() { releasePinnedReturn.Set(); }
    private volatile string pinnedReturnNavigation = "wait";
    public void UpdatePinnedReturnNavigation(string next) { pinnedReturnNavigation = next; }
    private volatile bool advanceRenameDocument;

    public AvenTestDesktop() {
        listener.Start();
        Task.Run((Action)Serve);
    }

    public int Port { get { return ((IPEndPoint)listener.LocalEndpoint).Port; } }
    public int RequestCount(string path) { int count; return requests.TryGetValue(path, out count) ? count : 0; }
    public void FinishRevealDownload() { revealDownload.Set(); }
    public void ClearStorageMarkers() { markers.Clear(); }
    public void AdvanceRenameDocument() { advanceRenameDocument = true; }
    public string StorageMarker(string tag) { string value; return markers.TryGetValue(tag, out value) ? value : null; }

    public static void Click() {
        PressPointer();
        ReleasePointer();
    }

    public static void ShiftClick() {
        var inputs = new[] {
            new NativeInput { Type = 1, Data = new InputData { Keyboard = new NativeKeyboardInput { Key = 0xA0 } } },
            new NativeInput { Data = new InputData { Mouse = new NativeMouseInput { Flags = 2 } } },
            new NativeInput { Data = new InputData { Mouse = new NativeMouseInput { Flags = 4 } } },
            new NativeInput { Type = 1, Data = new InputData { Keyboard = new NativeKeyboardInput { Key = 0xA0, Flags = 2 } } },
        };
        var size = Marshal.SizeOf(typeof(NativeInput));
        var sent = SendInput((uint)inputs.Length, inputs, size);
        if (sent != inputs.Length) {
            var error = Marshal.GetLastWin32Error();
            if (sent > 0) SendInput(1, new[] { inputs[3] }, size);
            throw new InvalidOperationException("Only " + sent + " Shift-click events were sent. Error " + error);
        }
    }

    public static bool ShiftDown() { return (GetAsyncKeyState(0x10) & 0x8000) != 0; }

    public static void HoldShift(bool down) {
        if (SendInput(1, new[] { KeyInput(0xA0, !down) }, Marshal.SizeOf(typeof(NativeInput))) != 1)
            throw new InvalidOperationException("Could not change Shift key state.");
    }

    public static void HoldControl(bool down) {
        var input = new NativeInput { Type = 1, Data = new InputData {
            Keyboard = new NativeKeyboardInput { Key = 0xA2, Flags = down ? 0u : 2u },
        } };
        if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(NativeInput))) != 1)
            throw new InvalidOperationException("Could not change Control key state.");
    }

    public static bool ControlDown() { return (GetAsyncKeyState(0x11) & 0x8000) != 0; }

    public static void RecentKey(ushort key, bool shift) {
        var input = new List<NativeInput>();
        if (shift) input.Add(KeyInput(0xA0, false));
        input.Add(KeyInput(key, false));
        input.Add(KeyInput(key, true));
        if (shift) input.Add(KeyInput(0xA0, true));
        if (SendInput((uint)input.Count, input.ToArray(), Marshal.SizeOf(typeof(NativeInput))) != input.Count)
            throw new InvalidOperationException("Could not send the switcher input.");
    }

    private static NativeInput KeyInput(ushort key, bool up) {
        return new NativeInput { Type = 1, Data = new InputData {
            Keyboard = new NativeKeyboardInput { Key = key, Flags = up ? 2u : 0u },
        } };
    }

    public static void HistoryArrow(ushort key, int repeats) {
        var arrow = KeyInput(key, false);
        var release = KeyInput(key, true);
        arrow.Data.Keyboard.Flags |= 1;
        release.Data.Keyboard.Flags |= 1;
        var size = Marshal.SizeOf(typeof(NativeInput));
        try {
            if (SendInput(2, new[] { KeyInput(0xA4, false), arrow }, size) != 2)
                throw new InvalidOperationException("Could not send native Alt arrow key-down.");
            for (var count = 0; count < repeats; ++count) {
                Thread.Sleep(150);
                if (SendInput(1, new[] { arrow }, size) != 1)
                    throw new InvalidOperationException("Could not repeat the held arrow key.");
            }
        } finally {
            if (SendInput(2, new[] { release, KeyInput(0xA4, true) }, size) != 2)
                throw new InvalidOperationException("Could not release native Alt arrow input.");
        }
    }

    public static void PressPointer() { mouse_event(2, 0, 0, 0, UIntPtr.Zero); }
    public static void ReleasePointer() { mouse_event(4, 0, 0, 0, UIntPtr.Zero); }
    public static bool LeftPointerDown() { return (GetAsyncKeyState(1) & 0x8000) != 0; }
    public static bool SendPointerMove(int x, int y) {
        var left = GetSystemMetrics(76);
        var top = GetSystemMetrics(77);
        var width = GetSystemMetrics(78);
        var height = GetSystemMetrics(79);
        if (x < left || x >= left + width || y < top || y >= top + height) return false;
        var input = new NativeInput { Data = new InputData { Mouse = new NativeMouseInput {
            X = (int)(((x - left) + 0.5) * 65536 / width),
            Y = (int)(((y - top) + 0.5) * 65536 / height), Flags = 0xc001,
        } } };
        return SendInput(1, new[] { input }, Marshal.SizeOf(typeof(NativeInput))) == 1;
    }
    public static void RightClick() {
        mouse_event(8, 0, 0, 0, UIntPtr.Zero);
        mouse_event(16, 0, 0, 0, UIntPtr.Zero);
    }

    public static bool FocusWindow(IntPtr window, uint expectedProcess) {
        uint owner;
        GetWindowThreadProcessId(window, out owner);
        if (owner != expectedProcess) return false;
        uint foregroundOwner;
        uint active = GetWindowThreadProcessId(GetForegroundWindow(), out foregroundOwner);
        uint caller = GetCurrentThreadId();
        bool attached = active != 0 && active != caller && AttachThreadInput(caller, active, true);
        try { return SetForegroundWindow(window); }
        finally { if (attached) AttachThreadInput(caller, active, false); }
    }

    public static bool OwnsForeground(uint expectedProcess) {
        return ForegroundProcess() == expectedProcess;
    }

    public static bool OwnsExactForeground(IntPtr window, uint expectedProcess) {
        uint owner;
        return GetForegroundWindow() == window &&
            GetWindowThreadProcessId(window, out owner) != 0 && owner == expectedProcess;
    }

    public static bool OwnsForegroundRoot(IntPtr window, uint expectedProcess) {
        uint owner;
        var active = GetForegroundWindow();
        return GetWindowThreadProcessId(active, out owner) != 0 && owner == expectedProcess &&
            GetAncestor(active, 3) == window;
    }

    public static string WindowClass(IntPtr window) {
        var name = new StringBuilder(128);
        GetClassName(window, name, name.Capacity);
        return name.ToString();
    }

    public static IntPtr VisibleWindow(uint process, string name) {
        IntPtr result = IntPtr.Zero;
        EnumWindows(delegate(IntPtr window, IntPtr unused) {
            uint owner;
            GetWindowThreadProcessId(window, out owner);
            if (owner != process || !IsWindowVisible(window) || WindowClass(window) != name) return true;
            result = window;
            return false;
        }, IntPtr.Zero);
        return result;
    }

    public static int[] WindowFrame(IntPtr window) {
        Rectangle frame;
        return GetWindowRect(window, out frame)
            ? new[] { frame.Left, frame.Top, frame.Right - frame.Left, frame.Bottom - frame.Top }
            : new int[0];
    }

    public static int[] WorkArea(IntPtr window) {
        var info = new MonitorInformation { Size = (uint)Marshal.SizeOf(typeof(MonitorInformation)) };
        return GetMonitorInfo(MonitorFromWindow(window, 2), ref info)
            ? new[] { info.Work.Left, info.Work.Top, info.Work.Right, info.Work.Bottom }
            : new int[0];
    }

    public static int NonClientTarget(IntPtr window, int x, int y) {
        IntPtr result;
        IntPtr point = new IntPtr(unchecked((int)(((uint)y << 16) | ((uint)x & 0xffff))));
        return SendMessageTimeout(window, 0x84, IntPtr.Zero, point, 2, 200, out result) != IntPtr.Zero
            ? result.ToInt32() : 0;
    }

    public static bool MovingWindow(IntPtr window) {
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        uint process;
        var thread = GetWindowThreadProcessId(window, out process);
        return thread != 0 && GetGUIThreadInfo(thread, ref info) && info.MoveSize == window;
    }

    public static int PointerTargetAlpha(int x, int y) {
        var target = WindowFromPoint(new Point { X = x, Y = y });
        uint key, flags;
        byte alpha;
        return GetLayeredWindowAttributes(target, out key, out alpha, out flags) && (flags & 2) != 0 ? alpha : -1;
    }

    public static string PointerWindowClass(int x, int y) {
        return WindowClass(WindowFromPoint(new Point { X = x, Y = y }));
    }

    public static IntPtr QuickViewRoot(IntPtr main, int x, int y, uint expectedProcess) {
        var root = GetAncestor(WindowFromPoint(new Point { X = x, Y = y }), 2);
        uint owner;
        var name = new StringBuilder(128);
        return root != IntPtr.Zero && root != main && GetWindow(root, 4) == main &&
            GetWindowThreadProcessId(root, out owner) != 0 && owner == expectedProcess &&
            GetClassName(root, name, name.Capacity) != 0 && name.ToString() == "AvenQuickView"
            ? root : IntPtr.Zero;
    }

    public static bool XamlSiteOwnsControl(IntPtr preview, int x, int y, uint expectedProcess) {
        var child = WindowFromPoint(new Point { X = x, Y = y });
        uint owner;
        while (child != IntPtr.Zero &&
            GetWindowThreadProcessId(child, out owner) != 0 && owner == expectedProcess) {
            var parent = GetParent(child);
            if (parent == preview) {
                var name = new StringBuilder(128);
                GetClassName(child, name, name.Capacity);
                return name.ToString() == "Microsoft.UI.Content.DesktopChildSiteBridge";
            }
            child = parent;
        }
        return false;
    }

    public static uint ForegroundProcess() {
        uint owner;
        GetWindowThreadProcessId(GetForegroundWindow(), out owner);
        return owner;
    }

    public static bool OwnsPointerTarget(int x, int y, uint expectedProcess) {
        uint owner;
        GetWindowThreadProcessId(WindowFromPoint(new Point { X = x, Y = y }), out owner);
        return owner == expectedProcess;
    }

    public static IntPtr OwnedAuxiliaryWindow(IntPtr parent, uint expected, string expectedTitle) {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr candidate, IntPtr ignored) {
            uint owner;
            if (!IsWindowVisible(candidate) || GetWindow(candidate, 4) != parent ||
                GetWindowThreadProcessId(candidate, out owner) == 0 || owner != expected) return true;
            var title = new StringBuilder(128);
            GetWindowText(candidate, title, title.Capacity);
            if (title.ToString() != expectedTitle) return true;
            found = candidate;
            return false;
        }, IntPtr.Zero);
        return found;
    }

    public static bool ChromiumOwnsPointerTarget(IntPtr parent, int x, int y) {
        var target = WindowFromPoint(new Point { X = x, Y = y });
        if (!IsChild(parent, target)) return false;
        var name = new StringBuilder(128);
        for (var child = target; child != IntPtr.Zero && child != parent; child = GetParent(child)) {
            GetClassName(child, name, name.Capacity);
            if (name.ToString() == "CefBrowserWindow" ||
                name.ToString().StartsWith("Chrome_", StringComparison.Ordinal)) return true;
        }
        return false;
    }

    public static int[] CursorLocation() {
        Point point;
        return GetPhysicalCursorPos(out point) ? new[] { point.X, point.Y } : new int[0];
    }

    public static IntPtr[] VisibleChromiumChildren(IntPtr parent) {
        var children = new System.Collections.Generic.List<IntPtr>();
        EnumChildWindows(parent, delegate(IntPtr window, IntPtr value) {
            if (!IsWindowVisible(window)) return true;
            var name = new StringBuilder(128);
            GetClassName(window, name, name.Capacity);
            if (name.ToString().StartsWith("Chrome_", StringComparison.Ordinal)) children.Add(window);
            return true;
        }, IntPtr.Zero);
        return children.ToArray();
    }

    public static IntPtr VisibleChromiumRoot(IntPtr parent) {
        foreach (var child in VisibleChromiumChildren(parent)) {
            for (var root = child; root != IntPtr.Zero && root != parent; root = GetParent(root))
                if (GetParent(root) == parent) return root;
        }
        return IntPtr.Zero;
    }

    public static bool MountedChromiumRoot(IntPtr parent, IntPtr child, bool suspended) {
        return child != IntPtr.Zero && GetParent(child) == parent &&
            IsWindowEnabled(child) == !suspended && (!suspended || !IsWindowVisible(child));
    }

    public static string[] ChromiumGeometry(IntPtr parent) {
        var result = new List<string>();
        foreach (var child in VisibleChromiumChildren(parent)) {
            Rectangle rect;
            if (!GetWindowRect(child, out rect)) continue;
            var name = new StringBuilder(128);
            GetClassName(child, name, name.Capacity);
            result.Add(name + " " + child + " [" + rect.Left + "," + rect.Top + " " +
                (rect.Right - rect.Left) + "x" + (rect.Bottom - rect.Top) + "]");
        }
        return result.ToArray();
    }

    public static int[] FocusHandles(IntPtr parent) {
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        uint owner;
        uint thread = GetWindowThreadProcessId(parent, out owner);
        return thread != 0 && GetGUIThreadInfo(thread, ref info)
            ? new[] { (int)info.Active.ToInt64(), (int)info.Focus.ToInt64() }
            : new int[0];
    }

    public static bool ChromiumHasFocus(IntPtr parent) {
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        uint owner;
        uint thread = GetWindowThreadProcessId(parent, out owner);
        if (thread == 0 || !GetGUIThreadInfo(thread, ref info) || info.Focus == IntPtr.Zero)
            return false;
        foreach (var child in VisibleChromiumChildren(parent))
            if (child == info.Focus || IsChild(child, info.Focus)) return true;
        return false;
    }

    private void Serve() {
        while (true) {
            TcpClient client;
            try { client = listener.AcceptTcpClient(); }
            catch (SocketException) { return; }
            catch (ObjectDisposedException) { return; }
            using (client) {
                client.ReceiveTimeout = 2000;
                try {
                    using (var stream = client.GetStream())
                    using (var reader = new StreamReader(stream, Encoding.ASCII, false, 1024, true)) {
                        string request = reader.ReadLine();
                        if (String.IsNullOrEmpty(request)) continue;
                        string[] parts = request.Split(' ');
                        if (parts.Length < 2) continue;
                        string path = parts[1];
                        requests.AddOrUpdate(path, 1, (key, count) => count + 1);
                        if (path == "/pin-return-away?source-query=private") path = "/pin-return-away";
                        if (path == "/pin-return-home?destination-query=private") path = "/pin-return-home";
                        if (path == "/pin-return-control") {
                            string signal = pinnedReturnNavigation;
                            byte[] decision = Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: 4\r\n\r\n" + signal);
                            stream.Write(decision, 0, decision.Length);
                            continue;
                        }
                        if (path == "/rename-control") {
                            string signal = advanceRenameDocument ? "next" : "wait";
                            byte[] decision = Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: 4\r\n\r\n" + signal);
                            stream.Write(decision, 0, decision.Length);
                            continue;
                        }
                        if (path.StartsWith("/profile-state/", StringComparison.Ordinal)) {
                            string[] values = path.Split('/');
                            if (values.Length == 4) markers[values[2]] = Uri.UnescapeDataString(values[3]);
                            byte[] empty = Encoding.ASCII.GetBytes("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n");
                            stream.Write(empty, 0, empty.Length);
                            continue;
                        }
                        if (path == "/profile-redirect") {
                            byte[] redirect = Encoding.ASCII.GetBytes("HTTP/1.1 302 Found\r\nConnection: close\r\nContent-Length: 0\r\nLocation: http://localhost:" + Port + "/profile-cross\r\n\r\n");
                            stream.Write(redirect, 0, redirect.Length);
                            continue;
                        }
                        if (path == "/download-finished" || path == "/download-work" || path == "/download-library-work" || path == "/download-slow" || path == "/download-reveal-queued") {
                            bool slow = path == "/download-slow";
                            byte[] payload = slow ? new byte[32768] : Encoding.UTF8.GetBytes("Aven downloads fixture\n");
                            int chunks = slow ? 384 : 1;
                            string name = slow ? "slow-fixture.bin" : path == "/download-library-work"
                                ? "work-caf%C3%A9.txt" : path == "/download-reveal-queued"
                                ? "reveal-queued.txt" : "fixture-caf%C3%A9.txt";
                            byte[] attachment = Encoding.ASCII.GetBytes(
                                "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n" +
                                "Content-Disposition: attachment; filename*=UTF-8''" + name +
                                "\r\nContent-Length: " + (payload.Length * chunks) + "\r\n\r\n");
                            stream.Write(attachment, 0, attachment.Length);
                            if (path == "/download-reveal-queued" && !revealDownload.Wait(12000)) continue;
                            for (int i = 0; i < chunks; ++i) {
                                stream.Write(payload, 0, payload.Length);
                                if (slow) Thread.Sleep(70);
                            }
                            continue;
                        }
                        if (path == "/pin-return-home" && !releasePinnedReturn.Wait(16000))
                            continue;
                        bool second = path == "/second" || path == "/split-second";
                        bool third = path == "/split-third";
                        bool fourth = path == "/split-fourth";
                        bool protectedPage = path == "/protected";
                        bool storagePage = path.StartsWith("/profile-", StringComparison.Ordinal);
                        string title = second ? "Second fixture" : "First fixture";
                        if (third) title = "Third fixture";
                        if (path == "/archive-seed?archivemark=work") title = "Archived Work fixture";
                        if (path == "/archive-reopen-key") title = "Keyboard archive fixture";
                        if (path == "/archive-reopen-menu") title = "Menu archive fixture";
                        if (path == "/reorder-draft") title = "Reorder draft";
                        if (path == "/reorder-first") title = "Reorder first";
                        if (path == "/pin-return-away") title = "Away pinned document";
                        if (path == "/pin-return-home") title = "Original pinned document";
                        if (path == "/pin-return-next") title = "Next pinned document";
                        if (path == "/pin-return-folder-away") title = "Folder live document";
                        if (path == "/pin-return-folder-home") title = "Folder original document";
                        if (path == "/pin-return-ordinary") title = "Ordinary return fixture";
                        if (path == "/pin-return-policy") title = "Policy pin document";
                        if (path == "/rename-source") title = "Rename source";
                        if (path == "/rename-next") title = "Next rename document";
                        if (path == "/downloads-reveal-background") title = "Queued download fixture";
                        if (fourth) title = "Fourth fixture";
                        if (protectedPage) title = "Unsaved fixture";
                        if (storagePage) title = "Profile fixture";
                        string html = "<!doctype html><meta charset=utf-8><title>" + title +
                            "</title><style>body{font:18px system-ui;margin:4rem;background:#f5f2ed;color:#222}" +
                            "input{font:inherit;padding:.5rem}.marker{position:fixed;bottom:20px;right:20px;width:36px;height:36px;background:#c62e75}.leading{left:20px;right:auto}</style><h1>" + title + "</h1>" +
                            "<label>Draft <input aria-label=Draft></label><span class=marker aria-hidden=true></span>" +
                            "<p>Juniper</p><p>Juniper</p><p>Juniper</p>";
                        if (path == "/history-first") {
                            html += "<script>addEventListener('keydown', event => {" +
                                "if (event.isTrusted && event.altKey && !event.ctrlKey && !event.shiftKey && !event.metaKey" +
                                " && (event.key === 'ArrowLeft' || event.key === 'ArrowRight'))" +
                                " fetch('/history-key-' + event.key); });</script>";
                        }
                        if (path == "/pin-return-away") {
                            html = html.Replace("aria-label=Draft", "aria-label='Pinned live draft'");
                            html += "<script>const draft = document.querySelector('input');" +
                                "localStorage.setItem('pinned-return-proof', 'same-profile');" +
                                "draft.addEventListener('input', e => { if (e.isTrusted) {" +
                                "window.onbeforeunload = draft.value ? event => { event.preventDefault(); event.returnValue = ''; } : null;" +
                                "fetch('/profile-state/pin-return-draft/' + encodeURIComponent(draft.value)); }});" +
                                "let same = false; async function poll() {" +
                                "const signal = await (await fetch('/pin-return-control')).text();" +
                                "if (signal === 'next') { window.onbeforeunload = null; location.assign('/pin-return-next'); return; }" +
                                "if (signal === 'same' && !same) { same = true; history.replaceState({}, '', '?same=1'); }" +
                                "setTimeout(poll, 220); } poll();</script>";
                        }
                        if (path == "/pin-return-home") {
                            html += "<script>fetch('/profile-state/pin-return-context/' + " +
                                "(localStorage.getItem('pinned-return-proof') || 'none'));</script>";
                        }
                        if (path == "/reorder-draft") {
                            html += "<script>document.querySelector('input').oninput = (event) => {" +
                                "if (event.isTrusted) fetch('/profile-state/reorder-draft/' + encodeURIComponent(event.target.value));" +
                                "};</script>";
                        }
                        if (path == "/rename-source") {
                            html += "<script>const draft = document.querySelector('input');" +
                                "draft.oninput = e => { if (e.isTrusted) fetch('/profile-state/rename-draft/' + encodeURIComponent(draft.value)); };" +
                                "async function poll() { const result = await fetch('/rename-control');" +
                                "if (await result.text() === 'next') location.assign('/rename-next'); else setTimeout(poll, 180); } poll();</script>";
                        }
                        if (path == "/glance-source") {
                            html += "<script>localStorage.setItem('glance-marker','same-profile');</script>";
                        }
                        if (path == "/glance-redirect") {
                            byte[] redirect = Encoding.ASCII.GetBytes("HTTP/1.1 302 Found\r\nLocation: http://localhost:" +
                                Port + "/glance-wrong-profile\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                            stream.Write(redirect, 0, redirect.Length);
                            continue;
                        }
                        if (path == "/glance-draft") {
                            html = html.Replace("First fixture", "Glance fixture")
                                .Replace("aria-label=Draft", "aria-label='Glance draft'");
                            html += "<script>const draft = document.querySelector('input');" +
                                "fetch('/profile-state/glance-context/' + (localStorage.getItem('glance-marker') || 'none'));" +
                                "draft.addEventListener('input', () => { window.onbeforeunload = draft.value ? (event) => {" +
                                "event.preventDefault(); event.returnValue = ''; } : null;" +
                                "fetch('/profile-state/glance-draft/' + encodeURIComponent(draft.value)); });</script>";
                        }
                        if (path == "/quick-source") {
                            html = html.Replace("aria-label=Draft", "aria-label='Source draft'");
                            html += "<p><a href='/quick-target'>Preview this link</a></p>" +
                                "<p><a href='http://localhost:" + Port + "/quick-denied'>Preview assigned link</a></p>" +
                                "<p><a href='/quick-redirect'>Preview redirect</a></p>" +
                                "<script>document.addEventListener('pointerdown', (event) => {" +
                                "fetch('/quick-source-pointer'); if (event.shiftKey) fetch('/quick-source-shift'); });</script>";
                        }
                        if (path == "/quick-target") {
                            html = html.Replace("First fixture", "Quick preview")
                                .Replace("aria-label=Draft", "aria-label='Preview draft'");
                            html += "<style>body{background:#e8eff8}.marker{background:#286ba1}</style>" +
                                "<script>const draft = document.querySelector('input');" +
                                "draft.oninput = function () { window.onbeforeunload = draft.value ? function (event) {" +
                                "event.preventDefault(); event.returnValue = ''; } : null; };</script>";
                        }
                        if (path == "/quick-redirect") {
                            byte[] redirect = Encoding.ASCII.GetBytes("HTTP/1.1 302 Found\r\nLocation: http://localhost:" +
                                Port + "/quick-denied\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                            stream.Write(redirect, 0, redirect.Length);
                            continue;
                        }
                        if (path == "/split-second") {
                            html = html.Replace("aria-label=Draft", "aria-label='Second draft'");
                            html += "<style>body{background:#e8eff8}.marker{background:#286ba1}</style>";
                        }
                        if (third) {
                            html = html.Replace("aria-label=Draft", "aria-label='Third draft'");
                            html += "<style>body{background:#e4f2e3}.marker{background:#337830}</style>";
                        }
                        if (fourth) {
                            html = html.Replace("aria-label=Draft", "aria-label='Fourth draft'");
                            html += "<style>body{background:#f5e8dc}.marker{background:#a8512b}</style>";
                        }
                        if (protectedPage) {
                            html += "<script>document.querySelector('input').oninput = function () {" +
                                "window.onbeforeunload = function (event) { event.preventDefault();" +
                                "event.returnValue = ''; }; };</script>";
                        }
                        if (storagePage) {
                            html += "<script>let input = document.querySelector('input');" +
                                "input.value = (localStorage.getItem('fixture-marker') || '') + '|' + ((document.cookie.match(/(?:^|; )fixture-marker=([^;]+)/)||[])[1] || '');" +
                                "fetch('/profile-state' + location.pathname + '/' + encodeURIComponent(input.value));" +
                                "let seed = location.pathname === '/profile-work-seed' ? 'workmarker' : location.pathname === '/profile-personal-seed' ? 'personalmarker' : '';" +
                                "if (seed) { localStorage.setItem('fixture-marker', seed);" +
                                "document.cookie = 'fixture-marker=' + seed + '; Max-Age=86400; Path=/'; }</script>";
                        }
                        if (path == "/downloads" || path == "/downloads-work" || path == "/downloads-library-work" || path == "/downloads-reveal-background") {
                            string attachment = path == "/downloads-library-work" ? "/download-library-work"
                                : path == "/downloads-work" ? "/download-work" : "/download-finished";
                            html += "<p><a href='" + attachment + "'>Download fixture</a></p>" +
                                "<p><a href='/download-slow'>Download slow fixture</a></p>" +
                                (path == "/downloads-reveal-background" ? "<p><a href='/download-reveal-queued'>Download queued fixture</a></p>" : "") +
                                "<script>const draft = document.querySelector('input');" +
                                "draft.addEventListener('input', () => fetch('/profile-state/download-draft/' + encodeURIComponent(draft.value)));" +
                                "document.querySelectorAll('a').forEach(link => link.addEventListener('focus', () => " +
                                "fetch('/profile-state/download-focus/' + encodeURIComponent(link.getAttribute('href')))));" +
                                "window.addEventListener('focus', () => { let active = document.activeElement;" +
                                "if (active.tagName === 'A') fetch('/profile-state/download-focus/' + encodeURIComponent(active.getAttribute('href'))); });" +
                                "</script>";
                        }
                        if (path == "/overlay" || path == "/keyboard-focus") {
                            if (path == "/keyboard-focus")
                                html += "<label>Last web control <input aria-label='Last web control'></label>";
                            html += "<script>const draft = document.querySelector('input');" +
                                "const marker = document.querySelector('.marker').cloneNode(); marker.classList.add('leading'); document.body.append(marker);" +
                                "draft.addEventListener('input', () => fetch('/profile-state/overlay-draft/' + encodeURIComponent(draft.value)));" +
                                "document.addEventListener('pointerdown', e => {if(e.isTrusted && e.pointerType==='mouse' && e.button===0) fetch('/overlay-page-pointer',{cache:'no-store'});});" +
                                "</script>";
                        }
                        if (path == "/overlay-page-pointer") {
                            byte[] empty = Encoding.ASCII.GetBytes("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n");
                            stream.Write(empty, 0, empty.Length);
                            continue;
                        }
                        byte[] body = Encoding.UTF8.GetBytes(html);
                        byte[] header = Encoding.ASCII.GetBytes(
                            "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: " +
                            body.Length + "\r\n\r\n");
                        stream.Write(header, 0, header.Length);
                        stream.Write(body, 0, body.Length);
                    }
                } catch (IOException) {}
            }
        }
    }

    public void Dispose() { revealDownload.Set(); releasePinnedReturn.Set(); listener.Stop(); }
}
'@

    [AvenTestDesktop]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
    $fixture = [AvenTestDesktop]::new()
    $origin = "http://127.0.0.1:$($fixture.Port)"
    $desktop = [Windows.Automation.AutomationElement]::RootElement
    $children = [Windows.Automation.TreeScope]::Children
    $descendants = [Windows.Automation.TreeScope]::Descendants

    function Wait-For([string]$Description, [scriptblock]$Condition) {
        $deadline = [DateTime]::UtcNow.AddSeconds(12)
        do {
            try { $value = & $Condition }
            catch [Windows.Automation.ElementNotAvailableException] { $value = $null }
            if ($value) { return $value }
            Start-Sleep -Milliseconds 120
        } while ([DateTime]::UtcNow -lt $deadline)
        throw "Timed out waiting for $Description."
    }

    function Find-Named($Parent, [string]$Name, $Type = $null) {
        $nameCondition = [Windows.Automation.PropertyCondition]::new(
            [Windows.Automation.AutomationElement]::NameProperty, $Name)
        if ($Type) {
            $typeCondition = [Windows.Automation.PropertyCondition]::new(
                [Windows.Automation.AutomationElement]::ControlTypeProperty, $Type)
            $nameCondition = [Windows.Automation.AndCondition]::new($nameCondition, $typeCondition)
        }
        $Parent.FindFirst($descendants, $nameCondition)
    }

    function Find-PageElement([string]$Name, $Type) {
        $element = Find-Named -Parent $window -Name $Name -Type $Type
        if ($element) { return $element }
        foreach ($child in [AvenTestDesktop]::VisibleChromiumChildren([IntPtr]$window.Current.NativeWindowHandle)) {
            try {
                $root = [Windows.Automation.AutomationElement]::FromHandle($child)
                if ($root -and $root.Current.Name -eq $Name -and $root.Current.ControlType -eq $Type) {
                    return $root
                }
                if ($root) {
                    $element = Find-Named -Parent $root -Name $Name -Type $Type
                    if ($element) { return $element }
                }
            } catch [Windows.Automation.ElementNotAvailableException] {
                continue
            }
        }
    }

    function Find-FocusedPageField([string]$Name) {
        $field = [Windows.Automation.AutomationElement]::FocusedElement
        if ($field -and $field.Current.Name -eq $Name -and
            $field.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
            [AvenTestDesktop]::ChromiumHasFocus([IntPtr]$window.Current.NativeWindowHandle)) {
            return $field
        }
    }

    function Find-AvenElement([string]$Name, $Type = $null) {
        $result = Find-Named -Parent $window -Name $Name -Type $Type
        if ($result -and !$result.Current.IsOffscreen) { return $result }
        $owner = [Windows.Automation.PropertyCondition]::new(
            [Windows.Automation.AutomationElement]::ProcessIdProperty, $process.Id)
        foreach ($root in $desktop.FindAll($children, $owner)) {
            $result = Find-Named -Parent $root -Name $Name -Type $Type
            if ($result -and !$result.Current.IsOffscreen) { return $result }
        }
    }

    function Click-Element($Element) {
        $bounds = $Element.Current.BoundingRectangle
        if ($bounds.IsEmpty) { throw 'The Aven control has no visible bounds.' }
        $x = [int]($bounds.X + $bounds.Width / 2)
        $y = [int]($bounds.Y + $bounds.Height / 2)
        if ($TestDownloadLibrary -and ![AvenTestDesktop]::OwnsForeground($process.Id)) {
            throw 'Aven lost foreground before Downloads Library pointer input.'
        }
        if (![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
            if ($TestDownloadLibrary) { throw 'Another window covers the Downloads Library control.' }
            Focus-AvenWindow $window | Out-Null
            if (![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
                throw 'Another window covers the Aven control.'
            }
        }
        Move-Pointer $x $y
        [AvenTestDesktop]::Click()
    }

    function Open-DownloadLink([string]$Name, [string]$Path) {
        Press '^l'
        Wait-CommandInput | Out-Null
        Press '{ESC}'
        Wait-For 'command closed before Chromium keyboard input' {
            !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
        $link = Find-PageElement $Name ([Windows.Automation.ControlType]::Hyperlink)
        $report["chromium_ax_$($Path.TrimStart('/').Replace('-', '_'))"] = [bool]$link
        if ($link -and !$link.Current.HasKeyboardFocus) {
            try { $link.SetFocus() }
            catch [Windows.Automation.ElementNotAvailableException] {
                Write-Verbose 'The link was replaced during focus. Continue with keyboard navigation.'
            }
            Start-Sleep -Milliseconds 250
        }
        for ($attempt = 0; $attempt -lt 5 -and $fixture.StorageMarker('download-focus') -cne $Path; ++$attempt) {
            Press '{TAB}'
            Start-Sleep -Milliseconds 250
        }
        Wait-StorageMarker '/download-focus' $Path
        Press '{ENTER}'
        Wait-For "loopback attachment request $Path" { $fixture.RequestCount($Path) -gt 0 } | Out-Null
    }

    function Invoke-DownloadAction([string]$Name) {
        Wait-For "invoke download action $Name" {
            $button = Find-AvenElement $Name ([Windows.Automation.ControlType]::Button)
            if (!$button -or !$button.Current.IsEnabled) { return }
            $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            $true
        } | Out-Null
    }

    function Press([string]$Keys) {
        if ($process -and ![AvenTestDesktop]::OwnsForeground($process.Id)) {
            if (($QuickViewOnly -and $TestQuickViewRail) -or $SpaceEditorAutosaveOnly -or $TestDownloadLibrary) {
                throw 'Aven lost foreground before keyboard input.'
            }
            Focus-AvenWindow $window | Out-Null
        }
        [Windows.Forms.SendKeys]::SendWait($Keys)
    }

    function Invoke-Button([string]$Name) {
        Wait-For "invoke $Name" {
            $button = Find-Named -Parent $window -Name $Name -Type ([Windows.Automation.ControlType]::Button)
            if (!$button -or !$button.Current.IsEnabled) { return }
            try {
                $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
                return $true
            } catch {
                if ($_.Exception.InnerException -isnot [Windows.Automation.ElementNotAvailableException]) { throw }
            }
        } | Out-Null
    }

    function Move-Pointer([double]$X, [double]$Y) {
        if (![AvenTestDesktop]::SetCursorPos([int]$X, [int]$Y)) {
            throw 'Could not move the pointer.'
        }
    }

    function Invoke-MenuItem([string]$Name) {
        $item = Wait-For $Name {
            $item = Find-Named -Parent $window -Name $Name -Type ([Windows.Automation.ControlType]::MenuItem)
            if ($item) { return $item }
            $owner = [Windows.Automation.PropertyCondition]::new(
                [Windows.Automation.AutomationElement]::ProcessIdProperty, $process.Id)
            foreach ($topLevel in $desktop.FindAll($children, $owner)) {
                $item = Find-Named -Parent $topLevel -Name $Name -Type ([Windows.Automation.ControlType]::MenuItem)
                if ($item) { return $item }
            }
        }
        $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    }

    function Open-TabMenu([string]$Title) {
        $tab = Wait-For $Title { Find-Named -Parent $window -Name $Title -Type ([Windows.Automation.ControlType]::Button) }
        $bounds = $tab.Current.BoundingRectangle
        $x = [int]($bounds.X + $bounds.Width / 2)
        $y = [int]($bounds.Y + $bounds.Height / 2)
        if ($SpaceEditorAutosaveOnly -and
            (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id) -or
             ![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id))) {
            throw 'The exact Aven Space menu does not own foreground and the pointer target.'
        }
        if (![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
            Focus-AvenWindow $window | Out-Null
            if (![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
                throw 'Another window covers the Aven tab.'
            }
        }
        Move-Pointer $x $y
        Start-Sleep -Milliseconds 150
        if ($SpaceEditorAutosaveOnly -and
            (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id) -or
             ![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id))) {
            throw 'The exact Aven Space menu lost foreground or the pointer target.'
        }
        [AvenTestDesktop]::RightClick()
    }

    function Open-FooterMenu {
        Invoke-Button 'Create New'
    }

    function Read-Workspace {
        # Swift can atomically replace the saved snapshot while this read is open.
        $path = Join-Path $fixtureProfileRoot 'Workspace.json'
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $stream = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
        try {
            $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::Default, $true)
            try { $content = $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $stream.Dispose() }
        $content | ConvertFrom-Json
    }

    function Name-WorkspaceItem([string]$Name) {
        $fieldControl = Wait-For 'name field in the Workspace dialog' {
            Find-Named -Parent $window -Name 'Name' -Type ([Windows.Automation.ControlType]::Edit)
        }
        $fieldControl.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($Name)
        Invoke-Button 'Save'
        Wait-For 'Workspace dialog dismissed' {
            !(Find-Named -Parent $window -Name 'Name' -Type ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
    }

    function Wait-CommandInput([string]$Name = 'Search or Enter URL') {
        Wait-For 'focused command field' {
            $edit = [Windows.Automation.AutomationElement]::FocusedElement
            if ($edit -and $edit.Current.ProcessId -eq $process.Id -and
                $edit.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
                $edit.Current.Name -eq $Name) { $edit }
        }
    }

    function Select-ComboItem([string]$Name, [string]$Value) {
        $combo = Wait-For $Name { Find-Named -Parent $window -Name $Name -Type ([Windows.Automation.ControlType]::ComboBox) }
        $combo.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
        $option = Wait-For $Value {
            Find-Named -Parent $window -Name $Value -Type ([Windows.Automation.ControlType]::ListItem)
        }
        $option.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    }

    function Navigate-Fixture([string]$URL, [switch]$NewTab, [switch]$ExpectDenied) {
        if ($NewTab) { Press '^t' } else { Press '^l' }
        $field = Wait-CommandInput
        $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($URL)
        Wait-For 'full URL and selected direct result' {
            $field = Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)
            $direct = Find-Named -Parent $window -Name 'Open URL' -Type ([Windows.Automation.ControlType]::Button)
            $field -and $direct -and $direct.Current.ItemStatus -eq 'Selected' -and
                $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq $URL
        } | Out-Null
        Press '{ENTER}'
        if (!$ExpectDenied) {
            Wait-For 'command dismissed after submitting the fixture URL' {
                !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
            } | Out-Null
        }
    }

    function Wait-StorageMarker([string]$Path, [string]$Expected) {
        Wait-For "profile storage marker $Expected from $Path" {
            $fixture.StorageMarker($Path.TrimStart('/')) -ceq $Expected
        } | Out-Null
    }

    function Start-WorkspaceBrowser([string[]]$AdditionalArguments) {
        $accessibility = if (!$UseDefaultRendererAccessibility) { @('--force-renderer-accessibility') } else { @() }
        Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ArgumentList (@(
            ('--user-data-dir="' + $fixtureProfileRoot + '"')
        ) + $accessibility + $AdditionalArguments) -PassThru
    }

    function Wait-BrowserWindow($Browser, [string]$Description) {
        Wait-For $Description {
            if ($Browser.HasExited) { throw "Aven exited during startup with code $($Browser.ExitCode)." }
            $owner = [Windows.Automation.PropertyCondition]::new(
                [Windows.Automation.AutomationElement]::ProcessIdProperty, $Browser.Id)
            if ($SpaceEditorAutosaveOnly -or $KeyboardFocusOnly -or $OrdinaryReorderOnly) {
                $desktop.FindAll($children, $owner) | Where-Object {
                    [AvenTestDesktop]::WindowClass([IntPtr]$_.Current.NativeWindowHandle) -ceq 'AvenPrimaryIslandWindow'
                } | Select-Object -First 1
                return
            }
            $Browser.Refresh()
            $handle = $Browser.MainWindowHandle
            if ($handle -ne [IntPtr]::Zero) {
                $candidate = [Windows.Automation.AutomationElement]::FromHandle($handle)
                if ($candidate -and $candidate.Current.Name -eq 'Aven') { return $candidate }
            }
            $desktop.FindFirst($children, $owner)
        }
    }

    function Observe-PrimaryFrame($Browser) {
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ($Browser.HasExited) { throw "Aven exited during startup with code $($Browser.ExitCode)." }
            $owner = [AvenTestDesktop]::VisibleWindow($Browser.Id, 'AvenPrimaryIslandWindow')
            if ($owner -ne [IntPtr]::Zero) {
                $frame = [AvenTestDesktop]::WindowFrame($owner)
                if ($frame.Count -eq 4) {
                    return @{ hwnd = $owner; frame = $frame; observed_ms = $deadline.Elapsed.TotalMilliseconds;
                        dpi = [AvenTestDesktop]::GetDpiForWindow($owner); work = [AvenTestDesktop]::WorkArea($owner) }
                }
            }
            Start-Sleep -Milliseconds 10
        } while ($deadline.Elapsed.TotalSeconds -lt 12)
        throw 'The exact primary Island never became visible.'
    }

    function Focus-AvenWindow($Window) {
        $handle = [IntPtr]$Window.Current.NativeWindowHandle
        if ($handle -eq [IntPtr]::Zero) { throw 'Aven has no native window handle.' }
        [AvenTestDesktop]::FocusWindow($handle, $process.Id) | Out-Null
        if (![AvenTestDesktop]::OwnsForeground($process.Id)) {
            $bounds = $Window.Current.BoundingRectangle
            $x = [int]($bounds.X + $bounds.Width * 0.55)
            $y = [int]($bounds.Y + 12)
            if ([AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
                Move-Pointer $x $y
                [AvenTestDesktop]::Click()
            }
        }
        Wait-For 'foreground Aven process' { [AvenTestDesktop]::OwnsForeground($process.Id) } | Out-Null
        return $handle
    }

    function Save-Capture([string]$Name, $Target = $window) {
        Start-Sleep -Milliseconds 170
        if ($process -and ![AvenTestDesktop]::OwnsForeground($process.Id)) {
            throw 'Aven did not own the foreground at capture.'
        }
        $bounds = if ($Target) { $Target.Current.BoundingRectangle } else { $null }
        if (!$bounds -or $bounds.IsEmpty) { return }
        $desktopBounds = [Windows.Forms.SystemInformation]::VirtualScreen
        $area = [Drawing.Rectangle]::Intersect($desktopBounds, [Drawing.Rectangle]::new(
            [int]$bounds.X, [int]$bounds.Y, [int]$bounds.Width, [int]$bounds.Height))
        if ($area.IsEmpty) { return }
        $bitmap = [Drawing.Bitmap]::new($area.Width, $area.Height)
        try {
            $graphics = [Drawing.Graphics]::FromImage($bitmap)
            try {
                $graphics.CopyFromScreen($area.Location, [Drawing.Point]::Empty, $area.Size)
                $bitmap.Save((Join-Path $run "$Name.png"), [Drawing.Imaging.ImageFormat]::Png)
            } finally { $graphics.Dispose() }
        } finally { $bitmap.Dispose() }
    }

    function Capture-LiveOverlay([string]$Name, [switch]$Leading) {
        if ($SpaceEditorAutosaveOnly -and ![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
            throw "The exact Space editor owner does not have foreground for $Name."
        }
        if (![AvenTestDesktop]::OwnsForeground($process.Id)) {
            Focus-AvenWindow $window | Out-Null
        }
        $bounds = $window.Current.BoundingRectangle
        $x = if ($Leading) { $bounds.Left + 80 } else { $bounds.Right - 80 }
        if (![AvenTestDesktop]::OwnsPointerTarget([int]$x,
                [int]($bounds.Bottom - 80), $process.Id)) {
            throw "Another window covers the Chromium paint sample in $Name."
        }
        Save-Capture $Name
        $bitmap = [Drawing.Bitmap]::new((Join-Path $run "$Name.png"))
        try {
            $sampleX = if ($Leading) { 80 } else { $bitmap.Width - 80 }
            $sample = $bitmap.GetPixel($sampleX, $bitmap.Height - 80)
            if ($sample.R -lt 140 -or $sample.R -lt $sample.G * 2.5 -or $sample.B -lt 65) {
                throw "The live Chromium paint marker is not visible in $Name."
            }
        } finally { $bitmap.Dispose() }
    }

    function Wait-ForExit([string]$Phase) {
        if (!$process.WaitForExit(12000)) {
            $process.Refresh()
            $report.remaining_main_window = $process.MainWindowHandle.ToInt64()
            $report.remaining_process_id = $process.Id
            if ($OverlayMotionOnly) {
                $debugger = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Debuggers\arm64\cdb.exe'
                if (Test-Path -LiteralPath $debugger) {
                    $trace = Join-Path $run 'shutdown-stack.txt'
                    $arguments = @('-pv', '-p', "$($process.Id)", '-y', ('"' + (Split-Path $exe) + '"'),
                        '-logo', ('"' + $trace + '"'), '-c', '"k; qd"')
                    $diagnostic = Start-Process -FilePath $debugger -ArgumentList $arguments -WindowStyle Hidden -PassThru
                    if (!$diagnostic.WaitForExit(5000)) { $diagnostic.Kill() }
                }
            }
            throw "The browser process stayed alive after $Phase."
        }
        if ($process.ExitCode -ne 0) { throw "Aven exited with code $($process.ExitCode) after $Phase." }
    }

    function Request-WindowClose {
        if (![AvenTestDesktop]::PostMessage([IntPtr]$window.Current.NativeWindowHandle,
                0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'Could not send the close request to the Aven window.'
        }
    }

    function Test-ProfileWorkflow {
        Open-FooterMenu
        Invoke-MenuItem ('New Profile' + [char]0x2026)
        Name-WorkspaceItem 'Work profile'
        Wait-For 'saved Work profile' {
            (Read-Workspace).profiles | Where-Object { $_.name -eq 'Work profile' }
        } | Out-Null
        Open-FooterMenu
        Invoke-MenuItem ('New Space' + [char]0x2026)
        Select-ComboItem 'Profile' 'Work profile'
        Name-WorkspaceItem 'Isolated Work'
        Wait-For 'new Space in Work profile' {
            $space = Find-Named $window 'Space Isolated Work'
            $space -and $space.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Navigate-Fixture "$origin/profile-work-seed" -NewTab
        Wait-StorageMarker '/profile-work-seed' '|'
        Navigate-Fixture "$origin/profile-work"
        Wait-StorageMarker '/profile-work' 'workmarker|workmarker'

        Invoke-Button 'Space Personal'
        Navigate-Fixture "$origin/profile-personal-seed" -NewTab
        Wait-StorageMarker '/profile-personal-seed' '|'
        Navigate-Fixture "$origin/profile-personal"
        Wait-StorageMarker '/profile-personal' 'personalmarker|personalmarker'
        $report.checks.Add('Two Spaces assigned to separate Swift profile IDs loaded empty cookie and localStorage state on the same origin.')

        Request-WindowClose
        Wait-ForExit 'the first profile quit'
        $saved = Read-Workspace
        $workProfile = $saved.profiles | Where-Object { $_.name -eq 'Work profile' }
        $workSpace = $saved.spaces | Where-Object { $_.name -eq 'Isolated Work' }
        if (!$workProfile.id -or $workSpace.profileID -ne $workProfile.id) {
            throw 'Isolated Work was not stored with the selected profile.'
        }
        $storage = Join-Path $fixtureProfileRoot ('Profile ' + $workProfile.id)
        if (!(Test-Path -LiteralPath (Join-Path $storage 'Local Storage')) -or
            !(Test-Path -LiteralPath (Join-Path $storage 'Network\Cookies'))) {
            throw 'Chromium did not create distinct on-disk storage for the Work profile.'
        }
        $saved | Add-Member -NotePropertyName websiteProfiles -NotePropertyValue @{ localhost = $workProfile.id } -Force
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($saved | ConvertTo-Json -Depth 32), [Text.UTF8Encoding]::new($false))

        $fixture.ClearStorageMarkers()
        $script:process = Start-WorkspaceBrowser @()
        $script:window = Wait-BrowserWindow $process 'Aven window after profile relaunch'
        Focus-AvenWindow $window | Out-Null
        Wait-StorageMarker '/profile-personal' 'personalmarker|personalmarker'
        Invoke-Button 'Space Isolated Work'
        Wait-StorageMarker '/profile-work' 'workmarker|workmarker'
        Save-Capture 'workspace-isolated-profile'
        Invoke-Button 'Space Personal'
        Wait-StorageMarker '/profile-personal' 'personalmarker|personalmarker'
        $report.checks.Add('Both profile-local persistent cookies and localStorage restored after relaunch without crossing the two Spaces.')

        Open-FooterMenu
        Invoke-MenuItem ('New Space' + [char]0x2026)
        Select-ComboItem 'Profile' 'Work profile'
        Name-WorkspaceItem 'Shared Work'
        Wait-For 'second Space sharing Work profile' {
            $space = Find-Named $window 'Space Shared Work'
            $space -and $space.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Navigate-Fixture "$origin/profile-shared" -NewTab
        Wait-StorageMarker '/profile-shared' 'workmarker|workmarker'
        Invoke-Button 'Space Personal'
        Wait-StorageMarker '/profile-personal' 'personalmarker|personalmarker'
        $report.checks.Add('Two Spaces assigned to the same profile shared its persistent site state.')

        $blocked = "http://localhost:$($fixture.Port)/profile-cross"
        Navigate-Fixture $blocked -ExpectDenied
        Wait-For 'profile mismatch status' { Find-Named $window 'This address requires a different profile.' } | Out-Null
        if ($fixture.RequestCount('/profile-cross') -ne 0) {
            throw 'The denied direct destination received an HTTP request.'
        }
        Press '{ESC}'
        Wait-For 'blocked direct command dismissed' {
            !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
        Navigate-Fixture "$origin/profile-redirect"
        Wait-For 'redirect source request' { $fixture.RequestCount('/profile-redirect') -gt 0 } | Out-Null
        Wait-For 'profile redirect status' { Find-Named $window 'This address requires a different profile.' } | Out-Null
        if ($fixture.RequestCount('/profile-cross') -ne 0) {
            throw 'The denied cross-profile endpoint received an HTTP request.'
        }
        Save-Capture 'workspace-profile-denied'
        $report.checks.Add('Direct command and redirect to a different profile were canceled before the target received an HTTP request.')

        Invoke-Button 'Space Isolated Work'
        Wait-For 'Work Space and its live Chromium page selected' {
            $space = Find-Named $window 'Space Isolated Work'
            $page = Find-Named $window 'Profile fixture, selected'
            $space -and $space.Current.ItemStatus -eq 'Selected' -and $page -and
                @([AvenTestDesktop]::VisibleChromiumChildren([IntPtr]$window.Current.NativeWindowHandle)).Count -gt 0
        } | Out-Null
        Navigate-Fixture $blocked
        Wait-For 'same destination opens in Work profile' { $fixture.RequestCount('/profile-cross') -gt 0 } | Out-Null
        Invoke-Button 'Space Personal'
        Wait-StorageMarker '/profile-personal' 'personalmarker|personalmarker'
        Press '^w'
        Wait-For 'first fixture selected after closing Personal storage fixture' {
            $essential = Find-Named $window 'Essential First fixture'
            if ($essential) { $essential.Current.ItemStatus -eq 'Selected' } else { Find-Named $window 'First fixture, selected' }
        } | Out-Null
        $report.checks.Add('The same destination opened from the matching Work profile and the Personal page remained in its own context.')
    }

    $initialPath = if ($GlanceOnly) { '/glance-source' } elseif ($DownloadsOnly) { '/downloads' } elseif ($QuickViewOnly) { '/quick-source' } elseif ($KeyboardFocusOnly) { '/keyboard-focus' } elseif ($OverlayMotionOnly -or $SpaceEditorOnly) { '/overlay' } else { '/first' }
    if ($TestDownloadLibrary -and (!$DownloadCaptureProbe -or !$DownloadsOnly)) {
        throw 'Downloads Library requires the native capture probe and DownloadsOnly.'
    }
    if ($TestDownloadLibraryReveal -and !$TestDownloadLibrary) {
        throw 'Explorer selection requires TestDownloadLibrary.'
    }
    if ($TestDownloadLibraryGrouping -and (!$TestDownloadLibrary -or $TestDownloadLibraryReveal)) {
        throw 'Downloads grouping requires TestDownloadLibrary and runs independently of the full Explorer fixture.'
    }
    if ($TestLibraryRail -and !$TestDownloadLibraryReveal) {
        throw 'Library rail continuity requires the real Downloads and Explorer fixture.'
    }
    if ($DownloadCaptureProbe) {
        if (!$DownloadsOnly) { throw 'The repository probe requires DownloadsOnly.' }
        $DownloadCaptureProbe = (Resolve-Path -LiteralPath $DownloadCaptureProbe).Path
        $personal = 'D1000000-0000-0000-0000-000000000001'
        $work = 'D1000000-0000-0000-0000-000000000002'
        $personalSpace = 'D1000000-0000-0000-0000-000000000003'
        $workSpace = 'D1000000-0000-0000-0000-000000000004'
        $personalTab = 'D1000000-0000-0000-0000-000000000005'
        $workTab = 'D1000000-0000-0000-0000-000000000006'
        $workPage = if ($TestDownloadLibrary) { '/downloads-library-work' } else { '/downloads-work' }
        $workAttachment = if ($TestDownloadLibrary) { '/download-library-work' } else { '/download-work' }
        $seed = @{
            version = 1
            profiles = @(@{ id = $personal; name = 'Personal' }, @{ id = $work; name = 'Work' })
            spaces = @(
                @{ id = $personalSpace; name = 'Personal'; symbol = 'house.fill'; profileID = $personal
                   selectedTabID = $personalTab
                   tabs = @(@{ id = $personalTab; url = "$origin/downloads"; title = 'First fixture'; pinned = $false }) },
                @{ id = $workSpace; name = 'Work'; symbol = 'briefcase.fill'; profileID = $work
                   selectedTabID = $workTab
                   tabs = @(@{ id = $workTab; url = "$origin$workPage"; title = 'First fixture'; pinned = $false }) })
            selectedSpaceID = $personalSpace
        }
        if ($TestLibraryRail) {
            $archiveRecord = 'D1000000-0000-0000-0000-000000000007'
            $archivedTab = 'D1000000-0000-0000-0000-000000000008'
            $blockedArchive = 'D1000000-0000-0000-0000-000000000009'
            $archivePath = '/archive-seed?archivemark=work'
            $seed.sidebarPosition = 'right'
            $seed.websiteProfiles = @{ localhost = $work }
            $seed.archivedTabs = @(
                @{ id = $archiveRecord; closedAt = 12; spaceID = $workSpace; profileID = $work
                   tab = @{ id = $archivedTab; url = "$origin$archivePath"; title = 'Archived Work fixture'; pinned = $false } },
                @{ id = $blockedArchive; closedAt = 23; spaceID = $personalSpace; profileID = $personal
                   tab = @{ id = 'D1000000-0000-0000-0000-00000000000A'; url = "http://localhost:$($fixture.Port)/archive-denied"
                            title = 'Unavailable fixture'; pinned = $false } }
            )
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($seed | ConvertTo-Json -Depth 16),
            [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($GlanceOnly -and $GlanceWorkProfile) {
        $personal = 'C1000000-0000-0000-0000-000000000001'
        $work = 'C1000000-0000-0000-0000-000000000002'
        $workSpace = 'C1000000-0000-0000-0000-000000000003'
        $tab = 'C1000000-0000-0000-0000-000000000004'
        $seed = @{
            version = 1
            profiles = @(@{ id = $personal; name = 'Personal' }, @{ id = $work; name = 'Work' })
            spaces = @(@{ id = $workSpace; name = 'Work'; symbol = 'briefcase.fill'; profileID = $work
                          selectedTabID = $tab
                          tabs = @(@{ id = $tab; url = "$origin/glance-source"; title = 'First fixture'; pinned = $false }) })
            selectedSpaceID = $workSpace
            websiteProfiles = @{ localhost = $personal }
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($seed | ConvertTo-Json -Depth 16),
            [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($PinnedReturnOnly) {
        $pinSourceRequest = '/pin-return-away'
        $pinDestinationRequest = '/pin-return-home'
        $pinDestinationServer = $fixture
        $pinDestinationOrigin = $origin
        $pinSourceURL = "$origin$pinSourceRequest"
        $pinDestinationURL = "$origin$pinDestinationRequest"
        if ($TestUnloadPageOrigin) {
            $unloadDestinationFixture = [AvenTestDesktop]::new()
            $port = $unloadDestinationFixture.Port
            if ($port -lt 1024 -or $port -gt 65535 -or $port -eq $fixture.Port -or
                $fixture.Port -lt 1024 -or $fixture.Port -gt 65535) {
                throw 'Expected two different, bounded loopback ports.'
            }
            $pinDestinationServer = $unloadDestinationFixture
            $pinDestinationOrigin = "http://127.0.0.1:$port"
            $pinSourceRequest += '?source-query=private'
            $pinDestinationRequest += '?destination-query=private'
            $pinSourceURL = "$origin$pinSourceRequest#source-fragment"
            $pinDestinationURL = "$pinDestinationOrigin$pinDestinationRequest#destination-fragment"
            $report.unload_origins = @{source=$origin; destination=$pinDestinationOrigin}
        }
        $returnProfile = 'C6000000-0000-0000-0000-000000000001'
        $returnSpace = 'C6000000-0000-0000-0000-000000000002'
        $returnTab = 'C6000000-0000-0000-0000-000000000003'
        $returnFolder = 'C6000000-0000-0000-0000-000000000004'
        $returnFolderTab = 'C6000000-0000-0000-0000-000000000005'
        $returnCold = 'C6000000-0000-0000-0000-000000000006'
        $returnOrdinary = 'C6000000-0000-0000-0000-000000000007'
        $returnBlocked = 'C6000000-0000-0000-0000-000000000008'
        $returnPersonal = 'C6000000-0000-0000-0000-000000000009'
        $seed = @{
            version = 1
            profiles = @(@{ id = $returnPersonal; name = 'Personal' }, @{ id = $returnProfile; name = 'Work' })
            websiteProfiles = @{ localhost = $returnPersonal }
            spaces = @(@{ id = $returnSpace; name = 'Return fixture'; symbol = 'briefcase.fill'; profileID = $returnProfile
                          selectedTabID = $returnTab
                          folders = @(@{ id = $returnFolder; name = 'Return fixture folder'; collapsed = $false })
                          tabs = @(
                            @{ id = $returnTab; url = $pinSourceURL; title = 'Return fixture pin'; pinned = $true
                               pinnedURL = $pinDestinationURL; pinnedTitle = 'Return fixture pin' },
                            @{ id = $returnFolderTab; url = "$origin/pin-return-folder-away"; title = 'Folder live document'
                               pinned = $true; folderID = $returnFolder; pinnedTitle = 'Folder fixture pin'; pinnedURL = "$origin/pin-return-folder-home" },
                            @{ id = $returnCold; url = "$origin/pin-return-cold"; title = 'Unloaded fixture pin'; pinned = $true
                               pinnedURL = "$origin/pin-return-cold-home" },
                            @{ id = $returnOrdinary; url = "$origin/pin-return-ordinary"; title = 'Ordinary return fixture'; pinned = $false },
                            @{ id = $returnBlocked; url = "$origin/pin-return-policy"; title = 'Policy pin document'; pinned = $true
                               pinnedURL = "http://localhost:$($fixture.Port)/pin-return-policy-home" }) })
            selectedSpaceID = $returnSpace
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($seed | ConvertTo-Json -Depth 16),
            [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($HistoryShortcutsOnly) {
        $personal = 'C6000000-0000-0000-0000-000000000001'
        $personalSpace = 'C6000000-0000-0000-0000-000000000002'
        $workSpace = 'C6000000-0000-0000-0000-000000000003'
        $historyTab = 'C6000000-0000-0000-0000-000000000004'
        $seed = @{
            version = 1
            profiles = @(@{ id = $personal; name = 'Personal' })
            spaces = @(
                @{ id = $personalSpace; name = 'Personal'; symbol = 'house.fill'; profileID = $personal
                   selectedTabID = $historyTab
                   tabs = @(@{ id = $historyTab; url = "$origin/history-first"; title = 'First fixture'; pinned = $false }) },
                @{ id = $workSpace; name = 'Work'; symbol = 'briefcase.fill'; profileID = $personal; tabs = @() }
            )
            selectedSpaceID = $personalSpace
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($seed | ConvertTo-Json -Depth 16),
            [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($InlineTabRenameOnly) {
        $renameProfile = 'C5000000-0000-0000-0000-000000000001'
        $renameSpace = 'C5000000-0000-0000-0000-000000000002'
        $renameSource = 'C5000000-0000-0000-0000-000000000003'
        $renameRoot = 'C5000000-0000-0000-0000-000000000004'
        $renameFolder = 'C5000000-0000-0000-0000-000000000005'
        $renameFolderTab = 'C5000000-0000-0000-0000-000000000006'
        $seed = @{
            version = 1
            profiles = @(@{ id = $renameProfile; name = 'Personal' })
            spaces = @(@{ id = $renameSpace; name = 'Personal'; symbol = 'house.fill'; profileID = $renameProfile
                          selectedTabID = $renameSource
                          folders = @(@{ id = $renameFolder; name = 'Rename folder'; collapsed = $false })
                          tabs = @(
                            @{ id = $renameRoot; url = "$origin/rename-root"; title = 'Rename root pin'; pinned = $true },
                            @{ id = $renameFolderTab; url = "$origin/rename-folder"; title = 'Rename folder pin'; pinned = $true; folderID = $renameFolder },
                            @{ id = $renameSource; url = "$origin/rename-source"; title = 'Rename source'; pinned = $false }) })
            selectedSpaceID = $renameSpace
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($seed | ConvertTo-Json -Depth 16),
            [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($OrdinaryReorderOnly) {
        $reorderProfile = 'C4000000-0000-0000-0000-000000000001'
        $reorderSpace = 'C4000000-0000-0000-0000-000000000002'
        $first = 'C4000000-0000-0000-0000-000000000003'
        $draftID = 'C4000000-0000-0000-0000-000000000004'
        $last = 'C4000000-0000-0000-0000-000000000005'
        $pinned = 'C4000000-0000-0000-0000-000000000006'
        $seed = @{
            version = 1
            profiles = @(@{ id = $reorderProfile; name = 'Personal' })
            spaces = @(@{ id = $reorderSpace; name = 'Personal'; symbol = 'house.fill'; profileID = $reorderProfile
                          selectedTabID = $first
                          tabs = @(
                            @{ id = $pinned; url = "$origin/reorder-pin"; title = 'Reorder pin'; pinned = $true },
                            @{ id = $first; url = "$origin/reorder-first"; title = 'Reorder first'; pinned = $false },
                            @{ id = $draftID; url = "$origin/reorder-draft"; title = 'Reorder draft'; pinned = $false },
                            @{ id = $last; url = "$origin/reorder-last"; title = 'Reorder last'; pinned = $false }) })
            selectedSpaceID = $reorderSpace
        }
        if ($TestRightDarkReorder) {
            $seed.sidebarPosition = 'right'
            $seed.spaces[0].theme = @{ appearance = 'dark' }
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($seed | ConvertTo-Json -Depth 16),
            [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($PrimaryPlacementOnly) {
        $workArea = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $seedFrame = @(($workArea.Left + 100), ($workArea.Top + 100),
            [Math]::Min(1700, $workArea.Width - 240), [Math]::Min(1210, $workArea.Height - 240))
        $personal = 'C3000000-0000-0000-0000-000000000001'
        $space = 'C3000000-0000-0000-0000-000000000002'
        $tab = 'C3000000-0000-0000-0000-000000000003'
        $seed = @{
            version = 1
            profiles = @(@{ id = $personal; name = 'Personal' })
            spaces = @(@{ id = $space; name = 'Personal'; symbol = 'house.fill'; profileID = $personal
                          selectedTabID = $tab
                          tabs = @(@{ id = $tab; url = "$origin/protected"; title = 'Unsaved fixture'; pinned = $false }) })
            selectedSpaceID = $space
            primaryWindowFrame = @(@($seedFrame[0], $seedFrame[1]), @($seedFrame[2], $seedFrame[3]))
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($seed | ConvertTo-Json -Depth 16),
            [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($SpaceEditorAutosaveOnly) {
        $personal = 'C2000000-0000-0000-0000-000000000001'
        $work = 'C2000000-0000-0000-0000-000000000002'
        $personalSpace = 'C2000000-0000-0000-0000-000000000003'
        $workSpace = 'C2000000-0000-0000-0000-000000000004'
        $liveTab = 'C2000000-0000-0000-0000-000000000005'
        $seed = @{
            version = 1
            profiles = @(@{ id = $personal; name = 'Personal' }, @{ id = $work; name = 'Work' })
            spaces = @(
                @{ id = $personalSpace; name = 'Personal'; symbol = 'house.fill'; profileID = $personal
                   selectedTabID = $liveTab
                   tabs = @(@{ id = $liveTab; url = "$origin/overlay"; title = 'First fixture'; pinned = $false }) },
                @{ id = $workSpace; name = 'Work'; symbol = 'briefcase.fill'; profileID = $work; tabs = @() }
            )
            selectedSpaceID = $personalSpace
        }
        if ($TestSpaceBackdrop) {
            $seed.spaces[0].theme = @{
                appearance='light'; opacity=1.0
                gradient=@{ hue=0.45; spread=1.0/3.0; hasThirdColor=$true }
            }
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        [IO.File]::WriteAllText((Join-Path $fixtureProfileRoot 'Workspace.json'), ($seed | ConvertTo-Json -Depth 16),
            [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($WebsiteProfileSettingsOnly) {
        $personal = 'B1000000-0000-0000-0000-000000000001'
        $work = 'B1000000-0000-0000-0000-000000000002'
        $workSpace = 'B1000000-0000-0000-0000-000000000003'
        $liveTab = 'B1000000-0000-0000-0000-000000000004'
        $seed = @{
            version = 1
            profiles = @(@{ id = $personal; name = 'Personal' }, @{ id = $work; name = 'Work' })
            spaces = @(@{ id = $workSpace; name = 'Work'; symbol = 'briefcase.fill'; profileID = $work
                          selectedTabID = $liveTab
                          tabs = @(@{ id = $liveTab; url = "$origin/first"; title = 'First fixture'; pinned = $false }) })
            selectedSpaceID = $workSpace
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        $path = Join-Path $fixtureProfileRoot 'Workspace.json'
        [IO.File]::WriteAllText($path, ($seed | ConvertTo-Json -Depth 16), [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } elseif ($ArchiveOnly -or $ReopenArchiveOnly) {
        $personal = 'A1000000-0000-0000-0000-000000000001'
        $work = 'A1000000-0000-0000-0000-000000000002'
        $personalSpace = 'A1000000-0000-0000-0000-000000000003'
        $original = 'A1000000-0000-0000-0000-000000000004'
        $recover = 'A1000000-0000-0000-0000-000000000005'
        $previous = 'A1000000-0000-0000-0000-000000000006'
        $denied = 'A1000000-0000-0000-0000-000000000007'
        $entries = @(
            @{ id = $recover; closedAt = 12; spaceID = $personalSpace; profileID = $work
               tab = @{ id = $previous; url = "$origin/archive-seed?archivemark=work"; title = 'Archived Work fixture'; pinned = $false } },
            @{ id = $denied; closedAt = 23; spaceID = $personalSpace; profileID = $personal
               tab = @{ id = 'A1000000-0000-0000-0000-000000000008'; url = "http://localhost:$($fixture.Port)/archive-denied"; title = 'Unavailable fixture'; pinned = $false } }
        )
        $seed = @{
            version = 1
            profiles = @(@{ id = $personal; name = 'Personal' }, @{ id = $work; name = 'Work' })
            spaces = @(@{ id = $personalSpace; name = 'Personal'; symbol = 'house.fill'; profileID = $personal
                          selectedTabID = $original
                          tabs = @(@{ id = $original; url = "$origin/first"; title = 'First fixture'; pinned = $false }) })
            selectedSpaceID = $personalSpace
            sidebarPosition = 'right'
            websiteProfiles = @{ localhost = $work }
            archivedTabs = $entries
        }
        if ($ReopenArchiveOnly) {
            $menuRecord = 'A1000000-0000-0000-0000-000000000009'
            $menuTab = 'A1000000-0000-0000-0000-000000000010'
            $keyboardRecord = 'A1000000-0000-0000-0000-000000000011'
            $keyboardTab = 'A1000000-0000-0000-0000-000000000012'
            $seed.archivedTabs += @(
                @{ id = $menuRecord; closedAt = 31; spaceID = $personalSpace; profileID = $work
                   tab = @{ id = $menuTab; url = "$origin/archive-reopen-menu"; title = 'Menu archive fixture'; pinned = $false } },
                @{ id = $keyboardRecord; closedAt = 32; spaceID = $personalSpace; profileID = $work
                   tab = @{ id = $keyboardTab; url = "$origin/archive-reopen-key"; title = 'Keyboard archive fixture'; pinned = $false } }
            )
        }
        New-Item -ItemType Directory -Path $fixtureProfileRoot | Out-Null
        $path = Join-Path $fixtureProfileRoot 'Workspace.json'
        [IO.File]::WriteAllText($path, ($seed | ConvertTo-Json -Depth 16), [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
    } else {
        $process = Start-WorkspaceBrowser @("$origin$initialPath")
    }
    $window = if ($PrimaryPlacementOnly) {
        $firstVisible = Observe-PrimaryFrame $process
        [Windows.Automation.AutomationElement]::FromHandle($firstVisible.hwnd)
    } else { Wait-BrowserWindow $process 'Aven window' }
    $hwnd = if ($WebsiteProfileSettingsOnly -or ($SettingsOnly -and $SettingsAutomationOnly) -or ($ArchiveOnly -and $ArchiveAutomationOnly)) {
        [IntPtr]$window.Current.NativeWindowHandle
    } elseif (($QuickViewOnly -and $TestQuickViewRail) -or $TitleBarOnly -or $SpaceEditorAutosaveOnly -or $PrimaryPlacementOnly -or $KeyboardFocusOnly -or $HistoryShortcutsOnly -or $PinnedReturnOnly -or $InlineTabRenameOnly -or $OrdinaryReorderOnly -or $DownloadCaptureProbe -or $TestAbsentDownloadRepository) {
        $handle = [IntPtr]$window.Current.NativeWindowHandle
        Wait-For 'natural foreground ownership by the exact disposable Aven window' {
            [AvenTestDesktop]::OwnsExactForeground($handle, $process.Id)
        } | Out-Null
        $handle
    } else { Focus-AvenWindow $window }
    $firstTitle = if ($PinnedReturnOnly) { 'Away pinned document, selected' } elseif ($PrimaryPlacementOnly) { 'Unsaved fixture, selected' } elseif ($OrdinaryReorderOnly) { 'Reorder first, selected' } elseif ($InlineTabRenameOnly) { 'Rename source, selected' } else { 'First fixture, selected' }
    Wait-For 'first selected tab' { Find-Named $window $firstTitle } | Out-Null
    if ($HistoryShortcutsOnly) {
        $button = [Windows.Automation.ControlType]::Button
        $edit = [Windows.Automation.ControlType]::Edit
        $document = [Windows.Automation.ControlType]::Document
        $value = [Windows.Automation.ValuePattern]::Pattern
        $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
        $renderer = Wait-For 'one visible Chromium history browser' {
            $child = [AvenTestDesktop]::VisibleChromiumRoot($hwnd)
            if ($child -ne [IntPtr]::Zero) { $child }
        }
        function History-Page([string]$Title, [string]$Path) {
            Wait-For "owned page $Title at $Path" {
                $workspace = Read-Workspace
                $space = $workspace.spaces | Where-Object { $_.id -ceq $personalSpace }
                $workspace.selectedSpaceID -ceq $personalSpace -and
                    $space.selectedTabID -ceq $historyTab -and $space.tabs.Count -eq 1 -and
                    $space.tabs[0].url -ceq "$origin$Path" -and
                    [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -eq $renderer -and
                    (Find-PageElement $Title $document)
            } | Out-Null
        }
        function History-Arrow([string]$Keys, [int]$Repeat = 0) {
            if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
                throw 'The browser lost its owned keyboard target before Alt arrow input.'
            }
            $key = if ($Keys -ceq '%{LEFT}') { 0x25 } else { 0x27 }
            [AvenTestDesktop]::HistoryArrow($key, $Repeat)
        }
        function History-Key([string]$Keys, [bool]$Page, [int]$Repeat = 0) {
            $target = if ($Page) { Find-PageElement 'Draft' $edit } else { Find-Named -Parent $window -Name 'Aven Menu' -Type $button }
            if (!$target) { throw 'Missing history keyboard focus control.' }
            $target.SetFocus()
            Wait-For 'the exact page or WinUI control focused' {
                $target.Current.HasKeyboardFocus -and
                    [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -and
                    [AvenTestDesktop]::ChromiumHasFocus($hwnd) -eq $Page
            } | Out-Null
            if ($Keys -ceq '%{LEFT}' -or $Keys -ceq '%{RIGHT}') {
                History-Arrow $Keys $Repeat
            } else { Press $Keys }
        }
        History-Page 'First fixture' '/history-first'
        Wait-For 'both native history actions disabled on the initial page' {
            $back = Find-Named -Parent $window -Name 'Back' -Type $button
            $forward = Find-Named -Parent $window -Name 'Forward' -Type $button
            $back -and $forward -and !$back.Current.IsEnabled -and !$forward.Current.IsEnabled
        } | Out-Null
        History-Key '%{LEFT}' $true
        History-Key '%{RIGHT}' $true
        Start-Sleep -Milliseconds 600
        $report.disabled_history_dom_events = @{
            left=$fixture.RequestCount('/history-key-ArrowLeft')
            right=$fixture.RequestCount('/history-key-ArrowRight')
        }
        History-Page 'First fixture' '/history-first'
        if ($fixture.RequestCount('/history-first') -ne 1) {
            throw 'An unavailable history direction requested the page again.'
        }
        $report.checks.Add('With both native history directions unavailable, Alt arrows left the same page and request count intact.')

        Navigate-Fixture "$origin/second"
        History-Page 'Second fixture' '/second'
        Navigate-Fixture "$origin/protected"
        History-Page 'Unsaved fixture' '/protected'
        History-Key -Keys '%{LEFT}' -Page $false -Repeat 2
        History-Page 'Second fixture' '/second'
        History-Key '%{LEFT}' $false
        History-Page 'First fixture' '/history-first'
        History-Key '%{RIGHT}' $false
        History-Page 'Second fixture' '/second'
        $report.checks.Add('One native Alt arrow from WinUI moves exactly one entry in either direction in the same tab.')

        History-Key '%{RIGHT}' $true
        History-Page 'Unsaved fixture' '/protected'
        History-Key -Keys '%{LEFT}' -Page $true -Repeat 2
        History-Page 'Second fixture' '/second'
        History-Key '%{LEFT}' $true
        History-Page 'First fixture' '/history-first'
        History-Key '%{RIGHT}' $true
        History-Page 'Second fixture' '/second'
        $report.checks.Add('The current Chromium page performs one-entry Back and Forward through the same browser and tab.')

        $draft = Find-PageElement 'Draft' $edit
        $draft.SetFocus()
        $back = Find-Named -Parent $window -Name 'Back' -Type $button
        $bounds = $back.Current.BoundingRectangle
        $x = [int]($bounds.Left + $bounds.Width / 2)
        $y = [int]($bounds.Top + $bounds.Height / 2)
        Move-Pointer ($x + 9) ($y + 70)
        if (![AvenTestDesktop]::SendPointerMove($x, $y)) { throw 'Could not hover the Back control.' }
        Wait-For 'the Back hover target and unchanged foreground Chromium keyboard focus' {
            [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -and
                [AvenTestDesktop]::ChromiumHasFocus($hwnd) -and
                [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -eq $renderer -and
                [AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)
        } | Out-Null
        Start-Sleep -Milliseconds 850
        $report.back_tooltip_uia = [bool](Find-AvenElement 'Back' ([Windows.Automation.ControlType]::ToolTip))
        Save-Capture 'history-back-hover'
        History-Arrow '%{LEFT}'
        History-Page 'First fixture' '/history-first'
        History-Key '%{RIGHT}' $true
        History-Page 'Second fixture' '/second'
        $report.checks.Add('Alt history remained available with the pointer hovering over Back and the same Chromium browser focused.')

        $before = (Get-FileHash -LiteralPath $workspacePath).Hash
        History-Key '^l' $true
        $field = Wait-CommandInput
        $field.GetCurrentPattern($value).SetValue('history keyboard draft')
        History-Arrow '%{LEFT}'
        History-Arrow '%{RIGHT}'
        $field = Wait-CommandInput
        if ($field.GetCurrentPattern($value).Current.Value -cne 'history keyboard draft' -or
            (Get-FileHash -LiteralPath $workspacePath).Hash -cne $before) {
            throw 'Alt arrows disturbed the focused Command Bar or the current document.'
        }
        Press '{ESC}'
        History-Page 'Second fixture' '/second'
        History-Key '^%{RIGHT}' $true
        Wait-For 'Ctrl+Alt+Right selected the Work Space' {
            (Read-Workspace).selectedSpaceID -ceq $workSpace
        } | Out-Null
        History-Key '^%{LEFT}' $false
        History-Page 'Second fixture' '/second'
        $report.checks.Add('Alt arrows left Command Bar editing intact, and Ctrl+Alt arrows still switched Spaces.')

        History-Key '%{RIGHT}' $true
        History-Page 'Unsaved fixture' '/protected'
        $draft = Find-PageElement 'Draft' $edit
        $draft.SetFocus()
        Press 'leave modal draft'
        Wait-For 'native typing armed the page unload prompt' {
            $draft.GetCurrentPattern($value).Current.Value -ceq 'leave modal draft'
        } | Out-Null
        Request-WindowClose
        Wait-For 'native unload prompt active' { Find-AvenElement 'Stay' $button } | Out-Null
        if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
            throw 'The exact browser did not own the native unload prompt.'
        }
        History-Arrow '%{LEFT}'
        History-Arrow '%{RIGHT}'
        $stay = Wait-For 'the same modal after Alt arrows' { Find-AvenElement 'Stay' $button }
        $stay.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        History-Page 'Unsaved fixture' '/protected'
        $draft = Find-PageElement 'Draft' $edit
        if ($draft.GetCurrentPattern($value).Current.Value -cne 'leave modal draft') {
            throw 'Alt arrows displaced the document or draft during the unload prompt.'
        }
        $report.checks.Add('The native unload prompt kept its decision and the original live draft through both Alt arrows.')
        Request-WindowClose
        $leave = Wait-For 'second native unload prompt active' { Find-AvenElement 'Leave' $button }
        $leave.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        Wait-ForExit 'the history shortcut route'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }
    if ($PinnedReturnOnly) {
        $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
        $button = [Windows.Automation.ControlType]::Button
        $edit = [Windows.Automation.ControlType]::Edit
        $doc = [Windows.Automation.ControlType]::Document
        $value = [Windows.Automation.ValuePattern]::Pattern
        function Saved-ReturnTab([string]$Id = $returnTab) {
            (Read-Workspace).spaces[0].tabs | Where-Object id -eq $Id
        }
        function Saved-PinnedReturnURL { (Saved-ReturnTab).url }

        function Pin-Click($Element) {
            $rect = $Element.Current.BoundingRectangle
            $x = [int]($rect.X + $rect.Width / 2)
            $y = [int]($rect.Y + $rect.Height / 2)
            if ($rect.IsEmpty -or ![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id) -or
                ![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
                throw 'The exact Aven window does not own the pinned return pointer target.'
            }
            Move-Pointer $x $y
            if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id) -or
                ![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
                throw 'The owned pinned return pointer target changed.'
            }
            [AvenTestDesktop]::Click()
        }
        function Pin-Key([string]$Keys) {
            if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
                throw 'The exact Aven window lost foreground before pinned return input.'
            }
            [Windows.Forms.SendKeys]::SendWait($Keys)
        }
        function Choose-PinPrompt([string]$Name) {
            $control = Wait-For "native pinned prompt $Name" { Find-AvenElement $Name $button }
            $control.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        }
        function Assert-PinPromptPage {
            $text = [Windows.Automation.ControlType]::Text
            $expected = "Page: $origin"
            $dialog = Wait-For 'the owned native warning, source Page label and default Stay' {
                if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) { return }
                $stay = Find-AvenElement 'Stay' $button
                if (!$stay -or !$stay.Current.HasKeyboardFocus) { return }
                $root = $stay
                for ($depth = 0; $root -and $depth -lt 10; ++$depth) {
                    if ($root.Current.ProcessId -ne $process.Id) { return }
                    if ((Find-Named -Parent $root -Name $expected -Type $text) -and
                        (Find-Named -Parent $root -Name 'Changes you made may not be saved.' -Type $text) -and
                        (Find-Named -Parent $root -Name 'Leave' -Type $button)) { return $root }
                    $root = [Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($root)
                }
            }
            $names = @($dialog.FindAll($descendants, [Windows.Automation.Condition]::TrueCondition) |
                ForEach-Object { $_.Current.Name } | Where-Object { $_ })
            $page = @($names | Where-Object { $_.StartsWith('Page: ') })
            $leaked = @($names | Where-Object {
                $_.Contains($pinDestinationOrigin) -or $_ -match 'pin-return-(away|home)|source-(query|fragment)|destination-(query|fragment)'
            })
            if ($page.Count -ne 1 -or $page[0] -cne $expected -or $leaked.Count) {
                throw 'The unload prompt exposed a path, query, fragment, destination, or duplicate Page label.'
            }
            $report.unload_page_label = $page[0]
        }
        $menuItem = [Windows.Automation.ControlType]::MenuItem
        function Open-PinContext([string]$Name, [string]$Presence) {
            $row = Wait-For "native sidebar row $Name" { Find-Named -Parent $window -Name $Name -Type $button }
            if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
                throw 'The owned sidebar did not have foreground before opening its menu.'
            }
            $row.SetFocus()
            Wait-For 'the exact sidebar row focused' { $row.Current.HasKeyboardFocus } | Out-Null
            Pin-Key '+{F10}'
            Wait-For 'actual owned native pin menu' { Find-AvenElement $Presence $menuItem } | Out-Null
        }
        function Assert-PinReturnUnavailable([string]$Name, [string]$Presence) {
            Open-PinContext $Name $Presence
            if (Find-AvenElement 'Return to Pinned URL' $menuItem) { throw "Return appeared on unavailable row: $Name" }
            Pin-Key '{ESC}'
            Wait-For 'native pin menu closed' { !(Find-AvenElement $Presence $menuItem) } | Out-Null
        }
        function Leading-PinReturn {
            Find-AvenElement 'Back to pinned URL' $button
        }
        $field = Wait-For 'live Chromium pinned draft' { Find-PageElement 'Pinned live draft' $edit }
        $renderer = [AvenTestDesktop]::VisibleChromiumRoot($hwnd)
        if ($renderer -eq [IntPtr]::Zero -or ![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
            throw 'Missing exact live primary renderer or foreground.'
        }
        Pin-Click $field
        Wait-For 'real Chromium draft focus' { Find-FocusedPageField 'Pinned live draft' } | Out-Null
        Pin-Key 'retained pin draft'
        Wait-StorageMarker '/pin-return-draft' 'retained pin draft'
        Wait-For 'away URL retained in the exact durable pin' { (Saved-PinnedReturnURL) -ceq $pinSourceURL } | Out-Null
        $before = (Get-FileHash -LiteralPath $workspacePath).Hash
        if ($PinnedReturnRuntime -ne 'Current') {
            if (Leading-PinReturn) { throw 'An older runtime advertised the leading Return control.' }
            if ($PinnedReturnRuntime -eq 'OldSwift') {
                Assert-PinReturnUnavailable $firstTitle 'Unpin Tab'
            } else {
                Open-PinContext $firstTitle 'Unpin Tab'
                Invoke-MenuItem 'Return to Pinned URL'
                Wait-For 'legacy pin context menu closed' { !(Find-AvenElement 'Unpin Tab' $menuItem) } | Out-Null
            }
            if ((Get-FileHash -LiteralPath $workspacePath).Hash -cne $before -or
                $fixture.RequestCount('/pin-return-home') -or (Find-AvenElement 'Stay' $button)) {
                throw 'An older component triggered an unsupported early save or navigation.'
            }
            $report.checks.Add("The mixed $PinnedReturnRuntime runtime kept the pinned destination unavailable or safely inert.")
            Pin-Click (Wait-For 'the same live draft field' { Find-PageElement 'Pinned live draft' $edit })
            Pin-Key '^a{BACKSPACE}'
            Wait-For 'trusted empty draft removed unload handler' {
                $fixture.StorageMarker('pin-return-draft') -ceq ''
            } | Out-Null
            Request-WindowClose
            Wait-ForExit 'Windows pinned return downgrade'
            $report.status = 'passed'
            $exitCode = 0
            return
        }
        Assert-PinReturnUnavailable 'Unloaded fixture pin' 'Unpin Tab'
        Assert-PinReturnUnavailable 'Ordinary return fixture' 'Pin Tab'
        if ($fixture.RequestCount('/pin-return-cold') -or $fixture.RequestCount('/pin-return-cold-home') -or
            (Get-FileHash -LiteralPath $workspacePath).Hash -cne $before) {
            throw 'Inspecting an unavailable pin menu loaded a page or changed the workspace.'
        }
        $report.checks.Add('Only the settled live root pin has Return. The unloaded pin and ordinary row menus leave state and requests unchanged.')
        Wait-For 'leading Return on the exact settled root pin' { Leading-PinReturn } | Out-Null
        Save-Capture 'pinned-return-available'
        Open-PinContext $firstTitle 'Unpin Tab'
        Invoke-MenuItem 'Return to Pinned URL'
        $stage = Wait-For 'Chromium navigation prompt or request' {
            $stay = Find-AvenElement 'Stay' $button
            if ($stay) { return 'native-unload-dialog' }
            if ($pinDestinationServer.RequestCount($pinDestinationRequest)) { return 'network-before-dialog' }
        }
        $report.first_return = $stage
        $report.url_during_first_return = Saved-PinnedReturnURL
        $report.same_bytes_during_first_return = (Get-FileHash -LiteralPath $workspacePath).Hash -ceq $before
        $report.requests_during_first_return = $pinDestinationServer.RequestCount($pinDestinationRequest)
        if ($stage -ne 'native-unload-dialog') { throw 'Pinned return sent a request without the page unload decision.' }
        Wait-For 'native beforeunload defaults to Stay' {
            $stay = Find-AvenElement 'Stay' $button
            $stay -and $stay.Current.HasKeyboardFocus
        } | Out-Null
        if ($TestUnloadPageOrigin) { Assert-PinPromptPage }
        Save-Capture 'first-pinned-return'
        Pin-Key '{ENTER}'
        Wait-For 'native unload prompt dismissed' { !(Find-AvenElement 'Stay' $button) } | Out-Null
        $retained = Wait-For 'same Chromium draft visible after refusal' { Find-PageElement 'Pinned live draft' $edit }
        $report.retained_draft_after_stay = $retained.GetCurrentPattern($value).Current.Value
        $report.url_after_stay = Saved-PinnedReturnURL
        $report.renderer_survived_stay = [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -eq $renderer
        if (!$report.same_bytes_during_first_return -or $report.requests_during_first_return -ne 0 -or
            $report.retained_draft_after_stay -cne 'retained pin draft' -or $report.url_after_stay -cne $pinSourceURL -or
            !$report.renderer_survived_stay -or (Get-FileHash -LiteralPath $workspacePath).Hash -cne $before -or
            $pinDestinationServer.RequestCount($pinDestinationRequest)) {
            throw 'Pinned return mutated the saved document or live page on a genuine unload refusal.'
        }
        $report.checks.Add('Real page beforeunload canceled without request, workspace write or loss of the live draft and renderer.')
        Pin-Click (Wait-For 'leading Return restored after refusal' { Leading-PinReturn })
        Wait-For 'real native beforeunload approval' { Find-AvenElement 'Leave' $button } | Out-Null
        if ($TestUnloadPageOrigin) { Assert-PinPromptPage }
        Choose-PinPrompt 'Leave'
        try {
            Wait-For 'exact destination request while HTTP is held' { $pinDestinationServer.RequestCount($pinDestinationRequest) -eq 1 } | Out-Null
            if ((Saved-PinnedReturnURL) -cne $pinSourceURL -or (Get-FileHash -LiteralPath $workspacePath).Hash -cne $before -or
                !(Find-PageElement 'Away pinned document' $doc)) { throw 'Held navigation changed before commit.' }
            Save-Capture 'pinned-return-held'
        } finally { $pinDestinationServer.ReleasePinnedReturn() }
        Wait-For 'original pinned page and exact committed Workspace URL' {
            (Find-PageElement 'Original pinned document' $doc) -and (Saved-PinnedReturnURL) -ceq $pinDestinationURL
        } | Out-Null
        if ($TestUnloadPageOrigin) {
            if ((Saved-ReturnTab).pinnedURL -cne $pinDestinationURL -or
                [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -ne $renderer -or
                $pinDestinationServer.RequestCount($pinDestinationRequest) -ne 1 -or
                $fixture.RequestCount($pinSourceRequest) -ne 1) {
                throw 'The approved destination replaced the Chromium owner, altered the pin, or duplicated a request.'
            }
            $report.checks.Add('The owned native prompt named the committed source origin only, with Stay focused on both attempts.')
            $report.checks.Add('The other-origin destination stayed private and served one held response after Leave, preserving the same browser until commit.')
            Save-Capture 'pinned-return-committed'
            Request-WindowClose
            Wait-ForExit 'the unload Page origin run'
            $report.status = 'passed'
            $exitCode = 0
            return
        }
        Wait-StorageMarker '/pin-return-context' 'same-profile'
        if ([AvenTestDesktop]::VisibleChromiumRoot($hwnd) -ne $renderer -or
            $fixture.RequestCount('/pin-return-home') -ne 1 -or $fixture.RequestCount('/pin-return-away') -ne 1) {
            throw 'Pinned return replaced the browser or duplicated a document request.'
        }
        $report.checks.Add('Real approval sent one request. The original URL persisted only after serving the held response through the same Chromium renderer and profile.')
        Save-Capture 'pinned-return-committed'
        Wait-For 'return control absent when already at the saved destination' { !(Leading-PinReturn) } | Out-Null
        Assert-PinReturnUnavailable 'Return fixture pin, selected' 'Unpin Tab'
        Pin-Click (Wait-For 'the native Back control is enabled' {
            $back = Find-AvenElement 'Back' $button
            if ($back -and $back.Current.IsEnabled) { $back }
        })
        Wait-For 'ordinary Back returned to the previous document and saved its URL' {
            (Find-PageElement 'Away pinned document' $doc) -and (Saved-PinnedReturnURL) -ceq "$origin/pin-return-away" -and
                [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -eq $renderer
        } | Out-Null
        $saved = Saved-ReturnTab
        if ($saved.pinnedURL -cne "$origin/pin-return-home" -or !$saved.pinned -or
            (Read-Workspace).spaces[0].profileID -cne $returnProfile) {
            throw 'Return or Back changed the exact pin or its effective profile.'
        }
        $report.checks.Add('The action collapsed at its destination. Chromium Back navigated the same browser to the prior URL without changing pin identity or profile.')
        $awayRequests = $fixture.RequestCount('/pin-return-away')
        $fixture.UpdatePinnedReturnNavigation('same')
        Wait-For 'same-document history change has its new saved URL and remains eligible' {
            (Saved-PinnedReturnURL) -ceq "$origin/pin-return-away?same=1" -and (Leading-PinReturn)
        } | Out-Null
        if ($awayRequests -ne $fixture.RequestCount('/pin-return-away') -or
            $fixture.RequestCount('/pin-return-away?same=1') -or
            [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -ne $renderer) {
            throw 'The same-document address change rebuilt or reloaded the renderer.'
        }
        $report.checks.Add('A same-document history update preserved Return eligibility with no page reload.')
        Open-PinContext $firstTitle 'Unpin Tab'
        $staleAction = Wait-For 'the old visible owned menu item' { Find-AvenElement 'Return to Pinned URL' $menuItem }
        $fixture.UpdatePinnedReturnNavigation('next')
        Wait-For 'a replacement navigation while the menu is open' {
            (Saved-PinnedReturnURL) -ceq "$origin/pin-return-next" -and
                (Find-Named -Parent $window -Name 'Next pinned document, selected' -Type $button)
        } | Out-Null
        $afterReplacement = (Get-FileHash -LiteralPath $workspacePath).Hash
        $menuRetired = $false
        try {
            if ($staleAction.Current.IsOffscreen) { $menuRetired = $true }
            else { $staleAction.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }
        } catch {
            if ($_.Exception.InnerException -isnot [Windows.Automation.ElementNotAvailableException] -and
                $_.Exception -isnot [Windows.Automation.ElementNotAvailableException]) { throw }
            $menuRetired = $true
        }
        if ($menuRetired -and (Find-AvenElement 'Unpin Tab' $menuItem)) { Pin-Key '{ESC}' }
        Wait-For 'stale pinned context menu no longer visible' { !(Find-AvenElement 'Unpin Tab' $menuItem) } | Out-Null
        if ($fixture.RequestCount('/pin-return-home') -ne 1 -or
            (Get-FileHash -LiteralPath $workspacePath).Hash -cne $afterReplacement) {
            throw 'A stale action navigated the replacement document or wrote the workspace.'
        }
        $report.stale_menu_retired = $menuRetired
        $report.checks.Add('A replacement navigation while the menu was open invalidated the old return action without a new request or workspace write.')

        Pin-Click (Wait-For 'policy pin sidebar row' { Find-Named -Parent $window -Name 'Policy pin document' -Type $button })
        Wait-For 'policy pin real loaded page and chosen row' {
            (Find-PageElement 'Policy pin document' $doc) -and $fixture.RequestCount('/pin-return-policy') -eq 1
        } | Out-Null
        Assert-PinReturnUnavailable 'Policy pin document, selected' 'Unpin Tab'
        if ($fixture.RequestCount('/pin-return-policy-home')) { throw 'A disallowed profile destination was requested.' }
        Pin-Click (Wait-For 'unselected folder pin row' { Find-Named -Parent $window -Name 'Folder live document' -Type $button })
        Wait-For 'the settled live folder document' { Find-PageElement 'Folder live document' $doc } | Out-Null
        $folderRenderer = [AvenTestDesktop]::VisibleChromiumRoot($hwnd)
        Pin-Click (Wait-For 'folder row' { Find-Named -Parent $window -Name 'Return fixture folder' -Type $button })
        Wait-For 'collapsed folder child removed from the native tree' {
            !(Find-Named -Parent $window -Name 'Folder live document, selected' -Type $button)
        } | Out-Null
        Pin-Click (Wait-For 'collapsed folder row' { Find-Named -Parent $window -Name 'Return fixture folder' -Type $button })
        Open-PinContext 'Folder live document, selected' 'Unpin Tab'
        Invoke-MenuItem 'Return to Pinned URL'
        Wait-For 'folder pin returned and kept its placement' {
            (Find-PageElement 'Folder original document' $doc) -and
                (Saved-ReturnTab $returnFolderTab).url -ceq "$origin/pin-return-folder-home"
        } | Out-Null
        if ((Saved-ReturnTab $returnFolderTab).folderID -cne $returnFolder -or
            [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -ne $folderRenderer -or
            $fixture.RequestCount('/pin-return-folder-home') -ne 1) {
            throw 'Folder return changed native browser, request count, or placement.'
        }
        $report.checks.Add('A cross-profile destination stayed unavailable. A collapsed folder hid its pin and reopening the folder returned its exact live pin to the saved URL.')
        Request-WindowClose
        Wait-ForExit 'Windows pinned return'
        $report.status = 'passed'
        $exitCode = 0
        return
    }
    if ($InlineTabRenameOnly) {
        $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
        $button = [Windows.Automation.ControlType]::Button
        $edit = [Windows.Automation.ControlType]::Edit
        $valuePattern = [Windows.Automation.ValuePattern]::Pattern
        $renameMenu = 'Rename' + [char]0x2026
        $saveError = 'Could not rename this tab. Press Enter to retry.'
        function Rename-Key([string]$Keys) {
            if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
                throw 'The exact browser no longer owns native keyboard input.'
            }
            [Windows.Forms.SendKeys]::SendWait($Keys)
        }
        function Rename-Editor([string]$Title, [switch]$Pointer) {
            $rowName = $Title
            if ($Title -in @('Rename source','New ordinary title')) { $rowName += ', selected' }
            $row = Wait-For "sidebar row $rowName" { Find-Named -Parent $window -Name $rowName -Type $button }
            $bounds = $row.Current.BoundingRectangle
            if ($Pointer) {
                Open-TabMenu $rowName
            } else {
                $row.SetFocus()
                Wait-For 'the exact sidebar row focused' { $row.Current.HasKeyboardFocus } | Out-Null
                Rename-Key '+{F10}'
            }
            Invoke-MenuItem $renameMenu
            $renameInput = Wait-For "focused Rename $Title inline field" {
                $field = Find-Named -Parent $window -Name "Rename $Title" -Type $edit
                if ($field -and $field.Current.HasKeyboardFocus -and
                    [AvenTestDesktop]::OwnsExactForeground($hwnd,$process.Id)) { $field }
            }
            $frame = $renameInput.Current.BoundingRectangle
            if ($frame.Top -lt $bounds.Top -or $frame.Bottom -gt $bounds.Bottom -or
                $frame.Left -lt $bounds.Left -or $frame.Right -gt $bounds.Right -or
                $renameInput.GetCurrentPattern($valuePattern).Current.Value -cne $Title -or
                (Find-Named -Parent $window -Name 'Name' -Type $edit)) {
                throw 'The native editor did not replace the title within its original row.'
            }
            $renameInput
        }
        function Rename-Text($InputField, [string]$Text) {
            if (!$InputField.Current.HasKeyboardFocus) { throw 'The rename input does not own focus.' }
            Rename-Key '^a'
            if ($Text) { Rename-Key $Text } else { Rename-Key '{BACKSPACE}' }
            Wait-For 'physical text in the named WinUI editor' {
                $InputField.GetCurrentPattern($valuePattern).Current.Value -ceq $Text
            } | Out-Null
        }
        function Renamed-Tab([string]$Id) {
            $saved = Read-Workspace
            $saved.spaces | Where-Object id -CEQ $renameSpace |
                ForEach-Object { $_.tabs | Where-Object id -CEQ $Id }
        }
        if ($ExpectLegacyTabRename) {
            Open-TabMenu $firstTitle
            Invoke-MenuItem ('Rename Tab' + [char]0x2026)
            $legacy = Wait-For 'legacy rename dialog Name field' { Find-Named -Parent $window -Name 'Name' -Type $edit }
            if ($legacy.GetCurrentPattern($valuePattern).Current.Value -cne 'Rename source') {
                throw 'The legacy rename input lost its original title.'
            }
            Invoke-Button 'Cancel'
            Wait-For 'the legacy dialog closed' { !(Find-Named -Parent $window -Name 'Name' -Type $edit) } | Out-Null
            $report.checks.Add('The mixed host and UI kept the legacy Rename Tab dialog and original title.')
        } else {
            $pageDraft = Wait-For 'the accessible live Chromium draft' { Find-PageElement 'Draft' $edit }
            $pageDraft.SetFocus()
            Wait-For 'native Chromium focus' { [AvenTestDesktop]::ChromiumHasFocus($hwnd) } | Out-Null
            Rename-Key 'retained rename draft'
            Wait-StorageMarker '/rename-draft' 'retained rename draft'
            $renderer = [AvenTestDesktop]::VisibleChromiumRoot($hwnd)
            if ($renderer -eq [IntPtr]::Zero) { throw 'No exact live Chromium renderer.' }

            $renameInput = Rename-Editor 'Rename source'
            Rename-Text $renameInput '  New ordinary title  '
            Save-Capture 'tab-rename-inline'
            $before = (Get-FileHash -LiteralPath $workspacePath).Hash
            $denyReplace = [IO.File]::Open($workspacePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            try {
                Rename-Key '{ENTER}'
                Wait-For 'accessible save failure and same focused draft' {
                    (Find-Named $window $saveError) -and $renameInput.Current.HasKeyboardFocus -and
                        $renameInput.GetCurrentPattern($valuePattern).Current.Value -ceq '  New ordinary title  '
                } | Out-Null
                if ((Get-FileHash -LiteralPath $workspacePath).Hash -cne $before -or
                    (Renamed-Tab $renameSource).customTitle -or
                    [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -ne $renderer) {
                    throw 'The refused write changed saved title, Workspace bytes or renderer.'
                }
                Save-Capture 'tab-rename-save-refused'
            } finally { $denyReplace.Dispose() }
            Rename-Key '{ENTER}'
            Wait-For 'Enter retry saved and refocused the exact row' {
                $row = Find-Named -Parent $window -Name 'New ordinary title, selected' -Type $button
                $row -and $row.Current.HasKeyboardFocus -and !(Find-Named $window $saveError) -and
                    (Renamed-Tab $renameSource).customTitleURL -ceq "$origin/rename-source"
            } | Out-Null
            $report.checks.Add('Shift+F10 opened the focused in-row editor. Native Enter refused a locked save, kept the exact draft and bytes, then retried and restored focus to the renamed row.')

            $before = (Get-FileHash -LiteralPath $workspacePath).Hash
            foreach ($attempt in @(@{ text='Canceled new name'; key='{ESC}' },
                                   @{ text='   '; key='{ENTER}' },
                                   @{ text='  New ordinary title '; key='{ENTER}' })) {
                $renameInput = Rename-Editor 'New ordinary title'
                Rename-Text $renameInput $attempt.text
                Rename-Key $attempt.key
                Wait-For 'no-op editor closed and row refocused' {
                    $row = Find-Named -Parent $window -Name 'New ordinary title, selected' -Type $button
                    $row -and $row.Current.HasKeyboardFocus -and !(Find-Named -Parent $window -Name 'Rename New ordinary title' -Type $edit)
                } | Out-Null
                if ((Get-FileHash -LiteralPath $workspacePath).Hash -cne $before) { throw 'A canceled or equivalent rename wrote the Workspace.' }
            }
            $report.checks.Add('Native Escape, blank Enter and unchanged trimmed Enter restored the row and preserved exact Workspace bytes.')

            $renameInput = Rename-Editor 'Rename root pin' -Pointer
            Rename-Text $renameInput 'New root pin'
            Rename-Key '{TAB}'
            Wait-For 'same-owner blur applied the exact root pin and kept destination focus' {
                $row = Find-Named -Parent $window -Name 'New root pin' -Type $button
                $focus = [Windows.Automation.AutomationElement]::FocusedElement
                $row -and !$row.Current.HasKeyboardFocus -and $focus -and $focus.Current.ProcessId -eq $process.Id -and
                    !(Find-Named -Parent $window -Name 'Rename Rename root pin' -Type $edit) -and (Renamed-Tab $renameRoot).customTitle -ceq 'New root pin'
            } | Out-Null
            $renameInput = Rename-Editor 'Rename folder pin'
            Rename-Text $renameInput 'New folder pin'
            Rename-Key '{ENTER}'
            Wait-For 'same exact folder pin renamed' { (Renamed-Tab $renameFolderTab).customTitle -ceq 'New folder pin' } | Out-Null
            $folderTab = Renamed-Tab $renameFolderTab
            $projection = Read-Workspace
            if ($folderTab.folderID -cne $renameFolder -or $folderTab.customTitleURL -or (Renamed-Tab $renameRoot).customTitleURL -or
                $projection.selectedSpaceID -cne $renameSpace -or $projection.spaces[0].selectedTabID -cne $renameSource -or
                (Renamed-Tab $renameSource).customTitle -cne 'New ordinary title' -or
                (Find-PageElement 'Draft' $edit).GetCurrentPattern($valuePattern).Current.Value -cne 'retained rename draft' -or
                [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -ne $renderer -or $fixture.RequestCount('/rename-source') -ne 1 -or
                $fixture.RequestCount('/rename-root') -ne 0 -or $fixture.RequestCount('/rename-folder') -ne 0) {
                throw 'The name scope, pin placement, live draft, renderer or selected tab changed.'
            }
            $report.checks.Add('Right-click and native Tab committed the root pin on same-owner blur without stealing focus. The folder rename kept its placement. Both pins are URL-independent and the original Chromium draft, renderer and selection survived with one request.')

            $renameInput = Rename-Editor 'New ordinary title'
            Rename-Text $renameInput 'Do not save foreign draft'
            $before = (Get-FileHash -LiteralPath $workspacePath).Hash
            $witness = [Windows.Forms.Form]::new()
            try {
                $witness.Text = 'Aven tab rename foreground witness'
                $witness.Size = [Drawing.Size]::new(340,120)
                $witness.TopMost = $true
                $witness.Show()
                [Windows.Forms.Application]::DoEvents()
                [AvenTestDesktop]::FocusWindow($witness.Handle,$PID) | Out-Null
                Wait-For 'foreign focus and retired rename field' {
                    [AvenTestDesktop]::OwnsExactForeground($witness.Handle,$PID) -and !(Find-Named -Parent $window -Name 'Rename New ordinary title' -Type $edit)
                } | Out-Null
                if ((Get-FileHash -LiteralPath $workspacePath).Hash -cne $before) { throw 'Background blur saved a draft.' }
            } finally { $witness.Dispose() }
            Focus-AvenWindow $window | Out-Null
            $report.checks.Add('An independent foreground window retired the edit, preserved exact saved bytes and retained foreground.')

            $renameInput = Rename-Editor 'New ordinary title'
            Rename-Text $renameInput 'Do not rename next document'
            $fixture.AdvanceRenameDocument()
            Wait-For 'the next document in the same selected CEF tab' {
                $fixture.RequestCount('/rename-next') -eq 1 -and (Renamed-Tab $renameSource).url -ceq "$origin/rename-next" -and
                    (Find-PageElement 'Next rename document' ([Windows.Automation.ControlType]::Document))
            } | Out-Null
            if ((Find-Named -Parent $window -Name 'Rename New ordinary title' -Type $edit) -and $renameInput.Current.HasKeyboardFocus) { Rename-Key '{ENTER}' }
            Wait-For 'stale editor removed and replacement title displayed' {
                !(Find-Named -Parent $window -Name 'Rename New ordinary title' -Type $edit) -and
                    (Find-Named -Parent $window -Name 'Next rename document, selected' -Type $button)
            } | Out-Null
            $saved = Renamed-Tab $renameSource
            if ($saved.customTitle -cne 'New ordinary title' -or $saved.customTitleURL -cne "$origin/rename-source" -or
                (Read-Workspace).spaces[0].selectedTabID -cne $renameSource -or $fixture.RequestCount('/rename-source') -ne 1) {
                throw 'The stale editor renamed a replacement document or changed selection.'
            }
            $report.checks.Add('Actual Chromium navigation within the same selected row retired the old edit. The new document title did not inherit the ordinary URL-scoped alias.')
        }
        Request-WindowClose
        Wait-ForExit 'the native rename fixture'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }
    if ($OrdinaryReorderOnly) {
        $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
        $button = [Windows.Automation.ControlType]::Button
        $edit = [Windows.Automation.ControlType]::Edit
        $menuItem = [Windows.Automation.ControlType]::MenuItem
        $valuePattern = [Windows.Automation.ValuePattern]::Pattern

        function Reorder-Row([string]$Name) {
            Wait-For "ordinary sidebar row $Name" { Find-Named -Parent $window -Name $Name -Type $button }
        }
        function Reorder-Point([string]$Name) {
            $bounds = (Reorder-Row $Name).Current.BoundingRectangle
            if ($bounds.IsEmpty) { throw "Reorder row $Name has no painted geometry." }
            @([int]($bounds.Left + $bounds.Width * 0.38), [int]($bounds.Top + $bounds.Height / 2))
        }
        function Assert-ReorderPointer([int[]]$Point) {
            $foreground = [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)
            if (!$foreground -or ![AvenTestDesktop]::XamlSiteOwnsControl($hwnd, $Point[0], $Point[1], $process.Id)) {
                $report.reorder_rejected_point = @{ point = $Point; exact_foreground = $foreground;
                    hit_class = [AvenTestDesktop]::PointerWindowClass($Point[0], $Point[1]) }
                throw "The exact Aven XAML site does not own $($Point -join ',')."
            }
        }
        function Reorder-Key([string]$Keys) {
            if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
                throw 'The disposable Aven window lost keyboard ownership.'
            }
            [Windows.Forms.SendKeys]::SendWait($Keys)
        }
        function Move-ReorderPointer([int[]]$Point) {
            Assert-ReorderPointer $Point
            if (![AvenTestDesktop]::SendPointerMove($Point[0], $Point[1])) { throw 'The native mouse move failed.' }
            Wait-For 'the verified physical cursor position' {
                ([AvenTestDesktop]::CursorLocation() -join ',') -ceq ($Point -join ',')
            } | Out-Null
            Assert-ReorderPointer $Point
        }
        function Reorder-Drag([string]$Source, [string]$Anchor, [bool]$After, [scriptblock]$Held = {}) {
            $from = Reorder-Point $Source
            $sourceBounds = (Reorder-Row $Source).Current.BoundingRectangle
            $targetBounds = (Reorder-Row $Anchor).Current.BoundingRectangle
            $top = $targetBounds.Top
            if ($top -gt $sourceBounds.Top) { $top -= $reorderPitch }
            $to = @([int]($targetBounds.Left + $targetBounds.Width * 0.62),
                [int]($top + $targetBounds.Height * $(if ($After) { 0.75 } else { 0.25 })))
            Assert-ReorderPointer $from
            Assert-ReorderPointer $to
            Move-ReorderPointer $from
            if ([AvenTestDesktop]::LeftPointerDown()) { throw 'The pointer was already held.' }
            [AvenTestDesktop]::PressPointer()
            try {
                Wait-For 'the test-held pointer' { [AvenTestDesktop]::LeftPointerDown() } | Out-Null
                Start-Sleep -Milliseconds 50
                for ($step = 1; $step -le 6; ++$step) {
                    $point = @([int]($from[0] + ($to[0] - $from[0]) * $step / 6),
                        [int]($from[1] + ($to[1] - $from[1]) * $step / 6))
                    Move-ReorderPointer $point
                    Start-Sleep -Milliseconds 40
                }
                & $Held $to $top $targetBounds
                if (([AvenTestDesktop]::CursorLocation() -join ',') -cne ($to -join ',')) {
                    throw 'The physical release point differs from the held destination.'
                }
                Assert-ReorderPointer $to
            } finally { [AvenTestDesktop]::ReleasePointer() }
        }
        function Saved-Reorder([string[]]$Expected) {
            $state = Read-Workspace
            $space = $state.spaces | Where-Object id -ceq $reorderSpace
            $state.selectedSpaceID -ceq $reorderSpace -and $space.profileID -ceq $reorderProfile -and
                $space.selectedTabID -ceq $draftID -and ($space.tabs.id -join ',') -ceq ($Expected -join ',')
        }
        function Live-ReorderOrder([string[]]$Names) {
            $top = 0.0
            foreach ($name in $Names) {
                $row = Find-Named -Parent $window -Name $name -Type $button
                if (!$row -or $row.Current.IsOffscreen -or $row.Current.BoundingRectangle.Top -le $top) { return $false }
                $top = $row.Current.BoundingRectangle.Top
            }
            $true
        }
        function Reorder-Delta($Before, $After, [int]$X, [int]$Y, [int]$Radius = 0) {
            $peak = 0
            foreach ($ySample in ($Y - $Radius)..($Y + $Radius)) {
                $a = $Before.GetPixel($X, $ySample)
                $b = $After.GetPixel($X, $ySample)
                $peak = [Math]::Max($peak, [Math]::Abs([int]$a.R - $b.R))
            }
            $peak
        }
        function Assert-RightDarkReorder([string]$Capture) {
            $sidebar = (Find-Named $window 'Sidebar').Current.BoundingRectangle
            $owner = $window.Current.BoundingRectangle
            $row = (Reorder-Row 'Reorder draft, selected').Current.BoundingRectangle
            $draft = Wait-For 'visible Chromium form next to the right dock' { Find-PageElement 'Draft' $edit }
            $saved = Read-Workspace
            if ($sidebar.Left -lt $owner.Left + $owner.Width / 2 -or
                $draft.Current.BoundingRectangle.Right -ge $sidebar.Left -or
                $saved.sidebarPosition -cne 'right' -or
                ($saved.spaces | Where-Object id -ceq $reorderSpace).theme.appearance -cne 'dark') {
                throw 'The selected Dark Space or its native right dock differs.'
            }
            $rows = @('Reorder first', 'Reorder last', 'Reorder draft, selected') | ForEach-Object {
                (Reorder-Row $_).Current.BoundingRectangle.Bottom
            }
            $pixel = @([int]($row.Left + 40), [int](($rows | Measure-Object -Maximum).Maximum + 20))
            Move-ReorderPointer $pixel
            Save-Capture $Capture
            $bitmap = [Drawing.Bitmap]::new((Join-Path $run "$Capture.png"))
            try {
                $color = $bitmap.GetPixel([int]($pixel[0] - $owner.Left), [int]($pixel[1] - $owner.Top))
                if ([Math]::Max($color.R, [Math]::Max($color.G, $color.B)) -ge 96) {
                    throw 'The right-docked sidebar did not paint the Dark Space backdrop.'
                }
                $report["${Capture}_paint"] = @{ sample = $pixel; rgb = @($color.R, $color.G, $color.B);
                    sidebar_left = $sidebar.Left; window_left = $owner.Left }
            } finally { $bitmap.Dispose() }
        }
        function Choose-ReorderMove([string]$Row, [string]$Direction, [string[]]$Expected) {
            (Reorder-Row $Row).SetFocus()
            Reorder-Key '+{F10}'
            Wait-For "native keyboard tab menu $Direction" {
                $action = Find-AvenElement $Direction $menuItem
                $action -and $action.Current.IsEnabled
            } | Out-Null
            for ($i = 0; $i -lt 12; ++$i) {
                $focus = [Windows.Automation.AutomationElement]::FocusedElement
                if ($focus -and $focus.Current.ProcessId -eq $process.Id -and $focus.Current.Name -ceq $Direction) { break }
                Reorder-Key '{DOWN}'
            }
            if ($i -eq 12) { throw "Physical arrows did not focus $Direction." }
            Reorder-Key '{ENTER}'
            Wait-For "$Direction order and moved-row focus after refresh" {
                $focus = [Windows.Automation.AutomationElement]::FocusedElement
                (Saved-Reorder $Expected) -and $focus -and $focus.Current.ProcessId -eq $process.Id -and
                    $focus.Current.HasKeyboardFocus -and $focus.Current.Name -ceq $Row
            } | Out-Null
        }

        Wait-For 'the initially selected fixture page' {
            $fixture.RequestCount('/reorder-first') -eq 1 -and (Find-PageElement 'Draft' $edit)
        } | Out-Null
        $click = Reorder-Point 'Reorder draft'
        Move-ReorderPointer $click
        [AvenTestDesktop]::PressPointer()
        try {
            Wait-For 'the below-threshold click press' { [AvenTestDesktop]::LeftPointerDown() } | Out-Null
            Start-Sleep -Milliseconds 50
            $tinyMove = @(($click[0] + 2), $click[1])
            Move-ReorderPointer $tinyMove
        } finally { [AvenTestDesktop]::ReleasePointer() }
        Reorder-Row 'Reorder draft, selected' | Out-Null
        $draft = Wait-For 'selected real Chromium draft' { Find-PageElement 'Draft' $edit }
        $draft.SetFocus()
        Wait-For 'exact Chromium keyboard ownership' { [AvenTestDesktop]::ChromiumHasFocus($hwnd) } | Out-Null
        Reorder-Key 'survives sidebar moves'
        Wait-StorageMarker '/reorder-draft' 'survives sidebar moves'
        $renderers = @([AvenTestDesktop]::VisibleChromiumChildren($hwnd))
        if (!$renderers.Count -or $fixture.RequestCount('/reorder-draft') -ne 1) { throw 'The row click did not select one live Chromium document.' }
        $report.checks.Add('A physical ordinary row click selected its real Chromium document and native keyboard typing reached its form.')

        (Reorder-Row 'Reorder last').SetFocus()
        Reorder-Key '+{F10}'
        Wait-For 'native menu exposes an enabled Move Up and an unavailable Move Down at the end' {
            $up = Find-AvenElement 'Move Up' $menuItem
            $down = Find-AvenElement 'Move Down' $menuItem
            $up -and $up.Current.IsEnabled -and $down -and !$down.Current.IsEnabled
        } | Out-Null
        Reorder-Key '{ESC}'
        Wait-For 'native row menu fully dismissed' {
            [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -and !(Find-AvenElement 'Move Up' $menuItem)
        } | Out-Null
        $report.native_reorder_capability = $true

        $initialOrder = @($pinned, $first, $draftID, $last)
        $afterDrag = @($pinned, $last, $first, $draftID)
        $afterRetry = @($pinned, $first, $draftID, $last)
        $afterUp = @($pinned, $first, $last, $draftID)
        if (!(Saved-Reorder $initialOrder)) { throw 'Unexpected initial order or selection.' }
        $startBytes = [IO.File]::ReadAllText($workspacePath)
        $anchorBounds = (Reorder-Row 'Reorder first').Current.BoundingRectangle
        $reorderPitch = [int]((Reorder-Row 'Reorder draft, selected').Current.BoundingRectangle.Top - $anchorBounds.Top)
        $expectedPitch = [int]([AvenTestDesktop]::GetDpiForWindow($hwnd) * 40 / 96)
        if ($reorderPitch -ne $expectedPitch) { throw 'The native rows do not have a consistent 40-DIP pitch.' }
        $report.reorder_pitch_px = $reorderPitch
        $ownerBounds = $window.Current.BoundingRectangle
        if ($TestRightDarkReorder) { Assert-RightDarkReorder 'reorder-right-dark' }
        $exposedSource = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, 'Reorder last'),
            [Windows.Automation.Automation]::ControlViewCondition)
        $sourceCount = $window.FindAll($descendants, $exposedSource).Count
        if (!$sourceCount) { throw 'The source row is absent from the control view.' }
        Save-Capture 'reorder-before'
        Reorder-Drag -Source 'Reorder last' -Anchor 'Reorder first' -After $false -Held {
            if (![AvenTestDesktop]::LeftPointerDown() -or
                [IO.File]::ReadAllText($workspacePath) -cne $startBytes -or
                !(Live-ReorderOrder @('Reorder first', 'Reorder draft, selected')) -or
                $window.FindAll($descendants, $exposedSource).Count -gt $sourceCount) {
                throw 'The held preview changed the stored or projected order or exposed a duplicate control.'
            }
            Save-Capture 'reorder-held'
        }
        $before = [Drawing.Bitmap]::new((Join-Path $run 'reorder-before.png'))
        $held = [Drawing.Bitmap]::new((Join-Path $run 'reorder-held.png'))
        try {
            $cueX = [int]($anchorBounds.Left - $ownerBounds.Left + 40)
            $cueY = [int]($anchorBounds.Top - $ownerBounds.Top)
            $delta = Reorder-Delta -Before $before -After $held -X $cueX -Y $cueY -Radius 3
            $report.insertion_pixel_delta = $delta
            if ($delta -lt 50) { throw 'The held screenshot has no visible before-insertion rule at the target edge.' }
        } finally { $before.Dispose(); $held.Dispose() }
        Wait-For 'stored and live before-order on native mouse release' {
            (Saved-Reorder $afterDrag) -and (Live-ReorderOrder @('Reorder last', 'Reorder first', 'Reorder draft, selected'))
        } | Out-Null
        $report.checks.Add('A held physical drag showed an insertion cue without a Workspace write. Releasing before the target reordered the sidebar and preserved selection.')

        $reorderedBytes = [IO.File]::ReadAllText($workspacePath)
        $originalTop = (Reorder-Row 'Reorder draft, selected').Current.BoundingRectangle.Top
        Reorder-Drag -Source 'Reorder last' -Anchor 'Reorder draft, selected' -After $true -Held { Reorder-Key '{ESC}' }
        Reorder-Drag -Source 'Reorder last' -Anchor 'Reorder draft, selected' -After $true -Held {
            Reorder-Key '^l'
            Wait-CommandInput | Out-Null
            Reorder-Key '{ESC}'
            Wait-For 'the real command modal closed after canceling the held drag' {
                !(Find-AvenElement 'Search or Enter URL' $edit) -and
                    [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)
            } | Out-Null
        }
        Reorder-Drag -Source 'Reorder last' -Anchor 'Reorder pin' -After $false
        Reorder-Drag -Source 'Reorder last' -Anchor 'Reorder first' -After $false
        if ([IO.File]::ReadAllText($workspacePath) -cne $reorderedBytes -or !(Saved-Reorder $afterDrag) -or
            (Reorder-Row 'Reorder draft, selected').Current.BoundingRectangle.Top -ne $originalTop) {
            throw 'Escape, opening the command modal, an invalid target or a no-op affected the durable order.'
        }
        $report.checks.Add('Physical Escape, the native command modal, an invalid pinned destination and an equivalent drop preserved the Workspace bytes.')

        # Share reads while denying the replacement required by an atomic save.
        $denyReplace = [IO.File]::Open($workspacePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        try {
            Reorder-Drag -Source 'Reorder last' -Anchor 'Reorder draft, selected' -After $true
            Wait-For 'native status for denied persistence' { Find-AvenElement 'Could not read or save the workspace.' } | Out-Null
            if ([IO.File]::ReadAllText($workspacePath) -cne $reorderedBytes -or
                !(Live-ReorderOrder @('Reorder last', 'Reorder first', 'Reorder draft, selected'))) {
                throw 'A failed save changed the saved or projected order.'
            }
        } finally { $denyReplace.Dispose() }
        $motionAnchor = (Reorder-Row 'Reorder draft, selected').Current.BoundingRectangle
        Save-Capture 'reorder-vacancy-before'
        Reorder-Drag -Source 'Reorder last' -Anchor 'Reorder draft, selected' -After $true -Held {
            param([int[]]$Release, [double]$Top, $Anchor)
            $upperHalf = @($Release[0], [int]($Top + $Anchor.Height / 4))
            Move-ReorderPointer $upperHalf
            Save-Capture 'reorder-vacancy-upper'
            Move-ReorderPointer $Release
            Save-Capture 'reorder-vacancy-lower'
            if (![AvenTestDesktop]::LeftPointerDown() -or [IO.File]::ReadAllText($workspacePath) -cne $reorderedBytes) {
                throw 'Changing the held insertion cue changed the durable Workspace.'
            }
        }
        Wait-For 'successful after-drop retry' { Saved-Reorder $afterRetry } | Out-Null
        $report.checks.Add('A rejected save left the native order and previous durable bytes intact. Repeating the after-drop saved successfully.')

        $beforeMotion = [Drawing.Bitmap]::new((Join-Path $run 'reorder-vacancy-before.png'))
        $upper = [Drawing.Bitmap]::new((Join-Path $run 'reorder-vacancy-upper.png'))
        $lower = [Drawing.Bitmap]::new((Join-Path $run 'reorder-vacancy-lower.png'))
        try {
            $left = [int]($motionAnchor.Left - $ownerBounds.Left + 40)
            $top = [int]($motionAnchor.Top - $ownerBounds.Top - $reorderPitch)
            $bottom = $top + [int]$motionAnchor.Height
            $center = [int](($top + $bottom) / 2)
            $upperCue = Reorder-Delta -Before $upper -After $lower -X $left -Y $top -Radius 3
            $lowerCue = Reorder-Delta -Before $upper -After $lower -X $left -Y $bottom -Radius 3
            $rowTop = [Math]::Abs([int]$lower.GetPixel($left, $top + 5).R - $lower.GetPixel($left, $top - 4).R)
            $rowBottom = [Math]::Abs([int]$upper.GetPixel($left, $bottom - 5).R - $upper.GetPixel($left, $bottom + 4).R)
            $oldRow = Reorder-Delta -Before $beforeMotion -After $lower -X $left -Y ($center + $reorderPitch)
            $rowJitter = Reorder-Delta -Before $upper -After $lower -X $left -Y $center
            $report.reorder_motion_pixels = @{ upper_cue = $upperCue; lower_cue = $lowerCue;
                shifted_row_top = $rowTop; shifted_row_bottom = $rowBottom; old_row = $oldRow; same_row = $rowJitter }
            if ($upperCue -lt 50 -or $lowerCue -lt 50 -or $rowTop -lt 15 -or $rowBottom -lt 15 -or
                $oldRow -lt 15 -or $rowJitter -gt 4) {
                throw 'The held captures did not show a one-pitch source vacancy with two independent cue positions.'
            }
        } finally { $beforeMotion.Dispose(); $upper.Dispose(); $lower.Dispose() }
        $report.checks.Add('Following row paint closed the source slot by one measured pitch. Both cue edges used that settled layout and release at the pictured physical point committed the displayed destination.')

        Choose-ReorderMove -Row 'Reorder last' -Direction 'Move Up' -Expected $afterUp
        Choose-ReorderMove -Row 'Reorder first' -Direction 'Move Down' -Expected $afterDrag
        $report.checks.Add('Shift+F10 and native arrow and Enter keys chose Move Up and Move Down. The exact moved row recovered keyboard focus each time.')

        $draft = Wait-For 'original live draft after every move' { Find-PageElement 'Draft' $edit }
        if ($draft.GetCurrentPattern($valuePattern).Current.Value -cne 'survives sidebar moves' -or
            (@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ',') -cne ($renderers -join ',') -or
            $fixture.RequestCount('/reorder-draft') -ne 1) {
            throw 'Reordering recreated the selected Chromium child, changed its form, or reloaded its document.'
        }
        Save-Capture 'reorder-live'
        Request-WindowClose
        Wait-ForExit 'original sidebar reorder session'
        $process = Start-WorkspaceBrowser @()
        $window = Wait-BrowserWindow $process 'Aven after reorder relaunch'
        $hwnd = [IntPtr]$window.Current.NativeWindowHandle
        Wait-For 'reopened order keeps the same durable selection' {
            (Saved-Reorder $afterDrag) -and (Live-ReorderOrder @('Reorder last', 'Reorder first', 'Reorder draft, selected'))
        } | Out-Null
        if ($TestRightDarkReorder) { Assert-RightDarkReorder 'reorder-right-dark-reopened' }
        Request-WindowClose
        Wait-ForExit 'reopened sidebar reorder session'
        $report.checks.Add('The original Chromium child retained its form with one document request. A clean restart restored the new order and the original selected tab.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }
    if ($GlanceOnly) {
        $glanceTitle = 'Glance ' + [char]0x2014 + ' Aven'
        $buttonType = [Windows.Automation.ControlType]::Button
        $editType = [Windows.Automation.ControlType]::Edit
        $glanceValuePattern = [Windows.Automation.ValuePattern]::Pattern
        $original = Wait-For 'live source draft' { Find-PageElement 'Draft' $editType }
        $original.GetCurrentPattern($glanceValuePattern).SetValue('retained source draft')
        $workspaceFile = Join-Path $fixtureProfileRoot 'Workspace.json'
        $beforeWorkspace = [IO.File]::ReadAllText($workspaceFile)
        function Glance-Window {
            $target = [AvenTestDesktop]::OwnedAuxiliaryWindow($hwnd, $process.Id, $glanceTitle)
            if ($target -ne [IntPtr]::Zero) { return $target }
        }
        function Glance-OwnsForeground([IntPtr]$Target) {
            [AvenTestDesktop]::OwnsExactForeground($Target, $process.Id) -or
                ([AvenTestDesktop]::OwnsForeground($process.Id) -and
                 [AvenTestDesktop]::GetWindow([AvenTestDesktop]::GetForegroundWindow(), 4) -eq $Target)
        }
        function Glance-Key([IntPtr]$Target, [string]$Keys) {
            if (!(Glance-OwnsForeground $Target)) { throw 'The exact Glance fixture lost foreground.' }
            [Windows.Forms.SendKeys]::SendWait($Keys)
        }
        Invoke-Button 'Aven Menu'
        Invoke-MenuItem 'New Glance'
        $glance = Wait-For 'owned Glance window from Aven Menu' { Glance-Window }
        $glanceRoot = [Windows.Automation.AutomationElement]::FromHandle($glance)
        $fieldControl = Wait-For 'visible blank Glance address' {
            Find-Named -Parent $glanceRoot -Name 'Glance address' -Type $editType
        }
        Wait-For 'Glance initially owns the foreground' { Glance-OwnsForeground $glance } | Out-Null
        Start-Sleep -Milliseconds 300
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        $report.glance_first_focus = @{
            hwnd = [AvenTestDesktop]::GetForegroundWindow().ToInt64()
            expected = $glance.ToInt64()
            name = if ($focused) { $focused.Current.Name } else { '' }
            thread_handles = [AvenTestDesktop]::FocusHandles($glance)
            address_focused = $fieldControl.Current.HasKeyboardFocus
        }
        # Physical text proves focus independently of accessibility reporting.
        Glance-Key $glance 'typedfocus'
        $report.glance_automatic_focus = $false
        try {
            Wait-For 'the first typed text arriving in Glance' {
                $field = Find-Named -Parent $glanceRoot -Name 'Glance address' -Type $editType
                if ($field) {
                    $typed = $field.GetCurrentPattern($glanceValuePattern).Current.Value
                    $report.glance_typed_sample = $typed
                    $typed -ceq 'typedfocus'
                }
            } | Out-Null
            $report.glance_automatic_focus = $true
        } catch {
            if (!($fieldControl.Current.HasKeyboardFocus)) { Glance-Key $glance '{TAB}' }
            if (!($fieldControl.Current.HasKeyboardFocus)) { Click-Element $fieldControl }
            Wait-For 'Glance address focused after explicit input' {
                $field = Find-Named -Parent $glanceRoot -Name 'Glance address' -Type $editType
                $field -and $field.Current.HasKeyboardFocus
            } | Out-Null
        }
        if ([AvenTestDesktop]::VisibleChromiumChildren($glance).Count -ne 0 -or
            $fixture.RequestCount('/glance-draft') -ne 0) { throw 'Blank Glance created a renderer or request.' }
        Save-Capture 'glance-blank' $glanceRoot
        if ($GlanceWorkProfile) {
            if (!(Find-Named $glanceRoot 'Profile: Work')) { throw 'Glance did not show the selected Work profile.' }
            $fieldControl.GetCurrentPattern($glanceValuePattern).SetValue("http://localhost:$($fixture.Port)/glance-wrong-profile")
            Glance-Key $glance '{ENTER}'
            Wait-For 'direct wrong-profile refusal' {
                Find-Named $glanceRoot 'This address cannot open in Glance for this profile.'
            } | Out-Null
            if ($fixture.RequestCount('/glance-wrong-profile') -ne 0 -or
                [AvenTestDesktop]::VisibleChromiumChildren($glance).Count -ne 0) {
                throw 'A wrong-profile direct address made a request or created a renderer.'
            }
            $fieldControl.GetCurrentPattern($glanceValuePattern).SetValue("$origin/glance-redirect")
            Glance-Key $glance '{ENTER}'
            Wait-For 'wrong-profile redirect refusal' {
                $fixture.RequestCount('/glance-redirect') -eq 1 -and
                    (Find-Named $glanceRoot 'This address cannot open in Glance for this profile.')
            } | Out-Null
            if ($fixture.RequestCount('/glance-wrong-profile') -ne 0) { throw 'Wrong-profile redirect reached HTTP.' }
            $report.checks.Add('Glance used the nondefault Work profile and refused direct and redirected Personal destinations before HTTP.')
            Glance-Key $glance '^l'
            $fieldControl = Wait-For 'Glance address again after redirect refusal' {
                Find-Named -Parent $glanceRoot -Name 'Glance address' -Type $editType
            }
        }
        $fieldControl.GetCurrentPattern($glanceValuePattern).SetValue("$origin/glance-draft")
        Glance-Key $glance '{ENTER}'
        function Glance-Field {
            foreach ($child in [AvenTestDesktop]::VisibleChromiumChildren($glance)) {
                $node = [Windows.Automation.AutomationElement]::FromHandle($child)
                if ($node) {
                    $field = Find-Named -Parent $node -Name 'Glance draft' -Type $editType
                    if ($field) { return $field }
                }
            }
        }
        $draft = Wait-For 'Glance Chromium draft and same-profile site data' {
            if ($fixture.StorageMarker('glance-context') -eq 'same-profile') { Glance-Field }
        }
        $draft.GetCurrentPattern($glanceValuePattern).SetValue('retained Glance draft')
        Wait-For 'Glance beforeunload activated' {
            $fixture.StorageMarker('glance-draft') -ceq 'retained Glance draft'
        } | Out-Null
        Save-Capture 'glance-page' $glanceRoot
        $report.checks.Add('The title menu opens focused, blank Glance without a renderer. A submitted address opens a live page sharing the source Space profile.')
        Glance-Key $glance '^l'
        Wait-For 'Glance address shows the committed URL' {
            $field = Find-Named -Parent $glanceRoot -Name 'Glance address' -Type $editType
            $field -and $field.Current.HasKeyboardFocus -and
                $field.GetCurrentPattern($glanceValuePattern).Current.Value -eq "$origin/glance-draft"
        } | Out-Null
        Glance-Key $glance '{ESC}'
        Glance-Key $glance '^w'
        $stay = Wait-For 'native Glance Stay on Page button' {
            Find-Named -Parent $glanceRoot -Name 'Stay on Page' -Type $buttonType
        }
        Save-Capture 'glance-close-prompt' $glanceRoot
        if ([AvenTestDesktop]::VisibleChromiumChildren($glance).Count -ne 0) {
            throw 'Chromium obscures the native Glance prompt.'
        }
        $stay.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        Wait-For 'original Glance draft after veto' {
            $field = Glance-Field
            $field -and $field.GetCurrentPattern($glanceValuePattern).Current.Value -ceq 'retained Glance draft'
        } | Out-Null
        if ($fixture.RequestCount('/glance-draft') -ne 1) { throw 'Glance reloaded after veto.' }
        Glance-Key $glance '^w'
        $leave = Wait-For 'native Glance Leave Page button' {
            Find-Named -Parent $glanceRoot -Name 'Leave Page' -Type $buttonType
        }
        $leave.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        Wait-For 'Glance closed and original owner regained foreground' {
            !(Glance-Window) -and [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)
        } | Out-Null
        $report.checks.Add('Ctrl+L and Escape retained the live page. A close veto preserved the draft, followed by approved close and foreground return to the same owner.')
        Glance-Key $hwnd '^%n'
        $blank = Wait-For 'fresh blank Glance by the keyboard shortcut' { Glance-Window }
        if ([AvenTestDesktop]::VisibleChromiumChildren($blank).Count -ne 0) {
            throw 'The Glance shortcut reused closed browsing content.'
        }
        Glance-Key $blank '^w'
        Wait-For 'fresh Glance closed' { !(Glance-Window) } | Out-Null
        if ($beforeWorkspace -cne [IO.File]::ReadAllText($workspaceFile) -or
            $original.GetCurrentPattern($glanceValuePattern).Current.Value -cne 'retained source draft' -or
            $fixture.RequestCount('/glance-source') -ne 1) {
            throw 'Glance changed the saved Workspace or source page.'
        }
        $report.checks.Add('The shortcut reopened a genuinely blank Glance. Workspace, live source draft, and HTTP request count were unchanged.')
        Request-WindowClose
        Wait-ForExit 'the Glance fixture'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }
    function Open-SpaceEditor([string]$Space) {
        Open-TabMenu $Space
        Invoke-MenuItem ('Edit Space' + [char]0x2026)
        Wait-For 'focused Space name' {
            $field = Find-AvenElement 'Name' ([Windows.Automation.ControlType]::Edit)
            if ($field -and $field.Current.HasKeyboardFocus) { $field }
        }
    }

    function Invoke-AvenButton([string]$Name) {
        $button = Wait-For "Space editor $Name" {
            Find-AvenElement $Name ([Windows.Automation.ControlType]::Button)
        }
        $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    }

    if ($ReopenArchiveOnly) {
        $button = [Windows.Automation.ControlType]::Button
        $edit = [Windows.Automation.ControlType]::Edit
        $menuItem = [Windows.Automation.ControlType]::MenuItem
        $reopenValue = [Windows.Automation.ValuePattern]::Pattern
        $draft = Wait-For 'original live Chromium draft' { Find-PageElement 'Draft' $edit }
        $draft.GetCurrentPattern($reopenValue).SetValue('draft retained through direct reopen')
        $draft.SetFocus()
        function Reopen-Key($ExpectedMain) {
            if (![AvenTestDesktop]::OwnsExactForeground($ExpectedMain, $process.Id)) {
                throw 'The owned browser lost foreground before the reopening shortcut.'
            }
            [AvenTestDesktop]::HoldControl($true)
            try { [AvenTestDesktop]::RecentKey(0x54, $true) }
            finally { [AvenTestDesktop]::HoldControl($false) }
        }
        function Confirm-DirectRestore([string]$Name, [string]$Request, [string]$Record, [string]$FormerTab) {
            Wait-For "$Name rendered and selected" {
                $state = Read-Workspace
                $selected = $state.spaces | Where-Object id -eq $state.selectedSpaceID
                $tab = $selected.tabs | Where-Object id -eq $selected.selectedTabID
                (Find-Named $window "$Name, selected") -and
                    !$state.archivedTabs.Where({$_.id -eq $Record}) -and
                    $selected.profileID -eq $work -and $tab.id -ne $FormerTab -and
                    $tab.url -eq "$origin$Request" -and $fixture.RequestCount($Request) -eq 1 -and
                    !(Find-AvenElement 'Search Archived Tabs' $edit)
            } | Out-Null
        }
        Wait-For 'Chromium is the physical shortcut recipient' {
            [AvenTestDesktop]::ChromiumHasFocus($hwnd)
        } | Out-Null
        Reopen-Key $hwnd
        Confirm-DirectRestore -Name 'Keyboard archive fixture' -Request '/archive-reopen-key' -Record $keyboardRecord -FormerTab $keyboardTab
        if ($fixture.RequestCount('/archive-reopen-menu') -ne 0) { throw 'Reopen did not select only the newest entry.' }

        $report.checks.Add('Physical Ctrl+Shift+T from the focused Chromium page restored the newest saved Work record.')
        Click-Element (Find-Named -Parent $window -Name 'Aven Menu' -Type $button)
        $reopenItem = Wait-For 'visible native Reopen Last Closed Tab menu item' {
            Find-AvenElement 'Reopen Last Closed Tab' $menuItem
        }
        Save-Capture 'reopen-aven-menu'
        Click-Element $reopenItem
        Confirm-DirectRestore -Name 'Menu archive fixture' -Request '/archive-reopen-menu' -Record $menuRecord -FormerTab $menuTab
        $report.checks.Add('The native Aven menu restored the next record in the same Work profile.')

        Invoke-Button 'Space Personal'
        $draft = Wait-For 'same original Chromium draft after direct reopen' {
            $field = Find-PageElement 'Draft' $edit
            if ($field -and $field.GetCurrentPattern($reopenValue).Current.Value -ceq 'draft retained through direct reopen') { $field }
        }
        Invoke-Button 'Hide Sidebar'
        Wait-For 'sidebar hidden in saved Workspace' { (Read-Workspace).sidebarVisible -eq $false } | Out-Null
        $before = [IO.File]::ReadAllText($path)
        $draft.SetFocus()
        Reopen-Key $hwnd
        Wait-For 'unavailable restore status outside the sidebar' {
            Find-Named $window 'Could not open this archived tab in its profile.'
        } | Out-Null
        Save-Capture 'reopen-latest-blocked'
        if ([IO.File]::ReadAllText($path) -cne $before -or
            $draft.GetCurrentPattern($reopenValue).Current.Value -cne 'draft retained through direct reopen' -or
            $fixture.RequestCount('/first') -ne 1 -or $fixture.RequestCount('/archive-denied') -ne 0 -or
            $fixture.RequestCount('/archive-seed?archivemark=work') -ne 0) {
            throw 'A blocked newest archive changed the original page, Workspace, or issued a request.'
        }
        $report.checks.Add('A blocked newest record reported status with the sidebar hidden and preserved the live page, archive, and request counts.')
        Invoke-Button 'Show Sidebar'
        Open-FooterMenu
        Invoke-MenuItem 'Archived Tabs'
        Invoke-AvenButton 'Restore Archived Work fixture'
        Confirm-DirectRestore -Name 'Archived Work fixture' -Request '/archive-seed?archivemark=work' -Record $recover -FormerTab $previous
        $saved = Read-Workspace
        if ($saved.archivedTabs.Count -ne 1 -or $saved.archivedTabs[0].id -ne $denied -or
            $fixture.RequestCount('/archive-denied') -ne 0) {
            throw 'Explicit Archive restore consumed the wrong record.'
        }
        Save-Capture 'reopen-older-explicitly'
        $report.checks.Add('Only explicit selection in Archived Tabs restored the older available record. The unavailable record remained.')
        Request-WindowClose
        Wait-ForExit 'the Reopen Last Closed Tab fixture'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }
    if ($ArchiveOnly) {
        $edit = [Windows.Automation.ControlType]::Edit
        $button = [Windows.Automation.ControlType]::Button
        $valuePattern = [Windows.Automation.ValuePattern]::Pattern
        function Open-Archive {
            Open-FooterMenu
            Invoke-MenuItem 'Archived Tabs'
            Wait-For 'Archived Tabs search field' { Find-AvenElement 'Search Archived Tabs' $edit }
        }
        function Read-ArchiveRow([string]$Title) {
            Find-AvenElement "Restore $Title" $button
        }
        $draft = Wait-For 'original live Chromium draft' { Find-PageElement 'Draft' $edit }
        if ($ArchiveAutomationOnly) {
            $draft.GetCurrentPattern($valuePattern).SetValue('kept through Library')
        } else {
            $draft.SetFocus()
            Press 'kept through Library'
        }
        Wait-For 'original draft text' {
            $draft.GetCurrentPattern($valuePattern).Current.Value -ceq 'kept through Library'
        } | Out-Null
        $sourceRequests = $fixture.RequestCount('/first')
        if ($sourceRequests -ne 1) { throw 'Expected exactly one original page request.' }
        $before = [IO.File]::ReadAllText($path)
        $search = Open-Archive
        if ($TestAbsentDownloadRepository -or $TestSingleLibrarySection) {
            $section = Find-AvenElement 'Archived Tabs' $button
            if (!$section -or $section.Current.ItemStatus -cne 'Selected' -or
                (Find-AvenElement 'Downloads' $button)) {
                throw 'The Archive showed a second section in single-section mode.'
            }
            if ($TestAbsentDownloadRepository -and (Test-Path -LiteralPath (Join-Path $fixtureProfileRoot 'DownloadIndex'))) {
                throw 'The absent download repository created a durable index.'
            }
            $report.checks.Add('Archive remained functional as the only Library section.')
        }
        if (!$ArchiveAutomationOnly) {
            Wait-For 'Archive search takes keyboard focus' {
                $search.Current.HasKeyboardFocus
            } | Out-Null
            Save-Capture 'archive-open'
        }
        Wait-For 'library hides native Chromium and removes its accessible document' {
            @([AvenTestDesktop]::VisibleChromiumChildren($hwnd)).Count -eq 0 -and
                !(Find-PageElement 'Draft' $edit)
        } | Out-Null
        $blocked = Wait-For 'newest unavailable native archive row' { Read-ArchiveRow 'Unavailable fixture' }
        $row = Wait-For 'older restorable archive row' { Read-ArchiveRow 'Archived Work fixture' }
        if ($blocked.Current.IsEnabled -or !$row.Current.IsEnabled -or
            $blocked.Current.BoundingRectangle.Y -ge $row.Current.BoundingRectangle.Y -or
            $search.Current.BoundingRectangle.X -gt ($window.Current.BoundingRectangle.Left + $window.Current.BoundingRectangle.Width / 2)) {
            throw 'Archive availability, newest order, or left-docked layout is incorrect.'
        }
        $report.checks.Add('Library docked left despite right sidebar, hid the mounted Chromium page and its AX, and showed newest-first enabled and unavailable rows.')

        $query = $search.GetCurrentPattern($valuePattern)
        $query.SetValue('no archive result')
        Wait-For 'Archive no-match state' { Find-AvenElement 'No Archived Tabs' } | Out-Null
        $query.SetValue('ARCHIVEMARK=WORK')
        Wait-For 'Archive URL search across profiles' {
            (Read-ArchiveRow 'Archived Work fixture') -and !(Read-ArchiveRow 'Unavailable fixture')
        } | Out-Null
        if ($ArchiveAutomationOnly) {
            Invoke-AvenButton 'Back to Browser'
        } else {
            Press '{ESC}'
        }
        Wait-For 'returned to original page' {
            $field = Find-PageElement 'Draft' $edit
            !(Find-AvenElement 'Search Archived Tabs' $edit) -and $field -and
                $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'kept through Library'
        } | Out-Null
        if (!$ArchiveAutomationOnly) {
            Wait-For 'original layout, focus and draft restored' {
                $field = Find-PageElement 'Draft' $edit
                $field -and $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'kept through Library' -and
                    [AvenTestDesktop]::ChromiumHasFocus($hwnd)
            } | Out-Null
            Save-Capture 'archive-returned-to-browser'
        }
        if ([IO.File]::ReadAllText($path) -cne $before -or $fixture.RequestCount('/first') -ne $sourceRequests) {
            throw 'Search or Back changed Workspace or reloaded the original page.'
        }
        $report.checks.Add('Swift filters matched the saved URL and exposed no-results. Returning kept the same live draft and Workspace.')

        $search = Open-Archive
        Invoke-AvenButton 'Restore Archived Work fixture'
        Wait-For 'restored Chromium document in Work profile' {
            $report.archive_restore_requests = $fixture.RequestCount('/archive-seed?archivemark=work')
            $report.archive_denied_requests = $fixture.RequestCount('/archive-denied')
            $report.archive_selection_after_restore = (Read-Workspace).selectedSpaceID
            $report.archive_restore_requests -eq 1 -and
                (Find-Named $window 'Archived Work fixture, selected') -and !(Find-AvenElement 'Search Archived Tabs' $edit)
        } | Out-Null
        $saved = Read-Workspace
        $selectedSpace = $saved.spaces | Where-Object { $_.id -eq $saved.selectedSpaceID }
        $restored = $selectedSpace.tabs | Where-Object { $_.id -eq $selectedSpace.selectedTabID }
        $workStorage = Join-Path $fixtureProfileRoot ('Profile ' + $work)
        if ($selectedSpace.profileID -ne $work -or !$restored.id -or $restored.id -eq $previous -or
            $restored.url -ne "$origin/archive-seed?archivemark=work" -or
            @($saved.archivedTabs | Where-Object { $_.id -eq $recover }).Count -ne 0 -or
            @($saved.archivedTabs | Where-Object { $_.id -eq $denied }).Count -ne 1 -or
            $fixture.RequestCount('/archive-denied') -ne 0 -or !(Test-Path $workStorage)) {
            throw 'Native archive restoration lost the profile, new identity or archived-row transaction.'
        }
        $report.checks.Add('Restoration initialized the original Work context, navigated once, selected a fresh saved tab and removed only the restored archive row.')
        if (!$ArchiveAutomationOnly) {
            Save-Capture 'archive-restored-tab'
        }
        Request-WindowClose
        Wait-ForExit 'the Archive session'
        $report.checks.Add('The browser exited cleanly.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    function Shift-ClickPageLink([string]$Title) {
        $link = Wait-For $Title { Find-PageElement $Title ([Windows.Automation.ControlType]::Hyperlink) }
        $bounds = $link.Current.BoundingRectangle
        $x = [int]($bounds.X + $bounds.Width / 2)
        $y = [int]($bounds.Y + $bounds.Height / 2)
        if (![AvenTestDesktop]::ChromiumOwnsPointerTarget($hwnd, $x, $y) -or
            ($TestQuickViewRail -and ![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id))) {
            throw 'The foreground Aven Chromium child does not own the link point.'
        }
        Move-Pointer $x $y
        if ($TestQuickViewRail -and (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -or
                ![AvenTestDesktop]::ChromiumOwnsPointerTarget($hwnd, $x, $y))) {
            throw 'The link target or native foreground changed before Shift-click.'
        }
        $report.quick_view_link_pointer = @($x, $y)
        $report.quick_view_actual_pointer = @([AvenTestDesktop]::CursorLocation())
        if (!$TestQuickViewRail) {
            [AvenTestDesktop]::ShiftClick()
            return
        }
        if ([AvenTestDesktop]::ShiftDown()) { throw 'The Shift key was already held before the fixture click.' }
        [AvenTestDesktop]::HoldShift($true)
        try {
            Wait-For 'Shift held by the fixture' { [AvenTestDesktop]::ShiftDown() } | Out-Null
            if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -or
                ![AvenTestDesktop]::ChromiumOwnsPointerTarget($hwnd, $x, $y)) {
                throw 'The verified source Chromium changed before the held-Shift pointer click.'
            }
            [AvenTestDesktop]::Click()
        } finally {
            [AvenTestDesktop]::HoldShift($false)
        }
    }

    if ($QuickViewOnly) {
        $source = Wait-For 'source draft' { Find-PageElement 'Source draft' ([Windows.Automation.ControlType]::Edit) }
        $valuePattern = [Windows.Automation.ValuePattern]::Pattern
        if ($TestQuickViewRail) {
            $source.GetCurrentPattern($valuePattern).SetValue('keep the source')
        } else {
            $source.SetFocus()
            Press 'keep the source'
        }
        Wait-For 'source draft typed' {
            $source.GetCurrentPattern($valuePattern).Current.Value -ceq 'keep the source'
        } | Out-Null
        if (!$TestQuickViewRail) {
            Click-Element $source
            Start-Sleep -Milliseconds 250
            $report.quick_view_ordinary_pointer = $fixture.RequestCount('/quick-source-pointer')
        }
        $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
        $before = [IO.File]::ReadAllText($workspacePath)
        Shift-ClickPageLink 'Preview this link'
        Wait-For 'fixture receives physical Shift-down' { $fixture.RequestCount('/quick-source-shift') -gt 0 } | Out-Null
        Wait-For 'Quick View request' { $fixture.RequestCount('/quick-target') -eq 1 } | Out-Null
        $preview = Wait-For 'accessible Quick View draft' {
            Find-AvenElement 'Preview draft' ([Windows.Automation.ControlType]::Edit)
        }
        $close = Wait-For 'Close Quick View' { Find-AvenElement 'Close Quick View' ([Windows.Automation.ControlType]::Button) }
        Wait-For 'committed Quick View identity' {
            Find-AvenElement ("Quick View, Not secure, 127.0.0.1:$($fixture.Port)")
        } | Out-Null
        Wait-For 'source accessibility suppressed' {
            !(Find-PageElement 'Source draft' ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
        if (!$TestQuickViewRail) { Save-Capture 'quick-view-open' }
        if ($TestQuickViewRail) {
            $maximize = Wait-For 'native Maximize Quick View button' {
                Find-AvenElement 'Maximize Quick View' ([Windows.Automation.ControlType]::Button)
            }
            $closeBounds = $close.Current.BoundingRectangle
            $maximizeBounds = $maximize.Current.BoundingRectangle
            $fieldBounds = $preview.Current.BoundingRectangle
            $x = [int]($closeBounds.Left + $closeBounds.Width / 2)
            $y = [int]($closeBounds.Top + $closeBounds.Height / 2)
            $previewHwnd = [AvenTestDesktop]::QuickViewRoot($hwnd, $x, $y, $process.Id)
            if ($previewHwnd -eq [IntPtr]::Zero -or [math]::Abs($closeBounds.Left - $maximizeBounds.Left) -gt 1 -or
                $closeBounds.Bottom -ge $maximizeBounds.Top -or $closeBounds.Left -lt $fieldBounds.Right) {
                throw 'Visible Quick View actions did not form a vertical control rail in the owned preview.'
            }
            if (![AvenTestDesktop]::ChromiumOwnsPointerTarget($previewHwnd,
                    [int]($fieldBounds.Left + $fieldBounds.Width / 2), [int]($fieldBounds.Top + $fieldBounds.Height / 2))) {
                throw 'The live preview field does not own the native Chromium hit target.'
            }
            $report.checks.Add('The native vertical Close and Maximize controls sit beside a separately hit-testable Chromium page.')
            if (!$TestQuickViewPromotion) {
                $preview.GetCurrentPattern($valuePattern).SetValue('keep the preview')
                Wait-For 'retained preview draft before closing' {
                    $preview.GetCurrentPattern($valuePattern).Current.Value -ceq 'keep the preview'
                } | Out-Null
                if (![AvenTestDesktop]::OwnsExactForeground($previewHwnd, $process.Id) -or
                    ![AvenTestDesktop]::XamlSiteOwnsControl($previewHwnd, $x, $y, $process.Id)) {
                    throw 'The owned preview rail lost foreground or its native Close hit target.'
                }
                Move-Pointer $x $y
                if (![AvenTestDesktop]::OwnsExactForeground($previewHwnd, $process.Id) -or
                    ![AvenTestDesktop]::XamlSiteOwnsControl($previewHwnd, $x, $y, $process.Id)) {
                    throw 'The preview Close hit target changed before click.'
                }
                [AvenTestDesktop]::Click()
                Invoke-AvenButton 'Stay'
                Wait-For 'same live preview after choosing Stay' {
                    $field = Find-AvenElement 'Preview draft' ([Windows.Automation.ControlType]::Edit)
                    $field -and $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'keep the preview' -and
                        [AvenTestDesktop]::QuickViewRoot($hwnd, $x, $y, $process.Id) -eq $previewHwnd
                } | Out-Null
                $report.checks.Add('A pointer click on Close showed the native prompt and Stay retained the same preview and draft.')
                Invoke-AvenButton 'Close Quick View'
                Invoke-AvenButton 'Leave'
                Wait-For 'returned original source draft after preview close' {
                    $field = Find-PageElement 'Source draft' ([Windows.Automation.ControlType]::Edit)
                    !(Find-AvenElement 'Close Quick View') -and $field -and
                        $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'keep the source'
                } | Out-Null
                if ($fixture.RequestCount('/quick-target') -ne 1 -or $fixture.RequestCount('/quick-source') -ne 1) {
                    throw 'Closing Quick View reloaded a live page.'
                }
                $report.checks.Add('Leave closed the preview and showed the original draft without either page reloading.')
                Request-WindowClose
                Wait-ForExit 'the Quick View native rail close run'
                $report.checks.Add('The browser quit cleanly after preview dismissal.')
                $report.status = 'passed'
                $exitCode = 0
                exit 0
            }
        }
        if ($TestQuickViewPromotion) {
            $maximize = Wait-For 'enabled Quick View Maximize' {
                $control = Find-AvenElement 'Maximize Quick View' ([Windows.Automation.ControlType]::Button)
                if ($control -and $control.Current.IsEnabled) { $control }
            }
            $preview.GetCurrentPattern($valuePattern).SetValue('keep the preview')
            $maximize.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            Wait-For 'promoted same Chromium form in ordinary page' {
                $field = Find-PageElement 'Preview draft' ([Windows.Automation.ControlType]::Edit)
                $field -and $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'keep the preview' -and
                    !(Find-AvenElement 'Close Quick View') -and (Find-Named $window 'Quick preview, selected')
            } | Out-Null
            if (!$TestQuickViewRail) { Save-Capture 'quick-view-promoted' }
            Invoke-Button 'First fixture'
            Wait-For 'original Chromium draft after promotion' {
                $field = Find-PageElement 'Source draft' ([Windows.Automation.ControlType]::Edit)
                $field -and $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'keep the source'
            } | Out-Null
            if ($fixture.RequestCount('/quick-target') -ne 1 -or $fixture.RequestCount('/quick-source') -ne 1) {
                throw 'Maximizing Quick View reloaded a live page.'
            }
            $report.checks.Add('Normal Shift-click and native Maximize preserved the independent source and promoted drafts without reloading either page.')
            Request-WindowClose
            Wait-ForExit 'the Quick View promotion run'
            $report.checks.Add('The browser closed both live pages cleanly.')
            $report.status = 'passed'
            $exitCode = 0
            exit 0
        }
        Press '{ESC}'
        Wait-For 'Quick View closed with Escape' { !(Find-AvenElement 'Close Quick View') } | Out-Null
        Wait-For 'source draft retained after Escape' {
            $source = Find-PageElement 'Source draft' ([Windows.Automation.ControlType]::Edit)
            $source -and $source.GetCurrentPattern($valuePattern).Current.Value -ceq 'keep the source'
        } | Out-Null
        $report.checks.Add('A physical Shift-click opened a separate Chromium preview and Escape restored the source draft and accessibility.')

        Shift-ClickPageLink 'Preview this link'
        $preview = Wait-For 'reopened preview draft' {
            Find-AvenElement 'Preview draft' ([Windows.Automation.ControlType]::Edit)
        }
        Click-Element $preview
        Press 'unsaved preview'
        Wait-For 'preview draft typed' { $preview.GetCurrentPattern($valuePattern).Current.Value -ceq 'unsaved preview' } | Out-Null
        Press '{ESC}'
        Wait-For 'Stay in Quick View' { Find-AvenElement 'Stay' ([Windows.Automation.ControlType]::Button) } | Out-Null
        Save-Capture 'quick-view-veto'
        Invoke-AvenButton 'Stay'
        $preview = Wait-For 'same preview after Stay' {
            $field = Find-AvenElement 'Preview draft' ([Windows.Automation.ControlType]::Edit)
            if ($field -and $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'unsaved preview') { $field }
        }
        Click-Element $preview
        Press '^a{BACKSPACE}'
        Wait-For 'preview draft cleared' { $preview.GetCurrentPattern($valuePattern).Current.Value -ceq '' } | Out-Null
        $presses = $fixture.RequestCount('/quick-source-pointer')
        $bounds = $window.Current.BoundingRectangle
        $x = [int]($bounds.Right - 40)
        $y = [int]($bounds.Bottom - 80)
        if (![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
            throw 'The Quick View outside click target is covered by another window.'
        }
        Move-Pointer $x $y
        [AvenTestDesktop]::Click()
        Wait-For 'Quick View outside dismissal' { !(Find-AvenElement 'Close Quick View') } | Out-Null
        if ($fixture.RequestCount('/quick-source-pointer') -ne $presses -or
            [IO.File]::ReadAllText($workspacePath) -cne $before) {
            throw 'Quick View sent an outside click to Chromium or changed the durable Workspace.'
        }
        $report.checks.Add('Stay retained the live preview draft. The outside click did not reach the underlying renderer or modify Workspace.')

        Press '%{F4}'
        Wait-ForExit 'the Quick View run'
        $saved = Read-Workspace
        $profileId = [Guid]::NewGuid().ToString().ToUpperInvariant()
        $saved.profiles += [pscustomobject]@{ id = $profileId; name = 'Preview isolated' }
        $saved | Add-Member -Force NoteProperty websiteProfiles ([pscustomobject]@{ localhost = $profileId })
        [IO.File]::WriteAllText($workspacePath, ($saved | ConvertTo-Json -Depth 30), [Text.UTF8Encoding]::new($false))
        $process = Start-WorkspaceBrowser @()
        $window = Wait-BrowserWindow $process 'relaunched Quick View source'
        $hwnd = Focus-AvenWindow $window
        Shift-ClickPageLink 'Preview assigned link'
        Wait-For 'blocked initial profile' {
            Find-AvenElement 'This address requires a different profile.'
        } | Out-Null
        if ((Find-AvenElement 'Close Quick View') -or $fixture.RequestCount('/quick-denied')) {
            throw 'The cross-profile preview started a request.'
        }
        Shift-ClickPageLink 'Preview redirect'
        Wait-For 'blocked redirected profile' {
            (Find-AvenElement 'Close Quick View') -and (Find-AvenElement 'This address requires a different profile.')
        } | Out-Null
        if ($fixture.RequestCount('/quick-redirect') -ne 1 -or $fixture.RequestCount('/quick-denied')) {
            throw 'The cross-profile redirect reached its denied HTTP destination.'
        }
        Invoke-AvenButton 'Close Quick View'
        Wait-For 'blocked preview closed' { !(Find-AvenElement 'Close Quick View') } | Out-Null
        Press '%{F4}'
        Wait-ForExit 'the Quick View profile run'
        $report.checks.Add('The initial cross-profile destination and redirect were blocked before HTTP, and both browser processes quit cleanly.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($RecentTabsOnly) {
        if (!(Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit))) {
            Press '^l'
            Wait-CommandInput | Out-Null
            Press '{ESC}'
        }
        $first = Wait-For 'first accessible renderer draft' {
            Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        }
        $first.SetFocus()
        Press 'retained in first'
        Navigate-Fixture "$origin/protected" -NewTab
        Wait-For 'protected tab selected' { Find-Named $window 'Unsaved fixture, selected' } | Out-Null
        $second = Wait-For 'protected renderer field' {
            Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        }
        $second.SetFocus()
        Press 'retained in second'
        $file = Join-Path $fixtureProfileRoot 'Workspace.json'
        $before = [IO.File]::ReadAllText($file)
        $buttonType = [Windows.Automation.ControlType]::Button
        $pattern = [Windows.Automation.ValuePattern]::Pattern
        [AvenTestDesktop]::HoldControl($true)
        try {
            Wait-For 'Windows Control remains held' { [AvenTestDesktop]::ControlDown() } | Out-Null
            [AvenTestDesktop]::RecentKey(9, $false)
            Wait-For 'Recent Tabs panel' { Find-AvenElement 'Dismiss Recent Tabs' $buttonType } | Out-Null
            Wait-For 'original first tab highlighted' {
                $row = Find-AvenElement 'First fixture, Personal' $buttonType
                $row -and $row.Current.ItemStatus -eq 'Selected'
            } | Out-Null
            if ([IO.File]::ReadAllText($file) -cne $before) {
                throw 'Showing the switcher modified the held Workspace.'
            }
            Save-Capture 'recent-tabs-forward'
            [AvenTestDesktop]::RecentKey(9, $true)
            Wait-For 'original second tab highlighted in reverse' {
                $row = Find-AvenElement 'Unsaved fixture, Personal' $buttonType
                $row -and $row.Current.ItemStatus -eq 'Selected'
            } | Out-Null
            [AvenTestDesktop]::RecentKey(0xC0, $false)
            Wait-For 'backtick reverses to the first tab' {
                $row = Find-AvenElement 'First fixture, Personal' $buttonType
                $row -and $row.Current.ItemStatus -eq 'Selected'
            } | Out-Null
        } finally { [AvenTestDesktop]::HoldControl($false) }
        Wait-For 'Control release committed first tab' {
            (Find-Named $window 'First fixture, selected') -and !(Find-AvenElement 'Dismiss Recent Tabs')
        } | Out-Null
        Wait-For 'live first tab draft after switch' {
            $draft = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            $draft -and $draft.GetCurrentPattern($pattern).Current.Value -ceq 'retained in first'
        } | Out-Null
        $report.checks.Add('The held switcher moved forward and backward without writing Workspace, then Control release selected the live first tab.')

        [AvenTestDesktop]::HoldControl($true)
        try {
            [AvenTestDesktop]::RecentKey(9, $false)
            Wait-For 'highlighted protected tab before close' {
                $row = Find-AvenElement 'Unsaved fixture, Personal' $buttonType
                $row -and $row.Current.ItemStatus -eq 'Selected'
            } | Out-Null
            [AvenTestDesktop]::RecentKey(0x57, $false)
            Wait-For 'native beforeunload Stay' { Find-AvenElement 'Stay' $buttonType } | Out-Null
            Save-Capture 'recent-tabs-veto'
        } finally { [AvenTestDesktop]::HoldControl($false) }
        Invoke-AvenButton 'Stay'
        Wait-For 'switcher restored after veto' { Find-AvenElement 'Dismiss Recent Tabs' $buttonType } | Out-Null
        Wait-For 'protected row retained after veto' {
            $row = Find-AvenElement 'Unsaved fixture, Personal' $buttonType
            $row -and $row.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Invoke-AvenButton 'Dismiss Recent Tabs'
        Wait-For 'switcher hidden after explicit cancellation' {
            !(Find-AvenElement 'Dismiss Recent Tabs')
        } | Out-Null
        Invoke-Button 'Unsaved fixture'
        Wait-For 'protected tab selected after veto' {
            Find-Named $window 'Unsaved fixture, selected'
        } | Out-Null
        Wait-For 'protected tab retains original draft' {
            $draft = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            $draft -and $draft.GetCurrentPattern($pattern).Current.Value -ceq 'retained in second'
        } | Out-Null
        $report.checks.Add('A real Chromium close veto restored the held selection and kept the protected tab draft intact.')

        $beforeCancel = [IO.File]::ReadAllText($file)
        [AvenTestDesktop]::HoldControl($true)
        try {
            [AvenTestDesktop]::RecentKey(9, $false)
            Wait-For 'switcher before Escape' { Find-AvenElement 'Dismiss Recent Tabs' $buttonType } | Out-Null
            [AvenTestDesktop]::RecentKey(27, $false)
            Wait-For 'Escape dismissed while Control held' { !(Find-AvenElement 'Dismiss Recent Tabs') } | Out-Null
        } finally { [AvenTestDesktop]::HoldControl($false) }
        if ([IO.File]::ReadAllText($file) -cne $beforeCancel) {
            throw 'Escape selected a different tab in the saved Workspace.'
        }
        $report.checks.Add('Escape left saved selection unchanged.')
        Request-WindowClose
        Invoke-AvenButton 'Leave'
        Wait-ForExit 'the Recent Tabs run'
        $report.checks.Add('The browser exited cleanly after unload approval.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($SettingsOnly -or $WebsiteProfileSettingsOnly -or $TitleBarOnly) {
        $buttonType = [Windows.Automation.ControlType]::Button
        function Find-SettingsWindow {
            $owner = [Windows.Automation.PropertyCondition]::new(
                [Windows.Automation.AutomationElement]::ProcessIdProperty, $process.Id)
            $candidates = @($desktop.FindAll($children, $owner))
            $child = Find-Named -Parent $window -Name 'Aven Settings' -Type ([Windows.Automation.ControlType]::Window)
            if ($child) { $candidates += $child }
            foreach ($candidate in $candidates) {
                $handle = [IntPtr]$candidate.Current.NativeWindowHandle
                if ($candidate.Current.Name -eq 'Aven Settings' -and $handle -ne [IntPtr]::Zero -and
                    [AvenTestDesktop]::GetWindow($handle, 4) -eq [IntPtr]$window.Current.NativeWindowHandle) {
                    return $candidate
                }
            }
        }
        function Select-Setting($Settings, [string]$Label) {
            if ($Label -in @('Left', 'Right')) {
                $picker = Find-Named -Parent $Settings -Name 'Sidebar position' -Type ([Windows.Automation.ControlType]::ComboBox)
                $picker.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
            }
            $choice = Wait-For "Settings selection $Label" {
                $type = [Windows.Automation.ControlType]::ListItem
                $candidate = Find-Named -Parent $Settings -Name $Label -Type $type
                if ($candidate -and !$candidate.Current.IsOffscreen) { $candidate }
            }
            $choice.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
        }
        function Test-Switch($Settings, [string]$Label, [bool]$Enabled, [switch]$Change) {
            $control = Wait-For "Settings switch $Label" {
                $candidate = Find-Named $Settings $Label
                if ($candidate -and !$candidate.Current.IsOffscreen) { $candidate }
            }
            $toggle = $control.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
            if ($Change) { $toggle.Toggle() }
            Wait-For "Settings switch $Label set to $Enabled" {
                ($toggle.Current.ToggleState -eq [Windows.Automation.ToggleState]::On) -eq $Enabled
            } | Out-Null
        }
        function Open-SettingsMenu {
            Open-FooterMenu
            Invoke-MenuItem 'Settings'
        }
        if ($TitleBarOnly) {
            function Title-Control([string]$Label) {
                Wait-For "title control $Label" {
                    $control = Find-Named -Parent $window -Name $Label -Type $buttonType
                    if ($control -and !$control.Current.IsOffscreen) { $control }
                }
            }
            function Click-TitleMenu {
                if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
                    throw 'Aven lost exact foreground before title menu input.'
                }
                Click-Element (Title-Control 'Aven Menu')
            }
            $labels = @('Aven Menu', 'Hide Sidebar', 'Back', 'Forward', 'Reload', 'Not secure, 127.0.0.1')
            $rectangles = @($labels | ForEach-Object { (Title-Control $_).Current.BoundingRectangle })
            for ($i = 1; $i -lt $rectangles.Count; $i++) {
                if ($rectangles[$i].Left -lt $rectangles[$i - 1].Right -or
                    [Math]::Abs($rectangles[$i].Top + $rectangles[$i].Height / 2 -
                        ($rectangles[0].Top + $rectangles[0].Height / 2)) -gt 3) {
                    throw 'Aven title controls are not in one ordered row.'
                }
            }
            $page = Wait-For 'live renderer below title bar' {
                $edit = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
                if ($edit -and !$edit.Current.IsOffscreen) { $edit }
            }
            $value = [Windows.Automation.ValuePattern]::Pattern
            $page.GetCurrentPattern($value).SetValue('title-bar kept draft')
            $sourceRequests = $fixture.RequestCount('/first')
            if ($sourceRequests -ne 1) { throw 'Expected one original fixture request.' }
            Save-Capture 'title-left-dock'
            Click-TitleMenu
            Wait-For 'anchored app menu' {
                Find-AvenElement 'Close Window' ([Windows.Automation.ControlType]::MenuItem)
            } | Out-Null
            foreach ($item in @('New Tab', 'New Private Window', 'Spaces', 'Tabs',
                    ('Settings' + [char]0x2026))) {
                Wait-For "Aven menu item $item" {
                    Find-AvenElement $item ([Windows.Automation.ControlType]::MenuItem)
                } | Out-Null
            }
            Save-Capture 'title-menu'
            if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
                throw 'Aven lost exact foreground before menu dismissal.'
            }
            Press '{ESC}'
            Wait-For 'app menu dismissed' {
                !(Find-AvenElement 'Close Window' ([Windows.Automation.ControlType]::MenuItem))
            } | Out-Null
            if (!$TitleBarCloseOnly) {
                Click-TitleMenu
                Invoke-MenuItem ('Settings' + [char]0x2026)
                $settings = Wait-For 'Settings from Aven menu' { Find-SettingsWindow }
                Select-Setting $settings 'Right'
                $settings.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
                Wait-For 'Settings closed' { !(Find-SettingsWindow) } | Out-Null
                if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
                    throw 'Aven did not regain exact foreground after Settings.'
                }
                $after = (Title-Control 'Not secure, 127.0.0.1').Current.BoundingRectangle
                $rightNav = (Title-Control 'Reload').Current.BoundingRectangle
                if ($after.Left -lt $rightNav.Right -or
                    (Title-Control 'Hide Sidebar').Current.BoundingRectangle.Left -ne $rectangles[1].Left) {
                    throw 'The title toggle moved off the left or the address overlapped navigation.'
                }
                Click-Element (Title-Control 'Not secure, 127.0.0.1')
                Wait-CommandInput | Out-Null
                Press '{ESC}'
                Save-Capture 'title-right-dock'
                $report.checks.Add('The title toggle stayed on the left after a dock change from Settings, and the address opened the command bar.')
            }
            Wait-For 'unchanged title-bar draft' {
                $edit = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
                $edit -and $edit.GetCurrentPattern($value).Current.Value -eq 'title-bar kept draft'
            } | Out-Null
            if ($fixture.RequestCount('/first') -ne $sourceRequests) {
                throw 'The title-bar interactions reloaded the live page.'
            }
            $report.checks.Add('The WinUI logo, toggle, navigation and address share the title row. The pointer opened the native flyout and Escape dismissed it.')
            $report.checks.Add('The live Chromium draft and request count remained unchanged.')
            if ($TitleBarCaptionClose) {
                Request-WindowClose
            } else {
                Click-TitleMenu
                Invoke-MenuItem 'Close Window'
            }
            Wait-ForExit 'the title-bar session'
            $exitSource = if ($TitleBarCaptionClose) { 'Windows caption' } else { 'app menu' }
            $report.checks.Add("The $exitSource close exited cleanly.")
            $report.status = 'passed'
            $exitCode = 0
            exit 0
        }
        if ($WebsiteProfileSettingsOnly) {
            $editType = [Windows.Automation.ControlType]::Edit
            $comboType = [Windows.Automation.ControlType]::ComboBox
            $valuePattern = [Windows.Automation.ValuePattern]::Pattern
            $invokePattern = [Windows.Automation.InvokePattern]::Pattern
            $selectionPattern = [Windows.Automation.SelectionPattern]::Pattern
            $launchName = 'Website Profiles' + [char]0x2026
            function Find-WebsiteControl([string]$Label, $Type = $null) {
                $active = Find-SettingsWindow
                if (!$active) { return }
                $found = Find-Named -Parent $active -Name $Label -Type $Type
                if ($found -and !$found.Current.IsOffscreen) { return $found }
                $handle = [IntPtr]$active.Current.NativeWindowHandle
                $owner = [Windows.Automation.PropertyCondition]::new(
                    [Windows.Automation.AutomationElement]::ProcessIdProperty, $process.Id)
                foreach ($candidate in $desktop.FindAll($children, $owner)) {
                    $aux = [IntPtr]$candidate.Current.NativeWindowHandle
                    if ($aux -eq $handle -or ($aux -ne [IntPtr]::Zero -and [AvenTestDesktop]::GetWindow($aux, 4) -eq $handle)) {
                        $found = Find-Named -Parent $candidate -Name $Label -Type $Type
                        if ($found -and !$found.Current.IsOffscreen) { return $found }
                    }
                }
            }
            function Invoke-Website([string]$Label) {
                $item = Wait-For $Label {
                    $candidate = Find-WebsiteControl $Label $buttonType
                    if ($candidate -and $candidate.Current.IsEnabled) { $candidate }
                }
                $item.GetCurrentPattern($invokePattern).Invoke()
            }
            function Profile-Name([string]$Label) {
                $picker = Find-WebsiteControl $Label $comboType
                if (!$picker) { return }
                $items = $picker.GetCurrentPattern($selectionPattern).Current.GetSelection()
                if ($items.Count -eq 1) { $items[0].Current.Name }
            }
            function Choose-WebsiteProfile([string]$Picker, [string]$Name) {
                $combo = Wait-For $Picker { Find-WebsiteControl $Picker $comboType }
                $combo.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
                $option = Wait-For "$Name profile option" {
                    $item = Find-Named -Parent $combo -Name $Name -Type ([Windows.Automation.ControlType]::ListItem)
                    if ($item -and !$item.Current.IsOffscreen) { return $item }
                    Find-WebsiteControl $Name ([Windows.Automation.ControlType]::ListItem)
                }
                $option.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
            }
            function Set-WebsiteDraft([string]$Value) {
                $field = Wait-For 'Website host field' { Find-WebsiteControl 'Website host' $editType }
                $field.GetCurrentPattern($valuePattern).SetValue($Value)
                $field
            }
            function Open-WebsiteProfiles {
                Open-SettingsMenu
                $settings = Wait-For 'owner-bound Website Profiles Settings' { Find-SettingsWindow }
                Select-Setting $settings 'Links'
                Invoke-Website $launchName
                Wait-For 'visible Website Profiles host editor' { Find-WebsiteControl 'Website host' $editType } | Out-Null
                $settings
            }
            $draft = Wait-For 'existing Chromium field' { Find-PageElement 'Draft' $editType }
            $draft.GetCurrentPattern($valuePattern).SetValue('retained while editing website profiles')
            $browserBefore = (Read-Workspace).spaces[0].tabs[0].id
            $websiteSettings = Open-WebsiteProfiles
            Wait-For 'empty rules and active Work profile' {
                (Find-WebsiteControl 'No website profiles assigned') -and (Profile-Name 'Profile') -eq 'Work'
            } | Out-Null
            $field = Set-WebsiteDraft 'https://me:secret@example.com/'
            Wait-For 'invalid host and disabled add' {
                $button = Find-WebsiteControl 'Add' $buttonType
                $button -and !$button.Current.IsEnabled -and (Find-WebsiteControl 'Enter a valid website host.')
            } | Out-Null
            $report.checks.Add('Links opened Website Profiles with empty state, the active Work profile and invalid-draft feedback.')

            $field = Set-WebsiteDraft ' HTTPS://Zulu.Example.:8443/path '
            $settingsHandle = [IntPtr]$websiteSettings.Current.NativeWindowHandle
            if (!$SettingsAutomationOnly -and [AvenTestDesktop]::OwnsExactForeground($settingsHandle, $process.Id)) {
                $field.SetFocus()
                Wait-For 'Website host keyboard focus' { $field.Current.HasKeyboardFocus } | Out-Null
                if (![AvenTestDesktop]::OwnsExactForeground($settingsHandle, $process.Id)) { throw 'Settings lost foreground before Return.' }
                [Windows.Forms.SendKeys]::SendWait('{ENTER}')
                $report.website_profile_return = 'physical Return'
            } else {
                Invoke-Website 'Add'
                $report.website_profile_return = 'UI Automation Add'
            }
            Wait-For 'canonical Zulu rule and cleared input' {
                (Profile-Name 'Profile for zulu.example') -eq 'Work' -and
                    [string]::IsNullOrEmpty($field.GetCurrentPattern($valuePattern).Current.Value)
            } | Out-Null
            Set-WebsiteDraft 'alpha.example' | Out-Null
            Invoke-Website 'Add'
            Wait-For 'canonical alphabetical rule positions' {
                $a = Find-WebsiteControl 'Profile for alpha.example' $comboType
                $z = Find-WebsiteControl 'Profile for zulu.example' $comboType
                $a -and $z -and $a.Current.BoundingRectangle.Top -lt $z.Current.BoundingRectangle.Top
            } | Out-Null
            $report.checks.Add('Add normalized the host through Swift, cleared the draft and displayed its rules in canonical order.')

            $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
            $backup = Join-Path $fixtureProfileRoot 'website-profile-fixture-backup.json'
            $before = [IO.File]::ReadAllText($workspacePath)
            [IO.File]::Move($workspacePath, $backup)
            try {
                [IO.Directory]::CreateDirectory($workspacePath) | Out-Null
                Choose-WebsiteProfile 'Profile for zulu.example' 'Personal'
                Wait-For 'failed saved reassignment reverted picker' {
                    (Profile-Name 'Profile for zulu.example') -eq 'Work' -and
                        (@('Invalid workspace data or action.', 'Could not read or save the workspace.') |
                            Where-Object { Find-WebsiteControl $_ })
                } | Out-Null
                $field = Set-WebsiteDraft 'retry.example'
                Invoke-Website 'Add'
                Wait-For 'failed save kept valid input and previous records' {
                    $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'retry.example' -and
                        !(Find-WebsiteControl 'Profile for retry.example' $comboType) -and
                        (@('Invalid workspace data or action.', 'Could not read or save the workspace.') |
                            Where-Object { Find-WebsiteControl $_ })
                } | Out-Null
                if ([IO.File]::ReadAllText($backup) -cne $before) { throw 'The failed save changed prior bytes.' }
            } finally {
                if ([IO.Directory]::Exists($workspacePath)) { [IO.Directory]::Delete($workspacePath) }
                [IO.File]::Move($backup, $workspacePath)
            }
            Invoke-Website 'Add'
            Wait-For 'retry rule committed' { (Profile-Name 'Profile for retry.example') -eq 'Work' } | Out-Null
            Choose-WebsiteProfile 'Profile for zulu.example' 'Personal'
            Wait-For 'existing rule reassigned' { (Profile-Name 'Profile for zulu.example') -eq 'Personal' } | Out-Null
            Invoke-Website 'Remove rule for alpha.example'
            Wait-For 'removed exactly one host' {
                !(Find-WebsiteControl 'Profile for alpha.example' $comboType) -and (Profile-Name 'Profile for retry.example') -eq 'Work'
            } | Out-Null
            $saved = Read-Workspace
            if ($saved.websiteProfiles.'zulu.example' -ne $personal -or $saved.websiteProfiles.'retry.example' -ne $work -or
                $saved.websiteProfiles.'alpha.example' -or $saved.spaces[0].selectedTabID -ne $browserBefore -or
                $saved.spaces[0].tabs[0].url -ne "$origin/first") {
                throw 'Rules or the existing live browser selection persisted incorrectly.'
            }
            $report.checks.Add('A failed save preserved the draft and old selection. Retry, reassignment and removal saved exact rules without changing the live tab.')

            Set-WebsiteDraft 'discard-this.example' | Out-Null
            if (!$SettingsAutomationOnly -and [AvenTestDesktop]::OwnsExactForeground($settingsHandle, $process.Id)) {
                [Windows.Forms.SendKeys]::SendWait('{ESC}')
                $report.website_profile_dismissal = 'physical Escape'
            } else {
                Invoke-Website 'Done'
                $report.website_profile_dismissal = 'UI Automation Done'
            }
            Wait-For 'dialog-only dismissal returns to Links' {
                $launcher = Find-WebsiteControl $launchName $buttonType
                $launcher -and $launcher.Current.IsEnabled -and !(Find-WebsiteControl 'Website host' $editType) -and
                    (![AvenTestDesktop]::OwnsExactForeground($settingsHandle, $process.Id) -or $launcher.Current.HasKeyboardFocus)
            } | Out-Null
            Invoke-Website $launchName
            Wait-For 'fresh rule input after reopening' {
                $field = Find-WebsiteControl 'Website host' $editType
                $field -and [string]::IsNullOrEmpty($field.GetCurrentPattern($valuePattern).Current.Value)
            } | Out-Null
            Invoke-Website 'Done'
            $websiteSettings.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
            Wait-For 'live Chromium draft after leaving Website Profiles' {
                $field = Find-PageElement 'Draft' $editType
                $field -and $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'retained while editing website profiles'
            } | Out-Null
            if ($fixture.RequestCount('/first') -ne 1) { throw 'Website Profiles reloaded the live browser.' }
            $report.checks.Add('Done or Escape discarded only the unsubmitted draft. The page and original form remained live with one request.')
            Request-WindowClose
            Wait-ForExit 'the Website Profiles session'
            $process = Start-WorkspaceBrowser @()
            $window = Wait-BrowserWindow $process 'Aven after Website Profiles relaunch'
            $hwnd = [IntPtr]$window.Current.NativeWindowHandle
            $websiteSettings = Open-WebsiteProfiles
            Wait-For 'canonical saved rules in a new process' {
                (Profile-Name 'Profile for zulu.example') -eq 'Personal' -and
                    (Profile-Name 'Profile for retry.example') -eq 'Work' -and
                    !(Find-WebsiteControl 'Profile for alpha.example' $comboType)
            } | Out-Null
            Request-WindowClose
            Wait-ForExit 'the relaunched Website Profiles session with the sheet open'
            $report.checks.Add('Website Profiles restored saved rules from disk, and parent shutdown closed the sheet and Settings cleanly.')
            $report.status = 'passed'
            $exitCode = 0
            exit 0
        }
        $pattern = [Windows.Automation.ValuePattern]::Pattern
        if ($SettingsAutomationOnly) {
            Open-SettingsMenu
        } else {
            $draft = Wait-For 'live Chromium draft before Settings' {
                Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            }
            $draft.SetFocus()
            Press 'retained through Settings'
            Wait-For 'typed Settings fixture draft' {
                $draft.GetCurrentPattern($pattern).Current.Value -ceq 'retained through Settings'
            } | Out-Null
            Press '^,'
        }
        $initialSidebar = Find-Named $window 'Sidebar'
        if (!$initialSidebar) { throw 'Could not locate original sidebar.' }
        $initialSidebarX = $initialSidebar.Current.BoundingRectangle.X
        if (!(Find-Named -Parent $window -Name 'Not secure, 127.0.0.1' -Type $buttonType)) { throw 'Default address does not show the hostname.' }
        $settings = Wait-For 'owned Settings window' { Find-SettingsWindow }
        if (!$SettingsAutomationOnly) { Save-Capture 'settings-general' $settings }
        Test-Switch -Settings $settings -Label 'Show full URL in the address bar' -Enabled $false
        Test-Switch -Settings $settings -Label 'Show full URL in the address bar' -Enabled $true -Change
        Select-Setting $settings 'Right'
        Wait-For 'sidebar docked to the right' {
            $sidebar = Find-Named $window 'Sidebar'
            $sidebar -and $sidebar.Current.BoundingRectangle.X -gt ($initialSidebarX + 100)
        } | Out-Null
        Wait-For 'address bar showing complete live URL' {
            Find-Named -Parent $window -Name "Not secure, $origin/first" -Type $buttonType
        } | Out-Null
        $entry = if ($SettingsAutomationOnly) { 'Create New' } else { 'Ctrl+comma from Chromium' }
        $report.checks.Add("$entry opened the owner-bound Settings window. General changed the live sidebar and full address.")
        Select-Setting $settings 'Links'
        Test-Switch -Settings $settings -Label 'Shift-click opens Quick View' -Enabled $true
        Test-Switch -Settings $settings -Label 'Shift-click opens Quick View' -Enabled $false -Change
        if ($SettingsAutomationOnly) {
            $settings.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
        } else {
            Save-Capture 'settings-links' $settings
            Press '^w'
        }
        Wait-For 'only Settings closed' {
            !(Find-SettingsWindow) -and !$process.HasExited
        } | Out-Null
        if ($fixture.RequestCount('/first') -ne 1) { throw 'Settings reloaded the source page.' }
        if ($SettingsAutomationOnly) {
            $report.checks.Add('The native Links switch changed, and closing Settings left the original page mounted.')
        } else {
            Wait-For 'Chromium focus and original draft restored' {
                $field = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
                $field -and $field.GetCurrentPattern($pattern).Current.Value -ceq 'retained through Settings' -and
                    [AvenTestDesktop]::ChromiumHasFocus($hwnd)
            } | Out-Null
            Press '^l'
            Wait-For 'Ctrl+L retains complete known address' {
                $fieldControl = Find-AvenElement 'Search or Enter URL' ([Windows.Automation.ControlType]::Edit)
                $fieldControl -and $fieldControl.GetCurrentPattern($pattern).Current.Value -ceq "$origin/first"
            } | Out-Null
            Press '{ESC}'
            $report.checks.Add('Changing the Links switch and closing Settings preserved Chromium focus and draft, and Ctrl+L retained the complete URL.')
            Open-SettingsMenu
            $settings = Wait-For 'owned Settings window from Create New' { Find-SettingsWindow }
            Press '{ESC}'
            Wait-For 'Settings dismissed by Escape' { !(Find-SettingsWindow) } | Out-Null
            $report.checks.Add('The Create New menu opened Settings, and Escape dismissed just Settings.')
        }
        Request-WindowClose
        Wait-ForExit 'the first Settings session'
        $process = Start-WorkspaceBrowser @()
        $window = Wait-BrowserWindow $process 'Aven window after Settings relaunch'
        if (!$SettingsAutomationOnly) { $hwnd = Focus-AvenWindow $window }
        Wait-For 'full address restored after relaunch' { Find-Named -Parent $window -Name "Not secure, $origin/first" -Type $buttonType } | Out-Null
        if ($SettingsAutomationOnly) { Open-SettingsMenu } else { Press '^,' }
        $settings = Wait-For 'owned Settings after relaunch' { Find-SettingsWindow }
        Test-Switch -Settings $settings -Label 'Show full URL in the address bar' -Enabled $true
        $picker = Find-Named -Parent $settings -Name 'Sidebar position' -Type ([Windows.Automation.ControlType]::ComboBox)
        $selection = $picker.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
        if ($selection.Count -ne 1 -or $selection[0].Current.Name -cne 'Right') {
            throw 'Settings did not restore right dock.'
        }
        Select-Setting $settings 'Links'
        Test-Switch -Settings $settings -Label 'Shift-click opens Quick View' -Enabled $false
        Request-WindowClose
        Wait-ForExit 'the relaunched Settings session'
        $report.checks.Add('All three Settings values survived relaunch, and parent shutdown also closed the Settings window.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($KeyboardFocusOnly) {
        $button = [Windows.Automation.ControlType]::Button
        $edit = [Windows.Automation.ControlType]::Edit
        $menuItem = [Windows.Automation.ControlType]::MenuItem
        $valuePattern = [Windows.Automation.ValuePattern]::Pattern
        $addressName = 'Not secure, 127.0.0.1'
        function Focus-Key([string]$Keys) {
            if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
                throw 'The exact browser owner lost foreground before keyboard input.'
            }
            [Windows.Forms.SendKeys]::SendWait($Keys)
        }
        function Identity($Element) { $Element.GetRuntimeId() -join ',' }
        function Focused-Control($Identity) {
            $actual = [Windows.Automation.AutomationElement]::FocusedElement
            if ($actual -and $actual.Current.ProcessId -eq $process.Id -and $actual.Current.HasKeyboardFocus -and
                (Identity $actual) -ceq $Identity) { $actual }
        }
        function Focus-Seed($Element) {
            $identity = Identity $Element
            $Element.SetFocus()
            Wait-For 'verified initial owned UIA focus' { Focused-Control $identity } | Out-Null
            $identity
        }
        function Current-FocusLabel {
            $actual = [Windows.Automation.AutomationElement]::FocusedElement
            if ($actual -and $actual.Current.ProcessId -eq $process.Id -and $actual.Current.HasKeyboardFocus) {
                $actual.Current.Name
            }
        }
        function Wait-FocusAddressInput {
            Wait-For 'named focused command bar field' {
                $focused = [Windows.Automation.AutomationElement]::FocusedElement
                if ($focused -and $focused.Current.ProcessId -eq $process.Id -and $focused.Current.HasKeyboardFocus -and
                    $focused.Current.Name -ceq 'Search or Enter URL' -and $focused.Current.ControlType -eq $edit) { $focused }
            }
        }
        if ([AvenTestDesktop]::WindowClass($hwnd) -cne 'AvenPrimaryIslandWindow') { throw 'Expected the actual primary Island.' }
        $menu = Wait-For 'native Aven Menu' { Find-Named -Parent $window -Name 'Aven Menu' -Type $button }
        $address = Wait-For 'native current address button' { Find-Named -Parent $window -Name $addressName -Type $button }
        $menuIdentity = Focus-Seed $menu
        $tabTrace = foreach ($direction in @('{TAB}', '{TAB}', '{TAB}', '+{TAB}', '+{TAB}', '+{TAB}')) {
            $beforeFocus = [Windows.Automation.AutomationElement]::FocusedElement
            $beforeIdentity = Identity $beforeFocus
            Focus-Key $direction
            $observed = Wait-For 'actual next native title control' {
                $focus = [Windows.Automation.AutomationElement]::FocusedElement
                if ($focus -and $focus.Current.ProcessId -eq $process.Id -and $focus.Current.HasKeyboardFocus -and
                    (Identity $focus) -cne $beforeIdentity) { $focus }
            }
            $observed.Current.Name
        }
        $report.title_tab_trace = @($tabTrace)
        if (($tabTrace -join ',') -cne (@('Hide Sidebar','Reload',$addressName,'Reload','Hide Sidebar','Aven Menu') -join ',')) {
            throw 'Native title Tab / Shift+Tab order did not match the enabled controls.'
        }
        $report.checks.Add('The enabled WinUI title controls receive Tab and Shift+Tab in visual order.')
        Focus-Key '{ENTER}'
        Wait-For 'native app menu visible after Enter' { Find-AvenElement 'Close Window' $menuItem } | Out-Null
        $report.menu_open_focus = Current-FocusLabel
        Focus-Key '{ESC}'
        Wait-For 'app menu Escape returns to original menu button' {
            !(Find-AvenElement 'Close Window' $menuItem) -and (Focused-Control $menuIdentity)
        } | Out-Null
        $report.checks.Add('Entering the WinUI app flyout and pressing Escape restores the exact Fold button.')
        $heading = Wait-For 'native Personal Space heading' { Find-Named -Parent $window -Name 'Personal' -Type $button }
        $headingIdentity = Focus-Seed $heading
        Focus-Key '+{F10}'
        Wait-For 'Space heading context menu by Shift+F10' {
            Find-AvenElement ('Edit Space' + [char]0x2026) $menuItem
        } | Out-Null
        $report.space_menu_open_focus = Current-FocusLabel
        Focus-Key '{ENTER}'
        Wait-For 'Space editor name actually focused' {
            $focus = [Windows.Automation.AutomationElement]::FocusedElement
            if ($focus -and $focus.Current.ProcessId -eq $process.Id -and $focus.Current.HasKeyboardFocus -and
                $focus.Current.Name -ceq 'Name' -and $focus.Current.ControlType -eq $edit) { $focus }
        } | Out-Null
        Focus-Key '{ESC}'
        Wait-For 'Space editor Escape returns to original heading' {
            !(Find-AvenElement 'Edit Space') -and (Focused-Control $headingIdentity)
        } | Out-Null
        $report.checks.Add('Shift+F10 and Enter open the native Space editor, and Escape restores its exact heading.')
        $draft = Wait-For 'accessible live Chromium field' { Find-PageElement 'Draft' $edit }
        $draftIdentity = Focus-Seed $draft
        Wait-For 'Chromium owns native focus before typing' { [AvenTestDesktop]::ChromiumHasFocus($hwnd) } | Out-Null
        Focus-Key 'live draft'
        Wait-StorageMarker '/overlay-draft' 'live draft'
        $renderer = @([AvenTestDesktop]::VisibleChromiumChildren($hwnd))
        if ($renderer.Count -eq 0 -or $fixture.RequestCount('/keyboard-focus') -ne 1) { throw 'Expected one mounted live Chromium document.' }
        Focus-Key '^l'
        Wait-FocusAddressInput | Out-Null
        Focus-Key '{ESC}'
        Wait-For 'Ctrl+L Escape returns to exact live Chromium edit' {
            (Focused-Control $draftIdentity) -and [AvenTestDesktop]::ChromiumHasFocus($hwnd)
        } | Out-Null
        Focus-Key '{END} retained'
        Wait-StorageMarker '/overlay-draft' 'live draft retained'
        if ($fixture.RequestCount('/keyboard-focus') -ne 1 -or
            (@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ',') -cne ($renderer -join ',')) {
            throw 'The original Chromium page or document changed.'
        }
        $report.checks.Add('Page-origin Ctrl+L and Escape return to the exact renderer edit. Real typing reaches the retained document with one request.')
        Focus-Seed $address | Out-Null
        Focus-Key '{ENTER}'
        Wait-FocusAddressInput | Out-Null
        Focus-Key '{ESC}'
        Wait-For 'address-origin Escape restores the exact Chromium edit' {
            (Focused-Control $draftIdentity) -and [AvenTestDesktop]::ChromiumHasFocus($hwnd)
        } | Out-Null
        Focus-Key '{END} again'
        Wait-StorageMarker '/overlay-draft' 'live draft retained again'
        if ($fixture.RequestCount('/keyboard-focus') -ne 1 -or
            (@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ',') -cne ($renderer -join ',')) {
            throw 'The address-origin command changed the original Chromium page or document.'
        }
        $report.address_return_focus = Current-FocusLabel
        $report.address_return_chromium = [AvenTestDesktop]::ChromiumHasFocus($hwnd)
        $report.checks.Add('Address-origin Enter and Escape restore the same Chromium field. Real typing reaches the original document.')

        function Read-EdgeFocus {
            $actual = [Windows.Automation.AutomationElement]::FocusedElement
            @{ name = if ($actual -and $actual.Current.ProcessId -eq $process.Id) { $actual.Current.Name } else { '' };
                control = if ($actual -and $actual.Current.ProcessId -eq $process.Id) { $actual.Current.ControlType.ProgrammaticName } else { '' };
                confirmed_keyboard_focus = $actual -and $actual.Current.ProcessId -eq $process.Id -and $actual.Current.HasKeyboardFocus;
                native_focus = @([AvenTestDesktop]::FocusHandles($hwnd));
                chromium = [AvenTestDesktop]::ChromiumHasFocus($hwnd);
                owner_foreground = [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) }
        }
        $last = Wait-For 'accessible second Chromium control' { Find-PageElement 'Last web control' $edit }
        $lastIdentity = Identity $last
        Focus-Key '{TAB}'
        Wait-For 'forward real input moves to the last web input' {
            (Focused-Control $lastIdentity) -and [AvenTestDesktop]::ChromiumHasFocus($hwnd)
        } | Out-Null
        Focus-Key '{TAB}'
        Start-Sleep -Milliseconds 350
        $report.forward_chromium_edge = Read-EdgeFocus
        Focus-Seed $last | Out-Null
        Wait-For 'last DOM input seeded for independent reverse trace' { [AvenTestDesktop]::ChromiumHasFocus($hwnd) } | Out-Null
        Focus-Key '+{TAB}'
        Wait-For 'reverse real input moves to the first web input' {
            (Focused-Control $draftIdentity) -and [AvenTestDesktop]::ChromiumHasFocus($hwnd)
        } | Out-Null
        Focus-Key '+{TAB}'
        Start-Sleep -Milliseconds 350
        $report.reverse_chromium_edge = Read-EdgeFocus
        if ($fixture.RequestCount('/keyboard-focus') -ne 1 -or
            (@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ',') -cne ($renderer -join ',')) {
            throw 'The edge trace replaced the original Chromium document or renderer.'
        }
        $report.checks.Add('Real interior Tab and Shift+Tab moved between the two live web inputs. The outward edge results are recorded.')
        Request-WindowClose
        Wait-ForExit 'the native focus fixture'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($PrimaryPlacementOnly) {
        $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
        $button = [Windows.Automation.ControlType]::Button
        $edit = [Windows.Automation.ControlType]::Edit
        $placementValuePattern = [Windows.Automation.ValuePattern]::Pattern
        function Stored-Frame {
            foreach ($pair in (Read-Workspace).primaryWindowFrame) { foreach ($edge in $pair) { $edge } }
        }
        function Assert-Frame($Actual, $Expected, [string]$Phase) {
            if (($Actual -join ',') -cne ($Expected -join ',')) {
                throw "$Phase frame is [$($Actual -join ',')], expected [$($Expected -join ',')]."
            }
        }
        function Set-FixtureFrame([IntPtr]$Owner, [int[]]$Frame) {
            if (![AvenTestDesktop]::SetWindowPos($Owner, [IntPtr]::Zero,
                    $Frame[0], $Frame[1], $Frame[2], $Frame[3], 0x14)) {
                throw 'Could not position the exact fixture window.'
            }
            Wait-For 'updated native fixture bounds' {
                ([AvenTestDesktop]::WindowFrame($Owner) -join ',') -ceq ($Frame -join ',')
            } | Out-Null
        }
        function Native-Drag([int]$Hit, [int]$DX, [int]$DY) {
            $frame = [AvenTestDesktop]::WindowFrame($hwnd)
            $point = $null
            if ($Hit -eq 2) {
                for ($y = $frame[1] + 20; $y -lt $frame[1] + 70 -and !$point; $y += 5) {
                    for ($x = $frame[0] + 180; $x -lt $frame[0] + $frame[2] - 220; $x += 35) {
                        if ([AvenTestDesktop]::NonClientTarget($hwnd, $x, $y) -eq $Hit) {
                            $point = @($x, $y); break
                        }
                    }
                }
            } else {
                for ($edgeY = 2; $edgeY -le 18 -and !$point; $edgeY += 2) {
                    for ($edgeX = 2; $edgeX -le 18; $edgeX += 2) {
                        $x = $frame[0] + $frame[2] - $edgeX
                        $y = $frame[1] + $frame[3] - $edgeY
                        if ([AvenTestDesktop]::NonClientTarget($hwnd, $x, $y) -eq $Hit) {
                            $point = @($x, $y); break
                        }
                    }
                }
            }
            if (!$point -or ![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -or
                ![AvenTestDesktop]::OwnsPointerTarget($point[0], $point[1], $process.Id)) {
                throw "The exact Aven HWND did not own the native hit target $Hit."
            }
            Move-Pointer $point[0] $point[1]
            if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -or
                ![AvenTestDesktop]::OwnsPointerTarget($point[0], $point[1], $process.Id)) {
                throw 'The exact native drag target lost ownership.'
            }
            [AvenTestDesktop]::PressPointer()
            try {
                Wait-For 'native window owns Win32 move or resize' { [AvenTestDesktop]::MovingWindow($hwnd) } | Out-Null
                for ($step = 1; $step -le 4; $step++) {
                    if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -or
                        ![AvenTestDesktop]::MovingWindow($hwnd)) { throw 'Aven lost the native drag.' }
                    Move-Pointer ($point[0] + $DX * $step / 4) ($point[1] + $DY * $step / 4)
                    Start-Sleep -Milliseconds 60
                }
            } finally { [AvenTestDesktop]::ReleasePointer() }
            Wait-For 'native move or resize closed' { ![AvenTestDesktop]::MovingWindow($hwnd) } | Out-Null
            $moved = [AvenTestDesktop]::WindowFrame($hwnd)
            if (($moved -join ',') -ceq ($frame -join ',')) { throw 'The native window frame stayed unchanged.' }
            Wait-For 'the actual settled normal frame saved before quit' {
                ((Stored-Frame) -join ',') -ceq ($moved -join ',')
            } | Out-Null
            $moved
        }
        function Placement-Close([string]$Phase) {
            Request-WindowClose
            Wait-ForExit $Phase
        }
        function Placement-Launch {
            $script:window = $null
            $script:process = Start-WorkspaceBrowser @()
            $seen = Observe-PrimaryFrame $process
            $script:window = [Windows.Automation.AutomationElement]::FromHandle($seen.hwnd)
            Wait-For 'the restored protected page' { Find-Named $window 'Unsaved fixture, selected' } | Out-Null
            @{ process = $process; window = $window; seen = $seen }
        }
        function Write-FixtureWorkspace($Workspace) {
            [IO.File]::WriteAllText($workspacePath, ($Workspace | ConvertTo-Json -Depth 24),
                [Text.UTF8Encoding]::new($false))
        }
        Assert-Frame -Actual $firstVisible.frame -Expected $seedFrame -Phase 'First visible native'
        if ($firstVisible.dpi -eq 0 -or $firstVisible.work.Count -ne 4) { throw 'Could not read actual monitor geometry.' }
        $report.initial_placement = @{ frame = $firstVisible.frame; dpi = $firstVisible.dpi;
            work = $firstVisible.work; first_visible_ms = $firstVisible.observed_ms }
        Save-Capture 'placement-first-visible'
        $report.checks.Add('The first observed visible primary Island used its saved native frame at the actual monitor DPI.')

        $moved = @(Native-Drag -Hit 2 -DX 52 -DY 35)
        if ($moved[2] -ne $seedFrame[2] -or $moved[3] -ne $seedFrame[3]) {
            throw 'Dragging the title changed the native size.'
        }
        $resized = @(Native-Drag -Hit 17 -DX 132 -DY 108)
        if ($resized[2] - $moved[2] -lt 100 -or $resized[3] - $moved[3] -lt 80) {
            throw 'The bottom-right native resize did not grow by at least 100 by 80 physical pixels.'
        }
        $report.settled_placement = @{ moved = $moved; resized = $resized }
        $report.checks.Add('Native title dragging and bottom-right resizing both saved the actual final frame before quit.')

        if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) { throw 'The original Aven root lost foreground.' }
        [Windows.Forms.SendKeys]::SendWait('^n')
        $child = Wait-For 'a visible child Island' {
            $seen = [AvenTestDesktop]::VisibleWindow($process.Id, 'AvenRegularChildIslandWindow')
            if ($seen -ne [IntPtr]::Zero) { $seen }
        }
        $childFrame = [AvenTestDesktop]::WindowFrame($child)
        Set-FixtureFrame $child @(($childFrame[0] + 37), ($childFrame[1] + 29), $childFrame[2], $childFrame[3])
        if (![AvenTestDesktop]::PostMessage($child, 0x0232, [IntPtr]::Zero, [IntPtr]::Zero) -or
            ![AvenTestDesktop]::PostMessage($child, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'Could not finish the exact child fixture.'
        }
        Wait-For 'the different regular Island closed' {
            [AvenTestDesktop]::VisibleWindow($process.Id, 'AvenRegularChildIslandWindow') -eq [IntPtr]::Zero
        } | Out-Null
        Assert-Frame -Actual @(Stored-Frame) -Expected $resized -Phase 'Primary record after moving and closing the child'
        Wait-For 'the original root is foreground after closing the child' {
            [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)
        } | Out-Null
        $report.checks.Add('Moving and closing a different owned regular Window Island left the primary frame unchanged.')

        $lastNormal = @(($resized[0] + 32), ($resized[1] + 20), ($resized[2] + 42), ($resized[3] + 31))
        Set-FixtureFrame $hwnd $lastNormal
        $draft = Wait-For 'accessible protected page draft' { Find-PageElement 'Draft' $edit }
        $draft.SetFocus()
        Wait-For 'the live Chromium edit owns keyboard focus' { Find-FocusedPageField 'Draft' } | Out-Null
        if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) { throw 'Aven lost foreground before typing.' }
        [Windows.Forms.SendKeys]::SendWait('preserve this draft')
        Wait-For 'the protected page received typing' {
            $draft.GetCurrentPattern($placementValuePattern).Current.Value -ceq 'preserve this draft'
        } | Out-Null
        Request-WindowClose
        Invoke-AvenButton 'Stay'
        Wait-For 'protected live draft after veto' {
            $current = Find-PageElement 'Draft' $edit
            $current -and $current.GetCurrentPattern($placementValuePattern).Current.Value -ceq 'preserve this draft'
        } | Out-Null
        Assert-Frame -Actual @(Stored-Frame) -Expected $resized -Phase 'Last saved frame after quit veto'
        Assert-Frame -Actual ([AvenTestDesktop]::WindowFrame($hwnd)) -Expected $lastNormal -Phase 'Current normal frame after quit veto'
        if ($fixture.RequestCount('/protected') -ne 1) { throw 'The protected document reloaded.' }
        $report.checks.Add('A real Chromium beforeunload veto kept the newer live frame, the previous durable frame, and the original draft.')

        if (![AvenTestDesktop]::PostMessage($hwnd, 0x0112, [IntPtr]0xF030, [IntPtr]::Zero)) { throw 'Could not maximize Aven.' }
        Wait-For 'native maximized Aven' { [AvenTestDesktop]::IsZoomed($hwnd) } | Out-Null
        $maximized = [AvenTestDesktop]::WindowFrame($hwnd)
        if (($maximized -join ',') -ceq ($lastNormal -join ',')) { throw 'Maximized and normal bounds are equal.' }
        Request-WindowClose
        Invoke-AvenButton 'Leave'
        Wait-ForExit 'the approved maximized primary quit'
        Assert-Frame -Actual @(Stored-Frame) -Expected $lastNormal -Phase 'Primary frame saved on approved quit'
        $relaunch = Placement-Launch
        $process = $relaunch.process; $window = $relaunch.window; $hwnd = $relaunch.seen.hwnd
        Assert-Frame -Actual $relaunch.seen.frame -Expected $lastNormal -Phase 'First visible frame at relaunch'
        if ([AvenTestDesktop]::IsZoomed($hwnd)) { throw 'The transient maximized state was restored.' }
        $report.relaunch_geometry = @{ last_normal = $lastNormal; maximized = $maximized; first_visible = $relaunch.seen.frame }
        Placement-Close 'the relaunched normal primary'
        $report.checks.Add('Approved quit saved the last normal frame while maximized, and first observed relaunch matched it exactly.')

        $workspace = Read-Workspace
        $area = $firstVisible.work
        $workspace.primaryWindowFrame = @(@(($area[2] + 140), ($area[3] + 120)), @(300, 150))
        Write-FixtureWorkspace $workspace
        $clamped = Placement-Launch
        $process = $clamped.process; $window = $clamped.window; $hwnd = $clamped.seen.hwnd
        $fit = $clamped.seen.frame
        $area = $clamped.seen.work
        $minWidth = [Math]::Min(($area[2] - $area[0]), [Math]::Round(560 * $clamped.seen.dpi / 96))
        $minHeight = [Math]::Min(($area[3] - $area[1]), [Math]::Round(520 * $clamped.seen.dpi / 96))
        if ($fit[0] -lt $area[0] -or $fit[1] -lt $area[1] -or $fit[0] + $fit[2] -gt $area[2] -or
            $fit[1] + $fit[3] -gt $area[3] -or $fit[2] -lt $minWidth -or $fit[3] -lt $minHeight) {
            throw 'The initial off-screen frame did not fit the actual working area and DPI minimum size.'
        }
        $report.clamped_placement = @{ frame = $fit; dpi = $clamped.seen.dpi; work = $area }
        Placement-Close 'the clamped Workspace fixture'
        $report.checks.Add('An off-screen undersized saved frame was visible within the work area at the actual DPI minimum.')

        $workspace = Read-Workspace
        $workspace | Add-Member -NotePropertyName preferences -NotePropertyValue @{ restoreSession = $false } -Force
        $workspace.primaryWindowFrame = @(@($seedFrame[0], $seedFrame[1]), @($seedFrame[2], $seedFrame[3]))
        Write-FixtureWorkspace $workspace
        $disabled = Placement-Launch
        $process = $disabled.process; $window = $disabled.window; $hwnd = $disabled.seen.hwnd
        if (($disabled.seen.frame -join ',') -ceq ($seedFrame -join ',')) { throw 'Disabled session restore applied the seeded frame.' }
        $report.restore_disabled_frame = $disabled.seen.frame
        Placement-Close 'the session-disabled Workspace fixture'
        $disabledSaved = @(Stored-Frame)
        if ($disabledSaved.Count -and ($disabledSaved -join ',') -cne ($seedFrame -join ',')) {
            throw 'The browser wrote new geometry while session restore was disabled.'
        }
        $report.checks.Add('Disabling session restore ignored saved geometry and prevented new placement writes.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($SpaceEditorAutosaveOnly) {
        $report.space_autosave_owner_class = [AvenTestDesktop]::WindowClass($hwnd)
        if ($report.space_autosave_owner_class -cne 'AvenPrimaryIslandWindow') {
            throw 'Space autosave requires the actual primary Island window.'
        }
        $edit = [Windows.Automation.ControlType]::Edit
        $button = [Windows.Automation.ControlType]::Button
        $valuePattern = [Windows.Automation.ValuePattern]::Pattern
        $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
        function Set-SpaceDraftName($Field, [string]$Name) {
            $pattern = $Field.GetCurrentPattern($valuePattern)
            $pattern.SetValue($Name)
            if ($pattern.Current.Value -cne $Name) {
                throw 'The native Space name field did not receive the requested draft.'
            }
        }
        function Saved-Space([string]$Id = $personalSpace) {
            (Read-Workspace).spaces | Where-Object id -eq $Id
        }
        function Wait-SpaceName([string]$Name) {
            Wait-For "saved Space named $Name" { (Saved-Space).name -ceq $Name } | Out-Null
        }
        function Space-Key([string]$Keys) {
            if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
                throw 'The exact Space editor owner lost foreground before keyboard input.'
            }
            [Windows.Forms.SendKeys]::SendWait($Keys)
        }
        function Wait-EditorClosed {
            Wait-For 'native Space editor dismissal' { !(Find-AvenElement 'Edit Space') } | Out-Null
        }
        $draft = Wait-For 'accessible Chromium draft' { Find-PageElement 'Draft' $edit }
        $draft.SetFocus()
        Space-Key 'retained during Space autosave'
        Wait-StorageMarker '/overlay-draft' 'retained during Space autosave'
        $renderer = @([AvenTestDesktop]::VisibleChromiumChildren($hwnd))[0]
        if (!$renderer) { throw 'The first Chromium renderer was not visible.' }
        if ($TestSpaceBackdrop) {
            $dpi = [AvenTestDesktop]::GetDpiForWindow($hwnd)
            if ($dpi -ne 192) { throw "Expected the 192 DPI Space backdrop seat, got $dpi." }
            $null = [Windows.UI.ViewManagement.AccessibilitySettings,Windows.UI.ViewManagement,ContentType=WindowsRuntime]
            $contrast = (New-Object Windows.UI.ViewManagement.AccessibilitySettings).HighContrast
            $bounds = $window.Current.BoundingRectangle
            $toggleBounds = (Find-Named -Parent $window -Name 'Hide Sidebar' -Type $button).Current.BoundingRectangle
            $pageBounds = [AvenTestDesktop]::WindowFrame($renderer)
            $samples = [ordered]@{}
            $report.space_backdrop = [ordered]@{ dpi=$dpi; high_contrast=$contrast; samples=$samples }
            function Sample-SpaceBackdrop([string]$Name) {
                if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -or
                    $window.Current.BoundingRectangle -ne $bounds -or
                    (Find-Named -Parent $window -Name 'Hide Sidebar' -Type $button).Current.BoundingRectangle -ne $toggleBounds -or
                    ([AvenTestDesktop]::WindowFrame($renderer) -join ',') -cne ($pageBounds -join ',') -or
                    !([AvenTestDesktop]::VisibleChromiumChildren($hwnd) -contains $renderer) -or
                    $fixture.RequestCount('/overlay') -ne 1) {
                    throw 'The exact foreground, page or title layout changed between backdrop samples.'
                }
                Capture-LiveOverlay $Name
                $bitmap = [Drawing.Bitmap]::new((Join-Path $run "$Name.png"))
                try {
                    if ($bitmap.Width -ne [int]$bounds.Width -or $bitmap.Height -ne [int]$bounds.Height) {
                        throw 'The owned backdrop capture was cropped.'
                    }
                    $result = [ordered]@{}
                    $points = [ordered]@{
                        top=@(0.07,0.25); middle=@(0.07,0.48); bottom=@(0.07,0.84); page=@(0.80,0.55)
                    }
                    foreach ($point in $points.GetEnumerator()) {
                        $x = [int]($bitmap.Width * $point.Value[0])
                        $y = [int]($bitmap.Height * $point.Value[1])
                        if (![AvenTestDesktop]::OwnsPointerTarget([int]$bounds.Left + $x, [int]$bounds.Top + $y, $process.Id)) {
                            throw 'Another window covers the owned backdrop sample.'
                        }
                        $pixel = $bitmap.GetPixel($x,$y)
                        $result[$point.Name] = @([int]$pixel.R,[int]$pixel.G,[int]$pixel.B)
                    }
                    # At 192 DPI these points are inside the viewport rectangle
                    # but outside the page curve. Compare the material at the
                    # same height so a gradient can vary down the sidebar.
                    $edge = [int]($pageBounds[0] - $bounds.Left)
                    $top = [int]($pageBounds[1] - $bounds.Top)
                    foreach ($y in @(($top + 2), ($top + $pageBounds[3] - 3))) {
                        foreach ($x in @(($edge + 2), ($edge - 4))) {
                            if (![AvenTestDesktop]::OwnsPointerTarget([int]$bounds.Left + $x, [int]$bounds.Top + $y, $process.Id)) {
                                throw 'Another window covers the owned page corner sample.'
                            }
                        }
                        $corner = $bitmap.GetPixel(($edge + 2), $y)
                        $backdrop = $bitmap.GetPixel(($edge - 4), $y)
                        foreach ($channel in @('R', 'G', 'B')) {
                            if ([Math]::Abs([int]$corner.$channel - [int]$backdrop.$channel) -gt 12) {
                                throw "The page corner covers the Space background in $Name at row $y."
                            }
                        }
                    }
                    $samples[$Name] = $result
                } finally { $bitmap.Dispose() }
            }
            Sample-SpaceBackdrop 'trio-initial'
            Open-SpaceEditor 'Personal' | Out-Null
            Invoke-AvenButton 'Theme'
            Invoke-AvenButton 'Coast'
            Wait-For 'saved two-color Space gradient' {
                $theme = (Saved-Space).theme
                $theme.gradient -and !$theme.gradient.hasThirdColor -and $theme.gradient.hue -eq 0.54 -and $theme.opacity -eq 1
            } | Out-Null
            Space-Key '{ESC}'
            Wait-EditorClosed
            Sample-SpaceBackdrop 'pair-after-trio'
            Open-SpaceEditor 'Personal' | Out-Null
            Invoke-AvenButton 'Theme'
            Invoke-AvenButton 'Default'
            Wait-For 'saved neutral Space backdrop' {
                $saved = Saved-Space
                !$saved.theme.gradient -and !$saved.themeColor -and $saved.theme.opacity -eq 1
            } | Out-Null
            Space-Key '{ESC}'
            Wait-EditorClosed
            Sample-SpaceBackdrop 'neutral-after-pair'
            Open-SpaceEditor 'Personal' | Out-Null
            Invoke-AvenButton 'Theme'
            Invoke-AvenButton 'Aurora'
            Wait-For 'saved Aurora gradient again' {
                $theme = (Saved-Space).theme
                $theme.gradient.hasThirdColor -and $theme.gradient.hue -eq 0.45 -and $theme.opacity -eq 1
            } | Out-Null
            Space-Key '{ESC}'
            Wait-EditorClosed
            Sample-SpaceBackdrop 'trio-restored'
            $trio = $samples['trio-initial']
            $pair = $samples['pair-after-trio']
            $neutral = $samples['neutral-after-pair']
            if ($contrast) {
                foreach ($point in @('top','middle','bottom')) {
                    if (($trio[$point] -join ',') -cne ($neutral[$point] -join ',') -or
                        ($pair[$point] -join ',') -cne ($neutral[$point] -join ',')) {
                        throw 'A Space color changed the opaque contrast palette.'
                    }
                }
            } else {
                # The bottom fade drops Aurora's blue channel along the washed sidebar.
                # The old flattened brush is effectively constant down this strip.
                if ($trio.top[2] -lt 231 -or
                    $trio.middle[2] -ge $trio.top[2] - 5 -or
                    $trio.bottom[2] -ge $trio.middle[2] - 9 -or
                    $trio.bottom[2] -lt 195 -or $trio.bottom[2] -gt 234 -or
                    [Math]::Abs($pair.top[2] - $pair.bottom[2]) -gt 12 -or
                    ($neutral.bottom -join ',') -cne '255,255,255') {
                    throw 'The independently fading Aurora color or its removal did not match the owned sidebar samples.'
                }
            }
            foreach ($point in @('top','middle','bottom','page')) {
                if (($trio[$point] -join ',') -cne ($samples['trio-restored'][$point] -join ',')) {
                    throw 'Returning to the original gradient did not restore the same native paint.'
                }
            }
            foreach ($frame in $samples.Values) {
                if (($frame.page -join ',') -cne ($trio.page -join ',')) {
                    throw 'Changing the Space backdrop altered the live Chromium page paint.'
                }
            }
            $draft = Find-PageElement 'Draft' $edit
            if (!$draft -or $draft.GetCurrentPattern($valuePattern).Current.Value -cne 'retained during Space autosave') {
                throw 'Backdrop changes lost the live Chromium draft.'
            }
            $x = [int]($bounds.Left + $bounds.Width * 0.75)
            $y = [int]($bounds.Top + $bounds.Height * 0.63)
            if (![AvenTestDesktop]::ChromiumOwnsPointerTarget($hwnd, $x, $y)) {
                throw 'The persistent backdrop intercepted the live page target.'
            }
            $count = $fixture.RequestCount('/overlay-page-pointer')
            Move-Pointer $x $y
            [AvenTestDesktop]::Click()
            Wait-For 'trusted page pointer after backdrop changes' { $fixture.RequestCount('/overlay-page-pointer') -eq $count + 1 } | Out-Null
            $report.checks.Add($(if ($contrast) { 'The contrast palette stayed constant in trio, pair and neutral modes.' }
                else { 'Aurora uses a separate bottom fade, absent from pair and neutral modes, with stable native paint after restoration.' }))
            $report.checks.Add('The native title control, window and Chromium bounds, page samples, one request, live draft and trusted pointer stayed intact.')
            Request-WindowClose
            Wait-ForExit 'Space backdrop browser'
            $report.status = 'passed'
            $exitCode = 0
            return
        }
        $field = Open-SpaceEditor 'Personal'
        if (Find-AvenElement 'Save' $button) { throw 'The editor remained in legacy explicit-Save mode.' }
        $before = [IO.File]::ReadAllText($workspacePath)
        Start-Sleep -Milliseconds 240
        Space-Key '{ESC}'
        Wait-EditorClosed
        if ([IO.File]::ReadAllText($workspacePath) -cne $before) {
            throw 'Opening and dismissing an unchanged Space editor wrote the workspace.'
        }
        $report.checks.Add('The autosave editor selected the name on open and an untouched Escape made no workspace write.')

        $field = Open-SpaceEditor 'Personal'
        $burst = [Diagnostics.Stopwatch]::StartNew()
        Set-SpaceDraftName $field 'Intermediate'
        Set-SpaceDraftName $field 'Design Space'
        $burst.Stop()
        $report.space_edit_burst_ms = [Math]::Round($burst.Elapsed.TotalMilliseconds, 3)
        Wait-SpaceName 'Design Space'
        if (!(Find-AvenElement 'Edit Space') -or !(Find-Named -Parent $window -Name 'Design Space' -Type $button)) {
            throw 'The debounced save did not update the active Space while its editor stayed open.'
        }
        Invoke-AvenButton 'Theme'
        Invoke-AvenButton 'Light'
        Invoke-AvenButton 'Blue'
        Wait-For 'saved Light and Blue while the editor remains open' {
            $saved = Saved-Space
            $saved.theme.appearance -eq 'light' -and $saved.themeColor -eq '#6276B8' -and
                (Find-AvenElement 'Edit Space')
        } | Out-Null
        Capture-LiveOverlay 'space-autosave-light'
        Invoke-AvenButton 'Identity'
        $field = Find-AvenElement 'Name' $edit
        Set-SpaceDraftName $field 'Escape Space'
        Space-Key '{ESC}'
        Wait-EditorClosed
        Wait-SpaceName 'Escape Space'
        $report.checks.Add('A burst of name changes, Light and a solid tint saved while editing. Escape kept the final valid name and live page.')

        $bounds = $window.Current.BoundingRectangle
        $x = [int]($bounds.Left + $bounds.Width * 0.75)
        $y = [int]($bounds.Top + $bounds.Height * 0.63)
        function Space-Click([bool]$Covered) {
            $chromium = [AvenTestDesktop]::ChromiumOwnsPointerTarget($hwnd, $x, $y)
            if ($chromium -eq $Covered -or ![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id) -or
                ![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id) -or
                ($Covered -and [AvenTestDesktop]::PointerWindowClass($x, $y) -cne 'AvenCommandScrim')) {
                throw 'The physical control point did not belong to the exact renderer or editor scrim.'
            }
            Move-Pointer $x $y
            if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id) -or
                ![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
                throw 'The Space editor pointer lost its exact owner.'
            }
            [AvenTestDesktop]::Click()
        }
        $count = $fixture.RequestCount('/overlay-page-pointer')
        Space-Click $false
        Wait-For 'trusted page pointer before editor' { $fixture.RequestCount('/overlay-page-pointer') -eq $count + 1 } | Out-Null
        Capture-LiveOverlay 'space-barrier-before'
        $field = Open-SpaceEditor 'Escape Space'
        $alpha = [AvenTestDesktop]::PointerTargetAlpha($x, $y)
        if ($alpha -ne 1) { throw "The Space input barrier reports alpha $alpha instead of 1." }
        Capture-LiveOverlay 'space-barrier-covered'
        Set-SpaceDraftName $field 'Outside Space'
        Space-Click $true
        Wait-EditorClosed
        Wait-SpaceName 'Outside Space'
        if ($fixture.RequestCount('/overlay-page-pointer') -ne $count + 1) {
            throw 'The Space editor dismissal reached Chromium.'
        }
        Space-Click $false
        Wait-For 'trusted page pointer after editor' { $fixture.RequestCount('/overlay-page-pointer') -eq $count + 2 } | Out-Null
        $report.space_autosave_pointer = @{ x = $x; y = $y; before = $count + 1; after = $count + 2 }
        Capture-LiveOverlay 'space-barrier-after'
        function Measure-SpacePagePatch($Reference, $Sample, [int]$X, [int]$Y) {
            $peak = 0
            for ($dy = -8; $dy -le 8; $dy++) {
                for ($dx = -8; $dx -le 8; $dx++) {
                    $before = $Reference.GetPixel($X + $dx, $Y + $dy)
                    $after = $Sample.GetPixel($X + $dx, $Y + $dy)
                    foreach ($channel in @('R', 'G', 'B')) {
                        $peak = [Math]::Max($peak, [Math]::Abs([int]$before.$channel - [int]$after.$channel))
                    }
                }
            }
            $peak
        }
        $beforeFrame = [Drawing.Bitmap]::new((Join-Path $run 'space-barrier-before.png'))
        $coveredFrame = [Drawing.Bitmap]::new((Join-Path $run 'space-barrier-covered.png'))
        $afterFrame = [Drawing.Bitmap]::new((Join-Path $run 'space-barrier-after.png'))
        try {
            if ($beforeFrame.Size -ne $coveredFrame.Size -or $beforeFrame.Size -ne $afterFrame.Size -or
                $beforeFrame.Width -ne [int]$bounds.Width -or $beforeFrame.Height -ne [int]$bounds.Height) {
                throw 'Space editor capture bounds changed between samples.'
            }
            $patches = @(
                @{ x = $x - [int]$bounds.Left; y = $y - [int]$bounds.Top; name = 'page click point' },
                @{ x = $beforeFrame.Width - 80; y = $beforeFrame.Height - 80; name = 'Chromium paint marker' }
            )
            $paint = foreach ($patch in $patches) {
                @{ name = $patch.name;
                    covered_max = Measure-SpacePagePatch -Reference $beforeFrame -Sample $coveredFrame -X $patch.x -Y $patch.y;
                    final_max = Measure-SpacePagePatch -Reference $beforeFrame -Sample $afterFrame -X $patch.x -Y $patch.y }
            }
            $report.space_barrier_paint = @{ alpha = $alpha; patches = $paint }
            if ($paint | Where-Object { $_.covered_max -gt 1 -or $_.final_max -ne 0 }) {
                throw 'The Space input barrier changed Chromium page paint.'
            }
        } finally {
            $beforeFrame.Dispose(); $coveredFrame.Dispose(); $afterFrame.Dispose()
        }
        $report.checks.Add('Both Chromium sample areas stayed within one RGB level under the outside-click barrier and matched exactly after dismissal.')
        $report.checks.Add('The same physical point reached Chromium before and after editing. Its covered click flushed the draft and did not reach the page.')

        $field = Open-SpaceEditor 'Outside Space'
        Set-SpaceDraftName $field ([string][char]0x00A0)
        # The picker uses ToggleButton.Click. A UIA toggle alone need not
        # dispatch the same selection handler as a physical click.
        Click-Element (Wait-For 'visible Star preset' {
            Find-AvenElement 'Star' ([Windows.Automation.ControlType]::Button)
        })
        Wait-For 'same saved name after Unicode blank with a new icon' {
            $saved = Saved-Space
            $saved.name -ceq 'Outside Space' -and $saved.symbol -eq 'star.fill'
        } | Out-Null
        Set-SpaceDraftName $field 'Valid Name Beside Invalid Tint'
        Invoke-AvenButton 'Theme'
        $color = Find-AvenElement 'Custom Solid Color' $edit
        $color.GetCurrentPattern($valuePattern).SetValue('invalid')
        Wait-For 'invalid tint warning' {
            Find-AvenElement 'Enter a color in #RRGGBB format. The last valid color is kept.'
        } | Out-Null
        Space-Key '{ESC}'
        Wait-EditorClosed
        Wait-SpaceName 'Valid Name Beside Invalid Tint'
        if ((Saved-Space).themeColor -ne '#6276B8' -or (Saved-Space).theme.gradient) {
            throw 'An invalid color replaced the previous valid blue after dismissal.'
        }
        Open-SpaceEditor 'Valid Name Beside Invalid Tint' | Out-Null
        Invoke-AvenButton 'Theme'
        Invoke-AvenButton 'Aurora'
        Wait-For 'valid Aurora persisted again' {
            $saved = Saved-Space
            $saved.theme.gradient.hasThirdColor -and $saved.theme.gradient.hue -eq 0.45
        } | Out-Null
        Space-Key '{ESC}'
        Wait-EditorClosed
        $report.checks.Add('Swift retained the name for a non-breaking-space draft. Escape kept the later valid name and the previous blue despite invalid hex. A valid Aurora choice then saved.')

        $field = Open-SpaceEditor 'Valid Name Beside Invalid Tint'
        $backup = Join-Path $fixtureProfileRoot 'space-autosave-fixture-backup.json'
        $before = [IO.File]::ReadAllText($workspacePath)
        [IO.File]::Move($workspacePath, $backup)
        try {
            [IO.Directory]::CreateDirectory($workspacePath) | Out-Null
            Set-SpaceDraftName $field 'Recovered Space'
            Wait-For 'rejected autosave kept its editable draft' {
                (Find-AvenElement 'The Space could not be saved.') -and
                    (Find-AvenElement 'Retry Save' $button) -and
                    $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'Recovered Space'
            } | Out-Null
            if ([IO.File]::ReadAllText($backup) -cne $before) { throw 'Rejected save changed durable bytes.' }
            Capture-LiveOverlay 'space-autosave-rejected-save'
        } finally {
            if ([IO.Directory]::Exists($workspacePath)) { [IO.Directory]::Delete($workspacePath) }
            [IO.File]::Move($backup, $workspacePath)
        }
        Invoke-AvenButton 'Retry Save'
        Wait-EditorClosed
        Wait-SpaceName 'Recovered Space'
        $report.checks.Add('A filesystem-rejected save kept the previous bytes and the recoverable draft. The native Retry Save committed that draft.')

        $workButton = Wait-For 'Work Space button' { Find-Named -Parent $window -Name 'Space Work' -Type $button }
        $field = Open-SpaceEditor 'Recovered Space'
        Set-SpaceDraftName $field 'Before Switch'
        $workButton.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        Wait-For 'selected Work with the Personal edit recorded' {
            $state = Read-Workspace
            $state.selectedSpaceID -eq $workSpace -and
                ($state.spaces | Where-Object id -eq $personalSpace).name -ceq 'Before Switch'
        } | Out-Null
        Wait-EditorClosed
        $savedWork = Saved-Space $workSpace
        $savedPersonal = Saved-Space
        if ($savedWork.name -cne 'Work' -or $savedWork.profileID -ne $work -or
            $savedPersonal.profileID -ne $personal -or $savedPersonal.selectedTabID -ne $liveTab) {
            throw 'Switching Spaces wrote the wrong identity, profile, or selected tab.'
        }
        Invoke-Button 'Space Before Switch'
        Wait-For 'the original renderer and draft after Space switch' {
            $field = Find-PageElement 'Draft' $edit
            $field -and ([AvenTestDesktop]::VisibleChromiumChildren($hwnd) -contains $renderer) -and
                $field.GetCurrentPattern($valuePattern).Current.Value -ceq 'retained during Space autosave'
        } | Out-Null
        if ($fixture.RequestCount('/overlay') -ne 1) { throw 'Editing or switching Spaces reloaded the original page.' }
        $report.checks.Add('The pre-switch flush targeted the old Space ID. Both profiles, the original Chromium renderer and its draft stayed intact.')

        Wait-For 'primary foreground before opening a second Aven window' {
            [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)
        } | Out-Null
        Space-Key '^n'
        $otherTitle = 'Aven ' + [char]0x2014 + ' New Window'
        $ownerCondition = [Windows.Automation.PropertyCondition]::new(
            [Windows.Automation.AutomationElement]::ProcessIdProperty, $process.Id)
        function Space-TestChild {
            $desktop.FindAll($children, $ownerCondition) |
                Where-Object { $_.Current.Name -ceq $otherTitle } | Select-Object -First 1
        }
        $other = Wait-For 'a separate owned Aven window' { Space-TestChild }
        $otherHwnd = [IntPtr]$other.Current.NativeWindowHandle
        Wait-For 'the other Aven window is foreground' {
            [AvenTestDesktop]::OwnsExactForeground($otherHwnd, $process.Id)
        } | Out-Null
        if (![AvenTestDesktop]::SetForegroundWindow($hwnd)) { throw 'Could not return to the owned main window.' }
        Wait-For 'the Aven primary is foreground' { [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) } | Out-Null
        $field = Open-SpaceEditor 'Before Switch'
        Set-SpaceDraftName $field 'Before Deactivate'
        if (![AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id) -or
            ![AvenTestDesktop]::SetForegroundWindow($otherHwnd)) {
            throw 'Cannot reproduce deactivation between the two exact Aven windows.'
        }
        Wait-SpaceName 'Before Deactivate'
        Wait-EditorClosed
        if (![AvenTestDesktop]::OwnsExactForeground($otherHwnd, $process.Id)) {
            throw 'Saving the deactivated editor stole foreground.'
        }
        if (![AvenTestDesktop]::PostMessage($otherHwnd, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'Could not close the exact window used for deactivation.'
        }
        Wait-For 'the other Aven window closed' { !(Space-TestChild) } | Out-Null
        Wait-For 'the original foreground returned' { [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) } | Out-Null
        $report.checks.Add('Deactivating the editor saved and dismissed it while the other Aven window kept foreground.')

        $field = Open-SpaceEditor 'Before Deactivate'
        Set-SpaceDraftName $field 'Before Quit'
        Request-WindowClose
        Wait-ForExit 'the Space autosave native quit'
        Wait-SpaceName 'Before Quit'
        $process = Start-WorkspaceBrowser @()
        $window = Wait-BrowserWindow $process 'relaunched autosaved Space'
        $hwnd = [IntPtr]$window.Current.NativeWindowHandle
        Wait-For 'relaunched native foreground' {
            if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -and
                [AvenTestDesktop]::OwnsForegroundRoot($hwnd, $process.Id)) {
                [AvenTestDesktop]::SetForegroundWindow($hwnd) | Out-Null
            }
            [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)
        } | Out-Null
        Wait-For 'one restored Chromium request' { $fixture.RequestCount('/overlay') -eq 2 } | Out-Null
        Open-TabMenu 'Hide Sidebar'
        Invoke-MenuItem 'Move Sidebar Right'
        $heading = Wait-For 'right-docked edited Space' {
            $heading = Find-Named -Parent $window -Name 'Before Quit' -Type $button
            if ($heading -and $heading.Current.BoundingRectangle.Left -gt
                $window.Current.BoundingRectangle.Left + $window.Current.BoundingRectangle.Width / 2) { $heading }
        }
        Open-SpaceEditor 'Before Quit' | Out-Null
        $panel = (Find-AvenElement 'Edit Space' ([Windows.Automation.ControlType]::Group)).Current.BoundingRectangle
        if ($panel.Right -gt $heading.Current.BoundingRectangle.Left) { throw 'The autosave editor was not beside the right dock.' }
        Invoke-AvenButton 'Theme'
        Wait-For 'the restored Aurora preset' {
            $preset = Find-AvenElement 'Aurora' $button
            $preset -and $preset.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Capture-LiveOverlay 'space-autosave-restored-right' -Leading
        Space-Key '{ESC}'
        Wait-EditorClosed
        Request-WindowClose
        Wait-ForExit 'the relaunched Space autosave run'
        $report.checks.Add('Native quit flushed the pending name. Relaunch restored identity and Aurora beside the right dock over visible Chromium.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($SpaceEditorOnly) {
        $draft = Wait-For 'accessible Chromium draft' {
            Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        }
        $draft.SetFocus()
        Press 'draft before switching'
        Wait-StorageMarker '/overlay-draft' 'draft before switching'
        $workspacePath = Join-Path $fixtureProfileRoot 'Workspace.json'
        $before = [IO.File]::ReadAllText($workspacePath)
        $field = Open-SpaceEditor 'Personal'
        $value = $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
        if ($value.Current.Value -cne 'Personal') { throw 'The editor did not load the saved name.' }
        $leftDockPanel = (Find-AvenElement 'Edit Space' ([Windows.Automation.ControlType]::Group)).Current.BoundingRectangle
        $leftDockHeading = (Find-Named -Parent $window -Name 'Personal' -Type ([Windows.Automation.ControlType]::Button)).Current.BoundingRectangle
        if ($leftDockPanel.Left -lt $leftDockHeading.Right) {
            throw 'The editor was not beside the left sidebar.'
        }
        Save-Capture 'space-editor-identity'
        $value.SetValue('Unsaved name')
        Invoke-AvenButton 'Theme'
        Invoke-AvenButton 'Light'
        Invoke-AvenButton 'Blue'
        Wait-For 'selected Light appearance' {
            $choice = Find-AvenElement 'Light' ([Windows.Automation.ControlType]::Button)
            $choice -and $choice.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        if (!@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)).Count) {
            throw 'The Chromium page was hidden under the editor.'
        }
        Capture-LiveOverlay 'space-editor-light-preview'
        Press '{ESC}'
        Wait-For 'Space editor dismissed by Escape' { !(Find-AvenElement 'Edit Space') } | Out-Null
        if ([IO.File]::ReadAllText($workspacePath) -cne $before) {
            throw 'Escape wrote a draft to the Workspace.'
        }
        $report.checks.Add('Identity initially focused the saved name. Theme preview left the live page visible and Escape discarded edits.')

        Open-SpaceEditor 'Personal' | Out-Null
        Invoke-AvenButton 'Theme'
        Invoke-AvenButton 'Dark'
        $presses = $fixture.RequestCount('/overlay-page-pointer')
        $bounds = $window.Current.BoundingRectangle
        $x = [int]($bounds.Right - 75)
        $y = [int]($bounds.Bottom - 85)
        if (![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
            throw 'The outside click target is covered by another window.'
        }
        Move-Pointer $x $y
        [AvenTestDesktop]::Click()
        Wait-For 'Space editor dismissed by outside click' { !(Find-AvenElement 'Edit Space') } | Out-Null
        if ($fixture.RequestCount('/overlay-page-pointer') -ne $presses -or
            [IO.File]::ReadAllText($workspacePath) -cne $before) {
            throw 'The outside click reached the page or saved a draft.'
        }
        $report.checks.Add('An outside click canceled the draft without reaching Chromium.')

        $field = Open-SpaceEditor 'Personal'
        $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('Design Space')
        # The picker uses ToggleButton.Click. A UIA toggle alone need not
        # dispatch the same selection handler as a physical click.
        Click-Element (Wait-For 'visible Star preset' {
            Find-AvenElement 'Star' ([Windows.Automation.ControlType]::Button)
        })
        Invoke-AvenButton 'Theme'
        Invoke-AvenButton 'Dark'
        $color = Wait-For 'custom color field' {
            Find-AvenElement 'Custom Solid Color' ([Windows.Automation.ControlType]::Edit)
        }
        Click-Element $color
        Press '^ainvalid'
        Wait-For 'invalid tint text entered' {
            $color.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq 'invalid'
        } | Out-Null
        Wait-For 'native invalid tint message' { Find-AvenElement 'Enter a color in #RRGGBB format.' } | Out-Null
        Invoke-AvenButton 'Save'
        Wait-For 'invalid tint keeps the editor open' {
            Find-AvenElement 'Enter a color in #RRGGBB format.'
        } | Out-Null
        if ([IO.File]::ReadAllText($workspacePath) -cne $before) {
            throw 'An invalid tint modified the saved Workspace.'
        }
        Save-Capture 'space-editor-invalid-tint'
        Invoke-AvenButton 'Aurora'
        Wait-For 'selected Aurora' {
            $preset = Find-AvenElement 'Aurora' ([Windows.Automation.ControlType]::Button)
            $preset -and $preset.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Save-Capture 'space-editor-dark-gradient-preview'
        Invoke-AvenButton 'Save'
        Wait-For 'saved Space identity and gradient' {
            $space = (Read-Workspace).spaces | Where-Object name -eq 'Design Space'
            $space.symbol -eq 'star.fill' -and $space.theme.appearance -eq 'dark' -and
                $space.theme.gradient.hasThirdColor -and $space.theme.gradient.hue -eq 0.45
        } | Out-Null
        Wait-For 'draft after editor save' {
            $edit = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            $edit -and $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq 'draft before switching'
        } | Out-Null
        if ($fixture.RequestCount('/overlay') -ne 1) { throw 'The live page was reloaded during editing.' }
        Save-Capture 'space-editor-saved-dark'
        $report.checks.Add('Invalid tint kept the editor open. Save persisted the name, Star icon, Dark appearance, and Aurora gradient in Swift while retaining the original live page.')

        Press '%{F4}'
        Wait-ForExit 'the Space editor run'
        $process = Start-WorkspaceBrowser @()
        $window = Wait-BrowserWindow $process 'relaunched styled Aven window'
        $hwnd = Focus-AvenWindow $window
        Wait-For 'restored fixture after relaunch' { $fixture.RequestCount('/overlay') -eq 2 } | Out-Null
        Open-TabMenu 'Hide Sidebar'
        Invoke-MenuItem 'Move Sidebar Right'
        Wait-For 'right dock moved' {
            $heading = Find-Named -Parent $window -Name 'Design Space' -Type ([Windows.Automation.ControlType]::Button)
            $heading -and $heading.Current.BoundingRectangle.Left -gt ($window.Current.BoundingRectangle.X + $window.Current.BoundingRectangle.Width / 2)
        } | Out-Null
        $field = Open-SpaceEditor 'Design Space'
        $rightDockPanel = (Find-AvenElement 'Edit Space' ([Windows.Automation.ControlType]::Group)).Current.BoundingRectangle
        $rightDockHeading = (Find-Named -Parent $window -Name 'Design Space' -Type ([Windows.Automation.ControlType]::Button)).Current.BoundingRectangle
        if ($rightDockPanel.Right -gt $rightDockHeading.Left) {
            throw 'The editor was not beside the right sidebar.'
        }
        if ($field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -cne 'Design Space') {
            throw 'The renamed Space did not restore.'
        }
        Invoke-AvenButton 'Theme'
        Wait-For 'restored Dark and Aurora selections' {
            $dark = Find-AvenElement 'Dark' ([Windows.Automation.ControlType]::Button)
            $aurora = Find-AvenElement 'Aurora' ([Windows.Automation.ControlType]::Button)
            $dark -and $aurora -and $dark.Current.ItemStatus -eq 'Selected' -and $aurora.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Wait-For 'Chromium pixels under the right-dock editor' {
            try {
                Capture-LiveOverlay 'space-editor-reopened' -Leading
                $true
            } catch {
                $false
            }
        } | Out-Null
        Invoke-AvenButton 'Cancel'
        Wait-For 'editor canceled after relaunch' { !(Find-AvenElement 'Edit Space') } | Out-Null
        Press '%{F4}'
        Wait-ForExit 'the relaunched Space editor run'
        $report.checks.Add('The saved identity and theme reopened as selected after a clean process relaunch, with the panel beside the right sidebar.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }
    if ($DownloadsOnly) {
        Wait-For 'loopback Downloads fixture' { $fixture.RequestCount('/downloads') -gt 0 } | Out-Null
        $draft = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        $report.chromium_ax_draft = [bool]$draft
        if ($draft) {
            $draft.SetFocus()
        } else {
            Press '^l'
            Wait-CommandInput | Out-Null
            Press '{ESC}'
            Wait-For 'command closed before draft input' {
                !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
            } | Out-Null
            Press '{TAB}'
        }
        Press 'draft before switching'
        Wait-StorageMarker '/download-draft' 'draft before switching'
        $report.checks.Add('Launched an isolated profile and verified typed text reached the live Chromium fixture.')

        Open-DownloadLink 'Download fixture' '/download-finished'
        $name = 'fixture-caf' + [char]0x00e9 + '.txt'
        $file = Wait-For 'completed Unicode attachment in a unique application directory' {
            Get-ChildItem -LiteralPath (Join-Path $fixtureProfileRoot 'Downloads') -Filter $name -File -Recurse -ErrorAction SilentlyContinue
        }
        if ([IO.File]::ReadAllText($file.FullName) -cne "Aven downloads fixture`n") {
            throw 'The downloaded attachment differs from the HTTP payload.'
        }
        $report.checks.Add('Chromium saved a Unicode attachment with the exact fixture bytes in its unique app-owned destination.')

        Click-Element (Wait-For 'Downloads footer control' {
            Find-AvenElement 'Downloads' ([Windows.Automation.ControlType]::Button)
        })
        Wait-For 'native Downloads panel filename' { Find-AvenElement $name } | Out-Null
        Wait-For 'completed transfer state' { Find-AvenElement 'Completed' } | Out-Null
        if ($TestAbsentDownloadRepository -and (Find-AvenElement 'Open Downloads Library')) {
            throw 'A build without the optional addon offered the Downloads Library.'
        }
        Save-Capture 'downloads-complete'
        Press '{ESC}'
        Wait-For 'Downloads panel closed by Escape' { !(Find-AvenElement $name) } | Out-Null
        $report.checks.Add('The native footer opened the completed row and Escape closed the panel.')

        Open-DownloadLink 'Download slow fixture' '/download-slow'
        Click-Element (Wait-For 'active Downloads footer count' {
            Find-AvenElement 'Downloads, 1 in progress' ([Windows.Automation.ControlType]::Button)
        })
        Invoke-DownloadAction 'Pause slow-fixture.bin'
        Wait-For 'Chromium paused state' { Find-AvenElement 'Paused' } | Out-Null
        Save-Capture 'downloads-paused'
        Invoke-DownloadAction 'Resume slow-fixture.bin'
        Wait-For 'Chromium resumed state' {
            Find-AvenElement 'Pause slow-fixture.bin' ([Windows.Automation.ControlType]::Button)
        } | Out-Null
        Invoke-DownloadAction 'Cancel slow-fixture.bin'
        Wait-For 'Chromium cancelled state' { Find-AvenElement 'Cancelled' } | Out-Null
        Wait-For 'Downloads footer progress cleared' {
            Find-AvenElement 'Downloads' ([Windows.Automation.ControlType]::Button)
        } | Out-Null
        if (Get-ChildItem -LiteralPath (Join-Path $fixtureProfileRoot 'Downloads') -Filter 'slow-fixture.bin' -File -Recurse) {
            throw 'Cancelled transfer was incorrectly committed as a completed file.'
        }
        Save-Capture 'downloads-cancelled'
        $report.checks.Add('The WinUI actions paused, resumed and cancelled a real Chromium transfer, and Chromium never committed the cancelled destination.')

        Press '{ESC}'
        if ($DownloadCaptureProbe) {
            $database = Join-Path $fixtureProfileRoot 'DownloadIndex\AvenDownloads.sqlite'
            function Capture-Rows([string]$ProfileID) {
                $rows = & $DownloadCaptureProbe list $database $ProfileID
                if ($LASTEXITCODE) { throw "Repository visitor returned $LASTEXITCODE." }
                $rows
            }
            function Check-CompletedFile([string]$ProfileID, [string]$Path, [string]$Expected) {
                $observed = (& $DownloadCaptureProbe check $database $ProfileID $Path) -join ''
                if ($LASTEXITCODE -or $observed -cne $Expected) {
                    throw "Completed file check returned $observed instead of $Expected."
                }
            }
            $downloadSearchName = 'Search Downloads'
            $downloadLibraryEntry = 'Open Downloads Library'
            function Open-DownloadsLibrary {
                if (!(Find-AvenElement 'Close Downloads')) {
                    Click-Element (Wait-For 'native Downloads footer control for Library' {
                        $button = Find-AvenElement 'Downloads' ([Windows.Automation.ControlType]::Button)
                        if (!$button -and $TestDownloadLibraryReveal) {
                            $button = Find-AvenElement 'Downloads, 1 in progress' ([Windows.Automation.ControlType]::Button)
                        }
                        $button
                    })
                }
                Wait-For $downloadLibraryEntry { Find-AvenElement $downloadLibraryEntry } | Out-Null
                for ($step = 0; $step -lt 8; ++$step) {
                    $focused = [Windows.Automation.AutomationElement]::FocusedElement
                    if ($focused -and $focused.Current.ProcessId -eq $process.Id -and
                        $focused.Current.Name -ceq $downloadLibraryEntry) { break }
                    Press '{TAB}'
                }
                if ($step -eq 8) { throw 'Tab did not reach the native Downloads Library entry.' }
                Press '{ENTER}'
                Wait-For 'focused Downloads Library search' {
                    $fieldControl = Find-AvenElement $downloadSearchName ([Windows.Automation.ControlType]::Edit)
                    if ($fieldControl -and $fieldControl.Current.HasKeyboardFocus) { $fieldControl }
                }
            }
            function Assert-DownloadsLibraryHidesPage {
                if (@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)).Count -or
                    (Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit))) {
                    throw 'The original Chromium page remained visible or exposed to accessibility.'
                }
            }
            function Wait-LibrarySection([string]$Name) {
                $other = if ($Name -eq 'Downloads') { 'Archived Tabs' } else { 'Downloads' }
                Wait-For "$Name rail selection and exact search focus" {
                    $edit = [Windows.Automation.ControlType]::Edit
                    $button = [Windows.Automation.ControlType]::Button
                    $selected = Find-AvenElement $Name $button
                    $unselected = Find-AvenElement $other $button
                    $search = Find-AvenElement "Search $Name" $edit
                    if ($selected -and $unselected -and $search -and $search.Current.HasKeyboardFocus -and
                        $selected.Current.ItemStatus -ceq 'Selected' -and $unselected.Current.ItemStatus -cne 'Selected' -and
                        !(Find-AvenElement "Search $other" $edit)) { $search }
                }
            }
            function Switch-LibrarySection([string]$Name, [IntPtr]$Renderer, [bool]$Pointer = $false) {
                $control = Wait-For "$Name rail button" {
                    Find-AvenElement $Name ([Windows.Automation.ControlType]::Button)
                }
                if ($control.Current.ItemStatus -ceq 'Selected' -or ![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
                    throw 'A real rail switch requires an inactive button in the exact foreground Library.'
                }
                if ($Pointer) {
                    Click-Element $control
                } else {
                    $from = if ($Name -eq 'Downloads') { 'Archived Tabs' } else { 'Downloads' }
                    $source = Find-AvenElement "Search $from" ([Windows.Automation.ControlType]::Edit)
                    if (!$source) { throw 'The source section left before the keyboard rail action.' }
                    $source.SetFocus()
                    for ($step = 0; $step -lt 6 -and !$control.Current.HasKeyboardFocus; ++$step) {
                        Press '+{TAB}'
                    }
                    if (!$control.Current.HasKeyboardFocus) { throw "Tab navigation did not reach the $Name rail button." }
                    Press '{ENTER}'
                }
                $search = Wait-LibrarySection $Name
                Assert-DownloadsLibraryHidesPage
                if (![AvenTestDesktop]::MountedChromiumRoot($hwnd, $Renderer, $true)) {
                    throw 'The original Chromium window was no longer mounted, hidden and disabled.'
                }
                $search
            }
            function Move-DownloadsLibraryPointer($Control) {
                $bounds = $Control.Current.BoundingRectangle
                $x = [int]($bounds.X + $bounds.Width / 2)
                $y = [int]($bounds.Y + $bounds.Height / 2)
                if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id) -or
                    ![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
                    throw 'The disposable Library does not own the exact pointer target.'
                }
                if (![AvenTestDesktop]::SendPointerMove($x, $y)) { throw 'The native Library pointer move failed.' }
                Wait-For 'the owned Library pointer position' {
                    ([AvenTestDesktop]::CursorLocation() -join ',') -ceq "$x,$y"
                } | Out-Null
            }
            function Assert-DownloadsLibraryReturn([string]$Renderer, [string]$Expected, [string]$Path, [int]$Requests) {
                Wait-For 'same Chromium renderer and draft after leaving Downloads Library' {
                    $draft = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
                    !(Find-AvenElement $downloadSearchName) -and $draft -and
                        [AvenTestDesktop]::ChromiumHasFocus($hwnd) -and
                        (@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ',') -ceq $Renderer -and
                        $draft.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq $Expected
                } | Out-Null
                if ($fixture.RequestCount($Path) -ne $Requests) { throw 'Leaving the Library loaded another page.' }
            }
            $personalPath = $file.FullName
            $personalGuid = $file.Directory.Name.Trim('{}').ToUpperInvariant()
            $personalLine = "$personal $personalGuid 127.0.0.1 $($file.Length) 1"
            Wait-For 'exact Personal completion in the private local repository' {
                (Test-Path -LiteralPath $database) -and (@(Capture-Rows $personal) -join '') -ceq $personalLine
            } | Out-Null
            if (@(Capture-Rows $work).Count) { throw 'Personal completion leaked into Work.' }
            Check-CompletedFile -ProfileID $personal -Path $personalPath -Expected 'state=0 status=0 reveal=1'
            $report.checks.Add('One real Personal completion was recorded under its original GUID, profile and native file identity.')

            if ($TestDownloadLibrary) {
                $personalRenderer = @([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ','
                $personalRequests = $fixture.RequestCount('/downloads')
                if (!$personalRenderer -or $personalRequests -ne 1) {
                    throw 'The Personal fixture did not start with one live document request.'
                }
                $search = Open-DownloadsLibrary
                Wait-For 'visible Personal completion in the Downloads Library' { Find-AvenElement $name } | Out-Null
                Assert-DownloadsLibraryHidesPage
                $rail = Wait-For 'selected native Downloads rail with its full accessibility name' {
                    $section = Find-AvenElement 'Downloads' ([Windows.Automation.ControlType]::Button)
                    if ($section -and $section.Current.ItemStatus -ceq 'Selected') { $section }
                }
                if ($TestSingleLibrarySection -and (Find-AvenElement 'Archived Tabs' ([Windows.Automation.ControlType]::Button))) {
                    throw 'Downloads showed an Archive button in single-section mode.'
                }
                Move-DownloadsLibraryPointer $rail
                Wait-For 'native tooltip with the full Downloads name' {
                    Find-AvenElement 'Downloads' ([Windows.Automation.ControlType]::ToolTip)
                } | Out-Null
                $report.download_library_dpi = [AvenTestDesktop]::GetDpiForWindow($hwnd)
                $report.download_library_rail_automation_name = $rail.Current.Name
                $report.download_library_rail_tooltip = 'Downloads'
                Save-Capture 'download-library-rail-tooltip'
                Move-DownloadsLibraryPointer $search
                Wait-For 'the Downloads tooltip cleared' {
                    !(Find-AvenElement 'Downloads' ([Windows.Automation.ControlType]::ToolTip))
                } | Out-Null
                Press 'doesnotmatch'
                Wait-For 'no matching Personal downloads' { Find-AvenElement 'No Matches' } | Out-Null
                if (Find-AvenElement $name) { throw 'A stale Personal result survived an empty query result.' }
                Press '^a'
                Press 'cafe'
                Wait-For 'accent-insensitive completed download match' { Find-AvenElement $name } | Out-Null
                Save-Capture 'download-library-personal-search'
                Press '{ESC}'
                Assert-DownloadsLibraryReturn -Renderer $personalRenderer -Expected 'draft before switching' -Path '/downloads' -Requests $personalRequests
                $report.download_library_personal_document_requests = $personalRequests
                $report.checks.Add('Keyboard entry focused the Library search. Empty and matching queries hid live Chromium and Escape returned to the same draft without another request.')
                if ($TestLibraryRail) {
                    $personalRoot = [AvenTestDesktop]::VisibleChromiumRoot($hwnd)
                    Open-FooterMenu
                    Invoke-MenuItem 'Archived Tabs'
                    $archiveSearch = Wait-LibrarySection 'Archived Tabs'
                    $archiveButton = Find-AvenElement 'Archived Tabs' ([Windows.Automation.ControlType]::Button)
                    $downloadsButton = Find-AvenElement 'Downloads' ([Windows.Automation.ControlType]::Button)
                    if (!$personalRoot -or $downloadsButton.Current.BoundingRectangle.Top -ge $archiveButton.Current.BoundingRectangle.Top -or
                        $archiveButton.Current.BoundingRectangle.Left -gt ($window.Current.BoundingRectangle.Left + $window.Current.BoundingRectangle.Width / 2)) {
                        throw 'The Archive entry did not present the ordered left rail with the sidebar docked right.'
                    }
                    Assert-DownloadsLibraryHidesPage
                    $archiveSearch.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('archivemark=work')
                    Wait-For 'Archive URL query across regular profiles' {
                        (Find-AvenElement 'Restore Archived Work fixture') -and !(Find-AvenElement 'Restore Unavailable fixture')
                    } | Out-Null
                    Move-DownloadsLibraryPointer $archiveButton
                    Wait-For 'untruncated Archived Tabs tooltip' {
                        Find-AvenElement 'Archived Tabs' ([Windows.Automation.ControlType]::ToolTip)
                    } | Out-Null
                    Save-Capture 'library-rail-archive'
                    $downloadsSearch = Switch-LibrarySection -Name 'Downloads' -Renderer $personalRoot -Pointer $true
                    $value = $downloadsSearch.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
                    if ($value.Current.Value -ne '') { throw 'A new Library visit reused the earlier Downloads search.' }
                    $value.SetValue('cafe')
                    Wait-For 'Personal match on the shared rail' {
                        (Find-AvenElement $name) -and !(Find-AvenElement 'Restore Archived Work fixture')
                    } | Out-Null
                    $archiveSearch = Switch-LibrarySection 'Archived Tabs' $personalRoot
                    Wait-For 'fresh Archive search on section return' {
                        $archiveSearch.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq '' -and
                            (Find-AvenElement 'Restore Unavailable fixture') -and !(Find-AvenElement $name)
                    } | Out-Null
                    $downloadsSearch = Switch-LibrarySection 'Downloads' $personalRoot
                    Wait-For 'Downloads search restored within the same Library visit' {
                        $downloadsSearch.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq 'cafe' -and
                            (Find-AvenElement $name) -and !(Find-AvenElement 'Restore Archived Work fixture')
                    } | Out-Null
                    Save-Capture 'library-rail-downloads'
                    Invoke-AvenButton 'Back to Browser'
                    Assert-DownloadsLibraryReturn -Renderer $personalRenderer -Expected 'draft before switching' -Path '/downloads' -Requests $personalRequests
                    $report.checks.Add('Pointer and keyboard rail switching retained the suspended Chromium window, focused the selected search and preserved only the Downloads query within the same visit.')

                    Open-FooterMenu
                    Invoke-MenuItem 'Archived Tabs'
                    $archiveSearch = Wait-LibrarySection 'Archived Tabs'
                    $archiveValue = $archiveSearch.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
                    $archiveValue.SetValue('archivemark=work')
                    Wait-For 'Archive search before foreground test' { !(Find-AvenElement 'Restore Unavailable fixture') } | Out-Null
                    $oldRow = Find-AvenElement 'Restore Archived Work fixture' ([Windows.Automation.ControlType]::Button)
                    if (!$oldRow -or !$oldRow.Current.IsEnabled) { throw 'No live Archive row to witness foreground changes.' }
                    $oldRestore = $oldRow.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
                    $witness = [Windows.Forms.Form]::new()
                    try {
                        $witness.Text = 'Aven Library foreground witness'
                        $witness.Size = [Drawing.Size]::new(340, 120)
                        $witness.TopMost = $true
                        $witness.Show()
                        [Windows.Forms.Application]::DoEvents()
                        $foreign = $witness.Handle
                        [AvenTestDesktop]::FocusWindow($foreign, $PID) | Out-Null
                        if (![AvenTestDesktop]::OwnsExactForeground($foreign, $PID)) {
                            $bounds = [AvenTestDesktop]::WindowFrame($foreign)
                            if ($bounds.Count -eq 4) {
                                $x = [int]($bounds[0] + $bounds[2] / 2)
                                $y = [int]($bounds[1] + $bounds[3] / 2)
                                if ([AvenTestDesktop]::OwnsPointerTarget($x, $y, $PID)) {
                                    Move-Pointer $x $y
                                    [AvenTestDesktop]::Click()
                                }
                            }
                        }
                        Wait-For 'exact external foreground HWND' {
                            [AvenTestDesktop]::OwnsExactForeground($foreign, $PID)
                        } | Out-Null
                        Start-Sleep -Milliseconds 400
                        $after = Read-Workspace
                        $state = @{
                            foreign_focus_retained = [AvenTestDesktop]::OwnsExactForeground($foreign, $PID)
                            archive_visible = [bool](Find-AvenElement 'Search Archived Tabs')
                            chromium_suspended = [AvenTestDesktop]::MountedChromiumRoot($hwnd, $personalRoot, $true)
                        }
                        $report.library_rail_foreground_witness = $state
                        if (![AvenTestDesktop]::OwnsExactForeground($foreign, $PID) -or
                            !$state.archive_visible -or !$state.chromium_suspended -or
                            $archiveValue.Current.Value -cne 'archivemark=work' -or $after.selectedSpaceID -cne $personalSpace -or
                            @($after.archivedTabs | Where-Object id -ceq $archiveRecord).Count -ne 1 -or
                            $fixture.RequestCount($archivePath) -ne 0 -or $fixture.RequestCount('/downloads') -ne $personalRequests) {
                            throw 'Passive deactivation changed Archive visibility, foreground, archive state or the live page.'
                        }
                    } finally {
                        $witness.Dispose()
                    }
                    Focus-AvenWindow $window | Out-Null
                    if (!(Find-AvenElement 'Search Archived Tabs') -or $archiveValue.Current.Value -cne 'archivemark=work') {
                        throw 'Reactivation lost the original Archive section or query.'
                    }
                    $archiveSearch.SetFocus()
                    Press '{ESC}'
                    Assert-DownloadsLibraryReturn -Renderer $personalRenderer -Expected 'draft before switching' -Path '/downloads' -Requests $personalRequests
                    $staleInvoke = 'returned'
                    try { $oldRestore.Invoke() }
                    catch [Windows.Automation.ElementNotAvailableException] { $staleInvoke = 'retired' }
                    catch [InvalidOperationException] { $staleInvoke = 'unavailable' }
                    Start-Sleep -Milliseconds 400
                    $state.retired_row_invoke = $staleInvoke
                    if ($fixture.RequestCount($archivePath) -ne 0 -or
                        @((Read-Workspace).archivedTabs | Where-Object id -ceq $archiveRecord).Count -ne 1) {
                        throw 'An obsolete Archive row restored the tab after Library closed.'
                    }
                    $report.checks.Add('Archive stayed open with its search while the external window retained foreground. Escape restored the original page, and a retired row could not restore the archived tab.')
                }
            }

            Invoke-Button 'Space Work'
            Wait-For 'Work page and actual profile selection' {
                (Read-Workspace).selectedSpaceID -ceq $workSpace -and $fixture.RequestCount($workPage) -eq 1
            } | Out-Null
            $workName = if ($TestDownloadLibrary) { 'work-caf' + [char]0x00e9 + '.txt' } else { $name }
            if ($TestDownloadLibrary) {
                $draft = Wait-For 'the actual Work Chromium draft field' {
                    Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
                }
                $draft.SetFocus()
                Press 'work draft during capture'
                Wait-StorageMarker '/download-draft' 'work draft during capture'
                $workRenderer = @([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ','
                $workRoot = [AvenTestDesktop]::VisibleChromiumRoot($hwnd)
                $workRequests = $fixture.RequestCount($workPage)
            }
            $locked = Join-Path $fixtureProfileRoot 'test-writer-ready'
            $release = Join-Path $fixtureProfileRoot 'test-writer-release'
            $writer = Start-Process -FilePath $DownloadCaptureProbe -ArgumentList @('lock', ('"' + $database + '"'),
                ('"' + $locked + '"'), ('"' + $release + '"')) -WindowStyle Hidden -PassThru
            try {
                Wait-For 'an exact SQLite writer lock in the fixture' { Test-Path -LiteralPath $locked } | Out-Null
                Open-DownloadLink 'Download fixture' $workAttachment
                $workFile = Wait-For 'a second Unicode attachment in a new private directory' {
                    Get-ChildItem -LiteralPath (Join-Path $fixtureProfileRoot 'Downloads') -Filter $workName -File -Recurse |
                        Where-Object FullName -cne $personalPath
                }
                Click-Element (Wait-For 'Work Downloads footer control' {
                    Find-AvenElement 'Downloads' ([Windows.Automation.ControlType]::Button)
                })
                Wait-For 'Chromium completed while SQLite writer holds its lock' { Find-AvenElement 'Completed' } | Out-Null
                if ($writer.HasExited -or [IO.File]::ReadAllText($workFile.FullName) -cne "Aven downloads fixture`n") {
                    throw 'The writer lock altered the live completion or file.'
                }
                Wait-For 'the repository worker holds the completed file while the database is locked' {
                    try {
                        $writable = [IO.File]::Open($workFile.FullName, [IO.FileMode]::Open,
                            [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
                        $writable.Dispose()
                        $false
                    } catch {
                        if (($_.Exception.GetBaseException().HResult -band 0xffff) -ne 32) { throw }
                        $true
                    }
                } | Out-Null
                $busyTime = [Diagnostics.Stopwatch]::StartNew()
                if ($TestDownloadLibrary) {
                    $loading = 'Loading downloads' + [char]0x2026
                    $search = Open-DownloadsLibrary
                    $search.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('stale term')
                    if (!(Find-AvenElement $loading)) { throw 'The SQLite writer did not delay the first presentation query.' }
                    if ($TestLibraryRail) {
                        Switch-LibrarySection 'Archived Tabs' $workRoot | Out-Null
                        $search = Switch-LibrarySection 'Downloads' $workRoot
                        if ($search.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -cne 'stale term') {
                            throw 'Section switching changed the saved search text.'
                        }
                    } else {
                        Press '{ESC}'
                        Wait-For 'first delayed Library dismissed' { !(Find-AvenElement $downloadSearchName) } | Out-Null
                        $search = Open-DownloadsLibrary
                    }
                    $search.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('work cafe')
                    if ($writer.HasExited -or !(Find-AvenElement $loading) -or (Find-AvenElement 'No Matches')) {
                        throw 'The current Library query did not wait behind the writer.'
                    }
                }
                # The SQLite worker times out its first write at 2 seconds, then retries once.
                $remaining = 2250 - [int]$busyTime.ElapsedMilliseconds
                if ($remaining -gt 0) { Start-Sleep -Milliseconds $remaining }
                if ($TestDownloadLibrary) { $report.download_library_writer_hold_ms = $busyTime.ElapsedMilliseconds }
            } finally {
                [IO.File]::WriteAllText($release, 'release')
                if (!$writer.WaitForExit(3000)) { $writer.Kill() }
            }
            if ($writer.ExitCode -ne 0) { throw 'The fixture writer exited without releasing its lock.' }
            $workPath = $workFile.FullName
            $workGuid = $workFile.Directory.Name.Trim('{}').ToUpperInvariant()
            $workLine = "$work $workGuid 127.0.0.1 $($workFile.Length) 1"
            Wait-For 'one Work record with the original GUID after writer release' {
                (@(Capture-Rows $work) -join '') -ceq $workLine
            } | Out-Null
            if ($personalGuid -ceq $workGuid -or (@(Capture-Rows $personal) -join '') -cne $personalLine) {
                throw 'The retry modified the previous row or reused a profile destination.'
            }
            $report.checks.Add('A second regular profile retained its original completed file during a SQLite writer lock and recorded exactly one row after release.')
            if ($TestDownloadLibrary) {
                Wait-For 'only the newest query result after the independent writer releases' {
                    (Find-AvenElement $workName) -and !(Find-AvenElement $name) -and !(Find-AvenElement 'No Matches')
                } | Out-Null
                Assert-DownloadsLibraryHidesPage
                Move-DownloadsLibraryPointer (Find-AvenElement $downloadSearchName ([Windows.Automation.ControlType]::Edit))
                Save-Capture 'download-library-work-newest-query'
                Invoke-AvenButton 'Back to Browser'
                Assert-DownloadsLibraryReturn -Renderer $workRenderer -Expected 'work draft during capture' -Path $workPage -Requests $workRequests
                $report.download_library_work_document_requests = $workRequests
                $change = if ($TestLibraryRail) { 'switched sections' } else { 'closed and reopened' }
                $report.checks.Add("A real database delay left the old Work query pending when the Library $change. The newest result alone appeared, and Back restored the same Work renderer and draft.")
            } else {
                Press '{ESC}'
            }
            Request-WindowClose
            Wait-ForExit 'the durable capture run'

            if ($TestDownloadLibraryGrouping) {
                $groupDate = [DateTime]::Now.Date
                $yesterdayAt = [DateTimeOffset]::new($groupDate.AddDays(-1).AddHours(12))
                $olderAt = [DateTimeOffset]::new($groupDate.AddDays(-8).AddHours(12))
                & $DownloadCaptureProbe seed-groups $database $work ($yesterdayAt.ToUnixTimeSeconds()) ($olderAt.ToUnixTimeSeconds())
                if ($LASTEXITCODE) { throw 'The native probe could not insert the disposable dated rows.' }
                $report.download_library_group_fixture = @{
                    work_rows_from_abi = 42
                    yesterday_anchor = $yesterdayAt.ToString('o')
                    older_timestamp = $olderAt.ToString('o')
                }
            }
            $process = Start-WorkspaceBrowser @()
            $window = Wait-BrowserWindow $process 'Aven window after durable capture'
            $hwnd = Focus-AvenWindow $window
            Wait-For 'relaunched Work page and exact native ownership before close' {
                $ready = @{
                    exact_foreground = [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)
                    work_selected = (Read-Workspace).selectedSpaceID -ceq $workSpace
                    visible_chromium = [AvenTestDesktop]::VisibleChromiumRoot($hwnd) -ne [IntPtr]::Zero
                    draft_accessible = [bool](Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit))
                }
                $report.download_library_relaunch = $ready
                $ready.exact_foreground -and $ready.work_selected -and $ready.visible_chromium -and $ready.draft_accessible
            } | Out-Null
            $workRows = @(Capture-Rows $work)
            $expectedWorkCount = if ($TestDownloadLibraryGrouping) { 43 } else { 1 }
            if ($workRows.Count -ne $expectedWorkCount -or !($workRows -ccontains $workLine) -or
                (@(Capture-Rows $personal) -join '') -cne $personalLine) {
                throw 'The exact committed completions did not survive process reopen.'
            }
            if ($TestDownloadLibrary) {
                Open-DownloadsLibrary | Out-Null
                Wait-For 'only Work download in the Library after relaunch' {
                    (Find-AvenElement $workName) -and !(Find-AvenElement $name)
                } | Out-Null
                Press '{ESC}'
                Invoke-Button 'Space Personal'
                Wait-For 'selected Personal Space after relaunch' {
                    (Read-Workspace).selectedSpaceID -ceq $personalSpace -and
                        (Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit))
                } | Out-Null
                Open-DownloadsLibrary | Out-Null
                Wait-For 'only Personal download in the Library after relaunch' {
                    (Find-AvenElement $name) -and !(Find-AvenElement $workName)
                } | Out-Null
                Press '{ESC}'
                Wait-For 'the relaunched Library released native focus' {
                    !(Find-AvenElement $downloadSearchName) -and [AvenTestDesktop]::ChromiumHasFocus($hwnd)
                } | Out-Null
                $report.checks.Add('The two real profile-scoped completions remained visible only in their own Library after relaunch.')
            }
            if ($TestDownloadLibraryReveal -or $TestDownloadLibraryGrouping) {
                $shell = New-Object -ComObject Shell.Application
                function Fixture-Explorer([string]$Path) {
                    $folder = Split-Path -Parent $Path
                    if ((Split-Path -Parent $folder) -cne (Join-Path $fixtureProfileRoot 'Downloads')) {
                        throw 'Explorer verification requires a disposable download folder.'
                    }
                    $views = $shell.Windows()
                    for ($index = 0; $index -lt $views.Count; ++$index) {
                        try {
                            $view = $views.Item($index)
                            if ($view -and [IO.Path]::GetFileName($view.FullName) -ieq 'explorer.exe' -and
                                $view.Document.Folder.Self.Path -ceq $folder) {
                                $items = $view.Document.SelectedItems()
                                $selected = if ($items.Count -eq 1) { $items.Item(0).Path } else { '' }
                                return @{ window = $view; path = $selected; selected_count = $items.Count }
                            }
                        } catch [Runtime.InteropServices.COMException] {
                            continue
                        }
                    }
                }
                function Fixture-Identity([string]$Path) {
                    $identity = (& $DownloadCaptureProbe identity $Path) -join ''
                    if ($LASTEXITCODE -or $identity -cnotmatch '^windows:') { throw 'No exact native file identity.' }
                    $identity
                }
                function Invoke-ExplorerAction([string]$Name, [bool]$Pointer = $false) {
                    $label = "Show $Name in File Explorer"
                    $button = Wait-For $label { Find-AvenElement $label ([Windows.Automation.ControlType]::Button) }
                    if (![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
                        throw 'The exact disposable Library owner lost foreground before file selection.'
                    }
                    if ($Pointer) { Click-Element $button; return }
                    $button.SetFocus()
                    Wait-For 'focused native Explorer action' { $button.Current.HasKeyboardFocus } | Out-Null
                    Press '{ENTER}'
                }
                function Assert-ExplorerRefused([string]$Path, [bool]$Unavailable = $false) {
                    $message = if ($Unavailable) { 'This download is unavailable.' }
                               else { 'Could not show this download in File Explorer. Try again.' }
                    Wait-For 'native Explorer refusal' { Find-AvenElement $message } | Out-Null
                    if ((Fixture-Explorer $Path) -or ![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
                        throw 'A refused request changed foreground or opened its fixture folder.'
                    }
                }

                if ($TestDownloadLibraryGrouping) {
                    $headingProperty = [Windows.Automation.AutomationElement]::HeadingLevelProperty
                    if (!$headingProperty) { throw 'The native fixture needs UI Automation heading support.' }
                    function Read-DownloadProjection {
                        $scroll = Find-AvenElement 'Download results'
                        if (!$scroll) { return }
                        foreach ($element in $scroll.FindAll($descendants, [Windows.Automation.Condition]::TrueCondition)) {
                            $current = $element.Current
                            if ($current.ControlType -eq [Windows.Automation.ControlType]::Button) {
                                if ($current.Name -like 'Show * in File Explorer' -or $current.Name -ceq 'Load More Downloads') {
                                    $current.Name
                                }
                            } elseif ($current.ControlType -eq [Windows.Automation.ControlType]::Text -and
                                [string]$element.GetCurrentPropertyValue($headingProperty) -ceq 'Level2') {
                                if ($current.IsKeyboardFocusable -or $current.HasKeyboardFocus) {
                                    throw 'A date heading received keyboard focus.'
                                }
                                $current.Name
                            }
                        }
                    }
                    function Scroll-ToDownloadResultsEnd {
                        $scroll = Wait-For 'scrollable download results' { Find-AvenElement 'Download results' }
                        $pattern = $scroll.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
                        $pattern.SetScrollPercent(-1, 100)
                    }

                    Invoke-Button 'Space Work'
                    $draft = Wait-For 'Work draft for grouped downloads' {
                        if ((Read-Workspace).selectedSpaceID -ceq $workSpace) {
                            Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
                        }
                    }
                    $draft.SetFocus()
                    Wait-For 'Chromium draft keyboard focus before grouping' { Find-FocusedPageField 'Draft' } | Out-Null
                    Press 'grouped downloads draft'
                    Wait-StorageMarker '/download-draft' 'grouped downloads draft'
                    $renderer = @([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ','
                    $requests = $fixture.RequestCount($workPage)
                    $search = Open-DownloadsLibrary
                    Assert-DownloadsLibraryHidesPage
                    $searchValue = $search.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
                    $searchValue.SetValue('127.0.0.1')
                    $firstPage = @('Today', "Show $workName in File Explorer", 'Yesterday') +
                        @(41..3 | ForEach-Object { 'Show group-{0:00}.txt in File Explorer' -f $_ })
                    Wait-For 'two nonfocusable date headings and 40 rows in exact accessibility order' {
                        ((Read-DownloadProjection) -join '|') -ceq (($firstPage + 'Load More Downloads') -join '|')
                    } | Out-Null
                    $report.download_library_group_heading_level = 'Level2'
                    Save-Capture 'download-library-date-groups-first-page'
                    Scroll-ToDownloadResultsEnd
                    $more = Wait-For 'visible Load More Downloads' {
                        Find-AvenElement 'Load More Downloads' ([Windows.Automation.ControlType]::Button)
                    }
                    $more.SetFocus()
                    Wait-For 'focused Load More Downloads' { $more.Current.HasKeyboardFocus } | Out-Null
                    Press '{ENTER}'
                    $allRows = $firstPage + @('Show group-02.txt in File Explorer', 'Show group-01.txt in File Explorer')
                    Wait-For '42 exact rows without another yesterday heading or a third page' {
                        ((Read-DownloadProjection) -join '|') -ceq ($allRows -join '|') -and $search.Current.HasKeyboardFocus
                    } | Out-Null
                    Scroll-ToDownloadResultsEnd
                    Save-Capture 'download-library-date-groups-second-page'
                    $report.download_library_group_first_page = @($firstPage + 'Load More Downloads')
                    $report.download_library_group_final_page = @(Read-DownloadProjection)
                    $report.checks.Add('The native list exposed two nonfocusable date headings in correct order. Load More crossed yesterday without repeating its heading and returned focus to search.')

                    $target = Join-Path $fixtureProfileRoot 'Downloads\{D2000000-0000-0000-0000-000000000002}\group-02.txt'
                    $targetIdentity = Fixture-Identity $target
                    $exclusive = [IO.File]::Open($target, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                    try {
                        Invoke-ExplorerAction 'group-02.txt'
                        Assert-ExplorerRefused $target
                        Wait-For 'the same paginated row action regained focus' {
                            $action = Find-AvenElement 'Show group-02.txt in File Explorer' ([Windows.Automation.ControlType]::Button)
                            $action -and $action.Current.HasKeyboardFocus
                        } | Out-Null
                    } finally { $exclusive.Dispose() }
                    $viewsBefore = $shell.Windows()
                    $oldShellHandles = @(for ($index = 0; $index -lt $viewsBefore.Count; ++$index) {
                        $viewsBefore.Item($index).HWND
                    })
                    Invoke-ExplorerAction 'group-02.txt'
                    $selection = Wait-For 'one exact paginated file selected in Explorer' {
                        $view = Fixture-Explorer $target
                        if ($view -and $view.selected_count -eq 1 -and $view.path -ceq $target) { $view }
                    }
                    if ((Fixture-Identity $selection.path) -cne $targetIdentity) {
                        throw 'Explorer selected a different paginated file identity.'
                    }
                    $report.download_library_explorer_selected = @{ verified_identity = $true; count = $selection.selected_count }
                    if ($selection.window.HWND -notin $oldShellHandles) { $selection.window.Quit() }
                    Focus-AvenWindow $window | Out-Null
                    if (Find-AvenElement $downloadSearchName) { Press '{ESC}' }
                    Assert-DownloadsLibraryReturn -Renderer $renderer -Expected 'grouped downloads draft' -Path $workPage -Requests $requests
                    $report.checks.Add('The paginated row refused a temporary share denial, retained its action focus, then selected exactly the same verified fixture file in native Explorer. The same Chromium draft resumed.')

                    $calendarType = [Type]::GetType('Windows.Globalization.Calendar, Windows, ContentType=WindowsRuntime', $true)
                    $formatterType = [Type]::GetType(
                        'Windows.Globalization.DateTimeFormatting.DateTimeFormatter, Windows, ContentType=WindowsRuntime', $true)
                    $calendar = [Activator]::CreateInstance($calendarType)
                    $formatter = [Activator]::CreateInstance($formatterType, [object[]]@('year.full month.abbreviated day'))
                    $olderHeading = $formatter.Format($olderAt, $calendar.GetTimeZone())
                    $search = Open-DownloadsLibrary
                    $searchValue = $search.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
                    $searchValue.SetValue('older-date.txt')
                    Wait-For 'older localized date heading with one result' {
                        ((Read-DownloadProjection) -join '|') -ceq "$olderHeading|Show older-date.txt in File Explorer"
                    } | Out-Null
                    Save-Capture 'download-library-date-groups-older'
                    $report.download_library_group_older_heading = $olderHeading
                    $searchValue.SetValue('absent-group')
                    Wait-For 'no matches without stale date headings' {
                        (Find-AvenElement 'No Matches') -and @(Read-DownloadProjection).Count -eq 0
                    } | Out-Null
                    $searchValue.SetValue('cafe')
                    Wait-For 'Unicode filename match with its single date heading and search focus' {
                        ((Read-DownloadProjection) -join '|') -ceq "Today|Show $workName in File Explorer" -and
                            $search.Current.HasKeyboardFocus
                    } | Out-Null
                    Invoke-AvenButton 'Back to Browser'
                    Assert-DownloadsLibraryReturn -Renderer $renderer -Expected 'grouped downloads draft' -Path $workPage -Requests $requests
                    if ([DateTime]::Now.Date -ne $groupDate) {
                        throw 'The grouping fixture crossed local midnight.'
                    }
                    $report.checks.Add('Localized older, empty and accent-insensitive searches rebuilt the date headings without stale rows or focus changes.')
                    Request-WindowClose
                    Wait-ForExit 'the native Downloads grouping run'
                    $report.status = 'passed'
                    $exitCode = 0
                    exit 0
                }

                Invoke-Button 'Space Work'
                Wait-For 'owned Work page for Explorer tests' {
                    (Read-Workspace).selectedSpaceID -ceq $workSpace -and
                        (Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit))
                } | Out-Null
                Navigate-Fixture "$origin/downloads-reveal-background" -NewTab
                Wait-For 'independent Work tab with the gated fixture' {
                    Find-PageElement 'Download queued fixture' ([Windows.Automation.ControlType]::Hyperlink)
                } | Out-Null
                $locked = Join-Path $fixtureProfileRoot 'reveal-writer-ready'
                $release = Join-Path $fixtureProfileRoot 'reveal-writer-release'
                $writer = Start-Process -FilePath $DownloadCaptureProbe -ArgumentList @('lock', ('"' + $database + '"'),
                    ('"' + $locked + '"'), ('"' + $release + '"')) -WindowStyle Hidden -PassThru
                try {
                    Wait-For 'real SQLite writer for delayed reveal' { Test-Path -LiteralPath $locked } | Out-Null
                    Open-DownloadLink 'Download queued fixture' '/download-reveal-queued'
                    Invoke-Button 'First fixture'
                    Wait-For 'the original Work document without a pending download navigation' {
                        (Find-AvenElement 'First fixture, selected' ([Windows.Automation.ControlType]::Button)) -and
                            !(Find-PageElement 'Download queued fixture' ([Windows.Automation.ControlType]::Hyperlink))
                    } | Out-Null
                    if ($TestLibraryRail) {
                        $revealRoot = [AvenTestDesktop]::VisibleChromiumRoot($hwnd)
                        $revealOriginal = @([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ','
                        $revealOriginalRequests = $fixture.RequestCount($workPage)
                        $revealField = Wait-For 'original Work draft for the delayed rail reveal' {
                            Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
                        }
                        $revealDraft = $revealField.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
                    }
                    Open-DownloadsLibrary | Out-Null
                    Wait-For 'original owned Work row before releasing the transfer' { Find-AvenElement $workName } | Out-Null
                    $report.download_library_gated_original_work_row = $true
                    $fixture.FinishRevealDownload()
                    $queuedFile = Wait-For 'gated real Chromium completion' {
                        Get-ChildItem -LiteralPath (Join-Path $fixtureProfileRoot 'Downloads') -Filter 'reveal-queued.txt' -File -Recurse
                    }
                    $queuedPath = $queuedFile.FullName
                    Wait-For 'existing download worker held on the gated completion' {
                        if ($writer.HasExited) { throw 'The fixture writer ended before the reveal request.' }
                        try {
                            $open = [IO.File]::Open($queuedPath, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
                            $open.Dispose()
                            $false
                        } catch {
                            if (($_.Exception.GetBaseException().HResult -band 0xffff) -ne 32) { throw }
                            $true
                        }
                    } | Out-Null
                    Invoke-ExplorerAction $workName
                    $checking = 'Checking download' + [char]0x2026
                    Wait-For 'queued reveal status while the worker is occupied' { Find-AvenElement $checking } | Out-Null
                    if ($TestLibraryRail) {
                        Switch-LibrarySection -Name 'Archived Tabs' -Renderer $revealRoot -Pointer $true | Out-Null
                    } else {
                        Press '{ESC}'
                        Wait-For 'closed Library during the queued reveal' { !(Find-AvenElement $downloadSearchName) } | Out-Null
                        Invoke-Button 'Space Personal'
                        Wait-For 'Personal selection while old Work reveal is cancelled' {
                            (Read-Workspace).selectedSpaceID -ceq $personalSpace
                        } | Out-Null
                    }
                } finally {
                    $fixture.FinishRevealDownload()
                    [IO.File]::WriteAllText($release, 'release')
                    if (!$writer.WaitForExit(3000)) { $writer.Kill() }
                }
                if ($writer.ExitCode -ne 0) { throw 'The exact delayed reveal writer exited unexpectedly.' }
                Wait-For 'durable completion after replacement of the Work presentation' { @(Capture-Rows $work).Count -eq 2 } | Out-Null
                if ((Fixture-Explorer $workPath) -or ![AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)) {
                    throw 'The cancelled Work request selected a file or changed foreground.'
                }
                if ($TestLibraryRail) {
                    Wait-LibrarySection 'Archived Tabs' | Out-Null
                    if (Find-AvenElement $checking) { throw 'The departed Downloads status appeared in the Archive.' }
                    Switch-LibrarySection 'Downloads' $revealRoot | Out-Null
                    Wait-For 'fresh Work Downloads after the cancelled Explorer request' {
                        (Find-AvenElement $workName) -and (Find-AvenElement 'reveal-queued.txt') -and !(Find-AvenElement $checking)
                    } | Out-Null
                    Press '{ESC}'
                    Assert-DownloadsLibraryReturn -Renderer $revealOriginal -Expected $revealDraft -Path $workPage -Requests $revealOriginalRequests
                    $report.checks.Add('The occupied worker completed after a rail switch without opening Explorer or leaving a stale Downloads status. Escape restored the original Work page.')
                } else {
                    $report.checks.Add('A genuine capture-worker delay and a profile switch cancelled the queued Explorer action without changing foreground.')
                    Invoke-Button 'Space Work'
                }
                Wait-For 'Work page after the abandoned reveal' {
                    (Read-Workspace).selectedSpaceID -ceq $workSpace -and
                        (Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit))
                } | Out-Null
                $revealRenderer = @([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ','
                $revealRequests = $fixture.RequestCount($workPage)
                $workIdentity = Fixture-Identity $workPath
                Open-DownloadsLibrary | Out-Null
                $exclusive = [IO.File]::Open($workPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
                try {
                    Invoke-ExplorerAction $workName
                    Assert-ExplorerRefused $workPath
                } finally { $exclusive.Dispose() }
                $directory = Split-Path -Parent $workPath
                $original = "$directory-original"
                [IO.Directory]::Move($directory, $original)
                try {
                    New-Item -ItemType Junction -Path $directory -Target $original | Out-Null
                    try {
                        Invoke-ExplorerAction $workName $true
                        Assert-ExplorerRefused $workPath
                        Save-Capture 'downloads-library-explorer-refused'
                    } finally { [IO.Directory]::Delete($directory) }
                } finally { [IO.Directory]::Move($original, $directory) }
                Check-CompletedFile -ProfileID $personal -Path $workPath -Expected 'state=0 status=1 reveal=0'
                $report.checks.Add('The accessible row action refused a real share denial and an ancestor junction to the original file. The other profile could not authorize the row.')

                $viewsBefore = $shell.Windows()
                $oldShellHandles = @(for ($index = 0; $index -lt $viewsBefore.Count; ++$index) {
                    $viewsBefore.Item($index).HWND
                })
                Invoke-ExplorerAction $workName
                $selection = Wait-For 'the exact selected item in native File Explorer' {
                    $view = Fixture-Explorer $workPath
                    if ($view -and $view.selected_count -eq 1 -and $view.path -ceq $workPath) { $view }
                }
                if ((Fixture-Identity $selection.path) -cne $workIdentity) { throw 'Explorer selected a different file identity.' }
                $report.download_library_explorer_selected = @{ verified_identity = $true; count = $selection.selected_count }
                if ($selection.window.HWND -notin $oldShellHandles) { $selection.window.Quit() }
                Focus-AvenWindow $window | Out-Null
                if (Find-AvenElement $downloadSearchName) { Press '{ESC}' }
                Wait-For 'same Chromium child after Explorer handoff' {
                    (@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)) -join ',') -ceq $revealRenderer
                } | Out-Null
                if ($fixture.RequestCount($workPage) -ne $revealRequests) { throw 'File selection reloaded Work.' }
                $report.checks.Add('After relaunch, keyboard activation selected exactly the original Unicode file in native Explorer and retained the Chromium document without another request.')

                Open-DownloadsLibrary | Out-Null
                $queuedIdentity = Fixture-Identity $queuedPath
                [IO.File]::Move($queuedPath, "$queuedPath.original")
                [IO.File]::Copy("$queuedPath.original", $queuedPath)
                if ((Fixture-Identity $queuedPath) -ceq $queuedIdentity) { throw 'The replacement kept the original identity.' }
                Invoke-ExplorerAction 'reveal-queued.txt'
                Assert-ExplorerRefused $queuedPath $true
                Press '{ESC}'
                Invoke-Button 'Space Personal'
                Wait-For 'Personal page for missing-file check' { (Read-Workspace).selectedSpaceID -ceq $personalSpace } | Out-Null
                $restoreSource = [AvenTestDesktop]::VisibleChromiumRoot($hwnd)
                $restoreSourceRequests = $fixture.RequestCount('/downloads')
                Open-DownloadsLibrary | Out-Null
                [IO.File]::Move($personalPath, "$personalPath.original")
                Invoke-ExplorerAction $name
                Assert-ExplorerRefused $personalPath $true
                if ((@(Capture-Rows $work) -join '') -cne $workLine -or @(Capture-Rows $personal).Count -or
                    [IO.File]::ReadAllText("$queuedPath.original") -cne "Aven downloads fixture`n" -or
                    [IO.File]::ReadAllText("$personalPath.original") -cne "Aven downloads fixture`n") {
                    throw 'Revalidation changed other rows or the original file bytes.'
                }
                if ($TestLibraryRail) {
                    Switch-LibrarySection 'Archived Tabs' $restoreSource | Out-Null
                    $blocked = Find-AvenElement 'Restore Unavailable fixture' ([Windows.Automation.ControlType]::Button)
                    if (!$blocked -or $blocked.Current.IsEnabled) { throw 'The blocked Archive entry became eligible after switching.' }
                    $restore = Wait-For 'native Archive restore row' {
                        Find-AvenElement 'Restore Archived Work fixture' ([Windows.Automation.ControlType]::Button)
                    }
                    $restore.SetFocus()
                    Wait-For 'focused Archive restore button' { $restore.Current.HasKeyboardFocus } | Out-Null
                    Press '{ENTER}'
                    $restoredWorkspace = Wait-For 'exact saved-profile Archive restore after rail switching' {
                        $snapshot = Read-Workspace
                        $restoreState = @{
                            library_closed = !(Find-AvenElement 'Search Archived Tabs')
                            work_selected = $snapshot.selectedSpaceID -ceq $workSpace
                            target_requests = $fixture.RequestCount($archivePath)
                            chromium_focused = [AvenTestDesktop]::ChromiumHasFocus($hwnd)
                            foreground_owned = [AvenTestDesktop]::OwnsExactForeground($hwnd, $process.Id)
                            focus_handles = @([AvenTestDesktop]::FocusHandles($hwnd))
                        }
                        $report.library_rail_archive_restore = $restoreState
                        if ($restoreState.library_closed -and $restoreState.work_selected -and $restoreState.target_requests -eq 1 -and
                            $restoreState.chromium_focused -and $restoreState.foreground_owned) { $snapshot }
                    }
                    $space = $restoredWorkspace.spaces | Where-Object id -ceq $workSpace
                    $restored = $space.tabs | Where-Object id -ceq $space.selectedTabID
                    if (!$restored -or $restored.id -ceq $archivedTab -or $restored.url -cne "$origin$archivePath" -or
                        $space.profileID -cne $work -or @($restoredWorkspace.archivedTabs | Where-Object id -ceq $archiveRecord).Count -or
                        @($restoredWorkspace.archivedTabs | Where-Object id -ceq $blockedArchive).Count -ne 1 -or
                        $fixture.RequestCount('/archive-denied') -ne 0 -or $fixture.RequestCount('/downloads') -ne $restoreSourceRequests -or
                        ![AvenTestDesktop]::MountedChromiumRoot($hwnd, $restoreSource, $false)) {
                        throw 'The Archive rail restore lost the exact profile, consumed the wrong row, or replaced the original Personal page.'
                    }
                    Save-Capture 'library-rail-archived-tab-restored'
                    $report.checks.Add('Explicit restoration after a rail switch opened the saved Work profile once, consumed only that archived row, and left the Personal renderer mounted.')
                } else {
                    Press '{ESC}'
                }
                Request-WindowClose
                Wait-ForExit 'the native Explorer reveal run'
                $report.checks.Add('The native Library rejected an equal-byte replacement and a missing file, preserving the exact unaffected row and the original file bytes.')
                $report.status = 'passed'
                $exitCode = 0
                exit 0
            }
            Request-WindowClose
            Wait-ForExit 'the relaunched durable capture run'
            $report.checks.Add('The same regular-profile rows survived a clean browser process reopen and shutdown.')

            Check-CompletedFile -ProfileID $work -Path $workPath -Expected 'state=0 status=0 reveal=1'
            Check-CompletedFile -ProfileID $personal -Path $workPath -Expected 'state=0 status=1 reveal=0'
            $exclusive = [IO.File]::Open($workPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
            try { Check-CompletedFile -ProfileID $work -Path $workPath -Expected 'state=3 status=0 reveal=0' } finally { $exclusive.Dispose() }
            Check-CompletedFile -ProfileID $work -Path $workPath -Expected 'state=0 status=0 reveal=1'
            $directory = Split-Path -Parent $workPath
            $original = "$directory-original"
            [IO.Directory]::Move($directory, $original)
            try {
                New-Item -ItemType Junction -Path $directory -Target $original | Out-Null
                try { Check-CompletedFile -ProfileID $work -Path $workPath -Expected 'state=2 status=0 reveal=0' }
                finally { [IO.Directory]::Delete($directory) }
            } finally { [IO.Directory]::Move($original, $directory) }
            Check-CompletedFile -ProfileID $work -Path $workPath -Expected 'state=0 status=0 reveal=1'
            [IO.File]::Move($workPath, "$workPath.original")
            [IO.File]::Copy("$workPath.original", $workPath)
            Check-CompletedFile -ProfileID $work -Path $workPath -Expected 'state=0 status=0 reveal=0'
            [IO.File]::Move($personalPath, "$personalPath.original")
            Check-CompletedFile -ProfileID $personal -Path $personalPath -Expected 'state=1 status=0 reveal=0'
            if (@(Capture-Rows $work).Count -or @(Capture-Rows $personal).Count -or
                [IO.File]::ReadAllText("$workPath.original") -cne "Aven downloads fixture`n" -or
                [IO.File]::ReadAllText("$personalPath.original") -cne "Aven downloads fixture`n") {
                throw 'File reconciliation lost the original bytes or accepted a stale path.'
            }
            $report.checks.Add('Native file validation denied a different profile, a temporary share denial, a junction, an equal-byte replacement and a missing file. The original bytes remained intact.')
            $report.status = 'passed'
            $exitCode = 0
            exit 0
        }
        Request-WindowClose
        Wait-ForExit 'the Downloads run'
        if ($TestAbsentDownloadRepository) {
            if (Test-Path -LiteralPath (Join-Path $fixtureProfileRoot 'DownloadIndex')) {
                throw 'The absent addon created durable downloads state.'
            }
            $report.checks.Add('The exact executable retained the live Downloads workflow without an addon or a durable directory.')
        }
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($OverlayMotionOnly) {
        $draft = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        $report.chromium_ax_draft = [bool]$draft
        if ($draft) {
            $draft.SetFocus()
        } else {
            Press '{TAB}'
        }
        Press 'draft before switching'
        Wait-StorageMarker '/overlay-draft' 'draft before switching'
    } else {
        $draft = Wait-For 'editable field in the live first page' {
            Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        }
        $draft.SetFocus()
        Press 'draft before switching'
    }
    $report.checks.Add('Launched an isolated profile and typed into the live page.')

    if ($SplitCommandOnly) {
        $splitInput = 'Add a Tab to Split View'
        $splitMenu = $splitInput + [char]0x2026
        Navigate-Fixture "$origin/split-second" -NewTab
        Wait-For 'second fixture selected' { Find-Named $window 'Second fixture, selected' } | Out-Null
        Invoke-Button 'First fixture'
        Wait-For 'first fixture selected' { Find-Named $window 'First fixture, selected' } | Out-Null
        $before = Get-Content -LiteralPath (Join-Path $fixtureProfileRoot 'Workspace.json') -Raw
        Wait-For 'browser keyboard focus before the split shortcut' {
            [AvenTestDesktop]::ChromiumHasFocus($hwnd)
        } | Out-Null
        Press '^+='
        $fieldControl = Wait-CommandInput $splitInput
        $fieldControl.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('Second fixture')
        Wait-For 'ranked existing-tab split action' { Find-AvenElement 'Second fixture, Add to Split' } | Out-Null
        Save-Capture 'split-command-prospective'
        Press '{ESC}'
        Wait-For 'split command dismissed without commit' { !(Find-AvenElement $splitInput) } | Out-Null
        if ((Get-Content -LiteralPath (Join-Path $fixtureProfileRoot 'Workspace.json') -Raw) -cne $before) {
            throw 'Cancelling the split command changed the saved Workspace.'
        }
        $report.checks.Add('Ctrl+Shift+Equals from Chromium opened a prospective pane and Escape left the saved Workspace unchanged.')

        Open-FooterMenu
        Invoke-MenuItem $splitMenu
        $fieldControl = Wait-CommandInput $splitInput
        $fieldControl.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('Second fixture')
        Wait-For 'selected existing tab result' {
            $result = Find-AvenElement 'Second fixture, Add to Split'
            if ($result -and $result.Current.ItemStatus -eq 'Selected') { $result }
            elseif ($result) { Press '{DOWN}' }
        } | Out-Null
        $existingRequests = $fixture.RequestCount('/split-second')
        Press '{ENTER}'
        Wait-For 'existing page joined split' {
            $pane = Find-Named $window 'Split pane Second fixture'
            $pane -and $pane.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        if ($fixture.RequestCount('/split-second') -ne $existingRequests) {
            throw 'Joining the existing page initiated another request.'
        }
        $report.checks.Add('The native command bar joined the existing live tab through its ranked Swift result.')

        Open-FooterMenu
        Invoke-MenuItem $splitMenu
        $fieldControl = Wait-CommandInput $splitInput
        $fieldControl.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue("$origin/split-third")
        Wait-For 'selected direct split result' {
            $result = Find-AvenElement 'Open URL'
            $result -and $result.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Press '{ENTER}'
        Wait-For 'third live pane loaded' {
            $pane = Find-Named $window 'Split pane Third fixture'
            $pane -and $pane.Current.ItemStatus -eq 'Selected' -and $fixture.RequestCount('/split-third') -eq 1
        } | Out-Null
        Save-Capture 'split-command-three-panes'
        $report.checks.Add('A direct URL added a new third pane with exactly one Chromium request.')

        Open-FooterMenu
        Invoke-MenuItem $splitMenu
        $fieldControl = Wait-CommandInput $splitInput
        $fieldControl.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue("$origin/split-fourth")
        Wait-For 'selected direct fourth split result' {
            $result = Find-AvenElement 'Open URL'
            $result -and $result.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Press '{ENTER}'
        Wait-For 'fourth live pane loaded' {
            $pane = Find-Named $window 'Split pane Fourth fixture'
            $pane -and $pane.Current.ItemStatus -eq 'Selected' -and $fixture.RequestCount('/split-fourth') -eq 1
        } | Out-Null
        $fieldBounds = @{}
        foreach ($fieldName in @('Draft', 'Second draft', 'Third draft', 'Fourth draft')) {
            $field = Wait-For "live grid pane $fieldName" {
                Find-PageElement $fieldName ([Windows.Automation.ControlType]::Edit)
            }
            $fieldBounds[$fieldName] = $field.Current.BoundingRectangle
            if ($fieldName -eq 'Draft' -and
                $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -cne 'draft before switching') {
                throw 'The original renderer lost its draft during repeated split commands.'
            }
        }
        if ($fieldBounds['Draft'].X -ge $fieldBounds['Second draft'].X -or
            $fieldBounds['Third draft'].X -ge $fieldBounds['Fourth draft'].X -or
            $fieldBounds['Draft'].Y -ge $fieldBounds['Third draft'].Y -or
            $fieldBounds['Second draft'].Y -ge $fieldBounds['Fourth draft'].Y) {
            throw 'The four Chromium fields are not in the expected two-by-two grid.'
        }
        Save-Capture 'split-command-four-panes'
        $report.checks.Add('Four distinct live Chromium fields occupied the expected grid, preserving the original draft while the fourth URL loaded once.')

        Open-TabMenu 'Split pane Fourth fixture'
        Invoke-MenuItem 'Unsplit All'
        Wait-For 'fourth standalone selected' { Find-Named $window 'Fourth fixture, selected' } | Out-Null
        Invoke-Button 'First fixture'
        Wait-For 'first standalone selected' { Find-Named $window 'First fixture, selected' } | Out-Null
        $requests = $fixture.RequestCount('/first')
        $originalId = ((Read-Workspace).spaces | Where-Object { $_.name -eq 'Personal' }).selectedTabID
        Open-TabMenu 'First fixture, selected'
        Invoke-MenuItem 'Open in Split View'
        Wait-For 'original selected tab duplicated into its own split' {
            $results = $window.FindAll($descendants, [Windows.Automation.PropertyCondition]::new(
                [Windows.Automation.AutomationElement]::NameProperty, 'Split pane First fixture'))
            $results.Count -eq 2 -and $results[0].Current.ItemStatus -eq 'Selected' -and
                $fixture.RequestCount('/first') -eq $requests + 1
        } | Out-Null
        Wait-For 'original draft retained after duplication' {
            $edit = Find-FocusedPageField 'Draft'
            $edit -and $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq 'draft before switching'
        } | Out-Null
        $saved = (Read-Workspace).spaces | Where-Object { $_.name -eq 'Personal' }
        $group = $saved.splits | Where-Object { $originalId -in $_.tabIDs }
        if ($saved.selectedTabID -ne $originalId -or $group.tabIDs[0] -ne $originalId -or
            $group.tabIDs[1] -eq $originalId) {
            throw 'The selected tab and its duplicate were saved with the wrong identities.'
        }
        Wait-For 'the new right pane is an independent empty page' {
            $bounds = $window.Current.BoundingRectangle
            $condition = [Windows.Automation.AndCondition]::new(
                [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, 'Draft'),
                [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,
                    [Windows.Automation.ControlType]::Edit))
            foreach ($candidate in $window.FindAll($descendants, $condition)) {
                if ($candidate.Current.BoundingRectangle.X -gt $bounds.X + $bounds.Width / 2 -and
                    $candidate.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq '') {
                    return $true
                }
            }
        } | Out-Null
        Save-Capture 'split-command-duplicate'
        $report.checks.Add('Opening the selected tab in Split View retained its focus and draft and loaded one copy.')
        Request-WindowClose
        Wait-ForExit 'the Split command run'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($SplitOnly) {
        Navigate-Fixture "$origin/split-second" -NewTab
        Wait-For 'second fixture reached Chromium and its tab selected' {
            $fixture.RequestCount('/split-second') -gt 0 -and
                (Find-Named $window 'Second fixture, selected')
        } | Out-Null
        Focus-AvenWindow $window | Out-Null
        $second = Wait-For 'editable field in the second page' {
            Find-PageElement 'Second draft' ([Windows.Automation.ControlType]::Edit)
        }
        $second.SetFocus()
        Press 'second split draft'
        Open-TabMenu 'First fixture'
        Invoke-MenuItem 'Add to Essentials'
        Wait-For 'first tab placed in Essentials before splitting' {
            Find-Named $window 'Essential First fixture'
        } | Out-Null
        Invoke-Button 'Essential First fixture'
        Wait-For 'first page selected before creating split' {
            $essential = Find-Named $window 'Essential First fixture'
            $essential -and $essential.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Open-TabMenu 'Second fixture'
        Invoke-MenuItem 'Open in Split View'
        Wait-For 'selected second pane in the grouped sidebar row' {
            $pane = Find-Named $window 'Split pane Second fixture'
            $pane -and $pane.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        if ((Find-Named $window 'First fixture, selected') -or
            (Find-Named $window 'Second fixture, selected') -or
            (Find-Named $window 'Essential First fixture')) {
            throw 'The sidebar shows an independent tab row for a grouped pane.'
        }
        $first = Wait-For 'first Chromium renderer remains accessible in split' {
            Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        }
        $second = Wait-For 'second Chromium renderer remains accessible in split' {
            Find-PageElement 'Second draft' ([Windows.Automation.ControlType]::Edit)
        }
        if ($first.Current.BoundingRectangle.X -ge $second.Current.BoundingRectangle.X -or
            $first.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -cne 'draft before switching' -or
            $second.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -cne 'second split draft') {
            throw 'Side-by-side pages have the wrong order or lost their live drafts.'
        }
        Save-Capture 'split-side-by-side'
        $report.checks.Add('A Swift group replaced the two tab rows, and both live Chromium panes retained their pre-split drafts side by side.')

        $firstBounds = $first.Current.BoundingRectangle
        $secondBounds = $second.Current.BoundingRectangle
        $first.SetFocus()
        Wait-For 'native first page focus selects its grouped pane' {
            $pane = Find-Named $window 'Split pane First fixture'
            $pane -and $pane.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        $first = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        $second = Find-PageElement 'Second draft' ([Windows.Automation.ControlType]::Edit)
        if (!$first -or !$second -or $first.Current.BoundingRectangle -ne $firstBounds -or
            $second.Current.BoundingRectangle -ne $secondBounds) {
            throw 'Changing pane focus shifted the live renderer bounds.'
        }
        Press '{END} active'
        Wait-For 'keyboard edits only the focused first Chromium pane' {
            $first = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            $second = Find-PageElement 'Second draft' ([Windows.Automation.ControlType]::Edit)
            $first -and $second -and
                $first.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq 'draft before switching active' -and
                $second.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq 'second split draft'
        } | Out-Null
        Open-TabMenu 'Split pane First fixture'
        Invoke-MenuItem 'Stacked'
        Wait-For 'same live Chromium panes stacked in stable order' {
            $first = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            $second = Find-PageElement 'Second draft' ([Windows.Automation.ControlType]::Edit)
            $first -and $second -and
                ($second.Current.BoundingRectangle.Y - $first.Current.BoundingRectangle.Y) -gt 100
        } | Out-Null
        Save-Capture 'split-stacked'
        $report.checks.Add('Chromium focus changed the selected pane without resizing either page, keyboard input went only to that pane, and the native menu switched to stacked.')

        Request-WindowClose
        Wait-ForExit 'the split Workspace save'
        $process = Start-WorkspaceBrowser @()
        $window = Wait-BrowserWindow $process 'restored Split View window'
        $hwnd = Focus-AvenWindow $window
        Wait-For 'saved selected pane restored in its grouped sidebar row' {
            $pane = Find-Named $window 'Split pane First fixture'
            $pane -and $pane.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Wait-For 'saved stacked layout restored' {
            $first = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            $second = Find-PageElement 'Second draft' ([Windows.Automation.ControlType]::Edit)
            $first -and $second -and
                ($second.Current.BoundingRectangle.Y - $first.Current.BoundingRectangle.Y) -gt 100
        } | Out-Null
        Open-TabMenu 'Split pane Second fixture'
        Invoke-MenuItem 'Unsplit Tile'
        Wait-For 'both separate tab rows after detaching without closing' {
            $essential = Find-Named $window 'Essential First fixture'
            $essential -and $essential.Current.ItemStatus -eq 'Selected' -and
                (Find-Named $window 'Second fixture') -and
                !(Find-Named $window 'Split pane Second fixture')
        } | Out-Null
        $report.checks.Add('A clean relaunch restored both panes, stacking and focus. Unsplit preserved both tab identities.')
        Request-WindowClose
        Wait-ForExit 'the Split View run'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($FindOnly) {
        Press '^f'
        $find = Wait-For 'focused native Find field' {
            $fieldControl = Find-Named -Parent $window -Name 'Find in page' -Type ([Windows.Automation.ControlType]::Edit)
            if ($fieldControl -and $fieldControl.Current.HasKeyboardFocus) { $fieldControl }
        }
        $find.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('Juniper')
        Wait-For 'first of three Chromium matches' { Find-Named $window '1 of 3' } | Out-Null
        Save-Capture 'find-first-match'
        Press '{ENTER}'
        Wait-For 'second Chromium match' { Find-Named $window '2 of 3' } | Out-Null
        Press '+{ENTER}'
        Wait-For 'first match after Shift+Enter' { Find-Named $window '1 of 3' } | Out-Null
        Invoke-Button 'Find Previous'
        Wait-For 'previous match wraps to the last' { Find-Named $window '3 of 3' } | Out-Null
        Invoke-Button 'Find Next'
        Wait-For 'next match wraps to the first' { Find-Named $window '1 of 3' } | Out-Null
        $report.checks.Add('Find queried the real Chromium page and advanced or wrapped through three matches using keys and buttons.')

        $find = Find-Named -Parent $window -Name 'Find in page' -Type ([Windows.Automation.ControlType]::Edit)
        $find.SetFocus()
        $find.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('absent zyx')
        Wait-For 'zero matches for an absent term' { Find-Named $window '0 of 0' } | Out-Null
        $find.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('')
        Wait-For 'Find navigation disabled on empty query' {
            $next = Find-Named -Parent $window -Name 'Find Next' -Type ([Windows.Automation.ControlType]::Button)
            $next -and !$next.Current.IsEnabled
        } | Out-Null
        Press '{ESC}'
        Wait-For 'Find dismissed' {
            !(Find-Named -Parent $window -Name 'Find in page' -Type ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
        $draft = Wait-For 'retained draft and restored Chromium page' {
            Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        }
        if ($draft.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ne 'draft before switching') {
            throw 'Find changed the existing live-page form draft.'
        }
        $report.checks.Add('No-match and empty states updated Find controls, and Escape restored the live page with its draft.')
        Press '%{F4}'
        Wait-ForExit 'the Find run'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($ProfilesOnly) {
        Test-ProfileWorkflow
        Request-WindowClose
        Wait-ForExit 'the profile isolation run'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($OverlayMotionOnly) {
        $original = $window.Current.BoundingRectangle
        $cases = @(
            @{ name = 'move-only'; x = $original.X + 40; y = $original.Y + 36; width = $original.Width; height = $original.Height; flags = 21 },
            @{ name = 'resize-only'; x = $original.X; y = $original.Y; width = $original.Width * 0.9; height = $original.Height * 0.9; flags = 22 },
            @{ name = 'resize-again'; x = $original.X; y = $original.Y; width = $original.Width * 0.8; height = $original.Height * 0.8; flags = 22; click_to_dismiss = $true },
            @{ name = 'resize-without-overlay'; x = $original.X; y = $original.Y; width = $original.Width * 0.9; height = $original.Height * 0.9; flags = 22; page_only = $true }
        )
        $report.overlay_cases = [ordered]@{}
        foreach ($case in $cases) {
            $query = 'keep this command'
            if (!$case.page_only) {
                Press '^l'
                $fieldControl = Wait-CommandInput
                $fieldControl.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($query)
            }
            Capture-LiveOverlay "overlay-before-$($case.name)"
            if (![AvenTestDesktop]::SetWindowPos($hwnd, [IntPtr]::Zero,
                    [int]$case.x, [int]$case.y, [int]$case.width, [int]$case.height, $case.flags)) {
                throw "Could not change the Aven window for $($case.name)."
            }
            Wait-For "updated window geometry for $($case.name)" {
                $bounds = $window.Current.BoundingRectangle
                if ($case.name -eq 'move-only') {
                    [Math]::Abs($bounds.X - $original.X) -gt 10
                } else {
                    $bounds.Width -lt $original.Width - 10
                }
            } | Out-Null
            if (!$case.page_only) {
                $fieldControl = Wait-CommandInput
                if ($fieldControl.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -cne $query) {
                    throw "Moving or resizing changed the current command in $($case.name)."
                }
            }
            $painted = $true
            try { Capture-LiveOverlay "overlay-$($case.name)" } catch { $painted = $false }
            if (!$case.page_only) {
                if ($case.click_to_dismiss) {
                    $before = $fixture.RequestCount('/overlay-page-pointer')
                    $bounds = $window.Current.BoundingRectangle
                    $x = [int]($bounds.Right - 160)
                    $y = [int]($bounds.Bottom - 160)
                    if (![AvenTestDesktop]::OwnsPointerTarget($x, $y, $process.Id)) {
                        throw 'The command dimmer is covered by another window.'
                    }
                    Move-Pointer $x $y
                    [AvenTestDesktop]::Click()
                } else {
                    Press '{ESC}'
                }
                Wait-For 'overlay dismissed after motion' {
                    $element = [Windows.Automation.AutomationElement]::FocusedElement
                    (!$element -or $element.Current.ProcessId -ne $process.Id -or
                        $element.Current.Name -ne 'Search or Enter URL') -and
                        !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
                } | Out-Null
                Wait-For 'keyboard focus returned to the live Chromium window' {
                    [AvenTestDesktop]::ChromiumHasFocus($hwnd)
                } | Out-Null
            }
            Start-Sleep -Milliseconds 1000
            if ($case.click_to_dismiss -and $fixture.RequestCount('/overlay-page-pointer') -ne $before) {
                throw 'The outside click reached the underlying Chromium page.'
            }
            $restoredPaint = $true
            try { Capture-LiveOverlay "page-$($case.name)" } catch { $restoredPaint = $false }
            $edit = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            if ($edit) {
                $draftRetained = $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ceq 'draft before switching'
            } else {
                $fixture.ClearStorageMarkers()
                Press '{TAB}'
                Press '{END}x{BACKSPACE}'
                try {
                    Wait-StorageMarker '/overlay-draft' 'draft before switching'
                    $draftRetained = $true
                } catch { $draftRetained = $false }
            }
            $report.overlay_cases[$case.name] = @{
                overlaid = $painted
                after_dismissal = $restoredPaint
                draft_retained = [bool]$draftRetained
                chromium_children = @([AvenTestDesktop]::ChromiumGeometry($hwnd))
                chromium_ax_draft = [bool]$edit
            }
            if (![AvenTestDesktop]::SetWindowPos($hwnd, [IntPtr]::Zero,
                    [int]$original.X, [int]$original.Y, [int]$original.Width, [int]$original.Height, 20)) {
                throw 'Could not restore the disposable Aven window geometry.'
            }
        }
        Request-WindowClose
        Wait-ForExit 'the overlay motion diagnostic'
        if ($report.overlay_cases.Values | Where-Object { !$_.overlaid -or !$_.after_dismissal -or !$_.draft_retained }) {
            throw 'Chromium paint or the live draft was missing in at least one isolated overlay motion case.'
        }
        $report.checks.Add('Chromium pixels and the page draft survived separate move and resize operations, and the command retained its text and focus.')
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($TestLiveOverlay) {
        $draftBounds = $draft.Current.BoundingRectangle
        Press '^l'
        Wait-CommandInput | Out-Null
        if (@([AvenTestDesktop]::VisibleChromiumChildren($hwnd)).Count -eq 0) {
            throw 'The Chromium child is hidden underneath the command bar.'
        }
        Capture-LiveOverlay 'command-over-live-page'
        Move-Pointer ($draftBounds.X + $draftBounds.Width / 2) ($draftBounds.Y + $draftBounds.Height / 2)
        [AvenTestDesktop]::Click()
        Wait-For 'outside-click scrim dismissal' {
            !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
        $edit = Wait-For 'draft remains live after overlay' { Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit) }
        if ($edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -ne 'draft before switching') {
            throw 'The page lost its existing form draft while covered by the command bar.'
        }
        $report.checks.Add('The command overlay covered the visible Chromium child and intercepted the outside click without losing its live form draft.')

        Press '^l'
        $commandBefore = (Wait-CommandInput).Current.BoundingRectangle
        $windowBefore = $window.Current.BoundingRectangle
        $newWidth = [int]($windowBefore.Width * 0.9)
        $newHeight = [int]($windowBefore.Height * 0.9)
        if (![AvenTestDesktop]::SetWindowPos($hwnd, [IntPtr]::Zero, [int]($windowBefore.X + 40),
                [int]($windowBefore.Y + 36), $newWidth, $newHeight, 20)) {
            throw 'Could not move and resize the Aven window under its command overlay.'
        }
        Wait-For 'command panel follows the moved and resized window' {
            $field = Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)
            if ($field -and $field.Current.HasKeyboardFocus) {
                $bounds = $field.Current.BoundingRectangle
                $bounds.Width -lt $commandBefore.Width -and
                    [Math]::Abs($bounds.X - $commandBefore.X) -gt 10
            }
        } | Out-Null
        Capture-LiveOverlay 'command-overlay-moved'
        Press '{ESC}'
        Wait-For 'moved command overlay dismissed by Escape' {
            !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
        $report.checks.Add('The WinUI command overlay followed a moved and resized window, kept keyboard focus, and dismissed on Escape.')
    }

    Press '^t'
    $command = Wait-For 'focused new-tab command field' {
        $edit = Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)
        if ($edit -and $edit.Current.HasKeyboardFocus) { $edit }
    }
    Save-Capture 'command'
    Press "$origin/second"
    Press '{ENTER}'
    Wait-For 'second selected tab' { Find-Named $window 'Second fixture, selected' } | Out-Null
    Save-Capture 'two-tabs'
    $report.checks.Add('Ctrl+T focused the command bar and Enter opened the second live tab.')

    if ($TestNavigationShortcuts -or $ShortcutsOnly) {
        Wait-For 'new-tab command overlay dismissed before testing browser shortcuts' {
            !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
        Wait-For 'Chromium page field focused before keyboard shortcuts' {
            $field = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            if ($field -and !$field.Current.HasKeyboardFocus) { $field.SetFocus() }
            [AvenTestDesktop]::ChromiumHasFocus($hwnd)
        } | Out-Null
        Press '^1'
        Wait-For 'first sidebar tab selected by Ctrl+1' { Find-Named $window 'First fixture, selected' } | Out-Null
        Press '^9'
        Wait-For 'last sidebar tab selected by Ctrl+9' { Find-Named $window 'Second fixture, selected' } | Out-Null
        Press '^%{UP}'
        Wait-For 'previous sidebar tab selected' { Find-Named $window 'First fixture, selected' } | Out-Null
        Press '^%{DOWN}'
        Wait-For 'next sidebar tab selected' { Find-Named $window 'Second fixture, selected' } | Out-Null
        $report.checks.Add('WinUI and Chromium routed numbered and relative tab shortcuts through Swift sidebar selection.')
    }

    if ($ShortcutsOnly) {
        Open-FooterMenu
        Invoke-MenuItem ('New Space' + [char]0x2026)
        Name-WorkspaceItem 'Work'
        Wait-For 'new selected Work Space' {
            $space = Find-Named $window 'Space Work'
            $space -and $space.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Press '%1'
        Wait-For 'numbered Space shortcut selected Personal' {
            $space = Find-Named $window 'Space Personal'
            $space -and $space.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Press '^%{RIGHT}'
        Wait-For 'next Space selected by shortcut' {
            $space = Find-Named $window 'Space Work'
            $space -and $space.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Press '^%{LEFT}'
        Wait-For 'previous Space selected by shortcut' {
            $space = Find-Named $window 'Space Personal'
            $space -and $space.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        $report.checks.Add('Numbered and relative Space shortcuts switched between the two Swift Workspace Spaces.')
        Request-WindowClose
        Wait-ForExit 'the sidebar shortcuts run'
        $report.status = 'passed'
        $exitCode = 0
        exit 0
    }

    if ($TestRankedCommands) {
        Press '^t'
        $rankedInput = Wait-CommandInput
        $rankedInput.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('First fixture')
        $switch = Wait-For 'ranked open tab' {
            Find-Named -Parent $window -Name 'First fixture, Switch to Tab' -Type ([Windows.Automation.ControlType]::Button)
        }
        if ($switch.Current.ItemStatus -ne 'Selected') { Press '{DOWN}' }
        Wait-For 'selected ranked open tab' {
            $button = Find-Named -Parent $window -Name 'First fixture, Switch to Tab' -Type ([Windows.Automation.ControlType]::Button)
            $button -and $button.Current.ItemStatus -eq 'Selected'
        } | Out-Null
        Save-Capture 'ranked-open-tab'
        Press '{ENTER}'
        Wait-For 'first page selected by ranked open tab' { Find-Named $window 'First fixture, selected' } | Out-Null
        Wait-For 'first page draft preserved by ranked tab switch' {
            $edit = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
            $edit -and $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq 'draft before switching'
        } | Out-Null
        Invoke-Button 'Second fixture'
        Wait-For 'second page reselected after ranked test' { Find-Named $window 'Second fixture, selected' } | Out-Null
        $report.checks.Add('The Swift-ranked open-tab row was selectable by keyboard and Enter switched to its live browser.')
    }

    Invoke-Button 'First fixture'
    Wait-For 'first tab selected by its sidebar control' { Find-Named $window 'First fixture, selected' } | Out-Null
    Wait-For 'draft retained on the first page' {
        $edit = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        $edit -and $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq 'draft before switching'
    } | Out-Null
    $report.checks.Add('Switching through the sidebar preserved the live form draft.')

    $toggle = Wait-For 'sidebar toggle' {
        Find-Named -Parent $window -Name 'Hide Sidebar' -Type ([Windows.Automation.ControlType]::Button)
    }
    $toggleBounds = $toggle.Current.BoundingRectangle
    Move-Pointer ($toggleBounds.X + $toggleBounds.Width / 2) ($toggleBounds.Y + $toggleBounds.Height / 2)
    [AvenTestDesktop]::Click()
    Wait-For 'hidden sidebar after clicking the header toggle' {
        !(Find-Named $window 'Sidebar')
    } | Out-Null
    Save-Capture 'sidebar-hidden'
    $windowBounds = $window.Current.BoundingRectangle
    $client = [AvenTestDesktop+Point]::new()
    if (![AvenTestDesktop]::ClientToScreen($hwnd, [ref]$client)) {
        throw 'Could not locate the Aven client area.'
    }
    Move-Pointer ($client.X + $toggleBounds.Width / 8) ($client.Y + $windowBounds.Height / 2)
    Wait-For 'sidebar revealed on its edge' { Find-Named $window 'Sidebar' } | Out-Null
    Save-Capture 'sidebar-reveal'
    Move-Pointer ($windowBounds.X + $windowBounds.Width * 0.7) ($windowBounds.Y + $windowBounds.Height / 2)
    Wait-For 'sidebar hidden after leaving edge preview' { !(Find-Named $window 'Sidebar') } | Out-Null
    Press '^s'
    Wait-For 'sidebar pinned by Ctrl+S' { Find-Named $window 'Sidebar' } | Out-Null
    Wait-For 'live form draft after sidebar reveal and repin' {
        $edit = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        $edit -and $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq 'draft before switching'
    } | Out-Null
    $report.checks.Add('Clicking the native header toggle hid the sidebar, edge hover revealed it, and Ctrl+S repinned it without losing the form draft.')

    $sidebar = Wait-For 'sidebar' { Find-Named $window 'Sidebar' }
    $sidebarBounds = $sidebar.Current.BoundingRectangle
    $divider = Wait-For 'sidebar resize divider' { Find-Named $window 'Sidebar resize divider' }
    $dividerBounds = $divider.Current.BoundingRectangle
    $dividerX = $dividerBounds.X + $dividerBounds.Width / 2
    $dividerY = $dividerBounds.Y + $dividerBounds.Height / 2
    Move-Pointer $dividerX $dividerY
    Start-Sleep -Milliseconds 120
    [AvenTestDesktop]::PressPointer()
    try {
        Start-Sleep -Milliseconds 180
        for ($offset = 10; $offset -le 80; $offset += 10) {
            Start-Sleep -Milliseconds 60
            Move-Pointer ($dividerX + $offset) $dividerY
        }
        Wait-For 'wider sidebar after divider drag' {
            $sidebar.Current.BoundingRectangle.Width -gt ($sidebarBounds.Width + 30)
        } | Out-Null
    } finally { [AvenTestDesktop]::ReleasePointer() }
    $report.checks.Add('Dragging the divider widened the sidebar.')

    Press '^l'
    Wait-For 'focused location field' {
        $edit = Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)
        $edit -and $edit.Current.HasKeyboardFocus -and
            $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq "$origin/first"
    } | Out-Null
    Press '{ESC}'
    Wait-For 'dismissed command bar' { !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)) } | Out-Null
    $report.checks.Add('Ctrl+L showed the active URL and Escape dismissed the command bar.')

    Press '^t'
    Wait-For 'command bar before Ctrl+W' {
        Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)
    } | Out-Null
    Press '^w'
    Wait-For 'command bar dismissed before tab close' {
        !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)) -and
            (Find-Named $window 'First fixture, selected')
    } | Out-Null
    $report.checks.Add('Ctrl+W dismissed the command bar before closing a tab.')

    Invoke-Button 'Second fixture'
    Wait-For 'second tab selected again' { Find-Named $window 'Second fixture, selected' } | Out-Null
    Press '^w'
    Wait-For 'remaining tab selected after close' { Find-Named $window 'First fixture, selected' } | Out-Null
    $size = $window.Current.BoundingRectangle
    if (![AvenTestDesktop]::SetWindowPos($hwnd, [IntPtr]::Zero, 0, 0, [int]($size.Width * 0.75), [int]($size.Height * 0.75), 22)) {
        throw 'Could not resize the Aven window.'
    }
    Wait-For 'a smaller window' { $window.Current.BoundingRectangle.Width -lt $size.Width } | Out-Null
    Wait-For 'live page after resize' { Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit) } | Out-Null
    Save-Capture 'resized'
    $report.checks.Add('Ctrl+W selected the remaining tab, and the live page survived resize.')

    if ($TestRankedCommands) {
        Press '^t'
        $rankedInput = Wait-CommandInput
        $rankedInput.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('Second fixture')
        Wait-For 'ranked closed tab' {
            Find-Named -Parent $window -Name 'Second fixture, Closed Tab' -Type ([Windows.Automation.ControlType]::Button)
        } | Out-Null
        Save-Capture 'ranked-closed-tab'
        Invoke-Button 'Second fixture, Closed Tab'
        Wait-For 'closed-tab command restored the live page' {
            (Find-Named $window 'Second fixture, selected') -and
                (Find-PageElement 'Second fixture' ([Windows.Automation.ControlType]::Document)) -and
                !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
        } | Out-Null
        Press '^w'
        Wait-For 'first selected after closing the recovered tab' { Find-Named $window 'First fixture, selected' } | Out-Null
        $report.checks.Add('Closing an ordinary tab added its Swift-ranked closed-tab result, and selecting that result reopened the page.')
    }

    Invoke-Button 'New Tab'
    Wait-For 'new tab command bar' { Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit) } | Out-Null
    Press "$origin/second"
    Press '{ENTER}'
    Wait-For 'second live page before testing pointer close' {
        Find-PageElement 'Second fixture' ([Windows.Automation.ControlType]::Document)
    } | Out-Null
    if ($TestHoverClose) {
        $close = Wait-For 'second tab close control' {
            Find-Named -Parent $window -Name 'Close Second fixture' -Type ([Windows.Automation.ControlType]::Button)
        }
        Move-Pointer ($window.Current.BoundingRectangle.Right - 80) ($window.Current.BoundingRectangle.Bottom - 80)
        Start-Sleep -Milliseconds 120
        $target = $close.Current.BoundingRectangle
        $selected = Find-Named -Parent $window -Name 'Second fixture, selected' -Type ([Windows.Automation.ControlType]::Button)
        $row = $selected.Current.BoundingRectangle
        Move-Pointer ($row.X + $row.Width / 2) ($row.Y + $row.Height / 2)
        Start-Sleep -Milliseconds 250
        Move-Pointer ($target.X + $target.Width / 2) ($target.Y + $target.Height / 2)
        Start-Sleep -Milliseconds 250
        Save-Capture 'tab-hover'
        [AvenTestDesktop]::Click()
        Wait-For 'first tab selected after pointer close' { Find-Named $window 'First fixture, selected' } | Out-Null
        $report.checks.Add('The pointer revealed and activated the second tab close button.')
    } else {
        Invoke-Button 'Close Second fixture'
        Wait-For 'first tab selected after invoking the close control' {
            Find-Named $window 'First fixture, selected'
        } | Out-Null
        $report.checks.Add('The accessible close control closed the second tab.')
    }

    Press '^t'
    $protectedInput = Wait-For 'command bar before opening unsaved fixture' {
        $edit = Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)
        if ($edit -and $edit.Current.HasKeyboardFocus) { $edit }
    }
    $protectedInput.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue("$origin/protected")
    Wait-For 'complete protected fixture URL' {
        $edit = Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)
        $edit -and $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq "$origin/protected"
    } | Out-Null
    Invoke-Button 'Open URL'
    Wait-For 'selected protected tab' { Find-Named $window 'Unsaved fixture, selected' } | Out-Null
    $unsavedDraft = Wait-For 'editable protected draft' {
        Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
    }
    $unsavedDraft.SetFocus()
    Press 'unsaved work'
    Press '%{F4}'
    Wait-For 'before-unload prompt' { Find-Named $window 'Leave this page?' } | Out-Null
    Save-Capture 'close-veto'
    Invoke-Button 'Stay'
    Wait-For 'close prompt dismissed' { !(Find-Named $window 'Leave this page?') } | Out-Null
    Wait-For 'both tabs and unsaved input after veto' {
        $edit = Find-PageElement 'Draft' ([Windows.Automation.ControlType]::Edit)
        (Find-Named $window 'First fixture') -and
            (Find-Named $window 'Unsaved fixture, selected') -and $edit -and
            $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -eq 'unsaved work'
    } | Out-Null
    Press '^l'
    Wait-For 'normal browsing command after veto' {
        Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit)
    } | Out-Null
    Press '{ESC}'
    Wait-For 'command bar dismissed before closing again' {
        !(Find-Named -Parent $window -Name 'Search or Enter URL' -Type ([Windows.Automation.ControlType]::Edit))
    } | Out-Null
    $report.checks.Add('Vetoing the first unload prompt retained both live tabs and the protected draft, and restored command routing.')

    Press '%{F4}'
    Wait-For 'before-unload prompt on second close attempt' {
        Find-Named $window 'Leave this page?'
    } | Out-Null
    Invoke-Button 'Leave'
    Wait-ForExit 'Alt+F4'
    $report.checks.Add('Approving the second Alt+F4 attempt closed both live tabs and shut down cleanly.')

    if ($TestWorkspace) {
        $before = Read-Workspace
        $process = Start-WorkspaceBrowser @()
        $window = Wait-BrowserWindow $process 'Aven window after relaunch'
        Focus-AvenWindow $window | Out-Null
        Wait-For 'restored selected tab and second tab' {
            (Find-Named $window 'Unsaved fixture, selected') -and
                (Find-Named $window 'First fixture') -and
                (Find-Named $window 'Space Personal')
        } | Out-Null
        $after = Read-Workspace
        if ($after.spaces[0].id -ne $before.spaces[0].id -or
            $after.spaces[0].selectedTabID -ne $before.spaces[0].selectedTabID -or
            ($after.spaces[0].tabs.id -join ',') -ne ($before.spaces[0].tabs.id -join ',')) {
            throw 'Space identity, tab identity, or selection changed after relaunch.'
        }
        Invoke-Button 'First fixture'
        Wait-For 'first tab selected after relaunch' { Find-Named $window 'First fixture, selected' } | Out-Null
        Wait-For 'reopened first live page' {
            Find-PageElement 'First fixture' ([Windows.Automation.ControlType]::Document)
        } | Out-Null
        $report.checks.Add('Relaunch restored the Personal Space UUID and both saved tabs, including selected page and live navigation.')

        Open-TabMenu 'First fixture, selected'
        Invoke-MenuItem 'Add to Essentials'
        Open-TabMenu 'Unsaved fixture'
        Invoke-MenuItem 'Pin Tab'
        Open-FooterMenu
        Invoke-MenuItem ('New Folder' + [char]0x2026)
        Name-WorkspaceItem 'Project pins'
        Wait-For 'created folder' { Find-Named $window 'Project pins' } | Out-Null
        Open-TabMenu 'Unsaved fixture'
        Invoke-MenuItem 'Move to Project pins'
        Invoke-Button 'Project pins'
        Wait-For 'closed folder hides its projected tab' { !(Find-Named $window 'Unsaved fixture') } | Out-Null
        Invoke-Button 'Project pins'
        Wait-For 'expanded folder restores its projected tab' { Find-Named $window 'Unsaved fixture' } | Out-Null
        Save-Capture 'workspace-pins'
        $report.checks.Add('Tab context actions placed the first tab in Essentials and moved the second pinned tab to a collapsible folder.')

        Open-FooterMenu
        Invoke-MenuItem ('New Space' + [char]0x2026)
        Name-WorkspaceItem 'Work'
        Wait-For 'new selected Space and its empty view' {
            $space = Find-Named $window 'Space Work'
            $space -and $space.Current.ItemStatus -eq 'Selected' -and
                (Find-Named $window 'A little room to explore.')
        } | Out-Null
        Save-Capture 'workspace-empty-space'
        if ($TestNavigationShortcuts) {
            Press '%1'
        } else {
            Invoke-Button 'Space Personal'
        }
        Wait-For 'Personal Space restored through the footer' {
            $essential = Find-Named $window 'Essential First fixture'
            $selected = if ($essential) { $essential.Current.ItemStatus -eq 'Selected' } else {
                Find-Named $window 'First fixture, selected'
            }
            $selected -and (Find-Named $window 'Project pins')
        } | Out-Null
        $report.checks.Add('The footer created and selected Work, then returned to the Personal Space and its selected tab.')

        if ($TestNavigationShortcuts) {
            Press '^%{RIGHT}'
            Wait-For 'next Space selected by shortcut' {
                $selected = Find-Named $window 'Space Work'
                $selected -and $selected.Current.ItemStatus -eq 'Selected'
            } | Out-Null
            Press '^%{LEFT}'
            Wait-For 'previous Space selected by shortcut' {
                $selected = Find-Named $window 'Space Personal'
                $selected -and $selected.Current.ItemStatus -eq 'Selected'
            } | Out-Null
            $report.checks.Add('Numbered and relative Space shortcuts selected the Swift Workspace Space and kept its current tab.')
        }

        if ($TestSpaceStyle) {
            Open-TabMenu 'Personal'
            Invoke-MenuItem ('Edit Space' + [char]0x2026)
            Wait-For 'Space editor' { Find-AvenElement 'Edit Space' } | Out-Null
            if (Find-AvenElement 'Theme' ([Windows.Automation.ControlType]::Button)) {
                Invoke-AvenButton 'Theme'
                Invoke-AvenButton 'Dark'
                Invoke-AvenButton 'Aurora'
                Save-Capture 'space-style-editor'
                Invoke-AvenButton 'Save'
            } else {
                Select-ComboItem 'Appearance' 'Dark'
                Select-ComboItem 'Background' 'Aurora'
                Save-Capture 'space-style-editor'
                Invoke-Button 'Save'
            }
            Wait-For 'saved Dark Aurora style' {
                $personalStyle = (Read-Workspace).spaces | Where-Object { $_.name -eq 'Personal' }
                $personalStyle.theme.appearance -eq 'dark' -and $personalStyle.theme.gradient.hasThirdColor
            } | Out-Null
            Save-Capture 'space-style-dark-gradient'
            Invoke-Button 'Space Work'
            Wait-For 'Work selected with default style' {
                $selected = Find-Named $window 'Space Work'
                $selected -and $selected.Current.ItemStatus -eq 'Selected'
            } | Out-Null
            Save-Capture 'space-style-default'
            Invoke-Button 'Space Personal'
            Wait-For 'Personal restored after changing Spaces' {
                $selected = Find-Named $window 'Space Personal'
                $selected -and $selected.Current.ItemStatus -eq 'Selected'
            } | Out-Null
            $report.checks.Add('The native Space editor saved Dark and Aurora into Swift Workspace and restored the custom style after switching Spaces.')
        }

        if ($TestProfiles) { Test-ProfileWorkflow }
        Press '%{F4}'
        Wait-ForExit 'the relaunched Workspace quit'
        $saved = Read-Workspace
        $personal = $saved.spaces | Where-Object { $_.name -eq 'Personal' }
        $work = $saved.spaces | Where-Object { $_.name -eq 'Work' }
        $first = $personal.tabs | Where-Object { $_.title -eq 'First fixture' }
        $second = $personal.tabs | Where-Object { $_.title -eq 'Unsaved fixture' }
        $folder = $personal.folders | Where-Object { $_.name -eq 'Project pins' }
        $archivedOpenTabs = @($saved.archivedTabs | Where-Object { $_.url -in @("$origin/first", "$origin/protected") })
        if (!$work.id -or !$folder.id -or !$first.essential -or !$second.pinned -or
            $second.folderID -ne $folder.id -or $archivedOpenTabs.Count -ne 0) {
            throw 'The saved Workspace lost a Space, folder, or tab placement, or archived an open tab during quit.'
        }
        $report.checks.Add('The second quit saved Work, Essentials, and the pinned folder placement without archiving either open tab.')
    }
    $report.status = 'passed'
    $exitCode = 0
} catch {
    $report.error = $_.ToString()
    $report.location = $_.ScriptStackTrace
    if ($fixture -and $QuickViewOnly) {
        $report.quick_view_source_pointer = $fixture.RequestCount('/quick-source-pointer')
        $report.quick_view_source_shift = $fixture.RequestCount('/quick-source-shift')
        $report.quick_view_target_requests = $fixture.RequestCount('/quick-target')
    }
    if ($fixture -and ($TestProfiles -or $ProfilesOnly)) {
        $report.profile_redirect_source_requests = $fixture.RequestCount('/profile-redirect')
        $report.profile_cross_target_requests = $fixture.RequestCount('/profile-cross')
    }
    if ($fixture -and $DownloadsOnly) {
        $report.download_finished_requests = $fixture.RequestCount('/download-finished')
        $report.download_work_requests = $fixture.RequestCount('/download-work')
        $report.download_slow_requests = $fixture.RequestCount('/download-slow')
        $report.download_fixture_last_focus = $fixture.StorageMarker('download-focus')
        $report.download_files = @(Get-ChildItem -LiteralPath (Join-Path $fixtureProfileRoot 'Downloads') -Force -Recurse -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
    }
    try {
        if ($window) {
            $window.FindAll($descendants, [Windows.Automation.Condition]::TrueCondition) |
                ForEach-Object { '{0} {1} {2}' -f $_.Current.ControlType.ProgrammaticName,
                    $_.Current.Name, $_.Current.BoundingRectangle } |
                Set-Content -LiteralPath (Join-Path $run 'accessibility.txt') -Encoding utf8
        }
    } catch { $report.accessibility_error = $_.ToString() }
    try {
        if (!$WebsiteProfileSettingsOnly -and !$TestQuickViewRail -and !$SettingsAutomationOnly -and !$ArchiveAutomationOnly -and $process -and [AvenTestDesktop]::OwnsForeground($process.Id)) {
            Save-Capture 'failure'
        } elseif ($process) {
            $report.foreground_process = [AvenTestDesktop]::ForegroundProcess()
            $report.expected_foreground_process = $process.Id
        }
    } catch { $report.capture_error = $_.ToString() }
    Write-Host $report.error
} finally {
    if ($process -and !$process.HasExited) {
        & taskkill.exe /pid $process.Id /t /f | Out-Null
        $process.WaitForExit(3000) | Out-Null
    }
    if ($fixture) { $fixture.Dispose() }
    if ($unloadDestinationFixture) { $unloadDestinationFixture.Dispose() }
    if (Test-Path -LiteralPath $fixtureProfileRoot) {
        Remove-Item -LiteralPath $fixtureProfileRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
    $report.finished_utc = [DateTime]::UtcNow.ToString('o')
    $report | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding utf8
    Write-Host "$($report.status) $run"
}
exit $exitCode
