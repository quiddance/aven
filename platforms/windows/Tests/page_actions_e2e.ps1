param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$WindowCapture,
    [switch]$KeyboardReset,
    [switch]$TestOwnerActivation,
    [switch]$TestDevTools,
    [switch]$RequirePrimaryIsland,
    [string]$OutputRoot = (Join-Path $PSScriptRoot '..\..\..\.local\windows-e2e')
)

$ErrorActionPreference = 'Stop'
$exe = (Resolve-Path -LiteralPath $Executable).Path
$captureHelper = (Resolve-Path -LiteralPath $WindowCapture).Path
$fixtureProfileRoot = Join-Path ([IO.Path]::GetTempPath()) ('aven-page-actions-fixture-' + [Guid]::NewGuid().ToString('N'))
$run = Join-Path $OutputRoot (([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')) + '-windows-page-actions')
New-Item -ItemType Directory -Path $fixtureProfileRoot,$run | Out-Null
$report = [ordered]@{ executable=$exe; status='failed'; architecture=$env:PROCESSOR_ARCHITECTURE
    started_utc=[DateTime]::UtcNow.ToString('o')
    checks=[Collections.Generic.List[string]]::new(); captures=[Collections.Generic.List[object]]::new()
    keyboard_activation=[Collections.Generic.List[string]]::new(); keyboard_reset=[bool]$KeyboardReset
    owner_activation=[bool]$TestOwnerActivation
    popup_windows=[Collections.Generic.List[object]]::new(); hashes=[ordered]@{} }
$main = [IntPtr]::Zero
$process = $null
$fixture = $null
try {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
    Add-Type @'
using System;
using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;

public sealed class PageActionsFixture : IDisposable {
    private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
    private int requests, clicks;
    public int DocumentRequests { get { return System.Threading.Interlocked.CompareExchange(ref requests, 0, 0); } }
    public int Clicks { get { return System.Threading.Interlocked.CompareExchange(ref clicks, 0, 0); } }
    private readonly ConcurrentDictionary<string,string> beacons = new ConcurrentDictionary<string,string>();
    public PageActionsFixture() { listener.Start(); Task.Run((Action)Serve); }
    public int Port { get { return ((IPEndPoint)listener.LocalEndpoint).Port; } }
    public string Data(string path) { string value; return beacons.TryGetValue(path, out value) ? value : null; }
    private void Serve() {
        while (true) {
            TcpClient client;
            try { client = listener.AcceptTcpClient(); }
            catch (SocketException) { return; }
            catch (ObjectDisposedException) { return; }
            using (client) {
                var stream = client.GetStream();
                try {
                    var buffer = new byte[4096];
                    var request = Encoding.ASCII.GetString(buffer, 0, stream.Read(buffer, 0, buffer.Length));
                    var bits = request.Split(' ');
                    if (bits.Length < 3 || bits[0] != "GET") continue;
                    string path = bits[1];
                    if (path.StartsWith("/state/", StringComparison.Ordinal)) {
                        var query = path.IndexOf('?');
                        if (query > 0) beacons[path.Substring(0, query)] = Uri.UnescapeDataString(path.Substring(query + 1));
                    }
                    if (path == "/page-click") System.Threading.Interlocked.Increment(ref clicks);
                    bool document = path == "/actions";
                    if (document) System.Threading.Interlocked.Increment(ref requests);
                    var body = "<!doctype html><title>Page Actions fixture</title><style>body{font:24px system-ui;padding:55px;background:#eef1f7;}input{font:inherit}.marker{position:fixed;left:40px;bottom:30px;width:55px;height:55px;background:#286ba1}</style><h1>Page Actions fixture</h1><label>Draft <input aria-label='Page Actions draft'></label><div class=marker></div>" +
                        "<script>function report(){fetch('/state/viewport?'+innerWidth+'%7C'+devicePixelRatio)} report();addEventListener('resize',report);addEventListener('click',e=>{if(e.isTrusted&&e.pointerType==='mouse'&&e.button===0&&e.detail>0)fetch('/page-click',{cache:'no-store'});});document.querySelector('input').addEventListener('keydown',e=>{if(e.isTrusted&&e.key.length===1)fetch('/state/draft-key?'+encodeURIComponent(e.key),{cache:'no-store'});});</script>";
                    var output = document ? Encoding.UTF8.GetBytes(body) : new byte[0];
                    var header = Encoding.ASCII.GetBytes("HTTP/1.1 " + (output.Length > 0 ? "200 OK" : "204 No Content") + "\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: " + output.Length + "\r\n\r\n");
                    stream.Write(header, 0, header.Length); stream.Write(output, 0, output.Length);
                } catch (System.IO.IOException) {}
            }
        }
    }
    public void Dispose() { listener.Stop(); }
}
public static class PageActionsNative {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int left, top, right, bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct Gui {
        public uint size, flags; public IntPtr active, focus, capture, menu, move, caret;
        public Rect caretBounds;
    }
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd);
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int x, y; }
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hwnd, out Rect client);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect frame);
    [DllImport("user32.dll")] static extern int GetWindowRgn(IntPtr hwnd, IntPtr region);
    [DllImport("gdi32.dll")] static extern IntPtr CreateRectRgn(int a,int b,int c,int d);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr region);
    [DllImport("gdi32.dll")] static extern bool PtInRegion(IntPtr region,int x,int y);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr hwnd, ref Point point);
    [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x,int y,int width,int height,uint flags);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] private static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    public static Point ClientPoint(IntPtr window, int x, int y) {
        var p = new Point { x=x, y=y };
        if (!ClientToScreen(window, ref p)) throw new InvalidOperationException("Could not read fixture renderer coordinates.");
        return p;
    }
    public static bool ClickOwned(IntPtr parent, uint pid, Point point) {
        if (!ForegroundOwned(parent,pid) || !Owned(WindowFromPoint(point), pid) ||
            !SetCursorPos(point.x, point.y) || !ForegroundOwned(parent,pid) ||
            !Owned(WindowFromPoint(point), pid)) return false;
        mouse_event(2,0,0,0,UIntPtr.Zero);
        mouse_event(4,0,0,0,UIntPtr.Zero);
        return true;
    }
    public static bool ForegroundOwned(IntPtr parent, uint pid) {
        var active = GetForegroundWindow();
        return Owned(active,pid) && (active == parent || GetAncestor(active,3) == parent);
    }
    public static Rect Client(IntPtr window) {
        Rect rect; GetClientRect(window, out rect); return rect;
    }
    public static Rect Frame(IntPtr window) {
        Rect rect; GetWindowRect(window, out rect); return rect;
    }
    public static int[] RegionAt(IntPtr window, Point[] points) {
        var bounds = Frame(window);
        var region = CreateRectRgn(0,0,0,0);
        if (region == IntPtr.Zero) throw new InvalidOperationException("Could not read the fixture window region.");
        try {
            var values = new int[points.Length+1];
            values[0] = GetWindowRgn(window,region);
            if (values[0] != 0)
                for (int i=0;i<points.Length;i++)
                    values[i+1] = PtInRegion(region,points[i].x-bounds.left,points[i].y-bounds.top) ? 1 : 0;
            return values;
        } finally { DeleteObject(region); }
    }
    [DllImport("user32.dll")] public static extern bool IsChild(IntPtr owner, IntPtr child);
    [DllImport("kernel32.dll", SetLastError=true)] private static extern uint WaitForSingleObject(IntPtr process, uint timeout);
    public static Task<Tuple<uint,long>> ObserveExit(IntPtr process, uint timeout) {
        return Task.Run(() => {
            uint result = WaitForSingleObject(process, timeout);
            return Tuple.Create(result, System.Diagnostics.Stopwatch.GetTimestamp());
        });
    }
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool GetGUIThreadInfo(uint thread, ref Gui info);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint process);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr wparam, IntPtr lparam);
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    public delegate bool ListWindow(IntPtr candidate, IntPtr parameter);
    [DllImport("user32.dll")] public static extern bool EnumWindows(ListWindow callback, IntPtr parameter);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr owner, ListWindow callback, IntPtr parameter);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr hwnd, StringBuilder name, int count);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr hwnd, StringBuilder name, int count);
    public static string Title(IntPtr hwnd) {
        var text = new StringBuilder(256); GetWindowText(hwnd,text,text.Capacity); return text.ToString();
    }
    public static string ClassName(IntPtr hwnd) {
        var text = new StringBuilder(256); GetClassName(hwnd,text,text.Capacity); return text.ToString();
    }
    public static IntPtr[] OwnedWindows(uint expected) {
        var windows = new System.Collections.Generic.List<IntPtr>();
        EnumWindows(delegate(IntPtr candidate, IntPtr ignored) {
            if (Owned(candidate,expected)) windows.Add(candidate);
            return true;
        },IntPtr.Zero);
        return windows.ToArray();
    }
    public static IntPtr[] Children(IntPtr owner) {
        var windows = new System.Collections.Generic.List<IntPtr>();
        EnumChildWindows(owner,delegate(IntPtr candidate, IntPtr ignored) {
            windows.Add(candidate); return true;
        },IntPtr.Zero);
        return windows.ToArray();
    }
    public static bool Owned(IntPtr hwnd, uint expected) {
        uint process;
        return IsWindow(hwnd) && GetWindowThreadProcessId(hwnd, out process) != 0 && process == expected;
    }
    public static IntPtr Focus(IntPtr hwnd) {
        uint process;
        var info = new Gui(); info.size = (uint)Marshal.SizeOf(typeof(Gui));
        var thread = GetWindowThreadProcessId(hwnd, out process);
        return thread != 0 && GetGUIThreadInfo(thread, ref info) ? info.focus : IntPtr.Zero;
    }
}
'@
    [PageActionsNative]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
    $fixture = [PageActionsFixture]::new()
    $url = 'http://127.0.0.1:{0}/actions' -f $fixture.Port
    foreach ($file in @('AvenPrototype.exe','AvenPrototype.dll','AvenWinUI.dll','AvenCoreDesktopBridge.dll')) {
        $report.hashes[$file] = (Get-FileHash -LiteralPath (Join-Path (Split-Path $exe) $file)).Hash
    }
    $process = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) `
        -ArgumentList @('--force-renderer-accessibility', ('--user-data-dir="' + $fixtureProfileRoot + '"'), $url) -PassThru
    $report.pid = $process.Id
    function Wait-Result([string]$Name, [scriptblock]$Read, [switch]$AllowTimeout) {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ($process.HasExited) { throw "The exact Aven fixture exited before $Name ($($process.ExitCode))." }
            try { $value = & $Read }
            catch [Windows.Automation.ElementNotAvailableException] { $value = $null }
            if ($value) { return $value }
            Start-Sleep -Milliseconds 100
        } while ($clock.Elapsed.TotalSeconds -lt 12)
        if (!$AllowTimeout) { throw "Timed out waiting for $Name." }
    }
    function OwnsProcess([IntPtr]$Target) {
        $record = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$($process.Id)"
        $record -and $record.ExecutablePath -ieq $exe -and $record.CommandLine.Contains($fixtureProfileRoot) -and
            [PageActionsNative]::Owned($Target,$process.Id)
    }
    function Element([IntPtr]$Target, [string]$Name, [switch]$Invokable) {
        if (![PageActionsNative]::Owned($Target,$process.Id)) { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
        $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Name)
        $roots = @($root)
        foreach ($popup in [PageActionsNative]::OwnedWindows($process.Id)) {
            if ($popup -ne $Target -and [PageActionsNative]::IsWindowVisible($popup) -and
                [PageActionsNative]::GetAncestor($popup,3) -eq $Target) {
                $roots += [Windows.Automation.AutomationElement]::FromHandle($popup)
            }
        }
        foreach ($scope in $roots) {
            $items = $scope.FindAll([Windows.Automation.TreeScope]::Subtree,$condition)
            foreach ($item in $items) {
                $pattern = $null
                if (!$item.Current.IsOffscreen -and
                    (!$Invokable -or $item.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern))) {
                    return $item
                }
            }
        }
    }
    function Capture([IntPtr]$Target,[string]$Phase,[int]$Marker = -1,[switch]$DevTools) {
        if (!(OwnsProcess $Target) -or ($DevTools -and [PageActionsNative]::Title($Target) -cnotmatch '^DevTools\b') -or
            (!$DevTools -and [PageActionsNative]::GetAncestor($Target,3) -ne $main)) {
            throw 'Aven capture target ownership changed.'
        }
        $file = Join-Path $fixtureProfileRoot "$Phase.bmp"
        $message = & $captureHelper $Target.ToInt64() $process.Id $exe $file
        if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $file)) { throw "Owned capture failed: $message" }
        $image = [Drawing.Bitmap]::new($file)
        try {
            $pixels = 0
            for ($y=4; $y -lt $image.Height-4; $y+=8) {
                for ($x=4; $x -lt $image.Width-4; $x+=8) {
                    if (($image.GetPixel($x,$y).ToArgb() -band 0xffffff) -eq $Marker) { $pixels++ }
                }
            }
            $image.Save((Join-Path $run "$Phase.png"),[Drawing.Imaging.ImageFormat]::Png)
            $report.captures.Add(@{ phase=$Phase; hwnd=$Target.ToInt64(); marker_pixels=$pixels; message=$message })
            if ($Marker -ge 0 -and $pixels -lt 8) { throw "Expected live Chromium paint in $Phase." }
        } finally { $image.Dispose() }
    }
    function Record-Popup([string]$Phase) {
        $focus = [Windows.Automation.AutomationElement]::FocusedElement
        $index = 0
        foreach ($hwnd in [PageActionsNative]::OwnedWindows($process.Id)) {
            if (![PageActionsNative]::IsWindowVisible($hwnd) -or !(OwnsProcess $hwnd)) { continue }
            $class = [PageActionsNative]::ClassName($hwnd)
            $owner = [PageActionsNative]::GetAncestor($hwnd,3)
            $record = @{ phase=$Phase; hwnd=$hwnd.ToInt64(); root_owner=$owner.ToInt64(); class=$class }
            if ($focus -and $focus.Current.ProcessId -eq $process.Id) {
                $record.focus = $focus.Current.Name
                $record.focus_hwnd = $focus.Current.NativeWindowHandle
            }
            if ($hwnd -ne $main -and $owner -eq $main -and $class -ne 'AvenCommandScrim') {
                try { Capture $hwnd "$Phase-popup-$index" } catch { $record.capture_error = $_.Exception.Message }
                $index++
            }
            $report.popup_windows.Add($record)
        }
    }
    function Close-Owned([IntPtr]$Target) {
        if (!(OwnsProcess $Target) -or
            ![PageActionsNative]::PostMessage($Target,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) {
            throw 'Owned close request failed.'
        }
    }
    function Invoke-Owned([IntPtr]$Target,[string]$Label) {
        if (!(OwnsProcess $Target)) { throw 'Automation target ownership changed.' }
        $button = Wait-Result $Label { Element $Target $Label -Invokable }
        $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    }
    function Find-Window([string]$Title) {
        foreach ($hwnd in [PageActionsNative]::OwnedWindows($process.Id)) {
            if ([PageActionsNative]::IsWindowVisible($hwnd) -and
                [PageActionsNative]::Title($hwnd) -ceq $Title -and (OwnsProcess $hwnd)) {
                return $hwnd
            }
        }
    }
    function Owns-Foreground([IntPtr]$Target) {
        (OwnsProcess $Target) -and [PageActionsNative]::ForegroundOwned($Target,$process.Id)
    }
    function Send-OwnedKeys([IntPtr]$Target,[string]$Keys) {
        if (!(Owns-Foreground $Target)) { throw 'Aven lost the foreground before keyboard input.' }
        [Windows.Forms.SendKeys]::SendWait($Keys)
        $report.keyboard_activation.Add($Keys)
    }
    function Activate-Owned([IntPtr]$From,[IntPtr]$Target) {
        if (!(Owns-Foreground $From) -or !(OwnsProcess $Target) -or
            ![PageActionsNative]::SetForegroundWindow($Target)) {
            throw 'Windows did not allow activation between the two exact Aven fixture windows.'
        }
        Wait-Result 'switched Aven fixture foreground' { Owns-Foreground $Target } | Out-Null
    }
    function Chromium([IntPtr]$Root) {
        foreach ($page in [PageActionsNative]::Children($Root)) {
            if ([PageActionsNative]::Owned($page,$process.Id) -and
                [PageActionsNative]::GetParent($page) -eq $Root -and
                [PageActionsNative]::ClassName($page) -eq 'CefBrowserWindow') {
                return $page
            }
        }
    }
    function Browser-Focus([IntPtr]$Root,[IntPtr]$Page) {
        if (!(Owns-Foreground $Root) -or !(OwnsProcess $Page) -or
            [PageActionsNative]::GetParent($Page) -ne $Root) { return $false }
        $focus = [PageActionsNative]::Focus($Root)
        $focus -eq $Page -or [PageActionsNative]::IsChild($Page,$focus)
    }
    function Value($Control) {
        $Control.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
    }
    function Button([string]$Label) {
        Wait-Result $Label { Element $main $Label -Invokable }
    }
    function ZoomValue([int]$Percent) {
        Wait-Result "$Percent percent zoom" { Element $main "Reset Zoom, $Percent%" } | Out-Null
    }
    function Reset-Zoom($Reset) {
        if ($KeyboardReset) {
            if (!(Owns-Foreground $main)) { throw 'The main browser lost foreground before Reset Zoom focus.' }
            $Reset.SetFocus()
            Wait-Result 'Reset Zoom keyboard focus' { $Reset.Current.HasKeyboardFocus } | Out-Null
            Send-OwnedKeys $main ' '
        } else {
            $Reset.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        }
    }
    function Viewport {
        $data = $fixture.Data('/state/viewport')
        if ($data -match '^(\d+)\|([0-9.]+)$') {
            @{ width=[int]$matches[1]; scale=[double]::Parse($matches[2],[Globalization.CultureInfo]::InvariantCulture) }
        }
    }
    function Open-PageActions([switch]$Keyboard) {
        $anchor = Button 'Page Actions'
        if (!$anchor.Current.IsEnabled) { throw 'Page Actions should be enabled for the current committed document.' }
        if ($Keyboard) {
            if (!(Owns-Foreground $main)) { throw 'The main browser lost foreground.' }
            $anchor.SetFocus()
            Wait-Result 'Page Actions button keyboard focus' { $anchor.Current.HasKeyboardFocus } | Out-Null
            Send-OwnedKeys $main ' '
        } else {
            $anchor.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        }
        Wait-Result 'focused native zoom control' {
            $focus = [Windows.Automation.AutomationElement]::FocusedElement
            if ($focus -and $focus.Current.ProcessId -eq $process.Id -and
                $focus.Current.Name -eq 'Zoom In' -and (Owns-Foreground $main)) { $focus }
        } | Out-Null
        $anchor
    }
    function Assert-ToolReturn {
        Wait-Result 'the Aven tool closed and the main browser resumed' {
            [PageActionsNative]::GetForegroundWindow() -eq $main -and (Chromium $main) -eq $mainPage -and
                !(Element $main 'Zoom In') -and [PageActionsNative]::IsWindowVisible($mainPage)
        } | Out-Null
        $field = Wait-Result 'the original live Chromium draft' { Element $mainPage 'Page Actions draft' }
        if ((Value $field) -cne 'draft survives page zoom' -or $fixture.DocumentRequests -ne 1) {
            throw 'The Page Action changed the original draft or reloaded the document.'
        }
    }
    function DevTools-Window {
        Wait-Result 'a separate live Chromium DevTools window' {
            $hwnd = [PageActionsNative]::GetForegroundWindow()
            if ($hwnd -ne $main -and (OwnsProcess $hwnd) -and
                [PageActionsNative]::IsWindowVisible($hwnd) -and
                [PageActionsNative]::Title($hwnd) -ceq "DevTools - $inspectedPage" -and
                ((Element $hwnd 'Elements') -or (Element $hwnd 'Console'))) { $hwnd }
        }
    }
    function Close-DevToolsAndVerifyInput([IntPtr]$Tools,[string]$Key) {
        Close-Owned $Tools
        Wait-Result 'the exact DevTools window is gone' { ![PageActionsNative]::IsWindow($Tools) } | Out-Null
        Assert-ToolReturn
        Wait-Result 'renderer focus returns without test intervention' {
            [PageActionsNative]::GetForegroundWindow() -eq $main -and (Browser-Focus $main $mainPage)
        } | Out-Null
        Send-OwnedKeys $main $Key
        Wait-Result 'trusted native key reached the same live draft' {
            $fixture.Data('/state/draft-key') -ceq $Key -and
                (Value $draft) -ceq ('draft survives page zoom' + $Key) -and
                $fixture.DocumentRequests -eq 1
        } | Out-Null
        if ([PageActionsNative]::GetForegroundWindow() -ne $main -or !(Browser-Focus $main $mainPage)) {
            throw 'The original draft lost native focus after typing.'
        }
        Send-OwnedKeys $main '{BACKSPACE}'
        Wait-Result 'original draft text after removing the test key' {
            (Value $draft) -ceq 'draft survives page zoom'
        } | Out-Null
    }

    $main = Wait-Result 'main native window' { Find-Window 'Aven' }
    $report.main_class = [PageActionsNative]::ClassName($main)
    if ($RequirePrimaryIsland -and $report.main_class -cne 'AvenPrimaryIslandWindow') {
        throw 'The browser used its fallback window rather than the primary Island.'
    }
    $mainPage = Wait-Result 'live Chromium renderer' { Chromium $main }
    $draft = Wait-Result 'Chromium draft' { Element $mainPage 'Page Actions draft' }
    $pattern = [Windows.Automation.ValuePattern]::Pattern
    $draft.GetCurrentPattern($pattern).SetValue('draft survives page zoom')
    $base = Wait-Result 'unzoomed viewport reported by the live page' { Viewport }
    $report.viewport = @{ original=$base }
    Wait-Result 'exact app foreground' { Owns-Foreground $main } | Out-Null
    Open-PageActions -Keyboard | Out-Null
    Record-Popup 'page-actions-open'
    ZoomValue 100
    Wait-Result 'Swift HTTP connection wording' {
        Element $main 'Connection is not secure'
    } | Out-Null
    Capture -Target $main -Phase 'page-actions-open' -Marker 0x286ba1
    Invoke-Owned $main 'Zoom In'
    $up = Wait-Result 'Chromium viewport shrinks on zoom in' {
        $size = Viewport
        if ($size.width -lt $base.width -and $size.scale -gt $base.scale) { $size }
    }
    $report.viewport.zoom_in = $up
    $reset = Wait-Result 'active native Reset Zoom' {
        foreach ($candidate in @('Reset Zoom, 110%','Reset Zoom, 125%','Reset Zoom, 120%')) {
            $button = Element $main $candidate -Invokable
            if ($button -and $button.Current.IsEnabled) { return $button }
        }
    }
    Reset-Zoom $reset
    ZoomValue 100
    Wait-Result 'Chromium viewport reset' {
        $size = Viewport
        $size.width -eq $base.width -and $size.scale -eq $base.scale
    } | Out-Null
    $report.viewport.reset = Viewport
    Invoke-Owned $main 'Zoom Out'
    $down = Wait-Result 'Chromium viewport expands on zoom out' {
        $size = Viewport
        if ($size.width -gt $base.width -and $size.scale -lt $base.scale) { $size }
    }
    $report.viewport.zoom_out = $down
    $reset = Wait-Result 'available lower native zoom percentage' {
        foreach ($candidate in @('Reset Zoom, 90%','Reset Zoom, 80%','Reset Zoom, 83%')) {
            $button = Element $main $candidate -Invokable
            if ($button -and $button.Current.IsEnabled) { return $button }
        }
    }
    Reset-Zoom $reset
    ZoomValue 100
    if ((Value $draft) -cne 'draft survives page zoom' -or $fixture.DocumentRequests -ne 1) {
        throw 'Zoom changed the live draft or reloaded the page.'
    }
    $report.checks.Add('The native Page Actions panel opened from the keyboard and changed the live Chromium viewport and reset to 100 percent, preserving the draft and one request.')

    Send-OwnedKeys $main '{ESC}'
    Wait-Result 'Escape dismisses Page Actions and restores Chromium focus' {
        !(Element $main 'Zoom In') -and (Browser-Focus $main $mainPage)
    } | Out-Null
    $report.checks.Add('Escape closed Page Actions and returned native keyboard focus to the original Chromium page.')
    if ($TestDevTools) {
        if ([PageActionsNative]::GetForegroundWindow() -ne $main -or !(Browser-Focus $main $mainPage)) {
            throw 'The exact regular Chromium page lost focus before the tool test.'
        }
        $draft.SetFocus()
        Wait-Result 'draft selected before opening Developer Tools' {
            $draft.Current.HasKeyboardFocus -and (Browser-Focus $main $mainPage)
        } | Out-Null
        Send-OwnedKeys $main '{END}'
        Open-PageActions | Out-Null
        if (Element $main 'Print' -Invokable) { throw 'The unverified Print action is visible.' }
        Invoke-Owned $main 'Developer Tools'
        $inspectedPage = ([uri]$url).Authority + ([uri]$url).AbsolutePath
        $tools = DevTools-Window
        $report.devtools = @{ hwnd=$tools.ToInt64(); class=[PageActionsNative]::ClassName($tools)
            title=[PageActionsNative]::Title($tools); closed=$false }
        Capture $tools 'chromium-devtools' -DevTools
        Close-DevToolsAndVerifyInput $tools 'z'
        $report.devtools.closed = $true
        $report.devtools.trusted_page_key = $fixture.Data('/state/draft-key')
        Capture -Target $main -Phase 'page-actions-after-devtools' -Marker 0x286ba1
        $report.checks.Add('The Page Actions inspector closed and the original renderer received a trusted native key in its retained draft without another document request.')
        Send-OwnedKeys $main '{F12}'
        $tools = DevTools-Window
        Close-DevToolsAndVerifyInput $tools 'j'
        $report.devtools.trusted_f12_page_key = $fixture.Data('/state/draft-key')
        $report.checks.Add('F12 reused the same Chromium inspector route and normal close returned native keyboard input to the original draft.')
    }
    $dpi = [PageActionsNative]::GetDpiForWindow($main)
    $frame = [PageActionsNative]::Frame($main)
    if (!(OwnsProcess $main) -or ![PageActionsNative]::SetWindowPos($main,[IntPtr]::Zero,0,0,
            [int](560 * $dpi / 96),($frame.bottom - $frame.top),0x16)) {
        throw 'Could not apply the minimum-width resize to the exact fixture window.'
    }
    Wait-Result 'native 560 DIP width' {
        $bounds = [PageActionsNative]::Frame($main)
        [Math]::Abs(($bounds.right - $bounds.left) * 96 / $dpi - 560) -lt 2
    } | Out-Null
    $anchor = Open-PageActions
    $minus = Button 'Zoom Out'
    $plus = Button 'Zoom In'
    $bounds = [PageActionsNative]::Frame($main)
    $controls = @($anchor,$minus,$plus)
    if ($TestDevTools) { $controls += (Button 'Developer Tools') }
    foreach ($control in $controls) {
        $box = $control.Current.BoundingRectangle
        if ($box.Left -lt $bounds.left -or $box.Right -gt $bounds.right -or $box.Width -le 0) {
            throw 'Page Actions clipped at the minimum width.'
        }
    }
    Record-Popup 'page-actions-min-width'
    Capture -Target $main -Phase 'page-actions-min-width' -Marker 0x286ba1
    Send-OwnedKeys $main '{ESC}'
    Wait-Result 'narrow dismissal returns to browser' { Browser-Focus $main $mainPage } | Out-Null
    if ((Value $draft) -cne 'draft survives page zoom' -or $fixture.DocumentRequests -ne 1) {
        throw 'Narrow view changed the original renderer contents.'
    }
    $report.checks.Add('At 560 DIPs the slider anchor and zoom buttons remained inside the native window, with a painted live page and its draft.')

    Open-PageActions | Out-Null
    Invoke-Owned $main 'Aven Menu'
    Wait-Result 'title menu replaces Page Actions' {
        (Element $main 'New Window') -and !(Element $main 'Zoom In')
    } | Out-Null
    Send-OwnedKeys $main '{ESC}'
    Wait-Result 'Aven menu dismisses' { !(Element $main 'New Window') } | Out-Null
    Open-PageActions | Out-Null
    ZoomValue 100
    Send-OwnedKeys $main '{ESC}'
    Wait-Result 'reopened Page Actions restores Chromium focus' {
        !(Element $main 'Zoom In') -and (Browser-Focus $main $mainPage)
    } | Out-Null
    $report.checks.Add('Opening the native Aven title menu closed Page Actions. Page Actions reopened with the current page and returned focus on Escape.')
    if ($TestOwnerActivation) {
        Invoke-Owned $main 'Aven Menu'
        Invoke-Owned $main 'New Window'
        $other = Wait-Result 'separate Aven child fixture' {
            Find-Window ('Aven ' + [char]0x2014 + ' New Window')
        }
        Wait-Result 'child fixture foreground' { Owns-Foreground $other } | Out-Null
        Activate-Owned $other $main
        if ($TestDevTools) {
            Open-PageActions | Out-Null
            Invoke-Owned $main 'Developer Tools'
            $tools = DevTools-Window
            Activate-Owned $tools $other
            Close-Owned $tools
            Wait-Result 'background inspector retires with the child still active' {
                ![PageActionsNative]::IsWindow($tools) -and
                    [PageActionsNative]::GetForegroundWindow() -eq $other
            } | Out-Null
            if ((Chromium $main) -ne $mainPage -or
                (Value $draft) -cne 'draft survives page zoom' -or $fixture.DocumentRequests -ne 1) {
                throw 'Closing a background inspector changed the original live page.'
            }
            $report.devtools.background_close_kept_child_foreground = $true
            $report.checks.Add('Closing the background inspector left the other Aven window in foreground and preserved the original draft.')
            Activate-Owned $other $main
        }
        Open-PageActions -Keyboard | Out-Null
        Activate-Owned $main $other
        Wait-Result 'activation away dismisses Page Actions' {
            !(Element $main 'Zoom In') -and (Owns-Foreground $other)
        } | Out-Null
        Close-Owned $other
        Wait-Result 'child closed and original retained' {
            ![PageActionsNative]::IsWindow($other) -and (Owns-Foreground $main) -and
                (Value $draft) -ceq 'draft survives page zoom'
        } | Out-Null
        $report.checks.Add('Activating a separate native Aven window dismissed Page Actions. Closing that window returned to the original live draft.')
    }
    $viewport = [PageActionsNative]::Client($mainPage)
    $point = [PageActionsNative]::ClientPoint($mainPage,
        [int]($viewport.right * 0.70),[int]($viewport.bottom * 0.55))
    if ($RequirePrimaryIsland) {
        $client = [PageActionsNative]::Client($main)
        $origin = [PageActionsNative]::ClientPoint($main,0,0)
        $pageFrame = [PageActionsNative]::Frame($mainPage)
        if ($pageFrame.left -le $origin.x -or $pageFrame.top -le $origin.y) {
            throw 'The ordinary viewport did not leave the expected left sidebar and title row.'
        }
        $title = [PageActionsNative]::ClientPoint($main,[int]($client.right / 2),[int](($pageFrame.top - $origin.y) / 2))
        $sidebar = [PageActionsNative]::ClientPoint($main,[int](($pageFrame.left - $origin.x) / 2),($point.y - $origin.y))
        $points = [PageActionsNative+Point[]]@($title,$sidebar,$point)
        $sites = @([PageActionsNative]::Children($main) | Where-Object {
            if ($_ -eq $mainPage -or !(OwnsProcess $_) -or [PageActionsNative]::GetParent($_) -ne $main) {
                return $false
            }
            $bounds = [PageActionsNative]::Frame($_)
            $bounds.left -eq $origin.x -and $bounds.top -eq $origin.y -and
                ($bounds.right - $bounds.left) -eq $client.right -and
                ($bounds.bottom - $bounds.top) -eq $client.bottom -and
                (([PageActionsNative]::RegionAt($_,$points)) -join ',') -ceq '3,1,1,0'
        })
        if ($sites.Count -ne 1) { throw 'Could not identify the full-size chrome region around the real Chromium viewport.' }
        $site = $sites[0]
        $siteBounds = [PageActionsNative]::Frame($site)
        $report.primary_island = @{ owner=$main.ToInt64(); site=$site.ToInt64(); page=$mainPage.ToInt64()
            class=[PageActionsNative]::ClassName($site); membership=@([PageActionsNative]::RegionAt($site,$points))
            site_bounds=@($siteBounds.left,$siteBounds.top,$siteBounds.right,$siteBounds.bottom)
            viewport=@($pageFrame.left,$pageFrame.top,$pageFrame.right,$pageFrame.bottom) }
    }
    function Click-ChromiumAtPoint {
        $hit = [PageActionsNative]::WindowFromPoint($point)
        if (($hit -ne $mainPage -and ![PageActionsNative]::IsChild($mainPage,$hit)) -or
            (Chromium $main) -ne $mainPage -or !(OwnsProcess $mainPage)) {
            throw 'The outside-dismiss point does not belong to the same panel-free Chromium child.'
        }
        if (![PageActionsNative]::ClickOwned($main,$process.Id,$point)) { throw 'The control click lost ownership.' }
    }
    $initialClicks = $fixture.Clicks
    Click-ChromiumAtPoint
    $domControl = [bool](Wait-Result 'ordinary same-point trusted click reaches fixture DOM' {
        $fixture.Clicks -eq ($initialClicks + 1)
    } -AllowTimeout)
    $report.pointer = @{ ordinary_dom=$domControl; before=$fixture.Clicks; screen=@($point.x,$point.y) }
    Open-PageActions | Out-Null
    $hit = [PageActionsNative]::WindowFromPoint($point)
    if (![PageActionsNative]::Owned($hit,$process.Id) -or
        [PageActionsNative]::ClassName($hit) -cne 'AvenCommandScrim') {
        throw 'The same click coordinate is no longer owned by the Page Actions scrim.'
    }
    if (![PageActionsNative]::ClickOwned($main,$process.Id,$point)) { throw 'The panel dismissal click lost ownership.' }
    Wait-Result 'outside click dismisses and restores Chromium focus' {
        !(Element $main 'Zoom In') -and (Browser-Focus $main $mainPage)
    } | Out-Null
    $report.pointer.after = $fixture.Clicks
    if ($fixture.Clicks -ne $report.pointer.before) { throw 'The Page Actions outside click reached the live web page.' }
    $report.checks.Add('The guarded native outside click reached the owner-bound scrim and restored Chromium focus.')
    if ($domControl) {
        Click-ChromiumAtPoint
        Wait-Result 'same-point trusted DOM click after dismissal' {
            $fixture.Clicks -eq ($initialClicks + 2)
        } | Out-Null
        $report.pointer.recovered = $fixture.Clicks
        $report.checks.Add('The same pointer location reached the original DOM before and after the scrim consumed the dismissal click.')
    }
    if ((Value $draft) -cne 'draft survives page zoom' -or $fixture.DocumentRequests -ne 1) {
        throw 'Pointer recovery changed the page or its draft.'
    }
    $processHandle = $process.Handle
    $closeStart = [Diagnostics.Stopwatch]::GetTimestamp()
    Close-Owned $main
    $exit = [PageActionsNative]::ObserveExit($processHandle,26000).GetAwaiter().GetResult()
    if ($exit.Item1 -ne 0) { throw 'The application failed to exit during the observation period.' }
    $process.Refresh()
    $report.exit_code = $process.ExitCode
    $report.quit_elapsed_ms = [Math]::Round(
        ($exit.Item2 - $closeStart) * 1000.0 / [Diagnostics.Stopwatch]::Frequency,3)
    if ($report.exit_code -ne 0 -or $report.quit_elapsed_ms -gt 12000) {
        throw 'The application did not exit cleanly within 12 seconds.'
    }
    $report.document_requests = $fixture.DocumentRequests
    if (!$domControl) { throw 'The same-point pointer control did not reach Chromium DOM. Click-through remains unverified.' }
    $report.status = 'passed'
} catch {
    $report.error = $_.Exception.Message
    $report.location = $_.ScriptStackTrace
    if ($report.viewport) { $report.viewport.on_error = Viewport }
    if ($main -and $process -and !$process.HasExited) {
        try { Record-Popup 'page-actions-on-error' }
        catch { $report.popup_observation_error = $_.Exception.GetType().FullName }
        try { Capture $main 'page-actions-on-error' }
        catch { $report.main_capture_error = $_.Exception.GetType().FullName }
    }
} finally {
    if ($process -and !$process.HasExited) {
        $process.Kill()
        $process.WaitForExit(3000) | Out-Null
    }
    if ($fixture) { $fixture.Dispose() }
    if (Test-Path -LiteralPath $fixtureProfileRoot) {
        Remove-Item -LiteralPath $fixtureProfileRoot -Force -Recurse -ErrorAction SilentlyContinue
    }
    $report.finished_utc = [DateTime]::UtcNow.ToString('o')
    $report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding UTF8
    Write-Output ($report.status + ' ' + $run)
}
if ($report.status -ne 'passed') { exit 1 }
