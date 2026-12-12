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
    private readonly byte[] privatePng;
    private readonly byte[] privateAudio;
    public PrivateFixture(byte[] png, byte[] audio) {
        if (png == null || png.Length == 0 || png.Length > 1048576 ||
            audio == null || audio.Length == 0 || audio.Length > 1048576) throw new ArgumentException("Invalid owned media payload.");
        privatePng = (byte[])png.Clone();
        privateAudio = (byte[])audio.Clone();
        listener.Start(); Task.Run((Action)Serve);
    }
    public int Port { get { return ((IPEndPoint)listener.LocalEndpoint).Port; } }
    public int Count(string path) { int value; return requests.TryGetValue(path, out value) ? value : 0; }
    private readonly ConcurrentDictionary<string,int> requests = new ConcurrentDictionary<string,int>();
    private readonly ConcurrentDictionary<string,TaskCompletionSource<bool>> loading = new ConcurrentDictionary<string,TaskCompletionSource<bool>>();
    public void HoldLoading(string path) {
        if (path != "/private-loading-a" && path != "/private-loading-b") throw new ArgumentException("Unknown loading fixture.", "path");
        if (disposed || !loading.TryAdd(path, new TaskCompletionSource<bool>())) throw new InvalidOperationException("Loading fixture is already held or disposed.");
        if (disposed) { ReleaseLoading(path); throw new ObjectDisposedException("PrivateFixture"); }
    }
    public void ReleaseLoading(string path) {
        TaskCompletionSource<bool> gate;
        if (loading.TryRemove(path, out gate)) gate.TrySetResult(true);
    }
    public void ReleaseLoading() {
        ReleaseLoading("/private-loading-a");
        ReleaseLoading("/private-loading-b");
    }
    private long slowBytes;
    private long privateSlowBytes;
    private volatile bool disposed;
    public long SlowBytes { get { return System.Threading.Interlocked.Read(ref slowBytes); } }
    public long PrivateSlowBytes { get { return System.Threading.Interlocked.Read(ref privateSlowBytes); } }
    private void Attachment(NetworkStream stream, string path) {
        bool privateSlow = path == "/attachment-private-slow";
        bool slow = path == "/attachment-slow" || privateSlow;
        bool png = path == "/attachment-private-png", audio = path == "/attachment-private-wav";
        string name = png ? "aven-private.png" : audio ? "aven-private.wav" : (privateSlow ? "aven-private-slow.bin" : (slow ? "aven-slow.bin" : (path == "/attachment-private" ? "aven-private.txt" : "aven-complete.txt")));
        byte[] data = png ? privatePng : audio ? privateAudio : (slow ? new byte[16384] : Encoding.ASCII.GetBytes(path == "/attachment-private" ? "Aven private download witness\n" : "Aven local download witness\n"));
        int chunks = slow ? 2048 : 1;
        var header = Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nContent-Type: " + (png ? "image/png" : audio ? "audio/wav" : (path == "/attachment-private" ? "text/plain" : "application/octet-stream")) + "\r\n" +
            "Content-Disposition: attachment; filename=\"" + name + "\"\r\nCache-Control: no-store\r\n" +
            "Content-Length: " + (data.Length * chunks) + "\r\nConnection: close\r\n\r\n");
        stream.Write(header, 0, header.Length);
        for (int i = 0; i < chunks && !disposed; i++) {
            stream.Write(data, 0, data.Length);
            if (slow) {
                if (privateSlow) System.Threading.Interlocked.Add(ref privateSlowBytes, data.Length);
                else System.Threading.Interlocked.Add(ref slowBytes, data.Length);
                System.Threading.Thread.Sleep(40);
            }
        }
    }
    public void Reset(string path) { string removed; beacons.TryRemove(path, out removed); }
    public string Data(string path) { string value; return beacons.TryGetValue(path, out value) ? value : null; }
    private void Serve() {
        while (true) {
            TcpClient client;
            try { client = listener.AcceptTcpClient(); }
            catch (SocketException) { return; }
            catch (ObjectDisposedException) { return; }
            var accepted = client;
            Task.Run(() => Respond(accepted));
        }
    }
    private void Respond(TcpClient client) {
            using (client) {
                client.ReceiveTimeout = 5000;
                client.SendTimeout = 12000;
                client.SendBufferSize = 32768;
                var stream = client.GetStream();
                try {
                    var buffer = new byte[4096];
                    var request = Encoding.ASCII.GetString(buffer, 0, stream.Read(buffer, 0, buffer.Length));
                    var bits = request.Split(' ');
                    if (bits.Length < 3 || bits[0] != "GET") return;
                    string path = bits[1];
                    requests.AddOrUpdate(path.Split('?')[0], 1, (key, count) => count + 1);
                    if (path.StartsWith("/state/", StringComparison.Ordinal)) {
                        var query = path.IndexOf('?');
                        if (query > 0) beacons[path.Substring(0, query)] = Uri.UnescapeDataString(path.Substring(query + 1));
                    }
                    if (path == "/attachment-complete" || path == "/attachment-slow" || path == "/attachment-private" || path == "/attachment-private-slow" ||
                        path == "/attachment-private-png" || path == "/attachment-private-wav") {
                        Attachment(stream, path);
                        return;
                    }
                    bool regular = path == "/regular-fixture";
                    bool priv = path == "/private-fixture";
                    string id = regular ? "regular" : "private";
                    string label = regular ? "Regular fixture draft" : "Private fixture draft";
                    string title = regular ? "Regular fixture" : "Private fixture";
                    string mark = regular ? "#c62e75" : "#286ba1";
                    const string probeControls = "<button id=popup>Private popup probe</button><button id=external>Private external scheme probe</button>";
                    string body = "<!doctype html><title>" + title + "</title><style>body{font:26px system-ui;padding:42px;background:#eef1f7;}input{font:inherit}.marker{position:fixed;right:30px;bottom:30px;width:50px;height:50px;background:" + mark + "}</style><h1>" + title + "</h1><label>Draft <input aria-label='" + label + "'></label><div class=marker></div>" + (priv ? probeControls : "") +
                        "<script>let draft=document.querySelector('input'); let cookie=(document.cookie.match(/(?:^|; )marker=([^;]+)/)||[])[1]||'none'; let storage=localStorage.getItem('marker')||'none';" +
                        "fetch('/state/" + id + "?'+encodeURIComponent(cookie+'|'+storage)); document.cookie='marker=" + id + ";path=/;max-age=3600'; localStorage.setItem('marker','" + id + "');" +
                        "draft.oninput=e=>{window.onbeforeunload=draft.value ? e=>{" +
                        (regular ? "fetch('/state/regular-unload-entry?true',{keepalive:true});" : "") +
                        "e.preventDefault();e.returnValue='';} : null; fetch('/state/" + id + "-protected?'+Boolean(window.onbeforeunload));" +
                        (id == "private" ? "if(e.data==='x')fetch('/state/private-veto-input?'+Boolean(e.isTrusted));" : "") + "};" +
                        "let readMarker=()=>fetch('/state/" + id + "-current?'+encodeURIComponent((document.cookie.match(/(?:^|; )marker=([^;]+)/)||[])[1]+'|'+localStorage.getItem('marker'))); readMarker();setInterval(readMarker,1000);" +
                        "if(document.querySelector('#popup')){document.querySelector('#popup').onclick=e=>{let w=window.open('/popup-target','_blank');fetch('/state/pop?'+e.isTrusted+'|'+(w===null));if(w)w.close()};" +
                        "document.querySelector('#external').onclick=e=>{fetch('/state/external?'+e.isTrusted);location.href='aven-private-evidence-unregistered:rejected'};}</script>";
                    if (regular) body += "<p><a id=complete href='/attachment-complete'>Download complete fixture</a> " +
                        "<a id=slow href='/attachment-slow'>Download slow fixture</a></p>" +
                        "<script>for(const id of ['complete','slow'])document.getElementById(id).onclick=" +
                        "e=>fetch('/state/download-'+id+'?'+e.isTrusted,{keepalive:true});</script>";
                    bool loadingDocument = path == "/private-loading-a" || path == "/private-loading-b";
                    bool multi = path == "/private-a" || path == "/private-b" ||
                                 path == "/private-c" || path == "/private-fresh" || path == "/private-relaunch" || loadingDocument;
                    if (multi) body = PrivateDocument(path.Substring(1));
                    byte[] output = regular || priv || multi ? Encoding.UTF8.GetBytes(body) : new byte[0];
                    TaskCompletionSource<bool> gate = null;
                    bool held = loadingDocument && loading.TryGetValue(path, out gate);
                    if (!held) gate = null;
                    var header = Encoding.ASCII.GetBytes("HTTP/1.1 " + (output.Length > 0 ? "200 OK" : "204 No Content") + "\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n" +
                        (loadingDocument ? "Cache-Control: no-store\r\n" : "") + "Content-Length: " + (output.Length + (held ? 1 : 0)) + "\r\n\r\n");
                    stream.Write(header, 0, header.Length); stream.Write(output, 0, output.Length);
                    // The DOM is usable while its final whitespace byte is held.
                    // Every response is bounded and Dispose releases every gate.
                    if (held && gate.Task.Wait(TimeSpan.FromSeconds(120)) && !disposed) stream.WriteByte(32);
                } catch (System.IO.IOException) {}
            }
    }
    private static string PrivateDocument(string id) {
        string name = id == "private-loading-a" ? "Loading Alpha" : (id == "private-loading-b" ? "Loading Bravo" :
            (id == "private-a" ? "Alpha" : (id == "private-b" ? "Bravo" : (id == "private-c" ? "Charlie" : "Fresh"))));
        string title = "Private " + name + " fixture";
        string token = Guid.NewGuid().ToString("N");
        return "<!doctype html><title>" + title + "</title>" +
            "<style>body{font:26px system-ui;padding:42px;background:#eef1f7;}input,button{font:inherit}</style>" +
            "<h1>" + title + "</h1><p>Private document " + token + "</p>" +
            "<label>Draft <input aria-label='Private " + name + " draft'></label>" +
            "<button id=save>Mark draft saved</button> " +
            "<a id=attachment href='/attachment-private'>Private download fixture</a> " +
            "<a id=attachmentSlow href='/attachment-private-slow'>Private slow download fixture</a> " +
            "<a id=attachmentPng href='/attachment-private-png'>Private image download fixture</a> " +
            "<a id=attachmentAudio href='/attachment-private-wav'>Private audio download fixture</a>" +
            "<script>const id='" + id + "',token='" + token + "',draft=document.querySelector('input');" +
            "const state=(key,value)=>fetch('/state/'+id+key+'?'+encodeURIComponent(value),{keepalive:true});" +
            "const read=()=>((document.cookie.match(/(?:^|; )marker=([^;]+)/)||[])[1]||'none')+'|'+(localStorage.getItem('marker')||'none');" +
            "state('',read());state('-document',token);document.cookie='marker=private;path=/;max-age=3600';localStorage.setItem('marker','private');" +
            "state('-current',read());" +
            "document.querySelector('#attachment').onclick=e=>state('-download',token+'|'+e.isTrusted);" +
            "document.querySelector('#attachmentSlow').onclick=e=>state('-slow-download',token+'|'+e.isTrusted);" +
            "document.querySelector('#attachmentPng').onclick=e=>state('-png-download',token+'|'+e.isTrusted);" +
            "document.querySelector('#attachmentAudio').onclick=e=>state('-wav-download',token+'|'+e.isTrusted);" +
            "const pointerRole=node=>node===draft?'draft':node===document.getElementById('attachment')?'attachment':node===document.getElementById('attachmentSlow')?'attachmentSlow':node===document.getElementById('attachmentPng')?'attachmentPng':node===document.getElementById('attachmentAudio')?'attachmentAudio':node===document.getElementById('save')?'save':'other';" +
            "const linkPoint=node=>{const rects=Array.from(node.getClientRects()).slice(0,8).map(r=>({x:r.x,y:r.y,width:r.width,height:r.height,cx:r.x+r.width/2,cy:r.y+r.height/2}));const point=rects.find(r=>r.width>=8&&r.height>=8&&r.cx>0&&r.cy>0&&r.cx<innerWidth&&r.cy<innerHeight&&document.elementFromPoint(r.cx,r.cy)===node);return {role:pointerRole(node),rects,point:point?{x:point.cx,y:point.cy}:null};};" +
            "const pointerGeometry=()=>{let r=document.getElementById('attachment').getBoundingClientRect();return {token,dpr:devicePixelRatio,innerWidth,innerHeight,anchor:{x:r.x,y:r.y,width:r.width,height:r.height},links:{attachment:linkPoint(document.getElementById('attachment')),attachmentSlow:linkPoint(document.getElementById('attachmentSlow')),attachmentPng:linkPoint(document.getElementById('attachmentPng')),attachmentAudio:linkPoint(document.getElementById('attachmentAudio'))}};};" +
            "for(const type of ['pointerdown','pointerup','click'])document.addEventListener(type,e=>state('-pointer-'+type,JSON.stringify(Object.assign(pointerGeometry(),{type,trusted:e.isTrusted,target:pointerRole(e.target),active:pointerRole(document.activeElement),hasFocus:document.hasFocus(),clientX:e.clientX,clientY:e.clientY,screenX:e.screenX,screenY:e.screenY,button:e.button,buttons:e.buttons}))),true);" +
            "requestAnimationFrame(()=>state('-pointer-geometry',JSON.stringify(pointerGeometry())));" +
            "window.addEventListener('resize',()=>state('-pointer-geometry',JSON.stringify(pointerGeometry())));" +
            "for(const type of ['pointerdown','pointerup','click','focusin','focusout']){" +
            "document.addEventListener(type,e=>state('-focus-probe-'+type,[token,e.isTrusted,e.target===draft,document.activeElement===draft,document.hasFocus()].join('|')),true);}" +
            "draft.oninput=e=>{window.onbeforeunload=draft.value?event=>{state('-unload',token);event.preventDefault();event.returnValue='';}:null;" +
            "state('-input',token+'|'+draft.value+'|'+e.isTrusted);};" +
            "document.querySelector('#save').onclick=e=>{if(e.isTrusted){window.onbeforeunload=null;state('-saved',token+'|'+draft.value+'|true');}};" +
            (id.StartsWith("private-loading-", StringComparison.Ordinal) ? "window.addEventListener('load',()=>state('-loaded',token));" : "") + "</script>";
    }
    public void Dispose() { disposed = true; ReleaseLoading(); listener.Stop(); }
}
public static class PrivateNative {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int left, top, right, bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int x, y; }
    [StructLayout(LayoutKind.Sequential)] public struct Gui {
        public uint size, flags; public IntPtr active, focus, capture, menu, move, caret;
        public Rect caretBounds;
    }
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hwnd, uint command);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPhysicalPoint(Point point);
    [DllImport("user32.dll")] private static extern bool GetPhysicalCursorPos(out Point point);
    public static int[] PhysicalCursor() {
        Point point;
        return GetPhysicalCursorPos(out point) ? new int[] { point.x, point.y } : null;
    }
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
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr hwnd);
    public static IntPtr[] DialogChildren(IntPtr owner, out bool truncated) {
        var windows = new System.Collections.Generic.List<IntPtr>();
        bool stopped = false;
        EnumChildWindows(owner, delegate(IntPtr candidate, IntPtr ignored) {
            if (windows.Count >= 128) { stopped = true; return false; }
            windows.Add(candidate); return true;
        }, IntPtr.Zero);
        truncated = stopped;
        return windows.ToArray();
    }
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr hwnd, StringBuilder name, int count);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr hwnd, StringBuilder name, int count);
    public static string Title(IntPtr hwnd) {
        var text = new StringBuilder(256); GetWindowText(hwnd,text,text.Capacity); return text.ToString();
    }
    public static string ClassName(IntPtr hwnd) {
        var text = new StringBuilder(256); GetClassName(hwnd,text,text.Capacity); return text.ToString();
    }
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW")]
    private static extern IntPtr SendMessageTimeout(IntPtr hwnd, uint msg, IntPtr wp, IntPtr lp,
        uint flags, uint timeout, out IntPtr result);
    public static System.Drawing.Rectangle PhysicalFrame(IntPtr hwnd) {
        IntPtr previous = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (previous == IntPtr.Zero) return System.Drawing.Rectangle.Empty;
        try {
            Rect box;
            return GetWindowRect(hwnd, out box) && box.left < box.right && box.top < box.bottom
                ? System.Drawing.Rectangle.FromLTRB(box.left, box.top, box.right, box.bottom)
                : System.Drawing.Rectangle.Empty;
        } finally { SetThreadDpiAwarenessContext(previous); }
    }
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hwnd, ref Point point);
    public static System.Drawing.Rectangle PhysicalClient(IntPtr hwnd) {
        IntPtr prior = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (prior == IntPtr.Zero) return System.Drawing.Rectangle.Empty;
        try {
            Rect rect;
            if (!GetClientRect(hwnd, out rect)) return System.Drawing.Rectangle.Empty;
            Point topLeft = new Point { x = rect.left, y = rect.top };
            Point bottomRight = new Point { x = rect.right, y = rect.bottom };
            if (!ClientToScreen(hwnd, ref topLeft) || !ClientToScreen(hwnd, ref bottomRight) ||
                topLeft.x >= bottomRight.x || topLeft.y >= bottomRight.y) return System.Drawing.Rectangle.Empty;
            return System.Drawing.Rectangle.FromLTRB(topLeft.x, topLeft.y, bottomRight.x, bottomRight.y);
        } finally { SetThreadDpiAwarenessContext(prior); }
    }
    public static int NonClientHit(IntPtr hwnd, int x, int y) {
        return ReadRootHit(hwnd, x, y) ?? 0;
    }
    public static int? ReadRootHit(IntPtr hwnd, int x, int y) {
        if (GetForegroundWindow() != hwnd || x < short.MinValue || x > short.MaxValue ||
            y < short.MinValue || y > short.MaxValue || !PhysicalFrame(hwnd).Contains(x, y)) return null;
        var point = new IntPtr(unchecked((int)(((uint)y << 16) | ((uint)x & 0xffff))));
        IntPtr prior = SetThreadDpiAwarenessContext(new IntPtr(-4)), result;
        if (prior == IntPtr.Zero) return null;
        try {
            return SendMessageTimeout(hwnd, 0x0084, IntPtr.Zero, point, 2, 200, out result) != IntPtr.Zero
                ? (int?)result.ToInt32() : null;
        } finally { SetThreadDpiAwarenessContext(prior); }
    }
    public static IntPtr PhysicalHit(int x, int y) {
        return WindowFromPhysicalPoint(new Point { x=x, y=y });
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
    public static bool ReadGui(IntPtr hwnd, out uint thread, out uint process, out Gui info) {
        thread = GetWindowThreadProcessId(hwnd, out process);
        info = new Gui(); info.size = (uint)Marshal.SizeOf(typeof(Gui));
        return thread != 0 && GetGUIThreadInfo(thread, ref info);
    }
}
public static class AvenPrivateDownloadApis {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] private static extern IntPtr GetModuleHandleW(string name);
    [DllImport("kernel32.dll", CharSet=CharSet.Ansi, ExactSpelling=true)] private static extern IntPtr GetProcAddress(IntPtr module, string name);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] private static extern uint GetModuleFileNameW(IntPtr module, System.Text.StringBuilder path, int size);
    public static string ModulePath() {
        var path = new System.Text.StringBuilder(32768);
        return GetModuleFileNameW(GetModuleHandleW("user32.dll"), path, path.Capacity) != 0 ? path.ToString() : "";
    }
    public static bool Available(string name) {
        if (name != "GetForegroundWindow" && name != "GetParent" &&
            name != "IsWindowEnabled" && name != "IsWindowVisible") throw new ArgumentException("name");
        IntPtr module = GetModuleHandleW("user32.dll");
        return module != IntPtr.Zero && GetProcAddress(module, name) != IntPtr.Zero;
    }
}
