param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$WindowCapture,
    [switch]$ShowInNewWindow,
    [switch]$TestTransferPointer,
    [string]$OutputRoot = (Join-Path $PSScriptRoot '..\..\..\.local\windows-e2e')
)

$ErrorActionPreference = 'Stop'
if ($TestTransferPointer -and !$ShowInNewWindow) { throw '-TestTransferPointer requires -ShowInNewWindow.' }
$exe = (Resolve-Path -LiteralPath $Executable).Path
$captureHelper = (Resolve-Path -LiteralPath $WindowCapture).Path
$fixtureProfileRoot = Join-Path ([IO.Path]::GetTempPath()) ('aven-regular-child-fixture-' + [Guid]::NewGuid().ToString('N'))
$suite = if ($TestTransferPointer) { 'windows-regular-child-pointer' } elseif ($ShowInNewWindow) { 'windows-regular-transfer' } else { 'windows-regular-child' }
$run = Join-Path $OutputRoot (([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')) + '-' + $suite)
New-Item -ItemType Directory -Path $fixtureProfileRoot,$run | Out-Null
$report = [ordered]@{ executable=$exe; status='failed'; architecture=$env:PROCESSOR_ARCHITECTURE
    started_utc=[DateTime]::UtcNow.ToString('o')
    checks=[Collections.Generic.List[string]]::new(); captures=[Collections.Generic.List[object]]::new()
    keyboard_activation=[Collections.Generic.List[string]]::new(); hashes=[ordered]@{} }
if ($TestTransferPointer) { $report.pointer = [Collections.Generic.List[object]]::new() }
$main = [IntPtr]::Zero
$child = [IntPtr]::Zero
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

public sealed class RegularChildFixture : IDisposable {
    private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
    private int childRequests;
    public int ChildRequests { get { return System.Threading.Interlocked.CompareExchange(ref childRequests, 0, 0); } }
    private int transferRequests, deniedRequests;
    public int TransferRequests { get { return System.Threading.Interlocked.CompareExchange(ref transferRequests, 0, 0); } }
    public int DeniedRequests { get { return System.Threading.Interlocked.CompareExchange(ref deniedRequests, 0, 0); } }
    private readonly ConcurrentDictionary<string,string> beacons = new ConcurrentDictionary<string,string>();
    private readonly bool pointerTest;
    public RegularChildFixture(bool testPointer) { pointerTest = testPointer; listener.Start(); Task.Run((Action)Serve); }
    public int Port { get { return ((IPEndPoint)listener.LocalEndpoint).Port; } }
    public void Reset(string path) { string removed; beacons.TryRemove(path, out removed); }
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
                    bool regular = path == "/regular-fixture";
                    bool child = path == "/child-fixture";
                    bool transfer = path == "/transfer-draft";
                    bool history = path == "/transfer-start";
                    if (child) System.Threading.Interlocked.Increment(ref childRequests);
                    if (transfer) System.Threading.Interlocked.Increment(ref transferRequests);
                    if (path == "/transfer-denied") System.Threading.Interlocked.Increment(ref deniedRequests);
                    string id = transfer ? "transfer" : regular ? "regular" : "child";
                    string label = transfer ? "Transfer fixture draft" : regular ? "Regular fixture draft" : "Child fixture draft";
                    string title = transfer ? "Transfer fixture" : regular ? "Regular fixture" : "Child fixture";
                    string mark = transfer || regular ? "#c62e75" : "#286ba1";
                    string body = "<!doctype html><title>" + title + "</title><style>body{font:26px system-ui;padding:42px;background:#eef1f7;}input{font:inherit}.marker{position:fixed;right:30px;bottom:30px;width:50px;height:50px;background:" + mark + "}</style><h1>" + title + "</h1><label>Draft <input aria-label='" + label + "'></label><div class=marker></div>" +
                        "<script>let draft=document.querySelector('input'); let cookie=(document.cookie.match(/(?:^|; )marker=([^;]+)/)||[])[1]||'none'; let storage=localStorage.getItem('marker')||'none';" +
                        "fetch('/state/" + id + "?'+encodeURIComponent(cookie+'|'+storage)); document.cookie='marker=" + id + ";path=/;max-age=3600'; localStorage.setItem('marker','" + id + "');" +
                        "draft.oninput=()=>{window.onbeforeunload=(!" + (regular ? "true" : "false") + " && draft.value) ? e=>{e.preventDefault();e.returnValue='';} : null; fetch('/state/" + id + "-protected?'+Boolean(window.onbeforeunload && navigator.userActivation.hasBeenActive));};" +
                        "let readMarker=()=>fetch('/state/" + id + "-current?'+encodeURIComponent((document.cookie.match(/(?:^|; )marker=([^;]+)/)||[])[1]+'|'+localStorage.getItem('marker'))); readMarker();setInterval(readMarker,1000);</script>";
                    if (transfer && pointerTest) body += "<button type=button id=target style='position:fixed;top:290px;left:72px;padding:14px 24px;font:inherit'>Transfer pointer target</button>" +
                        "<script>let identity=crypto.randomUUID(),down=0,up=0,click=0; fetch('/state/transfer-document?'+identity);" +
                        "let button=document.querySelector('#target');let genuine=e=>e.isTrusted&&e.pointerType==='mouse'&&e.button===0;" +
                        "button.addEventListener('pointerdown',e=>{if(genuine(e))++down;});button.addEventListener('pointerup',e=>{if(genuine(e))++up;});" +
                        "button.addEventListener('click',e=>{if(genuine(e)&&e.detail>0)++click;});" +
                        "for(let name of ['pointerdown','pointerup','click'])button.addEventListener(name,()=>fetch('/state/transfer-'+(name==='click'?'pointer':name)+'?'+encodeURIComponent([identity,down,up,click].join('|')),{cache:'no-store'}));</script>";
                    else if (transfer) body += "<script>fetch('/state/transfer-document?'+crypto.randomUUID());</script>";
                    if (history) body = "<!doctype html><title>Transfer start</title><h1>Transfer start</h1>";
                    byte[] output = regular || child || transfer || history ? Encoding.UTF8.GetBytes(body) : new byte[0];
                    var header = Encoding.ASCII.GetBytes("HTTP/1.1 " + (output.Length > 0 ? "200 OK" : "204 No Content") + "\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: " + output.Length + "\r\n\r\n");
                    stream.Write(header, 0, header.Length); stream.Write(output, 0, output.Length);
                } catch (System.IO.IOException) {}
            }
        }
    }
    public void Dispose() { listener.Stop(); }
}
public static class RegularChildNative {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int left, top, right, bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct Gui {
        public uint size, flags; public IntPtr active, focus, capture, menu, move, caret;
        public Rect caretBounds;
    }
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsChild(IntPtr owner, IntPtr child);
    [DllImport("kernel32.dll", SetLastError=true)] private static extern uint WaitForSingleObject(IntPtr process, uint timeout);
    public static Task<Tuple<uint,long>> ObserveExit(IntPtr process, uint timeout) {
        return Task.Run(() => {
            uint result = WaitForSingleObject(process, timeout);
            return Tuple.Create(result, System.Diagnostics.Stopwatch.GetTimestamp());
        });
    }
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hwnd, uint command);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll", EntryPoint="GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr hwnd, int index);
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
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int x, y; }
    [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hwnd, ref Point point);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] private static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    private static bool SafePoint(IntPtr owner, IntPtr page, uint pid, Point point) {
        var hit = WindowFromPoint(point);
        return GetForegroundWindow() == owner && Owned(owner,pid) && Owned(page,pid) &&
            GetParent(page) == owner && IsWindowVisible(page) && Owned(hit,pid) &&
            (hit == page || IsChild(page,hit));
    }
    public static bool ClickPage(IntPtr owner, IntPtr page, uint pid, Point point) {
        if (!SafePoint(owner,page,pid,point) || !SetCursorPos(point.x,point.y) ||
            !SafePoint(owner,page,pid,point)) return false;
        mouse_event(2,0,0,0,UIntPtr.Zero);
        mouse_event(4,0,0,0,UIntPtr.Zero);
        return true;
    }
    [DllImport("user32.dll")] private static extern int GetWindowRgn(IntPtr hwnd, IntPtr region);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateRectRgn(int a,int b,int c,int d);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr region);
    [DllImport("gdi32.dll")] private static extern bool PtInRegion(IntPtr region,int x,int y);
    [DllImport("user32.dll")] private static extern bool ScreenToClient(IntPtr hwnd, ref Point point);
    public static bool SiteExposesPage(IntPtr owner, IntPtr site, IntPtr page, Point point) {
        Rect bounds, client, viewport;
        uint pid;
        var thread = GetWindowThreadProcessId(owner,out pid);
        var origin = new Point();
        if (thread == 0 || GetWindowThreadProcessId(site,out pid) != thread ||
            GetWindowThreadProcessId(page,out pid) != thread ||
            GetParent(site) != owner || !GetWindowRect(site,out bounds) ||
            !GetWindowRect(page,out viewport) || !GetClientRect(owner,out client) ||
            !ClientToScreen(owner,ref origin) || bounds.left != origin.x || bounds.top != origin.y ||
            bounds.right - bounds.left != client.right || bounds.bottom - bounds.top != client.bottom ||
            viewport.left <= origin.x || viewport.top <= origin.y ||
            point.x <= bounds.left || point.x >= bounds.right ||
            point.y <= bounds.top || point.y >= bounds.bottom) return false;
        var region=CreateRectRgn(0,0,0,0);
        if (region==IntPtr.Zero) return false;
        try {
            if (GetWindowRgn(site,region)!=3) return false;
            var title = new Point { x=point.x, y=(origin.y+viewport.top)/2 };
            var sidebar = new Point { x=(origin.x+viewport.left)/2, y=point.y };
            if (!ScreenToClient(site,ref point) || !ScreenToClient(site,ref title) ||
                !ScreenToClient(site,ref sidebar)) return false;
            return PtInRegion(region,title.x,title.y) && PtInRegion(region,sidebar.x,sidebar.y) &&
                !PtInRegion(region,point.x,point.y);
        } finally { DeleteObject(region); }
    }
    public static IntPtr Focus(IntPtr hwnd) {
        uint process;
        var info = new Gui(); info.size = (uint)Marshal.SizeOf(typeof(Gui));
        var thread = GetWindowThreadProcessId(hwnd, out process);
        return thread != 0 && GetGUIThreadInfo(thread, ref info) ? info.focus : IntPtr.Zero;
    }
}
'@
    [RegularChildNative]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
    $fixture = [RegularChildFixture]::new($TestTransferPointer.IsPresent)
    $origin = 'http://127.0.0.1:{0}' -f $fixture.Port
    $snapshotPath = Join-Path $fixtureProfileRoot 'Workspace.json'
    $arguments = @('--force-renderer-accessibility', ('--user-data-dir="' + $fixtureProfileRoot + '"'))
    if ($ShowInNewWindow) {
        $personal = 'D1000000-0000-0000-0000-000000000001'
        $work = 'D1000000-0000-0000-0000-000000000002'
        $space = 'D1000000-0000-0000-0000-000000000003'
        $tab = 'D1000000-0000-0000-0000-000000000004'
        $seed = @{ version=1; profiles=@(@{ id=$personal; name='Personal' },@{ id=$work; name='Work' })
            spaces=@(@{ id=$space; name='Work'; symbol='briefcase.fill'; profileID=$work; selectedTabID=$tab
                tabs=@(@{ id=$tab; url="$origin/transfer-start"; title='Transfer start'; pinned=$false }) })
            selectedSpaceID=$space; websiteProfiles=@{ localhost=$personal } }
        [IO.File]::WriteAllText($snapshotPath,($seed | ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
    } else {
        $arguments += "$origin/regular-fixture"
    }
    foreach ($file in @('AvenPrototype.exe','AvenPrototype.dll','AvenWinUI.dll','AvenCoreDesktopBridge.dll','libcef.dll')) {
        $report.hashes[$file] = (Get-FileHash -LiteralPath (Join-Path (Split-Path $exe) $file)).Hash
    }
    $process = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) `
        -ArgumentList $arguments -PassThru
    $report.pid = $process.Id
    function Wait-Result([string]$Name, [scriptblock]$Read) {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ($process.HasExited) { throw "The exact Aven fixture exited before $Name ($($process.ExitCode))." }
            try { $value = & $Read }
            catch [Windows.Automation.ElementNotAvailableException] { $value = $null }
            if ($value) { return $value }
            Start-Sleep -Milliseconds 100
        } while ($clock.Elapsed.TotalSeconds -lt 12)
        throw "Timed out waiting for $Name."
    }
    function OwnsProcess([IntPtr]$Target) {
        $record = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$($process.Id)"
        $record -and $record.ExecutablePath -ieq $exe -and $record.CommandLine.Contains($fixtureProfileRoot) -and
            [RegularChildNative]::Owned($Target,$process.Id)
    }
    function Element([IntPtr]$Target, [string]$Name, [switch]$TextInput, [switch]$Invokable) {
        if (![RegularChildNative]::Owned($Target,$process.Id)) { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
        $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Name)
        $roots = @($root)
        foreach ($popup in [RegularChildNative]::OwnedWindows($process.Id)) {
            if ($popup -ne $Target -and [RegularChildNative]::GetWindow($popup,4) -eq $Target) {
                $roots += [Windows.Automation.AutomationElement]::FromHandle($popup)
            }
        }
        foreach ($scope in $roots) {
            $items = $scope.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)
            foreach ($item in $items) {
                $pattern = $null
                if (!$item.Current.IsOffscreen -and
                    (!$TextInput -or $item.Current.ControlType -eq [Windows.Automation.ControlType]::Edit) -and
                    (!$Invokable -or $item.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern))) {
                    return $item
                }
            }
        }
    }
    function Capture([IntPtr]$Target,[string]$Phase,[int]$Marker = -1) {
        if (!(OwnsProcess $Target) -or ($Target -ne $main -and $Target -ne $child)) {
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
    function Close-Owned([IntPtr]$Target) {
        if (!(OwnsProcess $Target) -or
            ![RegularChildNative]::PostMessage($Target,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) {
            throw 'Owned close request failed.'
        }
    }
    function Invoke-Owned([IntPtr]$Target,[string]$Label) {
        if (!(OwnsProcess $Target)) { throw 'Automation target ownership changed.' }
        $button = Wait-Result $Label { Element $Target $Label -Invokable }
        $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    }
    function Find-Window([string]$Title) {
        foreach ($hwnd in [RegularChildNative]::OwnedWindows($process.Id)) {
            if ([RegularChildNative]::IsWindowVisible($hwnd) -and
                [RegularChildNative]::Title($hwnd) -ceq $Title -and (OwnsProcess $hwnd)) {
                return $hwnd
            }
        }
    }
    function Owns-Foreground([IntPtr]$Target) {
        $foreground = [RegularChildNative]::GetForegroundWindow()
        (OwnsProcess $Target) -and ($foreground -eq $Target -or
            ([RegularChildNative]::Owned($foreground,$process.Id) -and
             [RegularChildNative]::GetWindow($foreground,4) -eq $Target))
    }
    function Send-OwnedKeys([IntPtr]$Target,[string]$Keys) {
        if (!(Owns-Foreground $Target)) { throw 'Aven lost the foreground before keyboard input.' }
        [Windows.Forms.SendKeys]::SendWait($Keys)
        $report.keyboard_activation.Add($Keys)
    }
    function Chromium([IntPtr]$Root) {
        foreach ($page in [RegularChildNative]::Children($Root)) {
            if ([RegularChildNative]::Owned($page,$process.Id) -and
                [RegularChildNative]::GetParent($page) -eq $Root -and
                [RegularChildNative]::ClassName($page) -eq 'CefBrowserWindow') {
                return $page
            }
        }
    }
    function Browser-Focus([IntPtr]$Root,[IntPtr]$Page) {
        if (!(Owns-Foreground $Root) -or !(OwnsProcess $Page) -or
            [RegularChildNative]::GetParent($Page) -ne $Root) { return $false }
        $focus = [RegularChildNative]::Focus($Root)
        $focus -eq $Page -or [RegularChildNative]::IsChild($Page,$focus)
    }
    function Value($Control) {
        $Control.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
    }
    function Ensure-CommandFocus([IntPtr]$Target) {
        Wait-Result 'child command bar focus' {
            $focused = [Windows.Automation.AutomationElement]::FocusedElement
            if ($focused -and $focused.Current.ProcessId -eq $process.Id -and
                $focused.Current.Name -eq 'Search or Enter URL' -and
                $focused.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
                (Owns-Foreground $Target)) { $focused }
        }
    }
    function Set-Command($Control,[string]$Text) {
        $Control.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($Text)
        Wait-Result 'child command text' { (Value $Control) -ceq $Text } | Out-Null
    }

    $main = Wait-Result 'main native window' { Find-Window 'Aven' }
    $mainPage = Wait-Result 'main Chromium child' { Chromium $main }
    if ($ShowInNewWindow) {
        function Open-TransferMenu {
            $row = Wait-Result 'selected native transfer row' {
                Element $main 'Transfer fixture, selected' -Invokable
            }
            $row.SetFocus()
            Wait-Result 'owned native sidebar row focus' {
                $row.Current.HasKeyboardFocus -and (Owns-Foreground $main)
            } | Out-Null
            Send-OwnedKeys $main '+{F10}'
            Wait-Result 'Show in New Window context menu command' {
                Element $main 'Show in New Window' -Invokable
            } | Out-Null
            Invoke-Owned $main 'Show in New Window'
        }
        function Assert-LiveTransfer([IntPtr]$Owner,[string]$Draft,[string]$Document) {
            $field = Wait-Result 'same retained Chromium field' {
                if ((Chromium $Owner) -eq $mainPage -and
                    [RegularChildNative]::IsWindowVisible($mainPage)) {
                    Element $mainPage 'Transfer fixture draft'
                }
            }
            if ((Value $field) -cne $Draft -or $fixture.TransferRequests -ne 1 -or
                $fixture.Data('/state/transfer-document') -cne $Document) {
                throw 'The original renderer document or its draft changed.'
            }
        }
        function Click-TransferPage([IntPtr]$Owner,[string]$Phase,[string]$Document,[int]$Count) {
            $target = Wait-Result 'named target in original live Chromium' {
                if ((Chromium $Owner) -eq $mainPage) {
                    Element $mainPage 'Transfer pointer target' -Invokable
                }
            }
            Wait-Result 'exact unoccluded transfer owner foreground' {
                (OwnsProcess $Owner) -and [RegularChildNative]::GetForegroundWindow() -eq $Owner
            } | Out-Null
            $bounds = $target.Current.BoundingRectangle
            $point = [RegularChildNative+Point]::new()
            $point.x = [int]($bounds.X + $bounds.Width / 2)
            $point.y = [int]($bounds.Y + $bounds.Height / 2)
            $frame = [RegularChildNative+Rect]::new()
            if (!$bounds.IsEmpty -and ![RegularChildNative]::GetWindowRect($mainPage,[ref]$frame)) {
                throw 'Could not read the currently attached Chromium rectangle.'
            }
            $hit = [RegularChildNative]::WindowFromPoint($point)
            $before = $fixture.Data('/state/transfer-pointer')
            $observed = [ordered]@{ phase=$Phase; owner=$Owner.ToInt64(); page=$mainPage.ToInt64()
                foreground=[RegularChildNative]::GetForegroundWindow().ToInt64(); hit=$hit.ToInt64()
                owner_class=[RegularChildNative]::ClassName($Owner); hit_class=[RegularChildNative]::ClassName($hit)
                point=@($point.x,$point.y); viewport=@($frame.left,$frame.top,$frame.right,$frame.bottom)
                before=$before; injected=$false }
            if ($Count -ge 3) {
                $prior = $report.pointer[4 - $Count]
                if ($observed.owner -ne $prior.owner -or $observed.hit -ne $prior.hit -or
                    ($observed.point -join ',') -cne ($prior.point -join ',')) {
                    throw "The original native pointer target changed in $Phase."
                }
            }
            $report.pointer.Add($observed)
            $expectedClass = if ($Owner -eq $main) { 'AvenPrimaryIslandWindow' } else { 'AvenRegularChildIslandWindow' }
            if ($observed.owner_class -cne $expectedClass) { throw "Expected $expectedClass in $Phase." }
            $sites = @([RegularChildNative]::Children($Owner) | Where-Object {
                [RegularChildNative]::ClassName($_) -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge' -and
                    [RegularChildNative]::GetParent($_) -eq $Owner -and (OwnsProcess $_)
            })
            if ($sites.Count -ne 1 -or ![RegularChildNative]::SiteExposesPage($Owner,$sites[0],$mainPage,$point)) {
                throw "The owned site does not expose Chromium at the tested position in $Phase."
            }
            $observed.site = $sites[0].ToInt64()
            $observed.site_region = 'title and sidebar included, renderer point excluded'
            if ($bounds.IsEmpty -or $point.x -le $frame.left -or $point.x -ge $frame.right -or
                $point.y -le $frame.top -or $point.y -ge $frame.bottom -or
                !(OwnsProcess $mainPage) -or
                ![RegularChildNative]::ClickPage($Owner,$mainPage,$process.Id,$point)) {
                throw "Owned browser pointer hit failed in $Phase."
            }
            $observed.injected = $true
            $expected = "$Document|$Count|$Count|$Count"
            $pointerClock = [Diagnostics.Stopwatch]::StartNew()
            do {
                $observed.after = $fixture.Data('/state/transfer-pointer')
                if ($observed.after -ceq $expected) { break }
                Start-Sleep -Milliseconds 75
            } while (!$process.HasExited -and $pointerClock.Elapsed.TotalSeconds -lt 3)
            $observed.trusted = $observed.after -ceq $expected
            if (!$observed.trusted) { throw "Trusted Chromium pointer events are missing in $Phase." }
            $observed.down = $fixture.Data('/state/transfer-pointerdown')
            $observed.up = $fixture.Data('/state/transfer-pointerup')
            $observed.document = $fixture.Data('/state/transfer-document')
            $observed.document_requests = $fixture.TransferRequests
            if ($observed.document -cne $Document -or $observed.document_requests -ne 1) {
                throw "Document changed at $Phase."
            }
        }
        Wait-Result 'original history document' { Element $mainPage 'Transfer start' } | Out-Null
        Wait-Result 'source foreground' { Owns-Foreground $main } | Out-Null
        Send-OwnedKeys $main '^l'
        Set-Command (Ensure-CommandFocus $main) "$origin/transfer-draft"
        Send-OwnedKeys $main '{ENTER}'
        $field = Wait-Result 'source draft field' { Element $mainPage 'Transfer fixture draft' }
        if ($TestTransferPointer) {
            $document = Wait-Result 'stable document token' { $fixture.Data('/state/transfer-document') }
            Click-TransferPage -Owner $main -Phase 'main-before' -Document $document -Count 1
            $bounds = $field.Current.BoundingRectangle
            $point = [RegularChildNative+Point]::new()
            $point.x = [int]($bounds.X + $bounds.Width / 2)
            $point.y = [int]($bounds.Y + $bounds.Height / 2)
            if ($bounds.IsEmpty -or !(OwnsProcess $mainPage) -or
                ![RegularChildNative]::ClickPage($main,$mainPage,$process.Id,$point)) {
                throw 'Could not focus the original draft using Chromium pointer input.'
            }
        } else { $field.SetFocus() }
        Wait-Result 'original Chromium owns active input' {
            $field.Current.HasKeyboardFocus -and (Browser-Focus $main $mainPage)
        } | Out-Null
        $draft = 'draft survives transfer'
        Send-OwnedKeys $main $draft
        Wait-Result 'trusted beforeunload activation' {
            $fixture.Data('/state/transfer-protected') -ceq 'true' -and (Value $field) -ceq $draft
        } | Out-Null
        $document = Wait-Result 'stable document token' { $fixture.Data('/state/transfer-document') }
        Capture -Target $main -Phase 'before-transfer' -Marker 0xc62e75
        Send-OwnedKeys $main '^w'
        $sourceStay = Wait-Result 'focused Stay for the original tab close' {
            $button = Element $main 'Stay' -Invokable
            if ((Element $main 'Leave this page?') -and $button -and $button.Current.HasKeyboardFocus) { $button }
        }
        Send-OwnedKeys $main '+{F10}'
        if ((Element $main 'Show in New Window') -or
            (Find-Window ('Aven ' + [char]0x2014 + ' New Window'))) {
            throw 'A pending destructive close exposed the transfer command.'
        }
        $sourceStay.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        Assert-LiveTransfer -Owner $main -Draft $draft -Document $document
        $report.checks.Add('The native tab-close veto retained the source and blocked transfer while it was pending.')

        $before = Get-Content -LiteralPath $snapshotPath -Raw
        $lock = [IO.File]::Open($snapshotPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        try {
            Open-TransferMenu
            Wait-Result 'failed move is reported after reversing the native attachment' {
                (Element $main 'Could not show this tab in a new window.') -and
                    !(Find-Window ('Aven ' + [char]0x2014 + ' New Window')) -and
                    (Browser-Focus $main $mainPage)
            } | Out-Null
            Assert-LiveTransfer -Owner $main -Draft $draft -Document $document
            if ((Get-Content -LiteralPath $snapshotPath -Raw) -cne $before) {
                throw 'An unsuccessful atomic selection changed the saved workspace.'
            }
            Capture -Target $main -Phase 'save-rollback' -Marker 0xc62e75
        } finally {
            $lock.Dispose()
        }
        $report.checks.Add('Blocked Swift save returned the same painted renderer and draft without a durable change.')

        Open-TransferMenu
        $child = Wait-Result 'owned native destination' { Find-Window ('Aven ' + [char]0x2014 + ' New Window') }
        Wait-Result 'live renderer moves into child and owns keyboard focus' {
            (Browser-Focus $child $mainPage) -and !(Chromium $main)
        } | Out-Null
        Assert-LiveTransfer -Owner $child -Draft $draft -Document $document
        if (Element $child 'Search or Enter URL' -TextInput) { throw 'Moving a page opened an empty command field.' }
        $after = Get-Content -LiteralPath $snapshotPath -Raw | ConvertFrom-Json
        $shared = $after.spaces | Where-Object id -eq $space
        if (!$shared -or $after.selectedSpaceID -ne $space -or $shared.profileID -ne $work -or
            $shared.selectedTabID -ne $tab -or @($shared.tabs).Count -ne 1 -or $shared.tabs[0].id -ne $tab) {
            throw 'Moving the live page changed the durable Work identity or the primary selection.'
        }
        Capture -Target $child -Phase 'live-in-child' -Marker 0xc62e75
        $report.renderer_hwnd = $mainPage.ToInt64()
        $report.child_hwnd = $child.ToInt64()
        $report.main_hwnd = $main.ToInt64()
        $report.checks.Add('The native row command moved one unchanged Work tab and Chromium HWND to the focused child.')

        if ($TestTransferPointer) { Click-TransferPage -Owner $child -Phase 'child-before-veto' -Document $document -Count 2 }
        Send-OwnedKeys $child '^l'
        $denied = "http://localhost:$($fixture.Port)/transfer-denied"
        Set-Command (Ensure-CommandFocus $child) $denied
        Wait-Result 'disabled Open URL for another profile' {
            $row = Element $child 'Open URL'
            $row -and !$row.Current.IsEnabled
        } | Out-Null
        Send-OwnedKeys $child '{ENTER}'
        if ((Value (Ensure-CommandFocus $child)) -cne $denied -or $fixture.DeniedRequests) {
            throw 'The disabled profile destination was submitted.'
        }
        Send-OwnedKeys $child '{ESC}'
        Wait-Result 'focus back to the unchanged child page' { Browser-Focus $child $mainPage } | Out-Null
        Invoke-Owned $child 'Reload'
        $stay = Wait-Result 'child native reload veto with focused Stay' {
            $button = Element $child 'Stay' -Invokable
            if ((Element $child 'Reload this page?') -and $button -and $button.Current.HasKeyboardFocus) { $button }
        }
        Capture $child 'child-veto'
        $stay.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        Assert-LiveTransfer -Owner $child -Draft $draft -Document $document
        if ($TestTransferPointer) { Click-TransferPage -Owner $child -Phase 'child-after-veto' -Document $document -Count 3 }
        $report.checks.Add('The transferred page rejected a cross-profile request and honored native Stay in the child.')

        Close-Owned $child
        Wait-Result 'borrowed page returns to main without a child unload' {
            ![RegularChildNative]::IsWindow($child) -and (Browser-Focus $main $mainPage)
        } | Out-Null
        Assert-LiveTransfer -Owner $main -Draft $draft -Document $document
        Capture -Target $main -Phase 'returned-live' -Marker 0xc62e75
        if ($TestTransferPointer) {
            Click-TransferPage -Owner $main -Phase 'main-after-return' -Document $document -Count 4
            $report.checks.Add('The exposed Chromium page received one trusted native pointer click in each owner before and after Stay and return.')
        }
        $report.checks.Add('Closing the child returned the exact live page, draft and keyboard focus without a reload.')

        Close-Owned $main
        Wait-Result 'main native whole-window prompt after return' { Element $main 'Leave this page?' } | Out-Null
        Invoke-Owned $main 'Stay'
        Assert-LiveTransfer -Owner $main -Draft $draft -Document $document
        $field = Wait-Result 'original draft after main veto' { Element $mainPage 'Transfer fixture draft' }
        $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('')
        Invoke-Owned $main 'Back'
        Wait-Result 'retained back history in the main renderer' { Element $mainPage 'Transfer start' } | Out-Null
        Invoke-Owned $main 'Forward'
        Wait-Result 'retained forward history in the main renderer' { Element $mainPage 'Transfer fixture draft' } | Out-Null
        $report.checks.Add('The original owner handled the main-window veto, Back and Forward on the retained page.')

        $handle = $process.Handle
        $started = [Diagnostics.Stopwatch]::GetTimestamp()
        Close-Owned $main
        $exit = [RegularChildNative]::ObserveExit($handle,12000).GetAwaiter().GetResult()
        if ($exit.Item1 -ne 0) { throw 'The transferred renderer prevented exit within 12 seconds.' }
        $process.Refresh()
        $report.exit_code = $process.ExitCode
        $report.quit_elapsed_ms = [Math]::Round(($exit.Item2 - $started) * 1000.0 / [Diagnostics.Stopwatch]::Frequency,3)
        if ($report.exit_code -ne 0 -or $report.quit_elapsed_ms -gt 12000) { throw 'Aven did not exit cleanly within 12 seconds.' }
        $report.status = 'passed'
        return
    }
    $mainField = Wait-Result 'main Chromium draft' { Element $mainPage 'Regular fixture draft' }
    $valuePattern = [Windows.Automation.ValuePattern]::Pattern
    $mainField.GetCurrentPattern($valuePattern).SetValue('retained main draft')
    Wait-Result 'main regular site data' { $fixture.Data('/state/regular-current') -eq 'regular|regular' } | Out-Null
    Capture -Target $main -Phase 'main-live' -Marker 0xc62e75
    Wait-Result 'main native foreground' { Owns-Foreground $main } | Out-Null
    Invoke-Owned $main 'Aven Menu'
    Invoke-Owned $main 'New Window'
    $child = Wait-Result 'separate native regular child' { Find-Window ('Aven ' + [char]0x2014 + ' New Window') }
    $report.main_hwnd = $main.ToInt64()
    $report.child_hwnd = $child.ToInt64()
    $report.child_framework_owner = [RegularChildNative]::GetWindow($child,4).ToInt64()
    if ($child -eq $main -or
        ([RegularChildNative]::GetWindowLongPtr($child,-16).ToInt64() -band 0x40000000) -ne 0) {
        throw 'The new browser window is not a separate native top-level window.'
    }
    Ensure-CommandFocus $child | Out-Null
    if (Chromium $child) { throw 'A blank child unexpectedly restored a Chromium page.' }
    $otherTab = Wait-Result 'unavailable live main tab result' {
        Element $child 'Regular fixture, In another window'
    }
    if ($otherTab.Current.IsEnabled) { throw 'The child offered a live tab from the main window.' }
    Capture $child 'child-empty'
    $report.checks.Add('Aven Menu opened a blank separate WinUI window with native command focus.')

    Close-Owned $main
    Wait-Result 'safe close status in the original window' {
        Element $main 'Close the other window before closing this window.'
    } | Out-Null
    if ((Value $mainField) -cne 'retained main draft' -or ![RegularChildNative]::IsWindow($main)) {
        throw 'A main close request mutated the live main page.'
    }
    $report.checks.Add('Closing the main window while the child was open kept the original window and draft live.')

    $childAddress = 'http://127.0.0.1:{0}/child-fixture' -f $fixture.Port
    Set-Command (Ensure-CommandFocus $child) $childAddress
    Send-OwnedKeys $child '{ENTER}'
    $childPage = Wait-Result 'child Chromium page' { Chromium $child }
    $childField = Wait-Result 'child Chromium draft' { Element $childPage 'Child fixture draft' }
    if ($childPage -eq $mainPage -or $fixture.ChildRequests -ne 1) {
        throw 'The child did not create exactly one new regular page.'
    }
    Wait-Result 'regular profile reused by the child' { $fixture.Data('/state/child') -eq 'regular|regular' } | Out-Null
    Wait-Result 'main sees child writes in the same regular profile' { $fixture.Data('/state/regular-current') -eq 'child|child' } | Out-Null
    $childField.GetCurrentPattern($valuePattern).SetValue('retained child draft')
    $childField.SetFocus()
    Wait-Result 'child actual renderer keyboard focus' {
        (Browser-Focus $child $childPage) -and $childField.Current.HasKeyboardFocus
    } | Out-Null
    Send-OwnedKeys $child '{END}x'
    Wait-Result 'trusted activation installed child protection' {
        $fixture.Data('/state/child-protected') -eq 'true' -and (Value $childField) -ceq 'retained child draftx'
    } | Out-Null
    Capture -Target $child -Phase 'child-live' -Marker 0x286ba1
    if (Element $child 'Close Child fixture' -Invokable) {
        throw 'The CEF child exposed an unavailable tab-close action.'
    }
    $report.checks.Add('The separate Chromium page shared the inherited regular profile storage and kept an independent draft.')

    Close-Owned $child
    Wait-Result 'native unload prompt in the child with default Stay focused' {
        $stay = Element $child 'Stay' -Invokable
        (Element $child 'Leave this page?') -and $stay -and $stay.Current.HasKeyboardFocus
    } | Out-Null
    Capture $child 'child-unload'
    Invoke-Owned $child 'Stay'
    Wait-Result 'same live child page after native veto' {
        $field = Element $childPage 'Child fixture draft'
        if ($field -and (Value $field) -ceq 'retained child draftx') { $field }
    } | Out-Null
    Capture -Target $child -Phase 'child-after-stay' -Marker 0x286ba1
    if ((Value $mainField) -cne 'retained main draft') { throw 'The child veto changed the main draft.' }
    Close-Owned $child
    Invoke-Owned $child 'Leave'
    Wait-Result 'child retires and original Chromium regains foreground' {
        ![RegularChildNative]::IsWindow($child) -and (Browser-Focus $main $mainPage)
    } | Out-Null
    $snapshotPath = Join-Path $fixtureProfileRoot 'Workspace.json'
    $snapshot = Get-Content -LiteralPath $snapshotPath -Raw
    if (!$snapshot.Contains('/child-fixture') -or !$snapshot.Contains('/regular-fixture') -or
        $fixture.ChildRequests -ne 1 -or (Value $mainField) -cne 'retained main draft') {
        throw 'Caption close lost the child tab record or changed the original live page.'
    }
    Wait-Result 'durable child tab is available from the main sidebar' {
        Element $main 'Child fixture' -Invokable
    } | Out-Null
    Copy-Item -LiteralPath $snapshotPath -Destination (Join-Path $run 'Workspace-after-child.json')
    Capture -Target $main -Phase 'main-after-child' -Marker 0xc62e75
    $report.checks.Add('The native Stay action kept the exact child page and draft. Leave closed the child, retained its tab record and restored the original Chromium focus.')

    Send-OwnedKeys $main '^n'
    $next = Wait-Result 'Ctrl+N opened a new child' {
        $candidate = Find-Window ('Aven ' + [char]0x2014 + ' New Window')
        if ($candidate -and $candidate -ne $child) { $candidate }
    }
    $child = $next
    Ensure-CommandFocus $child | Out-Null
    if (Chromium $child) { throw 'The shortcut unexpectedly reloaded the retained tab into a new blank child.' }
    Close-Owned $child
    Wait-Result 'blank child retired and main renderer regained foreground' {
        ![RegularChildNative]::IsWindow($child) -and (Browser-Focus $main $mainPage)
    } | Out-Null
    $report.checks.Add('Physical Ctrl+N from the live original Chromium page opened a fresh accessible child.')
    $processHandle = $process.Handle
    $closeStart = [Diagnostics.Stopwatch]::GetTimestamp()
    Close-Owned $main
    $exit = [RegularChildNative]::ObserveExit($processHandle,26000).GetAwaiter().GetResult()
    $report.within_quit_deadline = $false
    $report.child_requests = $fixture.ChildRequests
    if ($exit.Item1 -ne 0) { throw 'The original browser did not signal exit within the observation limit.' }
    $process.Refresh()
    $report.exit_code = $process.ExitCode
    $report.quit_elapsed_ms = [Math]::Round(
        ($exit.Item2 - $closeStart) * 1000.0 / [Diagnostics.Stopwatch]::Frequency,3)
    $report.within_quit_deadline = $report.quit_elapsed_ms -le 12000
    if ($report.exit_code -ne 0 -or !$report.within_quit_deadline) {
        throw 'The original browser did not exit cleanly within 12 seconds.'
    }
    $report.status = 'passed'
} catch {
    $report.error = $_.Exception.Message
    $report.location = $_.ScriptStackTrace
    if ($process -and !$process.HasExited) {
        $report.owned_windows = @([RegularChildNative]::OwnedWindows($process.Id) | ForEach-Object {
            @{ hwnd=$_.ToInt64(); title=[RegularChildNative]::Title($_); class=[RegularChildNative]::ClassName($_);
                visible=[RegularChildNative]::IsWindowVisible($_);
                foreground=([RegularChildNative]::GetForegroundWindow() -eq $_) }
        })
        if ($main) {
            foreach ($label in @('Could not open a new window.',
                                 'Could not open a new window for this profile.',
                                 'Close the other window before closing this window.')) {
                if (Element $main $label) { $report.main_status = $label; break }
            }
        }
        if ($main) {
            try { Capture $main 'main-on-error' }
            catch { $report.main_capture_error = $_.Exception.GetType().FullName }
        }
        if ($child) {
            try { Capture $child 'child-on-error' }
            catch { $report.child_capture_error = $_.Exception.GetType().FullName }
        }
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
