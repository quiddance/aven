param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$WindowCapture,
    [string]$OutputRoot = (Join-Path $PSScriptRoot '..\..\..\.local\windows-e2e'),
    [switch]$VisibleOwnerOnly
)

$ErrorActionPreference = 'Stop'
$exe = (Resolve-Path -LiteralPath $Executable).Path
$captureHelper = (Resolve-Path -LiteralPath $WindowCapture).Path
$fixtureProfileRoot = Join-Path ([IO.Path]::GetTempPath()) ('aven-private-fixture-' + [Guid]::NewGuid().ToString('N'))
$run = Join-Path $OutputRoot (([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')) + '-windows-private-product')
New-Item -ItemType Directory -Path $fixtureProfileRoot,$run | Out-Null
$report = [ordered]@{ executable=$exe; status='failed'; architecture=$env:PROCESSOR_ARCHITECTURE
    started_utc=[DateTime]::UtcNow.ToString('o')
    visible_owner_only=$VisibleOwnerOnly.IsPresent
    checks=[Collections.Generic.List[string]]::new(); captures=[Collections.Generic.List[object]]::new()
    keyboard_activation=[Collections.Generic.List[string]]::new(); hashes=[ordered]@{} }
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

public sealed class PrivateFixture : IDisposable {
    private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
    private readonly ConcurrentDictionary<string,string> beacons = new ConcurrentDictionary<string,string>();
    public PrivateFixture() { listener.Start(); Task.Run((Action)Serve); }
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
                    bool priv = path == "/private-fixture";
                    string id = regular ? "regular" : "private";
                    string label = regular ? "Regular fixture draft" : "Private fixture draft";
                    string title = regular ? "Regular fixture" : "Private fixture";
                    string mark = regular ? "#c62e75" : "#286ba1";
                    string body = "<!doctype html><title>" + title + "</title><style>body{font:26px system-ui;padding:42px;background:#eef1f7;}input{font:inherit}.marker{position:fixed;right:30px;bottom:30px;width:50px;height:50px;background:" + mark + "}</style><h1>" + title + "</h1><label>Draft <input aria-label='" + label + "'></label><div class=marker></div>" +
                        "<script>let draft=document.querySelector('input'); let cookie=(document.cookie.match(/(?:^|; )marker=([^;]+)/)||[])[1]||'none'; let storage=localStorage.getItem('marker')||'none';" +
                        "fetch('/state/" + id + "?'+encodeURIComponent(cookie+'|'+storage)); document.cookie='marker=" + id + ";path=/;max-age=3600'; localStorage.setItem('marker','" + id + "');" +
                        "draft.oninput=()=>{window.onbeforeunload=draft.value ? e=>{e.preventDefault();e.returnValue='';} : null; fetch('/state/" + id + "-protected?'+Boolean(window.onbeforeunload));};" +
                        "let readMarker=()=>fetch('/state/" + id + "-current?'+encodeURIComponent((document.cookie.match(/(?:^|; )marker=([^;]+)/)||[])[1]+'|'+localStorage.getItem('marker'))); readMarker();setInterval(readMarker,1000);</script>";
                    byte[] output = regular || priv ? Encoding.UTF8.GetBytes(body) : new byte[0];
                    var header = Encoding.ASCII.GetBytes("HTTP/1.1 " + (output.Length > 0 ? "200 OK" : "204 No Content") + "\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: " + output.Length + "\r\n\r\n");
                    stream.Write(header, 0, header.Length); stream.Write(output, 0, output.Length);
                } catch (System.IO.IOException) {}
            }
        }
    }
    public void Dispose() { listener.Stop(); }
}
public static class PrivateNative {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int left, top, right, bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct Gui {
        public uint size, flags; public IntPtr active, focus, capture, menu, move, caret;
        public Rect caretBounds;
    }
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd);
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
    public static IntPtr Focus(IntPtr hwnd) {
        uint process;
        var info = new Gui(); info.size = (uint)Marshal.SizeOf(typeof(Gui));
        var thread = GetWindowThreadProcessId(hwnd, out process);
        return thread != 0 && GetGUIThreadInfo(thread, ref info) ? info.focus : IntPtr.Zero;
    }
}
'@
    [PrivateNative]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
    $fixture = [PrivateFixture]::new()
    $url = 'http://127.0.0.1:{0}/regular-fixture' -f $fixture.Port
    foreach ($file in @('AvenPrototype.exe','AvenPrototype.dll','AvenWinUI.dll','AvenCoreDesktopBridge.dll')) {
        $report.hashes[$file] = (Get-FileHash -LiteralPath (Join-Path (Split-Path $exe) $file)).Hash
    }
    $process = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) `
        -ArgumentList @('--force-renderer-accessibility', ('--user-data-dir="' + $fixtureProfileRoot + '"'), $url) -PassThru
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
            [PrivateNative]::Owned($Target,$process.Id)
    }
    function Element([IntPtr]$Target, [string]$Name, [switch]$TextInput, [switch]$Invokable) {
        if (![PrivateNative]::Owned($Target,$process.Id)) { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
        $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Name)
        $roots = @($root)
        foreach ($popup in [PrivateNative]::OwnedWindows($process.Id)) {
            if ($popup -ne $Target -and [PrivateNative]::GetWindow($popup,4) -eq $Target) {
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
        if (!(OwnsProcess $Target) -or ($Target -ne $main -and [PrivateNative]::GetWindow($Target,4) -ne $main)) {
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
    function PrivateClose([IntPtr]$Target) {
        if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or
            ![PrivateNative]::PostMessage($Target,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) { throw 'Owned close request failed.' }
    }
    function RegularClose {
        if (!(OwnsProcess $main) -or ![PrivateNative]::PostMessage($main,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) {
            throw 'Exact ordinary close request failed.'
        }
    }
    function WindowState([IntPtr]$Target) {
        $style = [PrivateNative]::GetWindowLongPtr($Target,-20).ToInt64()
        @{ hwnd=$Target.ToInt64(); visible=[PrivateNative]::IsWindowVisible($Target);
            dpi=[PrivateNative]::GetDpiForWindow($Target);
            minimized=[PrivateNative]::IsIconic($Target);
            owner=[PrivateNative]::GetWindow($Target,4).ToInt64();
            toolwindow=($style -band 0x80) -ne 0; appwindow=($style -band 0x40000) -ne 0;
            foreground=([PrivateNative]::GetForegroundWindow() -eq $Target);
            focus=[PrivateNative]::Focus($Target).ToInt64() }
    }
    function Invoke-Owned([IntPtr]$Target,[string]$Label) {
        if (!(OwnsProcess $Target)) { throw 'Automation target ownership changed.' }
        $button = Wait-Result $Label { Element $Target $Label -Invokable }
        $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    }
    function Read-PrivateWindow {
        $targets = [PrivateNative]::OwnedWindows($process.Id)
        $report.owned_windows = @($targets | ForEach-Object {
            @{ state=(WindowState $_); title=[PrivateNative]::Title($_); class=[PrivateNative]::ClassName($_) }
        })
        foreach ($target in $targets) {
            if ([PrivateNative]::IsWindowVisible($target) -and
                [PrivateNative]::Title($target) -like 'Aven*Private Browsing') {
                if ([PrivateNative]::GetWindow($target,4) -ne $main) {
                    throw 'The native Private Browsing window has the wrong owner.'
                }
                return $target
            }
        }
    }
    function OwnsForeground([IntPtr]$Target) {
        if (!(OwnsProcess $Target)) { return $false }
        $foreground = [PrivateNative]::GetForegroundWindow()
        $foreground -eq $Target -or
            ([PrivateNative]::Owned($foreground,$process.Id) -and
             [PrivateNative]::GetWindow($foreground,4) -eq $Target)
    }
    function CommandField([IntPtr]$Target) {
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        if ($focused -and $focused.Current.ProcessId -eq $process.Id -and
            $focused.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
            $focused.Current.Name -eq 'Search or Enter URL' -and (OwnsForeground $Target)) {
            return $focused
        }
        Element $Target 'Search or Enter URL' -TextInput
    }
    function Send-OwnedKeys([IntPtr]$Target,[string]$Keys) {
        if (!(OwnsForeground $Target)) { throw 'Aven does not own the foreground for this input.' }
        [Windows.Forms.SendKeys]::SendWait($Keys)
        $report.keyboard_activation.Add($Keys)
    }
    function BrowserChild([IntPtr]$Target) {
        foreach ($child in [PrivateNative]::Children($Target)) {
            if ([PrivateNative]::Owned($child,$process.Id) -and
                [PrivateNative]::GetParent($child) -eq $Target -and
                [PrivateNative]::ClassName($child) -eq 'CefBrowserWindow') {
                return $child
            }
        }
    }
    function Open-Private([bool]$Shortcut) {
        if ($Shortcut) {
            Send-OwnedKeys $main '^+n'
        } else {
            $menu = if ($VisibleOwnerOnly) { 'Aven Menu' } else { 'Create New' }
            Invoke-Owned $main $menu
            Invoke-Owned $main 'New Private Window'
        }
        Wait-Result 'exact owned Private Browsing window' { Read-PrivateWindow }
    }
    function Load-Private([IntPtr]$Target) {
        Wait-Result 'ready private empty action' {
            $button = Element $Target 'Search or enter a URL' -Invokable
            $button -and $button.Current.IsEnabled
        } | Out-Null
        Invoke-Owned $Target 'Search or enter a URL'
        $fieldControl = Wait-Result 'private command field' { CommandField $Target }
        $fieldControl.GetCurrentPattern($vp).SetValue("http://127.0.0.1:$($fixture.Port)/private-fixture")
        if (OwnsForeground $Target) {
            Send-OwnedKeys $Target '{ENTER}'
        } else {
            Invoke-Owned $Target 'Open URL'
        }
        Wait-Result 'live private Chromium child HWND' { BrowserChild $Target }
    }
    $main = Wait-Result 'legacy browser HWND' {
        foreach ($target in [PrivateNative]::OwnedWindows($process.Id)) {
            if ([PrivateNative]::GetWindow($target,4) -eq [IntPtr]::Zero -and
                [PrivateNative]::IsWindowVisible($target) -and
                [PrivateNative]::Title($target) -eq 'Aven' -and (OwnsProcess $target)) {
                return $target
            }
        }
    }
    $vp=[Windows.Automation.ValuePattern]::Pattern
    Wait-Result 'fresh regular site storage' { $fixture.Data('/state/regular') -eq 'none|none' } | Out-Null
    $regular = Wait-Result 'regular browser accessibility' { Element $main 'Regular fixture draft' }
    $regular.GetCurrentPattern($vp).SetValue('retained original regular draft')
    Wait-Result 'ordinary page installed beforeunload' { $fixture.Data('/state/regular-protected') -eq 'true' } | Out-Null
    Capture -Target $main -Phase 'regular-before' -Marker 0xc62e75
    Wait-Result 'ordinary foreground and Chromium draft' { OwnsForeground $main } | Out-Null
    $private = Open-Private $false
    Wait-Result 'private native heading and explanation' {
        (Element $private 'Private Browsing') -and
        (Element $private 'Cookies and browsing activity are cleared when this window closes.')
    } | Out-Null
    Capture $private 'private-empty'
    if ($VisibleOwnerOnly) {
        $regularChild = Wait-Result 'ordinary Chromium child' { BrowserChild $main }
        Wait-Result 'new blank private window owns foreground' {
            (OwnsForeground $private) -and [PrivateNative]::IsWindowVisible($main)
        } | Out-Null
        if (BrowserChild $private) { throw 'The private window is not empty.' }
        $report.visible_owner_before_close = @{ ordinary=(WindowState $main); private=(WindowState $private) }
        PrivateClose $private
        $restored = Wait-Result 'visible owner, original Chromium and original field regain foreground focus' {
            if ([PrivateNative]::IsWindow($private) -or !(OwnsForeground $main) -or
                [PrivateNative]::GetParent($regularChild) -ne $main) { return }
            $draft = Element $regularChild 'Regular fixture draft'
            if ($draft -and $draft.Current.HasKeyboardFocus) { $draft }
        }
        if ($restored.GetCurrentPattern($vp).Current.Value -cne 'retained original regular draft') {
            throw 'The original ordinary draft changed when the blank private window closed.'
        }
        $report.visible_owner_restored = WindowState $main
        Capture -Target $main -Phase 'regular-restored' -Marker 0xc62e75
        $report.checks.Add('Aven Menu opened the foreground private window. Closing it returned foreground and keyboard focus to the original visible Chromium draft.')
        RegularClose
        Invoke-Owned $main 'Leave'
        if (!$process.WaitForExit(12000) -or $process.ExitCode -ne 0) {
            throw 'The ordinary window did not close cleanly after restoring focus.'
        }
        $report.checks.Add('The ordinary page honored beforeunload and closed the browser cleanly.')
        $report.status='passed'
        exit 0
    }
    $privateChild = Load-Private $private
    Wait-Result 'isolated private site data' { $fixture.Data('/state/private') -eq 'none|none' } | Out-Null
    $privateField = Wait-Result 'private Chromium editable draft' { Element $privateChild 'Private fixture draft' }
    $privateField.GetCurrentPattern($vp).SetValue('retained private draft through veto')
    Wait-Result 'private page installed beforeunload' { $fixture.Data('/state/private-protected') -eq 'true' } | Out-Null
    Capture -Target $private -Phase 'private-live' -Marker 0x286ba1
    Wait-Result 'private page owns keyboard focus' { OwnsForeground $private } | Out-Null
    Send-OwnedKeys $private '^l'
    $edit = Wait-Result 'focused private address input' {
        $field = CommandField $private
        if ($field -and $field.Current.HasKeyboardFocus) { $field }
    }
    if ($edit.GetCurrentPattern($vp).Current.Value -ne "http://127.0.0.1:$($fixture.Port)/private-fixture" -or
        [PrivateNative]::IsWindowVisible($privateChild)) {
        throw 'The focused private command did not retain its address or protect Chromium airspace.'
    }
    Send-OwnedKeys $private '{ESC}'
    Wait-Result 'private command Escape resumed draft and focus' {
        $resumed = Element $privateChild 'Private fixture draft'
        $resumed -and $resumed.Current.HasKeyboardFocus -and
            $resumed.GetCurrentPattern($vp).Current.Value -ceq 'retained private draft through veto'
    } | Out-Null
    $report.checks.Add('Create New opened the real owned Private Browsing window. The private Swift command loaded a distinct Chromium page with isolated same-origin site storage.')
    $report.checks.Add('Ctrl+L opened the current private address. Escape restored the original focused Chromium draft.')

    $regularChild = Wait-Result 'original ordinary Chromium HWND' { BrowserChild $main }
    $report.before_park = @{ regular=(WindowState $main); private=(WindowState $private) }
    RegularClose
    Wait-Result 'ordinary native window parks and private stays visible' {
        [PrivateNative]::Owned($main,$process.Id) -and ![PrivateNative]::IsWindowVisible($main) -and
        ![PrivateNative]::IsIconic($main) -and [PrivateNative]::IsWindowVisible($private) -and
        [PrivateNative]::GetParent($regularChild) -eq $main
    } | Out-Null
    $report.parked = @{ regular=(WindowState $main); private=(WindowState $private) }
    if (!$report.parked.private.foreground) {
        throw 'The private window lost foreground when its owner parked.'
    }
    Capture -Target $private -Phase 'private-owner-parked' -Marker 0x286ba1
    $report.checks.Add('The regular caption close retained its HWND and Chromium child while the private page stayed painted.')

    PrivateClose $private
    $stay = Wait-Result 'private Stay action focused' {
        $button = Element $private 'Stay on Page'
        if ($button -and $button.Current.HasKeyboardFocus) { $button }
    }
    if ([PrivateNative]::IsWindowVisible($privateChild)) { throw 'Chromium can obscure the private modal.' }
    Capture $private 'private-confirmation'
    $report.private_prompt = @{ focused=$stay.Current.HasKeyboardFocus; native=(WindowState $private) }
    Send-OwnedKeys $private '{ESC}'
    Wait-Result 'Escape retained private draft' {
        $candidate=Element $privateChild 'Private fixture draft'
        $candidate -and $candidate.GetCurrentPattern($vp).Current.Value -ceq 'retained private draft through veto'
    } | Out-Null
    if ([PrivateNative]::IsWindowVisible($main)) { throw 'Private Escape resurfaced the ordinary window.' }
    Capture -Target $private -Phase 'private-after-escape' -Marker 0x286ba1
    PrivateClose $private
    Invoke-Owned $private 'Leave Page'
    Wait-Result 'private session retired and exact ordinary window restored' {
        ![PrivateNative]::IsWindow($private) -and [PrivateNative]::IsWindowVisible($main) -and
        [PrivateNative]::GetParent($regularChild) -eq $main
    } | Out-Null
    $regular = Wait-Result 'ordinary draft restored with focus' {
        $candidate=Element $regularChild 'Regular fixture draft'
        if ($candidate -and $candidate.Current.HasKeyboardFocus) { $candidate }
    }
    if ($regular.GetCurrentPattern($vp).Current.Value -cne 'retained original regular draft') {
        throw 'Ordinary draft changed during parking.'
    }
    Capture -Target $main -Phase 'regular-restored' -Marker 0xc62e75
    $report.checks.Add('The visible native private modal focused Stay. Escape retained the live private draft, and Leave restored the original ordinary renderer and focus.')

    $fixture.Reset('/state/private')
    $reopened = Open-Private $true
    if (Element $reopened 'Private fixture draft') { throw 'Fresh private window restored an old page.' }
    if ($reopened -eq $private) { throw 'The new runner received the old private window.' }
    $reopenedChild = Load-Private $reopened
    Wait-Result 'zero old private cookie and localStorage on shortcut reopen' {
        ($fixture.Data('/state/private') -eq 'none|none') -and (Element $reopenedChild 'Private fixture draft')
    } | Out-Null
    PrivateClose $reopened
    Wait-Result 'second private native window destroyed' { ![PrivateNative]::IsWindow($reopened) } | Out-Null
    Wait-Result 'ordinary site data and draft remain' {
        $candidate=Element $regularChild 'Regular fixture draft'
        ($fixture.Data('/state/regular-current') -eq 'regular|regular') -and
            $candidate -and $candidate.GetCurrentPattern($vp).Current.Value -ceq 'retained original regular draft'
    } | Out-Null
    $snapshot = Get-Content -LiteralPath (Join-Path $fixtureProfileRoot 'Workspace.json') -Raw
    if ($snapshot -match 'private-fixture|retained private draft') { throw 'Private state escaped into saved Workspace.' }
    $report.checks.Add('Ctrl+Shift+N reopened an empty private session. The new renderer loaded with no prior private site data or regular Workspace records.')

    RegularClose
    Invoke-Owned $main 'Stay'
    Wait-Result 'ordinary close veto preserved its own draft' {
        $candidate = Element $regularChild 'Regular fixture draft'
        $candidate -and $candidate.GetCurrentPattern($vp).Current.Value -ceq 'retained original regular draft'
    } | Out-Null
    Capture -Target $main -Phase 'regular-veto' -Marker 0xc62e75
    RegularClose
    Invoke-Owned $main 'Leave'
    if (!$process.WaitForExit(12000) -or $process.ExitCode -ne 0) {
        throw 'The ordinary window did not close cleanly.'
    }
    $report.checks.Add('The ordinary browser retained its draft through an independent close veto and then exited cleanly.')
    $report.status='passed'
} catch {
    $report.error = $_.Exception.Message
    $report.location = $_.ScriptStackTrace
    if (!$main -and $process -and !$process.HasExited) {
        $report.own_startup_windows = @([PrivateNative]::OwnedWindows($process.Id) | ForEach-Object {
            @{ state=(WindowState $_); title=[PrivateNative]::Title($_); class=[PrivateNative]::ClassName($_) }
        })
    }
    if ($main -and $process -and !$process.HasExited -and (OwnsProcess $main)) {
        $report.regular_on_error = WindowState $main
        foreach ($label in @('Could not start a private browsing session.',
                             'Could not start private browsing.',
                             'Private browsing is available from the default profile only.',
                             'Private browsing is unavailable with the current browser flags.')) {
            if (Element $main $label) { $report.visible_status = $label; break }
        }
        try { Capture $main 'regular-on-error' }
        catch { $report.main_capture_error = $_.Exception.GetType().FullName }
    }
} finally {
    if ($process -and !$process.HasExited) { $process.Kill(); $process.WaitForExit(3000) | Out-Null }
    if ($fixture) { $fixture.Dispose() }
    Remove-Item -LiteralPath $fixtureProfileRoot -Recurse -Force -ErrorAction SilentlyContinue
    $report.finished_utc = [DateTime]::UtcNow.ToString('o')
    $report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $run 'result.json') -Encoding UTF8
    Write-Output ($report.status+' '+$run)
}
if ($report.status -ne 'passed') { exit 1 }
