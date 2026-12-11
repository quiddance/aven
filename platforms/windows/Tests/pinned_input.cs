using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
public static class AvenPinnedInput {
    private static bool dragHeld;
    [StructLayout(LayoutKind.Sequential)]
    private struct FixtureFileInfo {
        public uint Attributes, CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
        public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }
    [DllImport("kernel32.dll", EntryPoint = "CreateFileW", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern Microsoft.Win32.SafeHandles.SafeFileHandle OpenFixtureDirectory(
        string path, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetFileInformationByHandle(Microsoft.Win32.SafeHandles.SafeFileHandle file, out FixtureFileInfo info);
    public static Microsoft.Win32.SafeHandles.SafeFileHandle HoldFixtureDirectory(string path) {
        const uint readControl = 0x20000, writeDac = 0x40000, readAttributes = 0x80;
        const uint backupSemantics = 0x02000000, openReparsePoint = 0x00200000;
        // No Delete sharing keeps the directory identity stable while its DACL changes.
        var handle = OpenFixtureDirectory(path, readControl | writeDac | readAttributes,
            3, IntPtr.Zero, 3, backupSemantics | openReparsePoint, IntPtr.Zero);
        if (handle.IsInvalid) {
            int error = Marshal.GetLastWin32Error(); handle.Dispose();
            throw new System.ComponentModel.Win32Exception(error);
        }
        try { FixtureDirectoryIdentity(handle); return handle; }
        catch { handle.Dispose(); throw; }
    }
    public static ulong[] FixtureDirectoryIdentity(Microsoft.Win32.SafeHandles.SafeFileHandle handle) {
        FixtureFileInfo info;
        if (handle == null || handle.IsClosed || handle.IsInvalid || !GetFileInformationByHandle(handle, out info))
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        if ((info.Attributes & 0x10) == 0 || (info.Attributes & 0x400) != 0)
            throw new InvalidOperationException("The fixture directory is not a plain directory.");
        return new[] { (ulong)info.Volume, ((ulong)info.IndexHigh << 32) | info.IndexLow };
    }

    [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] private static extern IntPtr GetProcessWindowStation();
    [DllImport("user32.dll")] private static extern IntPtr GetThreadDesktop(uint thread);
    [DllImport("user32.dll", EntryPoint = "GetUserObjectInformationW", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern bool GetUserObjectName(IntPtr handle, int index, StringBuilder value, int bytes, out int needed);
    [DllImport("user32.dll", EntryPoint = "GetUserObjectInformationW", ExactSpelling = true)]
    private static extern bool GetUserObjectInt(IntPtr handle, int index, out int value, int bytes, out int needed);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool IsWow64Process2(IntPtr process, out ushort processMachine, out ushort nativeMachine);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr first, IntPtr second);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr window, uint command);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW", ExactSpelling = true)]
    private static extern IntPtr GetWindowStyle(IntPtr window, int index);
    [DllImport("user32.dll", EntryPoint = "GetPropW", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern IntPtr GetWindowProperty(IntPtr window, string name);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr window, uint flags);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out NativeRect rect);
    [DllImport("user32.dll")] public static extern bool IsChild(IntPtr parent, IntPtr window);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr window, out NativeRect rect);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr window, ref Point point);
    [DllImport("user32.dll")] private static extern int GetWindowRgn(IntPtr window, IntPtr region);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateRectRgn(int left, int top, int right, int bottom);
    [DllImport("gdi32.dll")] private static extern bool PtInRegion(IntPtr region, int x, int y);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr value);
    [DllImport("user32.dll")] private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, NativeInput[] inputs, int size);
    [DllImport("user32.dll")] private static extern IntPtr WindowFromPhysicalPoint(Point point);
    [DllImport("user32.dll")] private static extern bool SetPhysicalCursorPos(int x, int y);
    [DllImport("user32.dll")] private static extern bool GetPhysicalCursorPos(out Point point);
    [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr window, EnumWindow callback, IntPtr value);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern int GetWindowTextW(IntPtr window, StringBuilder text, int length);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int length);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindow callback, IntPtr value);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(Point point, uint flags);
    [DllImport("user32.dll", ExactSpelling = true)] private static extern bool GetMonitorInfoW(IntPtr monitor, ref MonitorInfo info);
    [DllImport("user32.dll")] private static extern uint GetDpiForSystem();
    [DllImport("user32.dll")] private static extern IntPtr GetWindowDpiAwarenessContext(IntPtr window);
    [DllImport("user32.dll")] private static extern bool AreDpiAwarenessContextsEqual(IntPtr first, IntPtr second);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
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
    private static bool recentControlHeld;
    private static bool recentShiftHeld;
    private static ushort recentKeyHeld;
    private static IntPtr recentOwner;
    private static int recentPid;
    private static void RecordRecentInput(IntPtr owner, int pid, NativeInput[] events, uint sent) {
        if (sent > events.Length) throw new InvalidOperationException("Invalid Recent Tabs input prefix.");
        if (sent == 0) return;
        recentOwner = owner; recentPid = pid;
        for (int i = 0; i < sent; ++i) {
            ushort key = events[i].Data.Keyboard.Key;
            bool down = (events[i].Data.Keyboard.Flags & 2u) == 0;
            if (key == 0xA2) recentControlHeld = down;
            else if (key == 0xA0) recentShiftHeld = down;
            else recentKeyHeld = down ? key : (ushort)0;
        }
    }
    private static void RequireRecentScene(IntPtr owner, int pid, IntPtr foreground, IntPtr focus, Func<bool> scene) {
        int ownerPid, frontPid, focusPid;
        uint thread = GetWindowThreadProcessId(owner, out ownerPid);
        uint frontThread = GetWindowThreadProcessId(foreground, out frontPid);
        uint focusThread = GetWindowThreadProcessId(focus, out focusPid);
        bool ownPopup = foreground != owner && ModalOwner(foreground) == owner &&
            ClassName(foreground) == "Microsoft.UI.Content.PopupWindowSiteBridge";
        if (scene == null || !scene() || !IsDefaultInputDesktop() || thread == 0 ||
            ownerPid != pid || frontPid != pid || focusPid != pid || thread != frontThread || thread != focusThread ||
            GetAncestor(owner, 2) != owner || GetForegroundWindow() != foreground ||
            (foreground != owner && !ownPopup) || !IsWindowVisible(owner) || !IsWindowEnabled(owner) || IsIconic(owner) ||
            !IsWindowVisible(foreground) || !IsWindowEnabled(foreground) ||
            FocusedWindow(foreground) != focus || !IsWindowVisible(focus) || !IsWindowEnabled(focus) ||
            (GetAncestor(focus, 2) != owner && GetAncestor(focus, 2) != foreground) ||
            !NormalInputIdle(foreground, pid) || !scene())
            throw new InvalidOperationException("The exact owned Recent Tabs input scene changed.");
    }
    public static void BeginRecentTabs(IntPtr owner, int pid, IntPtr focus, bool backward, Func<bool> scene) {
        if (recentControlHeld || recentShiftHeld || recentKeyHeld != 0)
            throw new InvalidOperationException("Owned Recent Tabs input is still pending release.");
        foreach (int key in new[] { 1, 2, 4, 5, 6, 0x09, 0x10, 0x11, 0x12, 0x5B, 0x5C })
            if ((GetAsyncKeyState(key) & 0x8000) != 0) throw new InvalidOperationException("Input is already held.");
        RequireRecentScene(owner, pid, owner, focus, scene);
        var events = backward
            ? new[] { Key(0xA2, false), Key(0xA0, false), Key(0x09, false), Key(0x09, true), Key(0xA0, true) }
            : new[] { Key(0xA2, false), Key(0x09, false), Key(0x09, true) };
        uint sent = SendInput((uint)events.Length, events, Marshal.SizeOf(typeof(NativeInput)));
        RecordRecentInput(owner, pid, events, sent);
        if (sent != events.Length) {
            ReleaseRecentTabsControl();
            throw new InvalidOperationException("Incomplete owned Recent Tabs entry input.");
        }
    }
    private static void RecentKey(IntPtr owner, int pid, IntPtr foreground, IntPtr focus, ushort key, bool backward, Func<bool> scene) {
        if (!recentControlHeld || recentShiftHeld || recentKeyHeld != 0 || owner != recentOwner || pid != recentPid ||
            (GetAsyncKeyState(0x11) & 0x8000) == 0 || (GetAsyncKeyState(0x10) & 0x8000) != 0 ||
            (GetAsyncKeyState(key) & 0x8000) != 0 || (GetAsyncKeyState(0x12) & 0x8000) != 0 ||
            (GetAsyncKeyState(0x5B) & 0x8000) != 0 || (GetAsyncKeyState(0x5C) & 0x8000) != 0)
            throw new InvalidOperationException("The exact injected Recent Tabs modifier is unavailable.");
        RequireRecentScene(owner, pid, foreground, focus, scene);
        var events = backward
            ? new[] { Key(0xA0, false), Key(key, false), Key(key, true), Key(0xA0, true) }
            : new[] { Key(key, false), Key(key, true) };
        uint sent = SendInput((uint)events.Length, events, Marshal.SizeOf(typeof(NativeInput)));
        RecordRecentInput(owner, pid, events, sent);
        if (sent != events.Length) {
            ReleaseRecentTabsControl();
            throw new InvalidOperationException("Incomplete owned Recent Tabs key input.");
        }
    }
    public static void AdvanceRecentTabs(IntPtr owner, int pid, IntPtr foreground, IntPtr focus, bool backward, Func<bool> scene) {
        RecentKey(owner, pid, foreground, focus, 0x09, backward, scene);
    }
    public static void CancelRecentTabs(IntPtr owner, int pid, IntPtr foreground, IntPtr focus, Func<bool> scene) {
        RecentKey(owner, pid, foreground, focus, 0x1B, false, scene);
    }
    public static void CloseRecentTab(IntPtr owner, int pid, IntPtr foreground, IntPtr focus, Func<bool> scene) {
        RecentKey(owner, pid, foreground, focus, 0x57, false, scene);
    }
    public static void ClickRecentRow(IntPtr owner, int pid, IntPtr popup, IntPtr focus, int x, int y, Func<bool> scene) {
        if (!recentControlHeld || recentShiftHeld || recentKeyHeld != 0 || owner != recentOwner || pid != recentPid ||
            (GetAsyncKeyState(0x11) & 0x8000) == 0)
            throw new InvalidOperationException("The exact owned Recent Tabs Control is not held.");
        Func<IntPtr> hit = () => {
            RequireRecentScene(owner, pid, popup, focus, scene);
            IntPtr target = PhysicalHitWindow(x, y);
            return Owner(target) == pid && GetAncestor(target, 2) == popup &&
                ModalOwner(popup) == owner && ClassName(popup) == "Microsoft.UI.Content.PopupWindowSiteBridge"
                ? popup : IntPtr.Zero;
        };
        ClickExact(popup, x, y, hit, "The exact Recent Tabs row lost its physical target.", true);
    }
    public static void ReleaseRecentTabsControl() {
        bool failed = false;
        foreach (ushort key in new[] { recentKeyHeld, recentShiftHeld ? (ushort)0xA0 : (ushort)0,
                recentControlHeld ? (ushort)0xA2 : (ushort)0 }) {
            if (key == 0) continue;
            var events = new[] { Key(key, true) };
            uint sent = SendInput(1, events, Marshal.SizeOf(typeof(NativeInput)));
            RecordRecentInput(recentOwner, recentPid, events, sent);
            failed |= sent != 1;
        }
        if (!recentControlHeld && !recentShiftHeld && recentKeyHeld == 0) {
            recentOwner = IntPtr.Zero; recentPid = 0;
        }
        if (failed) throw new InvalidOperationException("Owned Recent Tabs key release is still pending.");
    }

    public static void PressTab(IntPtr owner, int pid, IntPtr focus, bool reverse) {
        PressKey(owner, pid, focus, 0x09, reverse ? (ushort)0xA0 : (ushort)0);
    }
    public static void PressEnter(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x0D, 0);
    }
    public static void PressDown(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x28, 0);
    }
    public static void PressControlR(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x52, 0xA2);
    }
    public static void PressControlA(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x41, 0xA2);
    }
    public static void PressControlShiftN(IntPtr owner, int pid, IntPtr focus) {
        foreach (int key in new[] { 0x4E, 0x10, 0x11, 0x12, 0x5B, 0x5C })
            if ((GetAsyncKeyState(key) & 0x8000) != 0) throw new InvalidOperationException("A requested modifier is held.");
        if (!IsDefaultInputDesktop() || GetForegroundWindow() != owner || Owner(owner) != pid || FocusedWindow(owner) != focus)
            throw new InvalidOperationException("The exact window lost focus before Ctrl+Shift+N.");
        var events = new[] { Key(0xA2, false), Key(0xA0, false), Key(0x4E, false),
            Key(0x4E, true), Key(0xA0, true), Key(0xA2, true) };
        int size = Marshal.SizeOf(typeof(NativeInput));
        uint sent = SendInput((uint)events.Length, events, size);
        if (sent != events.Length) {
            SendInput(3, new[] { Key(0x4E, true), Key(0xA0, true), Key(0xA2, true) }, size);
            throw new InvalidOperationException("Incomplete Ctrl+Shift+N input.");
        }
    }
    public static int PressControlAltSpace(IntPtr owner, int pid, IntPtr foreground, IntPtr focus,
        bool forward, Func<bool> sameScene) {
        if (sameScene == null || pid <= 0 || owner == IntPtr.Zero || focus == IntPtr.Zero)
            throw new ArgumentException("Invalid regular Space shortcut scene.");
        ushort key = forward ? (ushort)0x27 : (ushort)0x25;
        Func<bool> nativeValid = () => {
            int ownerPid, frontPid, focusPid;
            uint thread = GetWindowThreadProcessId(owner, out ownerPid);
            uint frontThread = GetWindowThreadProcessId(foreground, out frontPid);
            uint focusThread = GetWindowThreadProcessId(focus, out focusPid);
            IntPtr root = GetAncestor(focus, 2);
            string ownerClass = ClassName(owner);
            bool popup = foreground != owner && ModalOwner(foreground) == owner &&
                ClassName(foreground) == "Microsoft.UI.Content.PopupWindowSiteBridge";
            return IsDefaultInputDesktop() && GetForegroundWindow() == foreground &&
                IsWindow(owner) && IsWindow(foreground) && IsWindow(focus) &&
                GetAncestor(owner, 2) == owner && ownerPid == pid && frontPid == pid && focusPid == pid &&
                thread != 0 && frontThread == thread && focusThread == thread &&
                (ownerClass == "AvenPrimaryIslandWindow" || ownerClass == "AvenRegularChildIslandWindow") &&
                (foreground == owner || popup) &&
                (root == owner || (ModalOwner(root) == owner &&
                    ClassName(root) == "Microsoft.UI.Content.PopupWindowSiteBridge")) &&
                IsWindowVisible(owner) && IsWindowEnabled(owner) && !IsIconic(owner) &&
                IsWindowVisible(foreground) && IsWindowEnabled(foreground) && !IsIconic(foreground) &&
                IsWindowVisible(focus) && IsWindowEnabled(focus) &&
                FocusedWindow(foreground) == focus && NormalInputIdle(foreground, pid);
        };
        Func<bool> valid = () => nativeValid() && sameScene() && nativeValid();
        if (!valid()) throw new InvalidOperationException("The exact regular Space shortcut scene became ineligible.");
        foreach (int held in new[] { 1, 2, 4, 5, 6, key, 0x10, 0x11, 0x12, 0x5B, 0x5C })
            if ((GetAsyncKeyState(held) & 0x8000) != 0)
                throw new InvalidOperationException("An input key, mouse button or modifier is held.");
        if (!valid()) throw new InvalidOperationException("The regular Space shortcut changed before input.");
        var events = new[] { Key(0xA2, false), Key(0xA4, false), Key(key, false),
            Key(key, true), Key(0xA4, true), Key(0xA2, true) };
        int size = Marshal.SizeOf(typeof(NativeInput));
        uint sent = SendInput((uint)events.Length, events, size);
        if (sent != events.Length) {
            var releases = new List<NativeInput>();
            if (sent == 3) releases.Add(Key(key, true));
            if (sent >= 2 && sent < 5) releases.Add(Key(0xA4, true));
            if (sent >= 1 && sent < 6) releases.Add(Key(0xA2, true));
            if (releases.Count != 0) SendInput((uint)releases.Count, releases.ToArray(), size);
            throw new InvalidOperationException("Incomplete regular Space shortcut input: " + sent + " events.");
        }
        return (int)sent;
    }
    public static int TypeOwnedText(IntPtr owner, int pid, IntPtr focus, string text, Func<bool> sameEdit) {
        if (text == null || text.Length > 1024 || sameEdit == null)
            throw new ArgumentException("Invalid owned Edit text.");
        Func<bool> valid = () => IsDefaultInputDesktop() && GetForegroundWindow() == owner &&
            Owner(owner) == pid && Owner(focus) == pid && FocusedWindow(owner) == focus &&
            IsWindowVisible(owner) && IsWindowEnabled(owner) && !IsIconic(owner) &&
            NormalInputIdle(owner, pid) && sameEdit();
        if (!valid()) throw new InvalidOperationException("The exact owned Edit lost keyboard focus.");
        foreach (int key in new[] { 1, 2, 4, 5, 6, 0x10, 0x11, 0x12, 0x5B, 0x5C })
            if ((GetAsyncKeyState(key) & 0x8000) != 0) throw new InvalidOperationException("An input modifier is held.");
        return SendOwnedUnicode(text, valid);
    }
    private static int SendOwnedUnicode(string text, Func<bool> valid) {
        int accepted = 0, size = Marshal.SizeOf(typeof(NativeInput));
        foreach (char character in text) {
            if (Char.IsControl(character) || !valid()) throw new InvalidOperationException("Owned text input became ineligible.");
            var down = new NativeInput { Type = 1, Data = new InputData {
                Keyboard = new KeyboardInput { Scan = character, Flags = 4 } } };
            var up = new NativeInput { Type = 1, Data = new InputData {
                Keyboard = new KeyboardInput { Scan = character, Flags = 6 } } };
            uint sent = SendInput(2, new[] { down, up }, size);
            accepted += (int)sent;
            if (sent != 2) {
                if (sent == 1) SendInput(1, new[] { up }, size);
                throw new InvalidOperationException("Incomplete owned Unicode text input.");
            }
        }
        if (!valid()) throw new InvalidOperationException("Owned text focus changed after input.");
        return accepted;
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
    public static IntPtr PrivateIslandHit(IntPtr owner, IntPtr primary, int pid, int x, int y) {
        int ownerPid, primaryPid, targetPid, sitePid;
        uint ownerThread = GetWindowThreadProcessId(owner, out ownerPid);
        uint primaryThread = GetWindowThreadProcessId(primary, out primaryPid);
        if (!IsDefaultInputDesktop() || owner == IntPtr.Zero || owner == primary ||
            ownerPid != pid || primaryPid != pid || ownerThread == 0 || primaryThread != ownerThread ||
            GetAncestor(owner, 2) != owner || ModalOwner(owner) != primary ||
            ClassName(owner) != "WinUIDesktopWin32WindowClass" || WindowTitle(owner) != "Aven \u2014 Private Browsing" ||
            ClassName(primary) != "AvenPrimaryIslandWindow" || GetAncestor(primary, 2) != primary ||
            !IsWindowVisible(owner) || !IsWindowEnabled(owner) || IsIconic(owner) || GetForegroundWindow() != owner)
            return IntPtr.Zero;
        IntPtr target = PhysicalHitWindow(x, y);
        IntPtr site = DirectChild(owner, target);
        uint targetThread = GetWindowThreadProcessId(target, out targetPid);
        uint siteThread = GetWindowThreadProcessId(site, out sitePid);
        return site != IntPtr.Zero && targetPid == pid && sitePid == pid &&
            targetThread == ownerThread && siteThread == ownerThread && GetAncestor(target, 2) == owner &&
            GetParent(site) == owner && ClassName(site) == "Microsoft.UI.Content.DesktopChildSiteBridge" &&
            IsWindowVisible(target) && IsWindowEnabled(target) && IsWindowVisible(site) && IsWindowEnabled(site)
            ? site : IntPtr.Zero;
    }
    public static void ClickPrivateIsland(IntPtr owner, IntPtr primary, int pid, IntPtr site, int x, int y) {
        ClickExact(site, x, y, () => PrivateIslandHit(owner, primary, pid, x, y),
            "The exact directly owned private WinUI site lost the pointer target.");
    }
    public static string[] ObserveOwnedSavePath(IntPtr dialog, int utilityPid, IntPtr edit,
        IntPtr privateOwner, int browserPid, IntPtr viewport) {
        Func<bool> valid = () => {
            int actualPid;
            uint thread = GetWindowThreadProcessId(dialog, out actualPid);
            var gui = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
            return IsDefaultInputDesktop() && GetForegroundWindow() == dialog && actualPid == utilityPid &&
                ClassName(dialog) == "#32770" && GetAncestor(dialog, 2) == dialog && IsWindowVisible(dialog) && IsWindowEnabled(dialog) &&
                GetWindow(dialog, 4) == privateOwner && Owner(privateOwner) == browserPid &&
                IsWindowVisible(privateOwner) && !IsWindowEnabled(privateOwner) &&
                Owner(viewport) == browserPid && GetParent(viewport) == privateOwner && IsWindowVisible(viewport) &&
                ClassName(viewport) == "Chrome_WidgetWin_1" && Owner(edit) == utilityPid &&
                GetAncestor(edit, 2) == dialog && ClassName(edit) == "Edit" && IsWindowVisible(edit) && IsWindowEnabled(edit) &&
                thread != 0 && GetGUIThreadInfo(thread, ref gui) && gui.Focus == edit &&
                gui.Capture == IntPtr.Zero && gui.MenuOwner == IntPtr.Zero && gui.MoveSize == IntPtr.Zero;
        };
        if (!valid()) return new[] { "native_owner_ineligible", "", "" };
        IntPtr length;
        if (SendMessageTimeoutW(edit, 0x000E, IntPtr.Zero, IntPtr.Zero, 34, 200, out length) == IntPtr.Zero)
            return new[] { "length_read_failed", "", "" };
        if (length.ToInt64() < 0 || length.ToInt64() > 1024 || !valid())
            return new[] { "length_or_owner_ineligible", length.ToInt64().ToString(), "" };
        IntPtr buffer = Marshal.AllocHGlobal(2050);
        try {
            Marshal.WriteInt16(buffer, 0);
            IntPtr copied;
            if (SendMessageTimeoutW(edit, 0x000D, new IntPtr(1025), buffer, 34, 200, out copied) == IntPtr.Zero)
                return new[] { "text_read_failed", length.ToInt64().ToString(), "" };
            if (copied.ToInt64() < 0 || copied.ToInt64() > 1024 || !valid())
                return new[] { "text_or_owner_ineligible", length.ToInt64().ToString(), "" };
            return new[] { "observed", length.ToInt64().ToString(), Marshal.PtrToStringUni(buffer, (int)copied.ToInt64()) };
        } finally { Marshal.FreeHGlobal(buffer); }
    }
    public static int TypeOwnedSavePath(IntPtr dialog, int utilityPid, IntPtr edit,
        IntPtr privateOwner, int browserPid, IntPtr viewport, string text) {
        if (String.IsNullOrEmpty(text) || text.Length > 1024)
            throw new InvalidOperationException("Invalid owned Save As text length.");
        foreach (char character in text) {
            if (Char.IsControl(character))
                throw new InvalidOperationException("Control characters are not permitted in the owned Save As path.");
        }
        Func<bool> valid = () => {
            int actualPid;
            uint thread = GetWindowThreadProcessId(dialog, out actualPid);
            var gui = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
            foreach (int key in new[] { 1, 2, 4, 5, 6, 0x10, 0x11, 0x12, 0x5B, 0x5C }) {
                if ((GetAsyncKeyState(key) & 0x8000) != 0) return false;
            }
            return IsDefaultInputDesktop() && GetForegroundWindow() == dialog && actualPid == utilityPid &&
                ClassName(dialog) == "#32770" && GetAncestor(dialog, 2) == dialog && IsWindowVisible(dialog) && IsWindowEnabled(dialog) &&
                GetWindow(dialog, 4) == privateOwner && Owner(privateOwner) == browserPid &&
                IsWindowVisible(privateOwner) && !IsWindowEnabled(privateOwner) &&
                Owner(viewport) == browserPid && GetParent(viewport) == privateOwner && IsWindowVisible(viewport) &&
                ClassName(viewport) == "Chrome_WidgetWin_1" && Owner(edit) == utilityPid &&
                GetAncestor(edit, 2) == dialog && ClassName(edit) == "Edit" && IsWindowVisible(edit) && IsWindowEnabled(edit) &&
                thread != 0 && GetGUIThreadInfo(thread, ref gui) && gui.Focus == edit &&
                gui.Capture == IntPtr.Zero && gui.MenuOwner == IntPtr.Zero && gui.MoveSize == IntPtr.Zero &&
                (gui.Flags & 0x1E) == 0;
        };
        if (!valid()) throw new InvalidOperationException("The exact owned Save As Edit is not ready for keyboard input.");
        PressKey(dialog, utilityPid, edit, 0x41, 0xA2);
        return 4 + SendOwnedUnicode(text, valid);
    }
    public static void PressControlN(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x4E, 0xA2);
    }
    public static void PressAltF4(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x73, 0xA4);
    }
    public static void PressControlT(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x54, 0xA2);
    }
    public static IntPtr[] NormalOwnedWindows(int expected) {
        var windows = new List<IntPtr>();
        EnumWindows((candidate, unused) => {
            if (Owner(candidate) == expected && windows.Count < 16) windows.Add(candidate);
            return windows.Count < 16;
        }, IntPtr.Zero);
        return windows.ToArray();
    }
    public static IntPtr[] CompleteOwnedWindows(int expected) {
        if (expected <= 0) throw new ArgumentOutOfRangeException("expected");
        var windows = new List<IntPtr>();
        bool complete = EnumWindows((candidate, unused) => {
            if (Owner(candidate) == expected) windows.Add(candidate);
            return true;
        }, IntPtr.Zero);
        if (!complete) throw new InvalidOperationException("Owned window enumeration did not complete.");
        return windows.ToArray();
    }
    public static bool NormalInputIdle(IntPtr owner, int expected) {
        int process;
        uint thread = GetWindowThreadProcessId(owner, out process);
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        return thread != 0 && process == expected && GetGUIThreadInfo(thread, ref info) &&
            info.Active == owner && info.Capture == IntPtr.Zero && info.MenuOwner == IntPtr.Zero &&
            info.MoveSize == IntPtr.Zero && (info.Flags & 0x1E) == 0;
    }
    public static void PressControlW(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x57, 0xA2);
    }
    public static void PressControlComma(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0xBC, 0xA2);
    }
    public static void PressLowercase(IntPtr owner, int pid, IntPtr focus, char letter) {
        if (letter < 'a' || letter > 'z') throw new ArgumentException("Expected a lowercase ASCII key.");
        PressKey(owner, pid, focus, (ushort)Char.ToUpperInvariant(letter), 0);
    }
    public static void PressEscape(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x1B, 0);
    }
    public static void PressBackspace(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x08, 0);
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
        return CaptureOwnedArea(owner, pid, viewport, area, false);
    }
    public static Bitmap CaptureSidebar(IntPtr owner, int pid, IntPtr island, Rectangle area) {
        return CaptureOwnedArea(owner, pid, island, area, true);
    }
    public static Bitmap CaptureHeldSidebar(IntPtr owner, int pid, IntPtr island, Rectangle area, IntPtr ghost, long generation) {
        return CaptureOwnedArea(owner, pid, island, area, true, point => {
            var observation = ObserveHeldReorderPoint(owner, pid, island, ghost, generation, point.X, point.Y);
            return observation.Length == 3 && observation[1] == island.ToInt64() ? island : IntPtr.Zero;
        });
    }
    private static Bitmap CaptureOwnedArea(IntPtr owner, int pid, IntPtr surface, Rectangle area, bool island,
        Func<Point, IntPtr> heldHit = null) {
        if (surface == IntPtr.Zero) throw new InvalidOperationException("An owned capture surface is required.");
        Func<Point, IntPtr> hit = heldHit ?? (point => island ? IslandHit(owner, pid, point.X, point.Y)
                                                           : PageHit(owner, pid, point.X, point.Y));
        var points = new[] { new Point(area.Left, area.Top), new Point(area.Right - 1, area.Top),
            new Point(area.Left, area.Bottom - 1), new Point(area.Right - 1, area.Bottom - 1),
            new Point(area.Left + area.Width / 2, area.Top + area.Height / 2) };
        IntPtr savedDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (savedDpi == IntPtr.Zero) throw new InvalidOperationException("Cannot use physical capture coordinates.");
        Bitmap image = null;
        try {
            foreach (var point in points)
                if (hit(point) != surface)
                    throw new InvalidOperationException("The capture is outside the exact owned surface.");
            image = new Bitmap(area.Width, area.Height);
            using (var graphics = Graphics.FromImage(image))
                graphics.CopyFromScreen(area.Location, Point.Empty, area.Size);
            foreach (var point in points)
                if (hit(point) != surface)
                    throw new InvalidOperationException("The exact surface lost ownership during capture.");
            return image;
        } catch {
            if (image != null) image.Dispose();
            throw;
        } finally { SetThreadDpiAwarenessContext(savedDpi); }
    }
    private static NativeInput Mouse(uint flags) {
        return new NativeInput { Type = 0, Data = new InputData { Mouse = new MouseInput { Flags = flags } } };
    }
    public static void RequireIdleMouse(bool allowOwnedRecentControl = false) {
        foreach (int key in new int[] { 1, 2, 4, 0x10, 0x11, 0x12, 0x5B, 0x5C }) {
            if (key == 0x11 && allowOwnedRecentControl && recentControlHeld) continue;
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
        IntPtr surface = OwnedHit(owner, pid, x, y, allowPopup);
        if (surface == IntPtr.Zero)
            throw new InvalidOperationException("The exact pinned window does not own the pointer target.");
        MoveExactPointer(surface, x, y, () => OwnedHit(owner, pid, x, y, allowPopup));
    }
    public static void ShiftClickPage(IntPtr owner, int pid, IntPtr viewport, int x, int y, Func<bool> sameDocument) {
        RequireIdleMouse();
        Func<IntPtr> hit = () => {
            int ownerPid, viewportPid;
            uint thread = GetWindowThreadProcessId(owner, out ownerPid);
            uint viewportThread = GetWindowThreadProcessId(viewport, out viewportPid);
            string ownerClass = ClassName(owner);
            return sameDocument != null && sameDocument() && IsDefaultInputDesktop() && NormalInputIdle(owner, pid) &&
                thread != 0 && ownerPid == pid && viewportPid == pid && viewportThread == thread &&
                (ownerClass == "AvenPrimaryIslandWindow" || ownerClass == "AvenRegularChildIslandWindow") &&
                GetAncestor(owner, 2) == owner && GetParent(viewport) == owner &&
                ClassName(viewport) == "Chrome_WidgetWin_1" && IsWindowVisible(owner) && IsWindowEnabled(owner) &&
                IsWindowVisible(viewport) && IsWindowEnabled(viewport) && !IsIconic(owner) &&
                PageHit(owner, pid, x, y) == viewport ? viewport : IntPtr.Zero;
        };
        if (hit() != viewport || viewport == IntPtr.Zero)
            throw new InvalidOperationException("The exact source document lost its Shift-click target.");
        MoveExactPointer(viewport, x, y, hit);
        RequireIdleMouse();
        if (hit() != viewport)
            throw new InvalidOperationException("The source document changed before Shift-click input.");
        var events = new[] { Key(0xA0, false), Mouse(2), Mouse(4), Key(0xA0, true) };
        int size = Marshal.SizeOf(typeof(NativeInput));
        uint sent = SendInput((uint)events.Length, events, size);
        if (sent != events.Length) {
            int error = Marshal.GetLastWin32Error();
            if (sent == 2) SendInput(1, new[] { Mouse(4) }, size);
            if (sent > 0) SendInput(1, new[] { Key(0xA0, true) }, size);
            throw new InvalidOperationException("Incomplete native Shift-click input: " + sent + " events, error " + error);
        }
    }
    public static void BackgroundClickPage(IntPtr owner, int pid, IntPtr viewport, int x, int y, bool middle, Func<bool> sameDocument) {
        RequireIdleMouse();
        Func<IntPtr> hit = () => {
            int ownerPid, viewportPid;
            uint thread = GetWindowThreadProcessId(owner, out ownerPid);
            uint viewportThread = GetWindowThreadProcessId(viewport, out viewportPid);
            string ownerClass = ClassName(owner);
            return sameDocument != null && sameDocument() && IsDefaultInputDesktop() && NormalInputIdle(owner, pid) &&
                thread != 0 && ownerPid == pid && viewportPid == pid && viewportThread == thread &&
                (ownerClass == "AvenPrimaryIslandWindow" || ownerClass == "AvenRegularChildIslandWindow") &&
                GetAncestor(owner, 2) == owner && GetParent(viewport) == owner &&
                ClassName(viewport) == "Chrome_WidgetWin_1" && IsWindowVisible(owner) && IsWindowEnabled(owner) &&
                IsWindowVisible(viewport) && IsWindowEnabled(viewport) && !IsIconic(owner) &&
                PageHit(owner, pid, x, y) == viewport ? viewport : IntPtr.Zero;
        };
        if (hit() != viewport || viewport == IntPtr.Zero)
            throw new InvalidOperationException("The exact source document lost its background link click target.");
        MoveExactPointer(viewport, x, y, hit);
        RequireIdleMouse();
        if (hit() != viewport)
            throw new InvalidOperationException("The source document changed before background link click input.");
        var events = middle ? new[] { Mouse(0x20), Mouse(0x40) }
                            : new[] { Key(0xA2, false), Mouse(2), Mouse(4), Key(0xA2, true) };
        int size = Marshal.SizeOf(typeof(NativeInput));
        uint sent = 0;
        try {
            sent = SendInput((uint)events.Length, events, size);
            if (sent != events.Length)
                throw new InvalidOperationException("Incomplete native background link input: " + sent + " events, error " + Marshal.GetLastWin32Error());
        } finally {
            if (sent != events.Length && sent > 0) {
                if (middle) SendInput(1, new[] { Mouse(0x40) }, size);
                else SendInput(2, new[] { Mouse(4), Key(0xA2, true) }, size);
            }
        }
    }
    private static bool IsExactQuickViewOwner(IntPtr owner, IntPtr shell, int pid) {
        int ownerPid, shellPid;
        uint thread = GetWindowThreadProcessId(owner, out ownerPid);
        uint shellThread = GetWindowThreadProcessId(shell, out shellPid);
        string ownerClass = ClassName(owner);
        IntPtr foreground = GetForegroundWindow();
        return IsDefaultInputDesktop() && owner != shell && thread != 0 && thread == shellThread &&
            ownerPid == pid && shellPid == pid && GetAncestor(owner, 2) == owner &&
            (ownerClass == "AvenPrimaryIslandWindow" || ownerClass == "AvenRegularChildIslandWindow") &&
            ClassName(shell) == "AvenQuickView" && GetAncestor(shell, 2) == shell && ModalOwner(shell) == owner &&
            IsWindowVisible(owner) && IsWindowEnabled(owner) && !IsIconic(owner) &&
            IsWindowVisible(shell) && IsWindowEnabled(shell) && !IsIconic(shell) &&
            (foreground == owner || foreground == shell) && NormalInputIdle(foreground, pid);
    }
    public static IntPtr QuickViewPageHit(IntPtr owner, IntPtr shell, int pid, IntPtr viewport, int x, int y) {
        if (!IsExactQuickViewOwner(owner, shell, pid) || GetParent(viewport) != shell ||
            Owner(viewport) != pid || ClassName(viewport) != "Chrome_WidgetWin_1" ||
            !IsWindowVisible(viewport) || !IsWindowEnabled(viewport)) return IntPtr.Zero;
        IntPtr target = PhysicalHitWindow(x, y);
        int unused;
        uint thread = GetWindowThreadProcessId(shell, out unused);
        if (target == IntPtr.Zero || Owner(target) != pid || DirectChild(shell, target) != viewport ||
            GetAncestor(target, 2) != shell || GetWindowThreadProcessId(target, out unused) != thread ||
            GetWindowThreadProcessId(viewport, out unused) != thread ||
            !IsWindowVisible(target) || !IsWindowEnabled(target)) return IntPtr.Zero;
        return target == viewport || (GetParent(target) == viewport && ClassName(target) == "Chrome_RenderWidgetHostHWND")
            ? target : IntPtr.Zero;
    }
    public static void ClickQuickViewPage(IntPtr owner, IntPtr shell, int pid, IntPtr viewport,
        IntPtr rendererHit, int x, int y, Func<bool> sameDocument) {
        Func<IntPtr> hit = () => sameDocument != null && sameDocument()
            ? QuickViewPageHit(owner, shell, pid, viewport, x, y) : IntPtr.Zero;
        RequireIdleMouse();
        if (rendererHit == IntPtr.Zero || hit() != rendererHit)
            throw new InvalidOperationException("The exact Quick View document lost its native pointer target.");
        // Chromium may expose its renderer child as the pointer reaches the same viewport.
        MoveExactPointer(viewport, x, y, () => hit() != IntPtr.Zero ? viewport : IntPtr.Zero);
        IntPtr current = hit();
        ClickExact(current, x, y, hit,
            "The exact Quick View document lost its native pointer target.");
    }
    public static IntPtr QuickViewIslandHit(IntPtr owner, IntPtr shell, int pid, IntPtr site, int x, int y) {
        if (!IsExactQuickViewOwner(owner, shell, pid) || GetParent(site) != shell || Owner(site) != pid ||
            ClassName(site) != "Microsoft.UI.Content.DesktopChildSiteBridge" ||
            !IsWindowVisible(site) || !IsWindowEnabled(site)) return IntPtr.Zero;
        IntPtr target = PhysicalHitWindow(x, y);
        int unused;
        uint thread = GetWindowThreadProcessId(shell, out unused);
        return target != IntPtr.Zero && Owner(target) == pid && DirectChild(shell, target) == site &&
            GetAncestor(target, 2) == shell && GetWindowThreadProcessId(target, out unused) == thread &&
            GetWindowThreadProcessId(site, out unused) == thread && IsWindowVisible(target) && IsWindowEnabled(target)
            ? target : IntPtr.Zero;
    }
    public static void ClickQuickViewIsland(IntPtr owner, IntPtr shell, int pid, IntPtr site,
        IntPtr hit, int x, int y, Func<bool> sameControl) {
        ClickExact(hit, x, y, () => sameControl != null && sameControl()
            ? QuickViewIslandHit(owner, shell, pid, site, x, y) : IntPtr.Zero,
            "The exact Quick View XAML control lost its native pointer target.");
    }
    public static void ClickPage(IntPtr owner, int pid, IntPtr viewport, int x, int y) {
        ClickOwned(owner, pid, viewport, x, y, false);
    }
    public static void ClickIsland(IntPtr owner, int pid, IntPtr island, int x, int y) {
        ClickOwned(owner, pid, island, x, y, true);
    }
    public static IntPtr[] PrivateWindowCandidates(int pid) {
        var found = new List<IntPtr>();
        EnumWindows(delegate(IntPtr candidate, IntPtr unused) {
            if (Owner(candidate) == pid && ClassName(candidate) == "WinUIDesktopWin32WindowClass")
                found.Add(candidate);
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
    public static string WindowTitle(IntPtr window) {
        var text = new StringBuilder(128);
        return GetWindowTextW(window, text, text.Capacity) > 0 ? text.ToString() : "";
    }
    public static IntPtr[] PageActionsPopupWindows(IntPtr owner, int pid) {
        var found = new List<IntPtr>();
        if (!IsPrimaryIsland(owner, pid)) return found.ToArray();
        EnumWindows(delegate(IntPtr candidate, IntPtr unused) {
            if (Owner(candidate) == pid && IsWindowVisible(candidate) &&
                GetAncestor(candidate, 3) == owner &&
                ClassName(candidate) == "Microsoft.UI.Content.PopupWindowSiteBridge") {
                found.Add(candidate);
            }
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
    public static IntPtr[] ChildFooterPopupWindows(IntPtr owner, int pid) {
        var found = new List<IntPtr>();
        if (!IsProbeChild(owner, pid)) return found.ToArray();
        EnumWindows(delegate(IntPtr candidate, IntPtr unused) {
            if (Owner(candidate) == pid && IsWindowVisible(candidate) && IsWindowEnabled(candidate) &&
                GetAncestor(candidate, 3) == owner &&
                ClassName(candidate) == "Microsoft.UI.Content.PopupWindowSiteBridge") {
                found.Add(candidate);
            }
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
    public static Rectangle ProbePrimaryPopupFrame(IntPtr owner, int pid, IntPtr popup) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            int process;
            uint thread = GetWindowThreadProcessId(owner, out process);
            Func<bool> current = () => thread != 0 && IsDefaultInputDesktop() && IsPrimaryIsland(owner, pid) &&
                IsWindowEnabled(owner) && !IsIconic(owner) && popup != IntPtr.Zero && popup != owner &&
                GetAncestor(popup, 2) == popup && ModalOwner(popup) == owner &&
                GetWindowThreadProcessId(owner, out process) == thread && process == pid &&
                GetWindowThreadProcessId(popup, out process) == thread && process == pid &&
                IsWindowEnabled(popup) && Array.IndexOf(PageActionsPopupWindows(owner, pid), popup) >= 0;
            NativeRect rect;
            return current() && GetWindowRect(popup, out rect) && rect.Right > rect.Left && rect.Bottom > rect.Top && current()
                ? Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom) : Rectangle.Empty;
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static Rectangle ProbeFooterPopupFrame(IntPtr owner, int pid, IntPtr popup) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            NativeRect rect;
            return IsDefaultInputDesktop() && Array.IndexOf(ChildFooterPopupWindows(owner, pid), popup) >= 0 &&
                GetWindowRect(popup, out rect) && rect.Right > rect.Left && rect.Bottom > rect.Top &&
                Array.IndexOf(ChildFooterPopupWindows(owner, pid), popup) >= 0
                ? Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom) : Rectangle.Empty;
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static bool SplitResizePopupInputIdle(IntPtr owner, int pid, IntPtr popup, IntPtr focus) {
        bool primary = IsPrimaryIsland(owner, pid);
        int ownerPid, popupPid, focusPid;
        uint thread = GetWindowThreadProcessId(owner, out ownerPid);
        return IsDefaultInputDesktop() && (primary || IsProbeChild(owner, pid)) &&
            IsWindowEnabled(owner) && !IsIconic(owner) && !IsZoomed(owner) &&
            thread != 0 && ownerPid == pid && GetWindowThreadProcessId(popup, out popupPid) == thread &&
            popupPid == pid && GetWindowThreadProcessId(focus, out focusPid) == thread && focusPid == pid &&
            GetAncestor(popup, 2) == popup && ModalOwner(popup) == owner &&
            GetForegroundWindow() == popup && focus != IntPtr.Zero && Owner(focus) == pid &&
            FocusedWindow(owner) == focus && GetAncestor(focus, 2) == popup &&
            !(primary ? ProbePrimaryPopupFrame(owner, pid, popup) : ProbeFooterPopupFrame(owner, pid, popup)).IsEmpty &&
            NormalInputIdle(popup, pid);
    }
    public static void ClickSplitResizeTarget(IntPtr owner, int pid, IntPtr popup, IntPtr focus,
                                              IntPtr surface, int x, int y, bool page, Func<bool> sameControl) {
        Func<IntPtr> hit = () => {
            if (sameControl == null || !SplitResizePopupInputIdle(owner, pid, popup, focus) ||
                !sameControl() || !SplitResizePopupInputIdle(owner, pid, popup, focus)) return IntPtr.Zero;
            IntPtr current = PhysicalHitWindow(x, y);
            return surface != IntPtr.Zero && Owner(surface) == pid && Owner(current) == pid &&
                IsWindowVisible(surface) && IsWindowEnabled(surface) && DirectChild(owner, current) == surface &&
                ClassName(surface) == (page ? "Chrome_WidgetWin_1" : "Microsoft.UI.Content.DesktopChildSiteBridge")
                ? surface : IntPtr.Zero;
        };
        ClickExact(surface, x, y, hit, "The exact focused resize popup lost its original click target.");
    }
    public static bool SetSplitResizePrimaryFrame(IntPtr owner, int pid, IntPtr popup, IntPtr focus,
                                                   Rectangle frame, Func<bool> sameGrip) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            return sameGrip != null && SplitResizePopupInputIdle(owner, pid, popup, focus) && sameGrip() &&
                SplitResizePopupInputIdle(owner, pid, popup, focus) && !PrimaryMoving(owner, pid) &&
                WorkArea(owner).Contains(frame) && SetWindowPos(owner, IntPtr.Zero, frame.X, frame.Y,
                    frame.Width, frame.Height, 0x14);
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static IntPtr PageActionsScrimHit(IntPtr owner, int pid, int x, int y) {
        if (!IsDefaultInputDesktop() || !IsPrimaryIsland(owner, pid)) return IntPtr.Zero;
        IntPtr foreground = GetForegroundWindow();
        if (foreground != owner && ClassName(foreground) != "Microsoft.UI.Content.PopupWindowSiteBridge")
            return IntPtr.Zero;
        IntPtr target = OwnedHit(owner, pid, x, y, true);
        return target != IntPtr.Zero && IsWindowVisible(target) && IsWindowEnabled(target) &&
            ModalOwner(target) == owner && ClassName(target) == "AvenCommandScrim" ? target : IntPtr.Zero;
    }
    public static void ClickPageActionsScrim(IntPtr owner, int pid, IntPtr scrim, int x, int y) {
        ClickExact(scrim, x, y, () => PageActionsScrimHit(owner, pid, x, y),
            "The exact Page Actions scrim lost the pointer target before input.");
    }
    public static IntPtr BrowserScrimHit(IntPtr owner, int pid, int x, int y) {
        bool regularChild = owner != IntPtr.Zero && Owner(owner) == pid && GetAncestor(owner, 2) == owner &&
            ClassName(owner) == "AvenRegularChildIslandWindow";
        bool privateOwner = owner != IntPtr.Zero && Owner(owner) == pid && GetAncestor(owner, 2) == owner &&
            ClassName(owner) == "WinUIDesktopWin32WindowClass" &&
            WindowTitle(owner) == "Aven \u2014 Private Browsing";
        if (!IsDefaultInputDesktop() || (!IsPrimaryIsland(owner, pid) && !regularChild && !privateOwner) ||
            !IsWindowVisible(owner) || !IsWindowEnabled(owner) || IsIconic(owner)) return IntPtr.Zero;
        int ownerPid, targetPid, foregroundPid;
        uint ownerThread = GetWindowThreadProcessId(owner, out ownerPid);
        IntPtr foreground = GetForegroundWindow();
        uint foregroundThread = GetWindowThreadProcessId(foreground, out foregroundPid);
        if (!IsWindowEnabled(foreground) || (foreground != owner &&
            (ClassName(foreground) != "Microsoft.UI.Content.PopupWindowSiteBridge" ||
             foregroundPid != pid || foregroundThread != ownerThread || ModalOwner(foreground) != owner)))
            return IntPtr.Zero;
        IntPtr target = WindowFromPhysicalPoint(new Point(x, y));
        uint targetThread = GetWindowThreadProcessId(target, out targetPid);
        return target != IntPtr.Zero && ownerThread != 0 && ownerThread == targetThread &&
            ownerPid == pid && targetPid == pid && IsWindowVisible(target) && IsWindowEnabled(target) &&
            ModalOwner(target) == owner && ClassName(target) == "AvenCommandScrim" ? target : IntPtr.Zero;
    }
    public static void ClickBrowserScrim(IntPtr owner, int pid, IntPtr scrim, int x, int y) {
        ClickExact(scrim, x, y, () => BrowserScrimHit(owner, pid, x, y),
            "The exact browser page scrim lost the pointer target before input.");
    }
    public static void BeginBrowserScrimPress(IntPtr owner, int pid, IntPtr scrim, int x, int y) {
        RequireIdleMouse();
        if (dragHeld || scrim == IntPtr.Zero || BrowserScrimHit(owner, pid, x, y) != scrim)
            throw new InvalidOperationException("The exact browser page scrim is not ready for its press.");
        MoveExactPointer(scrim, x, y, () => BrowserScrimHit(owner, pid, x, y));
        if (BrowserScrimHit(owner, pid, x, y) != scrim)
            throw new InvalidOperationException("The exact browser page scrim changed before its press.");
        HoldOwnedDrag();
    }
    private static void ClickOwned(IntPtr owner, int pid, IntPtr surface, int x, int y, bool island) {
        ClickExact(surface, x, y, () => island ? IslandHit(owner, pid, x, y) : PageHit(owner, pid, x, y),
            island ? "The exact WinUI sidebar lost the click target before input."
                : "The exact Chromium page lost the pointer target before input.");
    }
    public static IntPtr SettingsHit(IntPtr primary, IntPtr settings, int pid, int x, int y) {
        if (!IsDefaultInputDesktop() || primary == settings || Owner(primary) != pid ||
            GetForegroundWindow() != settings || Owner(settings) != pid || GetAncestor(settings, 2) != settings ||
            ModalOwner(settings) != primary || !IsWindowVisible(settings) || !IsWindowEnabled(settings))
            return IntPtr.Zero;
        IntPtr target = PhysicalHitWindow(x, y);
        return Owner(target) == pid && GetAncestor(target, 2) == settings &&
            IsWindowVisible(target) && IsWindowEnabled(target) ? target : IntPtr.Zero;
    }
    public static void ClickSettings(IntPtr primary, IntPtr settings, int pid, IntPtr surface, int x, int y) {
        ClickExact(surface, x, y, () => SettingsHit(primary, settings, pid, x, y),
            "The exact owned Settings radio lost the physical click target before input.");
    }
    private static IntPtr SettingsCaptionCloseHit(IntPtr primary, IntPtr settings, int pid,
                                                    IntPtr focus, int x, int y) {
        const uint WM_NCHITTEST = 0x0084;
        const int HTCLOSE = 20;
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        if (x < short.MinValue || x > short.MaxValue || y < short.MinValue || y > short.MaxValue ||
            SettingsHit(primary, settings, pid, x, y) != settings)
            return IntPtr.Zero;
        IntPtr point = new IntPtr(unchecked((int)(((uint)y << 16) | ((uint)x & 0xffff))));
        IntPtr result;
        return SendMessageTimeoutW(settings, WM_NCHITTEST, IntPtr.Zero, point, 2, 200, out result) != IntPtr.Zero &&
            result.ToInt32() == HTCLOSE && SettingsHit(primary, settings, pid, x, y) == settings &&
            GetGUIThreadInfo(0, ref info) && info.Active == settings && info.Focus == focus &&
            info.Capture == IntPtr.Zero && info.MenuOwner == IntPtr.Zero && info.MoveSize == IntPtr.Zero
            ? settings : IntPtr.Zero;
    }
    public static Point ClickSettingsCaptionClose(IntPtr primary, IntPtr settings, int pid, IntPtr focus) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            RequireIdleMouse();
            NativeRect frame;
            uint dpi = GetDpiForWindow(settings);
            if (dpi != 0 && GetForegroundWindow() == settings && Owner(settings) == pid &&
                ModalOwner(settings) == primary && GetWindowRect(settings, out frame)) {
                foreach (int top in new[] { 18, 26, 12 }) {
                    foreach (int right in new[] { 28, 18, 38 }) {
                        int x = frame.Right - (int)Math.Round(right * dpi / 96.0);
                        int y = frame.Top + (int)Math.Round(top * dpi / 96.0);
                        if (SettingsCaptionCloseHit(primary, settings, pid, focus, x, y) != settings) continue;
                        ClickExact(settings, x, y, () => SettingsCaptionCloseHit(primary, settings, pid, focus, x, y),
                            "The exact owned Settings HWND lost its native Close caption target before input.");
                        return new Point(x, y);
                    }
                }
            }
            throw new InvalidOperationException("No exact owned Settings HWND point returned HTCLOSE.");
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static void PressF12(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x7B, 0);
    }
    private static bool IsExactDevTools(IntPtr primary, int pid, IntPtr tools, string title, bool exact = true) {
        if (tools == IntPtr.Zero || tools == primary || !IsPrimaryIsland(primary, pid) ||
            Owner(tools) != pid || GetAncestor(tools, 2) != tools ||
            ClassName(tools) != "Chrome_WidgetWin_1" ||
            !IsWindowVisible(tools) || !IsWindowEnabled(tools) || IsIconic(tools)) return false;
        var text = new StringBuilder(title.Length + 2);
        int length = GetWindowTextW(tools, text, text.Capacity);
        return exact ? length == title.Length && text.ToString() == title
            : length >= title.Length && text.ToString().StartsWith(title, StringComparison.Ordinal);
    }
    public static IntPtr[] ExactDevToolsWindows(IntPtr primary, int pid, string title) {
        var found = new List<IntPtr>();
        EnumWindows(delegate(IntPtr candidate, IntPtr unused) {
            if (IsExactDevTools(primary, pid, candidate, title)) found.Add(candidate);
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
    public static IntPtr[] OwnedDevToolsWindows(IntPtr primary, int pid) {
        var found = new List<IntPtr>();
        EnumWindows(delegate(IntPtr candidate, IntPtr unused) {
            if (IsExactDevTools(primary, pid, candidate, "DevTools - ", false)) found.Add(candidate);
            return true;
        }, IntPtr.Zero);
        return found.ToArray();
    }
    private static IntPtr DevToolsCaptionCloseHit(IntPtr primary, int pid, IntPtr tools,
                                                      string title, IntPtr focus, int x, int y) {
        const uint WM_NCHITTEST = 0x0084;
        const int HTCLOSE = 20;
        if (x < short.MinValue || x > short.MaxValue || y < short.MinValue || y > short.MaxValue ||
            !IsDefaultInputDesktop() || !IsExactDevTools(primary, pid, tools, title) ||
            GetForegroundWindow() != tools || PhysicalHitWindow(x, y) != tools) return IntPtr.Zero;
        IntPtr point = new IntPtr(unchecked((int)(((uint)y << 16) | ((uint)x & 0xffff))));
        IntPtr result;
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        return SendMessageTimeoutW(tools, WM_NCHITTEST, IntPtr.Zero, point, 2, 200, out result) != IntPtr.Zero &&
            result.ToInt32() == HTCLOSE && IsExactDevTools(primary, pid, tools, title) &&
            GetForegroundWindow() == tools && PhysicalHitWindow(x, y) == tools &&
            GetGUIThreadInfo(0, ref info) && info.Active == tools && info.Focus == focus &&
            info.Capture == IntPtr.Zero && info.MenuOwner == IntPtr.Zero && info.MoveSize == IntPtr.Zero
            ? tools : IntPtr.Zero;
    }
    public static Point ClickDevToolsCaptionClose(IntPtr primary, int pid, IntPtr tools, string title, IntPtr focus) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            RequireIdleMouse();
            NativeRect frame;
            uint dpi = GetDpiForWindow(tools);
            if (dpi != 0 && IsDefaultInputDesktop() && IsExactDevTools(primary, pid, tools, title) &&
                GetForegroundWindow() == tools && GetWindowRect(tools, out frame)) {
                foreach (int top in new[] { 18, 26, 12 }) {
                    foreach (int right in new[] { 23, 15, 32 }) {
                        int x = frame.Right - (int)Math.Round(right * dpi / 96.0);
                        int y = frame.Top + (int)Math.Round(top * dpi / 96.0);
                        if (DevToolsCaptionCloseHit(primary, pid, tools, title, focus, x, y) != tools) continue;
                        ClickExact(tools, x, y, () => DevToolsCaptionCloseHit(primary, pid, tools, title, focus, x, y),
                            "The exact Chromium inspector lost its physical Close target before input.");
                        return new Point(x, y);
                    }
                }
            }
            throw new InvalidOperationException("No exact owned Chromium inspector point returned HTCLOSE.");
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    private static void MoveExactPointer(IntPtr surface, int x, int y, Func<IntPtr> hit) {
        IntPtr savedDpi = UsePhysicalCoordinates();
        try {
            int left = GetSystemMetrics(76), top = GetSystemMetrics(77);
            int width = GetSystemMetrics(78), height = GetSystemMetrics(79);
            long dx = (long)x - left, dy = (long)y - top;
            if (!IsDefaultInputDesktop() || width <= 0 || width > 65536 || height <= 0 || height > 65536 ||
                dx < 0 || dx >= width || dy < 0 || dy >= height || hit() != surface)
                throw new InvalidOperationException("The exact owned pointer-move target changed.");
            var input = new NativeInput { Data = new InputData { Mouse = new MouseInput {
                X = (int)((dx + 0.5) * 65536 / width), Y = (int)((dy + 0.5) * 65536 / height), Flags = 0xc001,
            } } };
            if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(NativeInput))) != 1)
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            for (int attempt = 0; attempt < 20; ++attempt) {
                Point cursor;
                if (hit() != surface) throw new InvalidOperationException("The exact surface changed after native movement.");
                if (GetPhysicalCursorPos(out cursor) && cursor.X == x && cursor.Y == y) return;
                System.Threading.Thread.Sleep(5);
            }
            throw new InvalidOperationException("The native pointer did not reach the exact physical point.");
        } finally { SetThreadDpiAwarenessContext(savedDpi); }
    }
    private static void ClickExact(IntPtr surface, int x, int y, Func<IntPtr> hit, string failure, bool allowOwnedRecentControl = false) {
        RequireIdleMouse(allowOwnedRecentControl);
        Point cursor;
        if (surface == IntPtr.Zero || hit() != surface) throw new InvalidOperationException(failure);
        MoveExactPointer(surface, x, y, hit);
        if (!GetPhysicalCursorPos(out cursor) || cursor.X != x || cursor.Y != y || hit() != surface) {
            throw new InvalidOperationException(failure);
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
    public static void ClickMenuDismissPoint(IntPtr owner, int pid, IntPtr popup, IntPtr viewport, int x, int y) {
        IntPtr surface = PhysicalHitWindow(x, y);
        Func<IntPtr> hit = () => {
            NativeRect bounds;
            IntPtr current = PhysicalHitWindow(x, y);
            IntPtr root = GetAncestor(current, 2);
            return IsDefaultInputDesktop() && Owner(owner) == pid && (GetForegroundWindow() == owner || GetForegroundWindow() == popup) &&
                IsWindowEnabled(owner) && Owner(popup) == pid && IsWindowVisible(popup) &&
                ModalOwner(popup) == owner && ClassName(popup) == "Microsoft.UI.Content.PopupWindowSiteBridge" &&
                Owner(viewport) == pid && GetParent(viewport) == owner && ClassName(viewport) == "Chrome_WidgetWin_1" &&
                IsWindowVisible(viewport) && GetWindowRect(viewport, out bounds) &&
                x >= bounds.Left && x < bounds.Right && y >= bounds.Top && y < bounds.Bottom &&
                Owner(current) == pid && (DirectChild(owner, current) == viewport || root == popup) ? current : IntPtr.Zero;
        };
        ClickExact(surface, x, y, hit, "The exact menu dismissal point lost owned page or popup eligibility.");
    }
    public static void ClickExactMenu(IntPtr owner, int pid, IntPtr popup, int x, int y) {
        RequireIdleMouse();
        Func<bool> valid = () => {
            IntPtr foreground = GetForegroundWindow();
            IntPtr hit = WindowFromPhysicalPoint(new Point(x, y));
            return Owner(owner) == pid && Owner(popup) == pid && Owner(hit) == pid &&
                (foreground == owner || foreground == popup) && IsWindowEnabled(owner) &&
                IsWindowVisible(popup) && IsWindowEnabled(popup) && GetAncestor(popup, 3) == owner &&
                ClassName(popup) == "Microsoft.UI.Content.PopupWindowSiteBridge" &&
                GetAncestor(hit, 2) == popup;
        };
        ClickExact(popup, x, y, () => valid() ? popup : IntPtr.Zero,
            "The exact physical native menu item changed.");
    }

    public static IntPtr PhysicalHitWindow(int x, int y) {
        return WindowFromPhysicalPoint(new Point(x, y));
    }
    public static uint RightClickIsland(IntPtr owner, int pid, IntPtr island, int x, int y, Func<bool> hitRow) {
        RequireIdleMouse();
        if (!IsDefaultInputDesktop() || !IsPrimaryIsland(owner, pid) || island == IntPtr.Zero ||
            IslandHit(owner, pid, x, y) != island || !hitRow())
            throw new InvalidOperationException("The exact selected WinUI row does not own the pointer target.");
        MoveExactPointer(island, x, y, () =>
            IsDefaultInputDesktop() && IsPrimaryIsland(owner, pid) &&
            GetForegroundWindow() == owner && IsWindowEnabled(owner) &&
            IslandHit(owner, pid, x, y) == island && hitRow() ? island : IntPtr.Zero);
        var events = new[] { Mouse(0x0008), Mouse(0x0010) };
        int size = Marshal.SizeOf(typeof(NativeInput));
        Point cursor;
        if (!hitRow() || !IsDefaultInputDesktop() || !IsPrimaryIsland(owner, pid) ||
            IslandHit(owner, pid, x, y) != island || !GetPhysicalCursorPos(out cursor) || cursor.X != x || cursor.Y != y)
            throw new InvalidOperationException("The selected WinUI row lost the right-click target before input.");
        RequireIdleMouse();
        uint sent = SendInput((uint)events.Length, events, size);
        if (sent != events.Length) {
            int error = Marshal.GetLastWin32Error();
            if (sent == 1) SendInput(1, new[] { Mouse(0x0010) }, size);
            throw new InvalidOperationException("Incomplete native right-click input: " + sent + " events, error " + error);
        }
        return sent;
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
    public static void MoveMediaDividerPointer(IntPtr owner, int pid, int x, int y) {
        if (!dragHeld || (GetAsyncKeyState(1) & 0x8000) == 0)
            throw new InvalidOperationException("The fixture's Media drag lost its held button.");
        MoveExactPointer(owner, x, y, () => OwnedHit(owner, pid, x, y, false) != IntPtr.Zero ? owner : IntPtr.Zero);
    }

    public static void MoveHeldReorderPointer(IntPtr owner, int pid, IntPtr island, int x, int y) {
        IntPtr savedDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (savedDpi == IntPtr.Zero) throw new InvalidOperationException("Cannot read physical virtual-desktop bounds.");
        try {
            var left = GetSystemMetrics(76);
            var top = GetSystemMetrics(77);
            var width = GetSystemMetrics(78);
            var height = GetSystemMetrics(79);
            if (x < left || x >= left + width || y < top || y >= top + height)
                throw new InvalidOperationException("The held reorder move is outside the physical virtual desktop.");
            var input = new NativeInput { Data = new InputData { Mouse = new MouseInput {
                X = (int)(((x - left) + 0.5) * 65536 / width),
                Y = (int)(((y - top) + 0.5) * 65536 / height), Flags = 0xc001,
            } } };
            Func<bool> ownsHeldTarget = () => dragHeld && (GetAsyncKeyState(1) & 0x8000) != 0 &&
                IsDefaultInputDesktop() && IsPrimaryIsland(owner, pid) && island != IntPtr.Zero &&
                IslandHit(owner, pid, x, y) == island;
            if (!ownsHeldTarget())
                throw new InvalidOperationException("The held reorder move lost the exact foreground SiteBridge before input.");
            if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(NativeInput))) != 1)
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            for (int attempt = 0; attempt < 20; ++attempt) {
                Point cursor;
                if (!ownsHeldTarget())
                    throw new InvalidOperationException("The held reorder move lost the exact foreground SiteBridge after input.");
                if (GetPhysicalCursorPos(out cursor) && cursor.X == x && cursor.Y == y) return;
                System.Threading.Thread.Sleep(5);
            }
            throw new InvalidOperationException("The physical cursor did not reach the exact held reorder point.");
        } finally { SetThreadDpiAwarenessContext(savedDpi); }
    }

    public static void MoveHeldReorderPointer(IntPtr owner, int pid, IntPtr island, IntPtr expectedGhost, long expectedGeneration,
        IntPtr expectedCapture, IntPtr expectedFocus, int x, int y) {
        IntPtr savedDpi = SetThreadDpiAwarenessContext(new IntPtr(-4));
        if (savedDpi == IntPtr.Zero) throw new InvalidOperationException("Cannot read physical virtual-desktop bounds.");
        try {
            var left = GetSystemMetrics(76);
            var top = GetSystemMetrics(77);
            var width = GetSystemMetrics(78);
            var height = GetSystemMetrics(79);
            if (x < left || x >= left + width || y < top || y >= top + height)
                throw new InvalidOperationException("The held reorder move is outside the physical virtual desktop.");
            var input = new NativeInput { Data = new InputData { Mouse = new MouseInput {
                X = (int)(((x - left) + 0.5) * 65536 / width),
                Y = (int)(((y - top) + 0.5) * 65536 / height), Flags = 0xc001,
            } } };
            IntPtr observedGhost = expectedGhost;
            long observedGeneration = expectedGeneration, observedFocus = expectedFocus.ToInt64(), observedCapture = expectedCapture.ToInt64();
            if ((expectedGhost == IntPtr.Zero && (expectedGeneration != 0 || expectedCapture != IntPtr.Zero || expectedFocus != IntPtr.Zero)) ||
                (expectedGhost != IntPtr.Zero && (expectedGeneration <= 0 || expectedFocus == IntPtr.Zero ||
                    Owner(expectedFocus) != pid || DirectChild(owner, expectedFocus) != island)))
                throw new InvalidOperationException("The held move lacks its exact initial ghost/focus contract.");
            Func<bool> ownsHeldTarget = () => {
                if (!dragHeld || (GetAsyncKeyState(1) & 0x8000) == 0 || !IsDefaultInputDesktop() ||
                    !IsPrimaryIsland(owner, pid) || island == IntPtr.Zero) return false;
                var queue = ProbeGuiState(owner);
                if (queue.Length != 7 || queue[2] != owner.ToInt64() || queue[5] != 0 || queue[6] != 0 ||
                    (queue[1] & 0x1e) != 0 || (queue[4] != 0 && DirectChild(owner, new IntPtr(queue[4])) != island)) return false;
                var current = SidebarDragGhost(owner, pid);
                if (current.Length == 0) return observedGhost == IntPtr.Zero && IslandHit(owner, pid, x, y) == island;
                if (observedGhost == IntPtr.Zero) {
                    observedGhost = new IntPtr(current[0]); observedGeneration = current[1];
                    observedFocus = queue[3]; observedCapture = queue[4];
                }
                if (current[0] != observedGhost.ToInt64() || current[1] != observedGeneration ||
                    queue[3] != observedFocus || queue[4] != observedCapture) return false;
                var hit = ObserveHeldReorderPoint(owner, pid, island, observedGhost, observedGeneration, x, y);
                return hit.Length == 3 && hit[1] == island.ToInt64();
            };
            if (!ownsHeldTarget())
                throw new InvalidOperationException("The held reorder move lost the exact foreground SiteBridge before input.");
            if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(NativeInput))) != 1)
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            for (int attempt = 0; attempt < 20; ++attempt) {
                Point cursor;
                if (!ownsHeldTarget())
                    throw new InvalidOperationException("The held reorder move lost the exact foreground SiteBridge after input.");
                if (GetPhysicalCursorPos(out cursor) && cursor.X == x && cursor.Y == y) return;
                System.Threading.Thread.Sleep(5);
            }
            throw new InvalidOperationException("The physical cursor did not reach the exact held reorder point.");
        } finally { SetThreadDpiAwarenessContext(savedDpi); }
    }

    // Opt-in external tab-window witness; existing input contracts stay separate.
    [DllImport("user32.dll")] private static extern IntPtr GetShellWindow();
    public sealed class TabWindowDragDestination {
        public readonly IntPtr Window;
        public readonly int Pid;
        public readonly uint Thread;
        public readonly Rectangle Frame;
        public readonly Point Point;
        public readonly bool Desktop;
        internal TabWindowDragDestination(IntPtr window, int pid, Rectangle frame, Point point, bool desktop) {
            int actualPid;
            Window = window; Pid = pid; Frame = frame; Point = point; Desktop = desktop;
            Thread = GetWindowThreadProcessId(window, out actualPid);
            if (Thread == 0 || actualPid != pid) throw new InvalidOperationException("The destination thread changed.");
        }
    }
    public sealed class TabWindowDragProof : IDisposable {
        public readonly IntPtr Source, Island, Viewport, Renderer;
        public readonly int Pid;
        public readonly uint Thread;
        public readonly long Birth;
        public readonly string CodePath;
        public readonly Rectangle Frame, RendererFrame;
        public readonly TabWindowDragDestination Destination;
        internal readonly System.Diagnostics.Process Process;
        internal IntPtr Ghost, Focus, Capture;
        internal long Generation;
        internal bool Ended;
        internal TabWindowDragProof(IntPtr source, int pid, IntPtr island, IntPtr viewport, IntPtr renderer,
            Rectangle frame, Rectangle rendererFrame, TabWindowDragDestination destination,
            System.Diagnostics.Process process, long birth, string codePath) {
            Source = source; Pid = pid; Island = island; Viewport = viewport; Renderer = renderer;
            Frame = frame; RendererFrame = rendererFrame; Destination = destination;
            Process = process; Birth = birth; CodePath = codePath;
            int actualPid;
            Thread = GetWindowThreadProcessId(source, out actualPid);
            if (Thread == 0 || actualPid != pid) throw new InvalidOperationException("The source thread changed.");
        }
        public void Dispose() { EndTabWindowDrag(this); }
    }
    private static TabWindowDragProof currentTabWindowDrag;
    private static Rectangle TabWindowNativeFrame(IntPtr window) {
        NativeRect rect;
        if (!GetWindowRect(window, out rect) || rect.Right <= rect.Left || rect.Bottom <= rect.Top)
            throw new InvalidOperationException("The tab-window scene lost its native frame.");
        return Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom);
    }
    private static bool TabWindowRegularOwner(IntPtr window, int pid) {
        string name = ClassName(window);
        return window != IntPtr.Zero && Owner(window) == pid && GetAncestor(window, 2) == window &&
            GetWindow(window, 4) == IntPtr.Zero && (GetWindowStyle(window, -16).ToInt64() & 0x40000000L) == 0 &&
            IsWindowVisible(window) && IsWindowEnabled(window) && !IsIconic(window) &&
            (name == "AvenPrimaryIslandWindow" || name == "AvenRegularChildIslandWindow");
    }
    public static Rectangle TabWindowDragFrame(IntPtr window, int pid) {
        IntPtr dpi = UsePhysicalCoordinates();
        try {
            if (!TabWindowRegularOwner(window, pid))
                throw new InvalidOperationException("The exact regular tab-window owner changed.");
            return TabWindowNativeFrame(window);
        } finally { SetThreadDpiAwarenessContext(dpi); }
    }
    public static TabWindowDragDestination TryTabWindowDragDesktop(int x, int y) {
        IntPtr dpi = UsePhysicalCoordinates();
        try {
            RequireIdleMouse();
            if (!IsDefaultInputDesktop()) return null;
            IntPtr shell = GetShellWindow(), hit = WindowFromPhysicalPoint(new Point(x, y));
            IntPtr root = GetAncestor(hit, 2);
            string name = ClassName(root);
            if (shell == IntPtr.Zero || hit == IntPtr.Zero || Owner(root) != Owner(shell) ||
                (name != "Progman" && name != "WorkerW") || !IsWindowVisible(root)) return null;
            var frame = TabWindowNativeFrame(root);
            var destination = new TabWindowDragDestination(root, Owner(root), frame, new Point(x, y), true);
            return TabWindowDestinationClear(destination, IntPtr.Zero, 0, IntPtr.Zero, 0) ? destination : null;
        } finally { SetThreadDpiAwarenessContext(dpi); }
    }
    public static TabWindowDragDestination TabWindowDragTarget(IntPtr owner, int pid, Rectangle frame, int x, int y) {
        IntPtr dpi = UsePhysicalCoordinates();
        try {
            RequireIdleMouse();
            var destination = new TabWindowDragDestination(owner, pid, frame, new Point(x, y), false);
            if (!IsDefaultInputDesktop() || !TabWindowRegularOwner(owner, pid) ||
                !TabWindowDestinationClear(destination, IntPtr.Zero, 0, IntPtr.Zero, 0))
                throw new InvalidOperationException("The exact owned tab-window target is not exposed.");
            return destination;
        } finally { SetThreadDpiAwarenessContext(dpi); }
    }
    private static bool TabWindowDestinationClear(TabWindowDragDestination destination,
        IntPtr source, int pid, IntPtr ghost, long generation) {
        int actualPid;
        if (destination == null || !IsWindow(destination.Window) || Owner(destination.Window) != destination.Pid ||
            GetWindowThreadProcessId(destination.Window, out actualPid) != destination.Thread || actualPid != destination.Pid ||
            !IsWindowVisible(destination.Window) || !TabWindowNativeFrame(destination.Window).Equals(destination.Frame) ||
            !destination.Frame.Contains(destination.Point)) return false;
        if (destination.Desktop) {
            IntPtr shell = GetShellWindow();
            string name = ClassName(destination.Window);
            if (shell == IntPtr.Zero || Owner(shell) != destination.Pid || (name != "Progman" && name != "WorkerW")) return false;
        } else if (!TabWindowRegularOwner(destination.Window, destination.Pid) ||
            (source != IntPtr.Zero && (destination.Window == source || destination.Pid != pid))) return false;
        var seen = new HashSet<IntPtr>();
        for (IntPtr above = GetWindow(destination.Window, 3); above != IntPtr.Zero; above = GetWindow(above, 3)) {
            if (seen.Count == 256 || !seen.Add(above)) return false;
            if (!IsWindowVisible(above) || IsIconic(above) || !TabWindowNativeFrame(above).Contains(destination.Point)) continue;
            if (above != ghost || !MatchesSidebarDragGhost(ghost, source, pid, generation) ||
                !HeldGhostHitTransparent(ghost, destination.Point.X, destination.Point.Y)) return false;
        }
        IntPtr actual = WindowFromPhysicalPoint(destination.Point);
        if (GetAncestor(actual, 2) == destination.Window && Owner(actual) == destination.Pid) return true;
        return ghost != IntPtr.Zero && GetAncestor(actual, 2) == ghost && Owner(actual) == pid &&
            MatchesSidebarDragGhost(ghost, source, pid, generation) &&
            (GetWindowStyle(actual, -20).ToInt64() & 0x08000020L) == 0x08000020L &&
            HeldGhostHitTransparent(actual, destination.Point.X, destination.Point.Y);
    }
    private static long[] FindTabWindowDragGhost(IntPtr source, int pid) {
        IntPtr found = IntPtr.Zero;
        long generation = 0;
        int count = 0;
        bool refused = false;
        EnumWindows(delegate(IntPtr window, IntPtr unused) {
            if (++count > 256) { refused = true; return false; }
            if (!IsWindowVisible(window) || ClassName(window) != "AvenSidebarDragGhost" || GetWindow(window, 4) != source) return true;
            long candidate = GetWindowProperty(window, "AvenSidebarDragGhostGeneration").ToInt64();
            if (found != IntPtr.Zero || !MatchesSidebarDragGhost(window, source, pid, candidate) ||
                (GetWindowStyle(window, -20).ToInt64() & 0x00200000L) == 0) { refused = true; return false; }
            found = window; generation = candidate;
            return true;
        }, IntPtr.Zero);
        if (refused) throw new InvalidOperationException("The tab-window ghost is ambiguous, stale or unqualified.");
        return found == IntPtr.Zero ? new long[0] : new long[] { found.ToInt64(), generation };
    }
    public static TabWindowDragProof BeginTabWindowDrag(IntPtr source, int pid, long birth, string codePath,
        IntPtr island, IntPtr viewport, IntPtr renderer, Rectangle frame, TabWindowDragDestination destination, int x, int y) {
        IntPtr dpi = UsePhysicalCoordinates();
        System.Diagnostics.Process process = null;
        try {
            RequireIdleMouse();
            process = System.Diagnostics.Process.GetProcessById(pid);
            if (process.Handle == IntPtr.Zero) throw new InvalidOperationException("Cannot retain the exact fixture process.");
            if (currentTabWindowDrag != null || dragHeld || process.HasExited ||
                process.StartTime.ToUniversalTime().Ticks != birth ||
                !String.Equals(process.MainModule.FileName, codePath, StringComparison.OrdinalIgnoreCase) ||
                !TabWindowRegularOwner(source, pid) || !TabWindowNativeFrame(source).Equals(frame) ||
                GetForegroundWindow() != source || !IsDefaultInputDesktop() ||
                Owner(island) != pid || DirectChild(source, island) != island ||
                ClassName(island) != "Microsoft.UI.Content.DesktopChildSiteBridge" ||
                GetParent(viewport) != source || Owner(viewport) != pid || ClassName(viewport) != "Chrome_WidgetWin_1" ||
                GetParent(renderer) != viewport || Owner(renderer) != pid || ClassName(renderer) != "Chrome_RenderWidgetHostHWND" ||
                !IsWindowVisible(renderer) || destination == null || frame.Contains(destination.Point) ||
                !TabWindowDestinationClear(destination, IntPtr.Zero, 0, IntPtr.Zero, 0) ||
                FindTabWindowDragGhost(source, pid).Length != 0)
                throw new InvalidOperationException("The fresh source-created tab-window gesture is not admissible.");
            var proof = new TabWindowDragProof(source, pid, island, viewport, renderer, frame,
                TabWindowNativeFrame(renderer), destination, process, birth, codePath);
            BeginSidebarDrag(source, pid, island, x, y);
            currentTabWindowDrag = proof;
            return proof;
        } catch { if (process != null) process.Dispose(); throw; }
        finally { SetThreadDpiAwarenessContext(dpi); }
    }
    public static long[] ObserveHeldTabWindowDrag(TabWindowDragProof proof) {
        IntPtr dpi = UsePhysicalCoordinates();
        try {
            int actualPid;
            if (proof == null || proof.Ended || !Object.ReferenceEquals(proof, currentTabWindowDrag) ||
                !dragHeld || (GetAsyncKeyState(1) & 0x8000) == 0 || proof.Process.HasExited ||
                !IsDefaultInputDesktop() || GetForegroundWindow() != proof.Source ||
                !TabWindowRegularOwner(proof.Source, proof.Pid) || !TabWindowNativeFrame(proof.Source).Equals(proof.Frame) ||
                GetWindowThreadProcessId(proof.Source, out actualPid) != proof.Thread || actualPid != proof.Pid ||
                Owner(proof.Island) != proof.Pid || DirectChild(proof.Source, proof.Island) != proof.Island ||
                ClassName(proof.Island) != "Microsoft.UI.Content.DesktopChildSiteBridge" ||
                GetParent(proof.Viewport) != proof.Source || Owner(proof.Viewport) != proof.Pid ||
                ClassName(proof.Viewport) != "Chrome_WidgetWin_1" || GetParent(proof.Renderer) != proof.Viewport ||
                Owner(proof.Renderer) != proof.Pid || ClassName(proof.Renderer) != "Chrome_RenderWidgetHostHWND" ||
                !IsWindowVisible(proof.Renderer) || !TabWindowNativeFrame(proof.Renderer).Equals(proof.RendererFrame))
                throw new InvalidOperationException("The held tab-window source or retained renderer changed.");
            foreach (int key in new int[] { 2, 4, 0x10, 0x11, 0x12, 0x5B, 0x5C })
                if ((GetAsyncKeyState(key) & 0x8000) != 0) throw new InvalidOperationException("Unrelated input interrupted the held tab-window scene.");
            var queue = ProbeGuiState(proof.Source);
            IntPtr focus = queue.Length == 7 ? new IntPtr(queue[3]) : IntPtr.Zero;
            IntPtr capture = queue.Length == 7 ? new IntPtr(queue[4]) : IntPtr.Zero;
            if (queue.Length != 7 || queue[2] != proof.Source.ToInt64() || queue[5] != 0 || queue[6] != 0 || (queue[1] & 0x1e) != 0 ||
                focus == IntPtr.Zero || Owner(focus) != proof.Pid ||
                (DirectChild(proof.Source, focus) != proof.Island && focus != proof.Renderer && !IsChild(proof.Renderer, focus)) ||
                (capture != IntPtr.Zero && (Owner(capture) != proof.Pid ||
                    (capture != proof.Island && !IsChild(proof.Island, capture)))))
                throw new InvalidOperationException("The held tab-window input queue changed ownership.");
            var ghost = FindTabWindowDragGhost(proof.Source, proof.Pid);
            if (proof.Ghost == IntPtr.Zero && ghost.Length == 2) {
                proof.Ghost = new IntPtr(ghost[0]); proof.Generation = ghost[1]; proof.Focus = focus; proof.Capture = capture;
            }
            if (proof.Ghost != IntPtr.Zero && (ghost.Length != 2 || ghost[0] != proof.Ghost.ToInt64() || ghost[1] != proof.Generation ||
                focus != proof.Focus || capture != proof.Capture))
                throw new InvalidOperationException("The latched tab-window ghost, focus or capture changed.");
            if (!TabWindowDestinationClear(proof.Destination, proof.Source, proof.Pid, proof.Ghost, proof.Generation))
                throw new InvalidOperationException("The exact external tab-window destination changed.");
            if (proof.Ghost == IntPtr.Zero) return new long[0];
            var frame = TabWindowNativeFrame(proof.Ghost);
            return new long[] { proof.Ghost.ToInt64(), proof.Generation, focus.ToInt64(), capture.ToInt64(),
                frame.Left, frame.Top, frame.Width, frame.Height };
        } finally { SetThreadDpiAwarenessContext(dpi); }
    }
    public static void MoveHeldTabWindowDrag(TabWindowDragProof proof) {
        ObserveHeldTabWindowDrag(proof);
        MoveExactPointer(proof.Source, proof.Destination.Point.X, proof.Destination.Point.Y, () => {
            ObserveHeldTabWindowDrag(proof);
            return proof.Source;
        });
    }
    public static long[] TabWindowDragGhost(IntPtr owner, int pid) {
        if (owner == IntPtr.Zero || (IsWindow(owner) && !TabWindowRegularOwner(owner, pid)))
            throw new InvalidOperationException("The recorded tab-window ghost owner changed identity.");
        return FindTabWindowDragGhost(owner, pid);
    }
    public static void EndTabWindowDrag(TabWindowDragProof proof) {
        if (proof == null || proof.Ended) return;
        if (!Object.ReferenceEquals(proof, currentTabWindowDrag))
            throw new InvalidOperationException("The tab-window proof belongs to another gesture.");
        try { ReleaseSidebarDrag(); }
        finally { proof.Ended = true; currentTabWindowDrag = null; proof.Process.Dispose(); }
    }
    // End opt-in external tab-window witness.
    private static bool MatchesSidebarDragGhost(IntPtr ghost, IntPtr owner, int pid, long generation) {
        int ownerPid, ghostPid;
        uint thread = GetWindowThreadProcessId(owner, out ownerPid);
        uint ghostThread = GetWindowThreadProcessId(ghost, out ghostPid);
        const long inertStyles = 0x08000000 | 0x80 | 0x20;
        return ghost != IntPtr.Zero && generation > 0 && thread != 0 && ghostThread == thread &&
            ownerPid == pid && ghostPid == pid && IsWindow(ghost) && IsWindowVisible(ghost) &&
            GetAncestor(ghost, 2) == ghost && GetWindow(ghost, 4) == owner &&
            ClassName(ghost) == "AvenSidebarDragGhost" &&
            (GetWindowStyle(ghost, -20).ToInt64() & inertStyles) == inertStyles &&
            (GetWindowStyle(ghost, -16).ToInt64() & 0xc0000000L) == 0x80000000L &&
            GetWindowProperty(ghost, "AvenSidebarDragGhostOwner") == owner &&
            GetWindowProperty(ghost, "AvenSidebarDragGhostGeneration").ToInt64() == generation;
    }
    public static long[] SidebarDragGhost(IntPtr owner, int pid) {
        if (!IsPrimaryIsland(owner, pid) || !IsDefaultInputDesktop() ||
            GetForegroundWindow() != owner || !IsWindowEnabled(owner) || IsIconic(owner))
            throw new InvalidOperationException("The ghost observer lost its exact foreground owner.");
        return ReadSidebarDragGhostSnapshot(owner, pid);
    }
    private static long[] ReadSidebarDragGhostSnapshot(IntPtr owner, int pid) {
        IntPtr found = IntPtr.Zero;
        long generation = 0;
        int count = 0;
        bool refused = false;
        EnumWindows(delegate(IntPtr candidate, IntPtr unused) {
            if (++count > 256) { refused = true; return false; }
            if (!IsWindowVisible(candidate) || ClassName(candidate) != "AvenSidebarDragGhost" || GetWindow(candidate, 4) != owner)
                return true;
            long current = GetWindowProperty(candidate, "AvenSidebarDragGhostGeneration").ToInt64();
            if (found != IntPtr.Zero || !MatchesSidebarDragGhost(candidate, owner, pid, current)) {
                refused = true; return false;
            }
            found = candidate; generation = current;
            return true;
        }, IntPtr.Zero);
        if (refused) throw new InvalidOperationException("The exact owned ghost was ambiguous, stale or unqualified.");
        return found == IntPtr.Zero ? new long[0] : new long[] { found.ToInt64(), generation };
    }
    public static long[] SplitResizePopupSidebarDragGhost(IntPtr owner, int pid, IntPtr popup, IntPtr focus) {
        if (!SplitResizePopupInputIdle(owner, pid, popup, focus))
            throw new InvalidOperationException("The resize popup ghost observer lost its exact focused owner.");
        long[] snapshot = ReadSidebarDragGhostSnapshot(owner, pid);
        if (!SplitResizePopupInputIdle(owner, pid, popup, focus))
            throw new InvalidOperationException("The resize popup ghost observer changed during enumeration.");
        return snapshot;
    }
    private static bool HeldWindowRegionContains(IntPtr window, int x, int y, bool requireRegion) {
        NativeRect rect;
        if (!IsWindow(window) || !IsWindowVisible(window) || !GetWindowRect(window, out rect))
            throw new InvalidOperationException("The held underlay window is unavailable.");
        if (!Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom).Contains(x, y)) return false;
        IntPtr region = CreateRectRgn(0, 0, 0, 0);
        if (region == IntPtr.Zero) throw new InvalidOperationException("Cannot inspect the held underlay region.");
        try {
            int kind = GetWindowRgn(window, region);
            if (kind == 0 && requireRegion)
                throw new InvalidOperationException("The exact SiteBridge page-hole region is unavailable.");
            // Only the authenticated Chromium viewport/renderer may have no custom region.
            return kind == 0 ? IsWindow(window) : PtInRegion(region, x - rect.Left, y - rect.Top);
        } finally { if (!DeleteObject(region)) throw new InvalidOperationException("The owned temporary region did not retire."); }
    }
    private static bool HeldGhostHitTransparent(IntPtr window, int x, int y) {
        if (x < short.MinValue || x > short.MaxValue || y < short.MinValue || y > short.MaxValue) return false;
        IntPtr result;
        long point = (long)(unchecked((uint)(ushort)y) << 16 | (ushort)x);
        return SendMessageTimeoutW(window, 0x84, IntPtr.Zero, new IntPtr(point), 2, 100, out result) != IntPtr.Zero &&
            result.ToInt64() == -1;
    }
    public static long[] ObserveHeldReorderPoint(IntPtr owner, int pid, IntPtr island, IntPtr ghost, long generation, int x, int y) {
        return ObserveHeldSidebarPoint(owner, pid, island, IntPtr.Zero, IntPtr.Zero, Rectangle.Empty, ghost, generation, x, y);
    }
    public static long[] ObserveHeldSidebarPoint(IntPtr owner, int pid, IntPtr island, IntPtr viewport,
        IntPtr renderer, Rectangle retainedBounds, IntPtr ghost, long generation, int x, int y) {
        IntPtr savedDpi = UsePhysicalCoordinates();
        try {
            bool page = viewport != IntPtr.Zero && renderer != IntPtr.Zero;
            if ((viewport == IntPtr.Zero) != (renderer == IntPtr.Zero) || (!page && !retainedBounds.IsEmpty))
                throw new InvalidOperationException("The held point has an incomplete retained page contract.");
            if (!dragHeld || (GetAsyncKeyState(1) & 0x8000) == 0 || !IsDefaultInputDesktop() ||
                !IsPrimaryIsland(owner, pid) || GetForegroundWindow() != owner || !IsWindowEnabled(owner) || IsIconic(owner) ||
                Owner(island) != pid || DirectChild(owner, island) != island ||
                ClassName(island) != "Microsoft.UI.Content.DesktopChildSiteBridge" ||
                (page && (GetParent(viewport) != owner || ClassName(viewport) != "Chrome_WidgetWin_1" ||
                    Owner(renderer) != pid || GetParent(renderer) != viewport || !IsWindowVisible(renderer) ||
                    ClassName(renderer) != "Chrome_RenderWidgetHostHWND" ||
                    !ViewportBounds(owner, pid, viewport).Equals(retainedBounds))) ||
                !MatchesSidebarDragGhost(ghost, owner, pid, generation))
                throw new InvalidOperationException("The held point lost its exact source, renderer or ghost scene.");
            var beforeQueue = ProbeGuiState(owner);
            NativeRect ghostBefore, islandBefore, rendererBefore = new NativeRect();
            if (beforeQueue.Length != 7 || !GetWindowRect(ghost, out ghostBefore) ||
                !GetWindowRect(island, out islandBefore) || (page && !GetWindowRect(renderer, out rendererBefore)))
                throw new InvalidOperationException("The held scene has no exact initial native geometry.");
            IntPtr actual = WindowFromPhysicalPoint(new Point(x, y));
            if (IslandHit(owner, pid, x, y) == island) return new long[] { actual.ToInt64(), island.ToInt64(), 0 };
            if (page && retainedBounds.Contains(x, y) && PageHit(owner, pid, x, y) == viewport &&
                (actual == renderer || IsChild(renderer, actual)))
                return new long[] { actual.ToInt64(), renderer.ToInt64(), 0 };
            if ((actual != ghost && !IsChild(ghost, actual)) || Owner(actual) != pid ||
                GetAncestor(actual, 2) != ghost || !HeldGhostHitTransparent(ghost, x, y) ||
                (actual != ghost && !HeldGhostHitTransparent(actual, x, y)))
                throw new InvalidOperationException("The physical hit is neither the exact retained surface nor its inert owned ghost.");
            NativeRect client;
            var origin = new Point(0, 0);
            if (!GetClientRect(owner, out client) || !ClientToScreen(owner, ref origin) ||
                !Rectangle.FromLTRB(origin.X + client.Left, origin.Y + client.Top,
                    origin.X + client.Right, origin.Y + client.Bottom).Contains(x, y))
                throw new InvalidOperationException("The held ghost point is outside its actual owner client.");
            var seen = new List<IntPtr>();
            bool reachedOwner = false, seenGhost = false;
            for (IntPtr next = GetWindow(owner, 0); next != IntPtr.Zero; next = GetWindow(next, 2)) {
                if (seen.Count == 256 || seen.Contains(next))
                    throw new InvalidOperationException("The held native z-order exceeded its bound.");
                seen.Add(next);
                if (next == owner) { reachedOwner = true; break; }
                if (!IsWindowVisible(next)) continue;
                NativeRect rect;
                if (!GetWindowRect(next, out rect)) throw new InvalidOperationException("A visible covering window could not be inspected.");
                if (!Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom).Contains(x, y)) continue;
                if (next != ghost) throw new InvalidOperationException("Another native window covers the held owner point.");
                seenGhost = true;
            }
            if (!reachedOwner || !seenGhost) throw new InvalidOperationException("The exact ghost is not above its unchanged owner.");
            IntPtr underlay = IntPtr.Zero;
            seen.Clear();
            for (IntPtr child = GetWindow(owner, 5); child != IntPtr.Zero; child = GetWindow(child, 2)) {
                if (seen.Count == 64 || seen.Contains(child)) throw new InvalidOperationException("The held owner-child scene exceeded its bound.");
                seen.Add(child);
                if (!IsWindowVisible(child)) continue;
                NativeRect rect;
                if (!GetWindowRect(child, out rect)) throw new InvalidOperationException("A native child is unavailable.");
                if (!Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom).Contains(x, y)) continue;
                if (!IsWindowEnabled(child) || Owner(child) != pid || GetParent(child) != owner)
                    throw new InvalidOperationException("The exact native underlay changed owner or availability.");
                if (!HeldWindowRegionContains(child, x, y, child == island)) continue;
                if (child != island && child != viewport) {
                    var diagnosticCulture = System.Globalization.CultureInfo.InvariantCulture;
                    string afterRefusal;
                    try {
                        afterRefusal = "after_refusal_nonatomic_pid=" + Owner(child).ToString(diagnosticCulture) +
                            "; after_refusal_parent=" + GetParent(child).ToInt64().ToString(diagnosticCulture) +
                            "; after_refusal_class=" + ClassName(child);
                    } catch (Exception observationError) {
                        afterRefusal = "after_refusal_error_type=" + observationError.GetType().FullName;
                    }
                    try {
                        afterRefusal += "; after_refusal_region_contains=" + (HeldWindowRegionContains(child, x, y, true) ? "1" : "0");
                    } catch (Exception regionObservationError) {
                        afterRefusal += "; after_refusal_region_contains=UNAVAILABLE; after_refusal_region_error_type=" +
                            regionObservationError.GetType().FullName;
                    }
                    throw new InvalidOperationException("An unexpected native child covers the held point. decision_point=" +
                        x.ToString(diagnosticCulture) + "," + y.ToString(diagnosticCulture) +
                        "; child=" + child.ToInt64().ToString(diagnosticCulture) +
                        "; used_rect=" + rect.Left.ToString(diagnosticCulture) + "," + rect.Top.ToString(diagnosticCulture) +
                        "," + rect.Right.ToString(diagnosticCulture) + "," + rect.Bottom.ToString(diagnosticCulture) +
                        "; expected_island=" + island.ToInt64().ToString(diagnosticCulture) +
                        "; expected_viewport=" + viewport.ToInt64().ToString(diagnosticCulture) +
                        "; expected_renderer=" + renderer.ToInt64().ToString(diagnosticCulture) + "; " + afterRefusal);
                }
                if (child == island) underlay = island;
                else if (page && retainedBounds.Contains(x, y) && HeldWindowRegionContains(renderer, x, y, false)) underlay = renderer;
                break;
            }
            var afterQueue = ProbeGuiState(owner);
            NativeRect ghostAfter = new NativeRect(), islandAfter = new NativeRect(), rendererAfter = new NativeRect();
            bool? ghostRead = null, islandRead = null, rendererRead = null, regionUsed = null, identityUsed = null;
            IntPtr? foregroundUsed = null, physicalUsed = null;
            Rectangle? viewportUsed = null;
            string clause = null;
            if (underlay == IntPtr.Zero) clause = "underlay";
            else if (afterQueue.Length != 7) clause = "queue_count";
            else if (beforeQueue[2] != afterQueue[2]) clause = "active";
            else if (beforeQueue[3] != afterQueue[3]) clause = "focus";
            else if (beforeQueue[4] != afterQueue[4]) clause = "capture";
            else if (beforeQueue[5] != afterQueue[5]) clause = "menu_owner";
            else if (beforeQueue[6] != afterQueue[6]) clause = "move_size";
            else if ((afterQueue[1] & 0x1e) != 0) clause = "queue_flags";
            else if (!(ghostRead = GetWindowRect(ghost, out ghostAfter)).Value) clause = "ghost_rect_read";
            else if (!Rectangle.FromLTRB(ghostBefore.Left, ghostBefore.Top, ghostBefore.Right, ghostBefore.Bottom).Contains(x, y) ||
                !Rectangle.FromLTRB(ghostAfter.Left, ghostAfter.Top, ghostAfter.Right, ghostAfter.Bottom).Contains(x, y)) clause = "ghost_point_outside";
            else if (!(islandRead = GetWindowRect(island, out islandAfter)).Value) clause = "island_rect_read";
            else if (!islandBefore.Equals(islandAfter)) clause = "island_rect_changed";
            else if (page && !(rendererRead = GetWindowRect(renderer, out rendererAfter)).Value) clause = "renderer_rect_read";
            else if (page && !rendererBefore.Equals(rendererAfter)) clause = "renderer_rect_changed";
            else if (!(regionUsed = HeldWindowRegionContains(underlay, x, y, underlay == island)).Value) clause = "underlay_region";
            else if (!(identityUsed = MatchesSidebarDragGhost(ghost, owner, pid, generation)).Value) clause = "ghost_identity";
            else if ((foregroundUsed = GetForegroundWindow()).Value != owner) clause = "foreground";
            else if ((physicalUsed = WindowFromPhysicalPoint(new Point(x, y))).Value != actual) clause = "physical_hit";
            else if (page && !(viewportUsed = ViewportBounds(owner, pid, viewport)).Value.Equals(retainedBounds)) clause = "viewport_bounds";
            if (clause != null) {
                var culture = System.Globalization.CultureInfo.InvariantCulture;
                Func<NativeRect, string> rectText = value => value.Left.ToString(culture) + "," + value.Top.ToString(culture) +
                    "," + value.Right.ToString(culture) + "," + value.Bottom.ToString(culture);
                Func<bool?, string> flagText = value => value.HasValue ? (value.Value ? "1" : "0") : "UNOBSERVED";
                string message = "The separately inspected held underlay or actual ghost hit changed. first_failed_clause=" + clause +
                    "; point=" + x.ToString(culture) + "," + y.ToString(culture) + "; underlay=" + underlay.ToInt64().ToString(culture) +
                    "; before_queue=" + string.Join(",", Array.ConvertAll(beforeQueue, value => value.ToString(culture))) +
                    "; after_queue=" + string.Join(",", Array.ConvertAll(afterQueue, value => value.ToString(culture))) +
                    "; ghost_before=" + rectText(ghostBefore) + "; ghost_read=" + flagText(ghostRead) +
                    "; ghost_after=" + (ghostRead == true ? rectText(ghostAfter) : "UNOBSERVED") +
                    "; island_before=" + rectText(islandBefore) + "; island_read=" + flagText(islandRead) +
                    "; island_after=" + (islandRead == true ? rectText(islandAfter) : "UNOBSERVED") +
                    "; renderer_before=" + (page ? rectText(rendererBefore) : "UNOBSERVED") + "; renderer_read=" + flagText(rendererRead) +
                    "; renderer_after=" + (rendererRead == true ? rectText(rendererAfter) : "UNOBSERVED") +
                    "; region=" + flagText(regionUsed) + "; identity=" + flagText(identityUsed) +
                    "; foreground=" + (foregroundUsed.HasValue ? foregroundUsed.Value.ToInt64().ToString(culture) : "UNOBSERVED") +
                    "; original_hit=" + actual.ToInt64().ToString(culture) +
                    "; repeated_hit=" + (physicalUsed.HasValue ? physicalUsed.Value.ToInt64().ToString(culture) : "UNOBSERVED") +
                    "; viewport=" + (viewportUsed.HasValue ? viewportUsed.Value.X.ToString(culture) + "," + viewportUsed.Value.Y.ToString(culture) +
                        "," + viewportUsed.Value.Width.ToString(culture) + "," + viewportUsed.Value.Height.ToString(culture) : "UNOBSERVED");
                throw new InvalidOperationException(message);
            }
            return new long[] { actual.ToInt64(), underlay.ToInt64(), 1 };
        } finally { SetThreadDpiAwarenessContext(savedDpi); }
    }
    public static void MoveHeldSidebarPointer(IntPtr owner, int pid, IntPtr island, IntPtr latchedCapture,
        IntPtr latchedFocus, IntPtr viewport, IntPtr renderer, Rectangle retainedBounds, IntPtr ghost, long generation, int x, int y) {
        IntPtr savedDpi = UsePhysicalCoordinates();
        try {
            int left = GetSystemMetrics(76), top = GetSystemMetrics(77);
            int width = GetSystemMetrics(78), height = GetSystemMetrics(79);
            if (x < left || x >= left + width || y < top || y >= top + height)
                throw new InvalidOperationException("The held sidebar point is outside the physical virtual desktop.");
            Func<bool> owned = () => {
                long[] queue = ProbeGuiState(owner);

                return dragHeld && (GetAsyncKeyState(1) & 0x8000) != 0 && IsDefaultInputDesktop() &&
                    IsPrimaryIsland(owner, pid) && GetForegroundWindow() == owner && IsWindowEnabled(owner) && !IsIconic(owner) &&
                    island != IntPtr.Zero && Owner(island) == pid && DirectChild(owner, island) == island &&
                    ClassName(island) == "Microsoft.UI.Content.DesktopChildSiteBridge" &&
                    (latchedCapture == IntPtr.Zero || (Owner(latchedCapture) == pid &&
                        (latchedCapture == island || IsChild(island, latchedCapture)))) &&
                    latchedFocus != IntPtr.Zero && Owner(latchedFocus) == pid && DirectChild(owner, latchedFocus) == island &&
                    queue.Length == 7 && queue[2] == owner.ToInt64() && queue[3] == latchedFocus.ToInt64() &&
                    queue[4] == latchedCapture.ToInt64() &&
                    queue[5] == 0 && queue[6] == 0 && (queue[1] & 0x1e) == 0 &&
                    Owner(renderer) == pid && IsWindowVisible(renderer) && GetParent(renderer) == viewport &&
                    ClassName(renderer) == "Chrome_RenderWidgetHostHWND" &&
                    ViewportBounds(owner, pid, viewport).Equals(retainedBounds) &&
                    MatchesSidebarDragGhost(ghost, owner, pid, generation) &&
                    ObserveHeldSidebarPoint(owner, pid, island, viewport, renderer, retainedBounds, ghost, generation, x, y).Length == 3;
            };
            if (!owned()) throw new InvalidOperationException("The held sidebar move lost capture, ghost or its exact retained surface before input.");
            var input = new NativeInput { Data = new InputData { Mouse = new MouseInput {
                X = (int)(((x - left) + 0.5) * 65536 / width),
                Y = (int)(((y - top) + 0.5) * 65536 / height), Flags = 0xc001,
            } } };
            if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(NativeInput))) != 1)
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            for (int attempt = 0; attempt < 20; ++attempt) {
                Point cursor;
                if (!owned()) throw new InvalidOperationException("The held sidebar move lost its exact capture, ghost or surface after input.");
                if (GetPhysicalCursorPos(out cursor) && cursor.X == x && cursor.Y == y) return;
                System.Threading.Thread.Sleep(5);
            }
            throw new InvalidOperationException("The physical cursor did not reach the exact held sidebar point.");
        } finally { SetThreadDpiAwarenessContext(savedDpi); }
    }

    public static bool HeldReorderPoint(int x, int y) {
        Point cursor;
        return dragHeld && (GetAsyncKeyState(1) & 0x8000) != 0 &&
            GetPhysicalCursorPos(out cursor) && cursor.X == x && cursor.Y == y;
    }

    public static bool IsDefaultInputDesktop() {
        IntPtr station = GetProcessWindowStation();
        IntPtr desktop = GetThreadDesktop(GetCurrentThreadId());
        var name = new StringBuilder(32);
        int needed, active;
        if (station == IntPtr.Zero || desktop == IntPtr.Zero ||
            !GetUserObjectName(station, 2, name, 64, out needed) || name.ToString() != "WinSta0")
            return false;
        name.Clear();
        return GetUserObjectName(desktop, 2, name, 64, out needed) && name.ToString() == "Default" &&
            GetUserObjectInt(desktop, 6, out active, sizeof(int), out needed) && active != 0;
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
    public static bool IsProbeChild(IntPtr child, int pid) {
        return child != IntPtr.Zero && Owner(child) == pid && GetAncestor(child, 2) == child &&
            GetWindow(child, 4) == IntPtr.Zero && ClassName(child) == "AvenRegularChildIslandWindow" &&
            IsWindowVisible(child) && IsWindowEnabled(child) && !IsIconic(child) && !IsZoomed(child);
    }
    public static Rectangle ProbeChildFrame(IntPtr child, int pid) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            NativeRect rect;
            return IsProbeChild(child, pid) && GetWindowRect(child, out rect)
                ? Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom) : Rectangle.Empty;
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static long[] ProbeGuiState(IntPtr surface) {
        int pid;
        uint thread = surface == IntPtr.Zero ? 0 : GetWindowThreadProcessId(surface, out pid);
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        if ((surface != IntPtr.Zero && thread == 0) || !GetGUIThreadInfo(thread, ref info))
            return new long[0];
        return new long[] { thread, info.Flags, info.Active.ToInt64(), info.Focus.ToInt64(),
            info.Capture.ToInt64(), info.MenuOwner.ToInt64(), info.MoveSize.ToInt64() };
    }
    public static bool ProbeInputIdle(IntPtr foreground, int pid) {
        if (!IsDefaultInputDesktop() || GetForegroundWindow() != foreground ||
            Owner(foreground) != pid || !IsWindowEnabled(foreground)) return false;
        long[] state = ProbeGuiState(IntPtr.Zero);
        if (state.Length != 7 || state[4] != 0 || state[5] != 0 || state[6] != 0)
            return false;
        IntPtr active = new IntPtr(state[2]);
        return Owner(active) == pid && GetAncestor(active, 2) == foreground &&
            GetForegroundWindow() == foreground;
    }
    // QuickView-only placement: preserve the ordinary disjoint probe helpers.
    public static Rectangle[] QuickViewOwnerFrames(Rectangle work, uint dpi) {
        long right = (long)work.X + work.Width, bottom = (long)work.Y + work.Height;
        long minimumWidth = ((long)560 * dpi + 95) / 96;
        long minimumHeight = ((long)520 * dpi + 95) / 96;
        if (dpi == 0 || work.Width <= 0 || work.Height <= 0 ||
            right > int.MaxValue || right < int.MinValue ||
            bottom > int.MaxValue || bottom < int.MinValue ||
            minimumWidth > work.Width || minimumHeight > work.Height)
            return new Rectangle[0];
        int half = work.Width / 2;
        if (half >= minimumWidth)
            return new[] { new Rectangle(work.X, work.Y, half, work.Height),
                new Rectangle(work.X + half, work.Y, work.Width - half, work.Height) };
        // Use available slack, not a screenshot/pixel target. At exact minimum
        // the owners coincide; unchanged background UIA assertions still apply.
        int offsetX = (int)(((long)work.Width - minimumWidth + 1) / 2);
        int offsetY = (int)(((long)work.Height - minimumHeight + 1) / 2);
        int width = work.Width - offsetX, height = work.Height - offsetY;
        return new[] { new Rectangle(work.X, work.Y, width, height),
            new Rectangle(work.X + offsetX, work.Y + offsetY, width, height) };
    }
    private static bool QuickViewPlacementScene(IntPtr owner, IntPtr child, int pid,
                                                 Rectangle work, uint dpi, out IntPtr monitor) {
        monitor = MonitorFromWindow(owner, 0);
        int ownerPid;
        uint ownerThread = GetWindowThreadProcessId(owner, out ownerPid);
        if (pid <= 0 || ownerThread == 0 || ownerPid != pid || !IsPrimaryIsland(owner, pid) ||
            GetWindow(owner, 4) != IntPtr.Zero || !IsWindowEnabled(owner) || IsIconic(owner) || IsZoomed(owner) ||
            monitor == IntPtr.Zero || dpi == 0 || GetDpiForWindow(owner) != dpi || !WorkArea(owner).Equals(work))
            return false;
        IntPtr foreground = owner;
        if (child != IntPtr.Zero) {
            int childPid;
            uint childThread = GetWindowThreadProcessId(child, out childPid);
            if (child == owner || childThread != ownerThread || childPid != pid || !IsProbeChild(child, pid) ||
                MonitorFromWindow(child, 0) != monitor || GetDpiForWindow(child) != dpi || !WorkArea(child).Equals(work))
                return false;
            foreground = child;
        }
        return GetForegroundWindow() == foreground && ProbeInputIdle(foreground, pid) &&
            NormalInputIdle(foreground, pid) && GetForegroundWindow() == foreground;
    }
    public static bool QuickViewPlacementReady(IntPtr owner, IntPtr child, int pid,
                                                Rectangle work, uint dpi, Rectangle primary) {
        RequireIdleMouse();
        IntPtr saved = UsePhysicalCoordinates();
        try {
            IntPtr monitor;
            return QuickViewOwnerFrames(work, dpi).Length == 2 &&
                QuickViewPlacementScene(owner, child, pid, work, dpi, out monitor) &&
                (primary.IsEmpty ? child == IntPtr.Zero : PrimaryFrame(owner, pid).Equals(primary));
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static bool QuickViewOwnerPlacementMatches(IntPtr owner, IntPtr child, int pid,
                                                       Rectangle work, uint dpi, Rectangle primary,
                                                       Rectangle other) {
        RequireIdleMouse();
        IntPtr saved = UsePhysicalCoordinates();
        try {
            Rectangle[] frames = QuickViewOwnerFrames(work, dpi);
            IntPtr monitor;
            return frames.Length == 2 && frames[0].Equals(primary) &&
                (child == IntPtr.Zero ? other.IsEmpty : frames[1].Equals(other)) &&
                QuickViewPlacementScene(owner, child, pid, work, dpi, out monitor) &&
                PrimaryFrame(owner, pid).Equals(primary) &&
                (child == IntPtr.Zero || ProbeChildFrame(child, pid).Equals(other));
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static bool PlaceQuickViewChild(IntPtr owner, IntPtr child, int pid,
                                            Rectangle work, uint dpi, Rectangle primary, Rectangle other) {
        RequireIdleMouse();
        IntPtr saved = UsePhysicalCoordinates();
        try {
            Rectangle[] frames = QuickViewOwnerFrames(work, dpi);
            IntPtr monitor;
            if (child == IntPtr.Zero || frames.Length != 2 || !frames[0].Equals(primary) || !frames[1].Equals(other) ||
                !QuickViewPlacementScene(owner, child, pid, work, dpi, out monitor) ||
                !PrimaryFrame(owner, pid).Equals(primary)) return false;
            if (!SetWindowPos(child, IntPtr.Zero, other.X, other.Y, other.Width, other.Height, 0x14)) return false;
            IntPtr after;
            return QuickViewPlacementScene(owner, child, pid, work, dpi, out after) && after == monitor &&
                PrimaryFrame(owner, pid).Equals(primary) && ProbeChildFrame(child, pid).Equals(other);
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static bool PlaceProbeChild(IntPtr owner, IntPtr child, int pid, Rectangle frame) {
        IntPtr saved = UsePhysicalCoordinates();
        try {
            Rectangle primary = PrimaryFrame(owner, pid);
            return !primary.IsEmpty && IsProbeChild(child, pid) && ProbeInputIdle(child, pid) &&
                WorkArea(owner).Equals(WorkArea(child)) && WorkArea(owner).Contains(frame) &&
                !primary.IntersectsWith(frame) &&
                SetWindowPos(child, IntPtr.Zero, frame.X, frame.Y, frame.Width, frame.Height, 0x14);
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    private static bool StableProbeFrames(IntPtr owner, IntPtr child, int pid, Rectangle primary, Rectangle other) {
        return !primary.IsEmpty && !other.IsEmpty && !primary.IntersectsWith(other) &&
            PrimaryFrame(owner, pid).Equals(primary) && ProbeChildFrame(child, pid).Equals(other);
    }
    public static IntPtr ProbeCaptionHit(IntPtr owner, IntPtr child, int pid, Rectangle primary,
                                         Rectangle other, int x, int y) {
        if (!ProbeInputIdle(child, pid) || !IsWindowEnabled(owner) ||
            !StableProbeFrames(owner, child, pid, primary, other) ||
            !primary.Contains(x, y) || x < short.MinValue || x > short.MaxValue ||
            y < short.MinValue || y > short.MaxValue) return IntPtr.Zero;
        IntPtr raw = PhysicalHitWindow(x, y);
        if (Owner(raw) != pid || (raw != owner &&
            (GetAncestor(raw, 2) != owner ||
             ClassName(DirectChild(owner, raw)) != "Microsoft.UI.Content.DesktopChildSiteBridge"))) return IntPtr.Zero;
        IntPtr point = new IntPtr(unchecked((int)(((uint)y << 16) | ((uint)x & 0xffff))));
        IntPtr hit;
        return SendMessageTimeoutW(owner, 0x0084, IntPtr.Zero, point, 2, 200, out hit) != IntPtr.Zero &&
            hit.ToInt32() == 2 && PhysicalHitWindow(x, y) == raw && ProbeInputIdle(child, pid)
            ? raw : IntPtr.Zero;
    }
    public static void ClickProbeCaption(IntPtr owner, IntPtr child, int pid, Rectangle primary,
                                         Rectangle other, int x, int y, IntPtr raw) {
        ClickExact(raw, x, y, () => ProbeCaptionHit(owner, child, pid, primary, other, x, y),
            "The exact unobstructed primary caption changed before native input.");
    }
    public static void ClickProbeEdit(IntPtr owner, IntPtr child, int pid, Rectangle primary, Rectangle other,
                                      IntPtr viewport, IntPtr raw, int x, int y) {
        if (raw == IntPtr.Zero || !primary.Contains(x, y))
            throw new InvalidOperationException("The edit point has no exact native target.");
        ClickExact(viewport, x, y, () => ProbeInputIdle(owner, pid) &&
            StableProbeFrames(owner, child, pid, primary, other) && PhysicalHitWindow(x, y) == raw
                ? PageHit(owner, pid, x, y) : IntPtr.Zero,
            "The exposed edit lost the owned renderer hit or acquired capture before native input.");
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
    private static bool IsOwnedSettingsBrowser(IntPtr owner, int pid) {
        string name = ClassName(owner);
        return owner != IntPtr.Zero && Owner(owner) == pid && GetAncestor(owner, 2) == owner &&
            (name == "AvenPrimaryIslandWindow" || name == "AvenRegularChildIslandWindow") &&
            IsWindowVisible(owner) && IsWindowEnabled(owner) && !IsIconic(owner) && !IsZoomed(owner);
    }
    public static IntPtr OwnedBrowserCaptionHit(IntPtr target, int pid, IntPtr foreground,
                                                IntPtr foregroundOwner, Rectangle frame,
                                                Rectangle gap, int x, int y, Func<bool> emptyGap) {
        return OwnedBrowserCaptionHit(target, pid, foreground, foregroundOwner,
                                      frame, gap, x, y, emptyGap, null);
    }
    public static IntPtr ObserveOwnedBrowserCaptionHit(IntPtr target, int pid, IntPtr foreground,
                                                       IntPtr foregroundOwner, Rectangle frame,
                                                       Rectangle gap, int x, int y, Func<bool> emptyGap,
                                                       Action<string, object[]> observed) {
        return OwnedBrowserCaptionHit(target, pid, foreground, foregroundOwner,
                                      frame, gap, x, y, emptyGap, observed);
    }
    private static IntPtr OwnedBrowserCaptionHit(IntPtr target, int pid, IntPtr foreground,
                                                 IntPtr foregroundOwner, Rectangle frame,
                                                 Rectangle gap, int x, int y, Func<bool> emptyGap,
                                                 Action<string, object[]> observed) {
        RequireIdleMouse();
        IntPtr saved = UsePhysicalCoordinates();
        try {
            Func<IntPtr> hit = () => {
                RequireIdleMouse();
                NativeRect current = new NativeRect();
                int targetPid, frontPid;
                uint thread = GetWindowThreadProcessId(target, out targetPid);
                uint frontThread = GetWindowThreadProcessId(foreground, out frontPid);
                IntPtr raw = IntPtr.Zero, again = IntPtr.Zero, result = IntPtr.Zero;
                IntPtr currentForeground = IntPtr.Zero, rawRoot = IntPtr.Zero, sent = IntPtr.Zero;
                int rawPid = 0, emptyGapResult = -1;
                bool inputIdle = false;
                string rawSiteClass = null;
                Action<string> record = reason => {
                    if (observed == null) return;
                    try { observed(reason, new object[] {
                        thread, frontThread, targetPid, frontPid,
                        current.Left, current.Top, current.Right, current.Bottom,
                        raw.ToInt64(), rawPid, rawRoot.ToInt64(), rawSiteClass,
                        again.ToInt64(), sent.ToInt64(), result.ToInt64(),
                        currentForeground.ToInt64(), inputIdle, emptyGapResult,
                    }); } catch { }
                };
                Func<bool, string, bool> rejected = (failed, reason) => {
                    if (failed) record(reason);
                    return failed;
                };
                Func<bool, string, bool> accepted = (passed, reason) => {
                    if (!passed) record(reason);
                    return passed;
                };
                Func<bool> observeEmptyGap = () => {
                    bool value = emptyGap();
                    emptyGapResult = value ? 1 : 0;
                    return value;
                };
                if (rejected(!IsDefaultInputDesktop(), "desktop") ||
                    rejected(!IsOwnedSettingsBrowser(target, pid), "target_browser") ||
                    rejected(!IsOwnedSettingsBrowser(foregroundOwner, pid), "foreground_browser") ||
                    rejected(target == foreground, "target_already_foreground") ||
                    rejected(thread == 0, "target_thread_missing") ||
                    rejected(thread != frontThread, "thread_mismatch") ||
                    rejected(targetPid != pid, "target_pid") ||
                    rejected(frontPid != pid, "foreground_pid") ||
                    rejected((currentForeground = GetForegroundWindow()) != foreground, "foreground_changed") ||
                    rejected(!(inputIdle = ProbeInputIdle(foreground, pid)), "foreground_not_idle") ||
                    (foreground != foregroundOwner &&
                     (rejected(ModalOwner(foreground) != foregroundOwner, "settings_owner") ||
                      rejected(WindowTitle(foreground) != "Aven Settings", "settings_title"))) ||
                    rejected(frame.IsEmpty, "frame_empty") ||
                    rejected(gap.Width < 2, "gap_width") ||
                    rejected(gap.Height < 2, "gap_height") ||
                    rejected(!frame.Contains(gap), "gap_outside_frame") ||
                    rejected(!gap.Contains(x, y), "point_outside_gap") ||
                    rejected(!GetWindowRect(target, out current), "frame_read") ||
                    rejected(!Rectangle.FromLTRB(current.Left, current.Top, current.Right, current.Bottom).Equals(frame), "frame_changed") ||
                    rejected(x < short.MinValue, "x_low") ||
                    rejected(x > short.MaxValue, "x_high") ||
                    rejected(y < short.MinValue, "y_low") ||
                    rejected(y > short.MaxValue, "y_high") ||
                    rejected(emptyGap == null, "missing_empty_guard") ||
                    rejected(!observeEmptyGap(), "empty_gap")) return IntPtr.Zero;
                raw = PhysicalHitWindow(x, y);
                if (rejected((rawPid = Owner(raw)) != pid, "raw_pid") ||
                    rejected((rawRoot = GetAncestor(raw, 2)) != target, "raw_root") ||
                    (raw != target && rejected((rawSiteClass = ClassName(DirectChild(target, raw))) != "Microsoft.UI.Content.DesktopChildSiteBridge" &&
                                               rawSiteClass != "InputNonClientPointerSource", "raw_site_class")))
                    return IntPtr.Zero;
                IntPtr point = new IntPtr(unchecked((int)(((uint)y << 16) | ((uint)x & 0xffff))));
                IntPtr matched = accepted((sent = SendMessageTimeoutW(target, 0x0084, IntPtr.Zero, point, 2, 200, out result)) != IntPtr.Zero, "nonclient_reply") &&
                    accepted(result.ToInt32() == 2, "not_caption") &&
                    accepted((again = PhysicalHitWindow(x, y)) == raw, "raw_changed") &&
                    accepted((currentForeground = GetForegroundWindow()) == foreground, "foreground_changed_after_hit") &&
                    accepted((inputIdle = ProbeInputIdle(foreground, pid)), "foreground_not_idle_after_hit") &&
                    accepted(observeEmptyGap(), "empty_gap_after_hit")
                    ? raw : IntPtr.Zero;
                if (matched != IntPtr.Zero) record("admitted");
                return matched;
            };
            return hit();
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    public static void ClickOwnedBrowserCaption(IntPtr target, int pid, IntPtr foreground,
                                                IntPtr foregroundOwner, Rectangle frame,
                                                Rectangle gap, int x, int y, Func<bool> emptyGap) {
        int calls = 0;
        object[] first = null, last = null;
        Func<IntPtr> hit = () => {
            ++calls;
            return OwnedBrowserCaptionHit(target, pid, foreground, foregroundOwner,
                frame, gap, x, y, emptyGap, (reason, values) => {
                    string phase = calls == 1 ? "initial" : calls == 2 ? "before_move" :
                        calls == 3 ? "move_preflight" : "after_move";
                    object[] row = new object[] { calls, phase, reason, values };
                    if (first == null) first = row;
                    last = row;
                });
        };
        try {
            IntPtr surface = hit();
            ClickExact(surface, x, y, hit, "The exact owned empty caption gap changed before activation.");
        } catch (Exception error) {
            try {
                error.Data["aven_caption_columns"] = new string[] {
                    "target_thread", "foreground_thread", "target_pid", "foreground_pid",
                    "frame_left", "frame_top", "frame_right", "frame_bottom",
                    "raw", "raw_pid", "raw_root", "raw_site_class", "raw_again",
                    "nonclient_reply", "nonclient_result", "foreground", "input_idle", "empty_gap",
                };
                error.Data["aven_caption_calls"] = calls;
                error.Data["aven_caption_first"] = first;
                error.Data["aven_caption_last"] = last;
            } catch { }
            throw;
        }
    }
    // Only the first regular Split-drag fixture uses these guards. Existing pointer routes are unchanged.
    public static bool SplitCaptureTransition(IntPtr initial, IntPtr latched, IntPtr current,
        bool initialSite, bool sidebarSite) {
        if (initial == IntPtr.Zero || current == IntPtr.Zero) return false;
        if (latched != IntPtr.Zero) return current == latched && sidebarSite;
        return current == initial ? initialSite : sidebarSite;
    }
    public static bool SplitRendererMember(IntPtr first, IntPtr second, IntPtr candidate) {
        return first != IntPtr.Zero && second != IntPtr.Zero && first != second &&
            (candidate == first || candidate == second);
    }
    private static bool SplitScene(IntPtr owner, int pid, IntPtr island, IntPtr viewport,
        IntPtr first, IntPtr second, Rectangle frame, Rectangle bounds, uint dpi, Func<bool> documents) {
        int process;
        uint thread = GetWindowThreadProcessId(owner, out process);
        return documents != null && documents() && IsDefaultInputDesktop() && IsPrimaryIsland(owner, pid) &&
            thread != 0 && process == pid && GetForegroundWindow() == owner && IsWindowEnabled(owner) &&
            !IsIconic(owner) && PrimaryFrame(owner, pid).Equals(frame) && GetDpiForWindow(owner) == dpi &&
            Owner(island) == pid && DirectChild(owner, island) == island &&
            ClassName(island) == "Microsoft.UI.Content.DesktopChildSiteBridge" &&
            GetParent(viewport) == owner && Owner(viewport) == pid && IsWindowVisible(viewport) &&
            IsWindowEnabled(viewport) && ClassName(viewport) == "Chrome_WidgetWin_1" &&
            GetDpiForWindow(viewport) == dpi && ViewportBounds(owner, pid, viewport).Equals(bounds) &&
            SplitRendererMember(first, second, first) && Owner(first) == pid && Owner(second) == pid &&
            GetWindowThreadProcessId(first, out process) == thread && process == pid &&
            GetWindowThreadProcessId(second, out process) == thread && process == pid &&
            GetParent(first) == viewport && GetParent(second) == viewport &&
            ClassName(first) == "Chrome_RenderWidgetHostHWND" && ClassName(second) == "Chrome_RenderWidgetHostHWND";
    }
    private static bool SplitSourceHit(IntPtr owner, int pid, IntPtr island, IntPtr popup,
        int x, int y, Func<bool> source) {
        if (source == null || !source()) return false;
        if (popup == IntPtr.Zero) return IslandHit(owner, pid, x, y) == island;
        int process;
        uint thread = GetWindowThreadProcessId(owner, out process);
        IntPtr actual = PhysicalHitWindow(x, y);
        return process == pid && thread != 0 && GetWindowThreadProcessId(popup, out process) == thread &&
            process == pid && Owner(actual) == pid && GetAncestor(actual, 2) == popup &&
            ModalOwner(popup) == owner && ClassName(popup) == "Microsoft.UI.Content.PopupWindowSiteBridge" &&
            IsWindowVisible(popup) && IsWindowEnabled(popup);
    }
    public static void BeginSplitSourceDrag(IntPtr owner, int pid, IntPtr island, IntPtr popup,
        int x, int y, Func<bool> source, Func<bool> scene) {
        RequireIdleMouse();
        Func<IntPtr> hit = () => scene != null && scene() && IsDefaultInputDesktop() &&
            IsPrimaryIsland(owner, pid) && GetForegroundWindow() == owner && NormalInputIdle(owner, pid) &&
            SplitSourceHit(owner, pid, island, popup, x, y, source) ? owner : IntPtr.Zero;
        MoveExactPointer(owner, x, y, hit);
        RequireIdleMouse();
        if (dragHeld || hit() != owner) throw new InvalidOperationException("The exact Split source changed before press.");
        HoldOwnedDrag();
    }
    public static void MoveSplitThreshold(IntPtr owner, int pid, IntPtr island, IntPtr popup,
        IntPtr initialCapture, IntPtr initialFocus, int x, int y, Func<bool> source, Func<bool> scene) {
        Func<IntPtr> hit = () => {
            long[] queue = ProbeGuiState(owner);
            IntPtr site = popup == IntPtr.Zero ? island : popup;
            return dragHeld && (GetAsyncKeyState(1) & 0x8000) != 0 && IsDefaultInputDesktop() &&
                GetForegroundWindow() == owner && scene != null && scene() && queue.Length == 7 &&
                queue[2] == owner.ToInt64() && queue[3] == initialFocus.ToInt64() &&
                queue[4] == initialCapture.ToInt64() && initialCapture != IntPtr.Zero &&
                (initialCapture == site || IsChild(site, initialCapture)) && queue[5] == 0 && queue[6] == 0 &&
                (queue[1] & 0x1e) == 0 && SplitSourceHit(owner, pid, island, popup, x, y, source)
                ? owner : IntPtr.Zero;
        };
        // One move starts the handoff; the old popup may retire synchronously afterwards.
        if (hit() != owner) throw new InvalidOperationException("The Split threshold lost its original capture or source.");
        IntPtr saved = UsePhysicalCoordinates();
        try {
            SendSplitMove(x, y);
            if (!dragHeld || scene == null || !scene() || !IsDefaultInputDesktop() || GetForegroundWindow() != owner)
                throw new InvalidOperationException("The Split handoff lost its owned document scene.");
        } finally { SetThreadDpiAwarenessContext(saved); }
    }
    private static void SendSplitMove(int x, int y) {
        int left = GetSystemMetrics(76), top = GetSystemMetrics(77);
        int width = GetSystemMetrics(78), height = GetSystemMetrics(79);
        if (!IsDefaultInputDesktop() || width <= 0 || width > 65536 || height <= 0 || height > 65536 ||
            x < left || x >= left + width || y < top || y >= top + height)
            throw new InvalidOperationException("The Split pointer is outside the physical virtual desktop.");
        var input = new NativeInput { Data = new InputData { Mouse = new MouseInput {
            X = (int)(((x - left) + 0.5) * 65536 / width),
            Y = (int)(((y - top) + 0.5) * 65536 / height), Flags = 0xc001,
        } } };
        if (SendInput(1, new[] { input }, Marshal.SizeOf(typeof(NativeInput))) != 1)
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
    }
    public static long[] SplitHandoffState(IntPtr owner, int pid, IntPtr island, IntPtr popup,
        IntPtr initial, IntPtr latched, Func<bool> scene) {
        if (!dragHeld || (GetAsyncKeyState(1) & 0x8000) == 0 || !IsDefaultInputDesktop() ||
            GetForegroundWindow() != owner || scene == null || !scene())
            throw new InvalidOperationException("The Split handoff lost its original scene.");
        long[] queue = ProbeGuiState(owner);
        if (queue.Length != 7 || queue[2] != owner.ToInt64() || queue[5] != 0 || queue[6] != 0 || (queue[1] & 0x1e) != 0)
            throw new InvalidOperationException("The Split handoff entered another native input operation.");
        IntPtr capture = new IntPtr(queue[4]), focus = new IntPtr(queue[3]);
        if (initial == IntPtr.Zero) {
            int ownerPid, focusPid;
            uint ownerThread = GetWindowThreadProcessId(owner, out ownerPid);
            bool ownerFocus = focus == owner || IsChild(owner, focus);
            bool popupFocus = popup != IntPtr.Zero && Owner(popup) == pid &&
                ModalOwner(popup) == owner && ClassName(popup) == "Microsoft.UI.Content.PopupWindowSiteBridge" &&
                (focus == popup || IsChild(popup, focus));
            if (!IsPrimaryIsland(owner, pid) || ownerThread == 0 || ownerPid != pid || queue[0] != ownerThread ||
                focus == IntPtr.Zero || GetWindowThreadProcessId(focus, out focusPid) != ownerThread ||
                focusPid != pid || (!ownerFocus && !popupFocus))
                throw new InvalidOperationException("The logical Split handoff lost its exact owner or focus.");
            if ((latched != IntPtr.Zero && capture != latched) ||
                (capture != IntPtr.Zero && (Owner(capture) != pid || DirectChild(owner, capture) != island)))
                throw new InvalidOperationException("The logical Split handoff acquired foreign native capture.");
            long[] logicalGhost = SidebarDragGhost(owner, pid);
            if (logicalGhost.Length != 2 ||
                !MatchesSidebarDragGhost(new IntPtr(logicalGhost[0]), owner, pid, logicalGhost[1]))
                return new long[0];
            return new long[] { capture.ToInt64(), focus.ToInt64(), logicalGhost[0], logicalGhost[1] };
        }
        if (capture == IntPtr.Zero) return new long[0];
        IntPtr originalSite = popup == IntPtr.Zero ? island : popup;
        bool original = capture == initial && (capture == originalSite || IsChild(originalSite, capture));
        bool sidebar = Owner(capture) == pid && DirectChild(owner, capture) == island;
        if (!SplitCaptureTransition(initial, latched, capture, original, sidebar))
            throw new InvalidOperationException("The Split capture left its one permitted source-to-Sidebar transition.");
        if (!sidebar || (popup != IntPtr.Zero && capture == initial)) return new long[0];
        if (focus == IntPtr.Zero || Owner(focus) != pid || (focus != owner && !IsChild(owner, focus)))
            throw new InvalidOperationException("The Split handoff acquired foreign native focus.");
        long[] ghost = SidebarDragGhost(owner, pid);
        if (ghost.Length != 2) return new long[0];
        return new long[] { capture.ToInt64(), focus.ToInt64(), ghost[0], ghost[1] };
    }
    private static IntPtr SplitHeldPoint(IntPtr owner, int pid, IntPtr island, IntPtr viewport,
        IntPtr first, IntPtr second, Rectangle bounds, IntPtr ghost, long generation, int x, int y) {
        IntPtr actual = PhysicalHitWindow(x, y), renderer = IntPtr.Zero;
        foreach (IntPtr candidate in new[] { first, second }) {
            if (!SplitRendererMember(first, second, candidate) || !IsWindowVisible(candidate)) continue;
            if (actual == candidate || IsChild(candidate, actual)) { renderer = candidate; break; }
            if (IslandHit(owner, pid, x, y) == island) { renderer = candidate; break; }
        }
        if (renderer == IntPtr.Zero && (actual == ghost || IsChild(ghost, actual))) {
            var seen = new List<IntPtr>();
            for (IntPtr child = GetWindow(viewport, 5); child != IntPtr.Zero; child = GetWindow(child, 2)) {
                if (seen.Count == 32 || seen.Contains(child))
                    throw new InvalidOperationException("The held Split renderer z-order exceeded its bound.");
                seen.Add(child);
                if (!IsWindowVisible(child)) continue;
                NativeRect rect;
                if (!GetWindowRect(child, out rect)) throw new InvalidOperationException("The held Split child lost native geometry.");
                if (!Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom).Contains(x, y)) continue;
                if (!SplitRendererMember(first, second, child) || Owner(child) != pid || GetParent(child) != viewport)
                    throw new InvalidOperationException("An unexpected child covers the held Split ghost point.");
                if (!HeldWindowRegionContains(child, x, y, false)) continue;
                renderer = child;
                break;
            }
        }
        if (renderer == IntPtr.Zero) throw new InvalidOperationException("The Split point is outside its two exact renderers and Sidebar.");
        long[] observed = ObserveHeldSidebarPoint(owner, pid, island, viewport, renderer, bounds, ghost, generation, x, y);
        return observed.Length == 3 ? viewport : IntPtr.Zero;
    }
    public static bool SplitHeldScene(IntPtr owner, int pid, IntPtr island, IntPtr viewport,
        IntPtr first, IntPtr second, Rectangle frame, Rectangle bounds, uint dpi, IntPtr capture, IntPtr focus,
        IntPtr ghost, long generation, Func<bool> documents) {
        if (!dragHeld || (GetAsyncKeyState(1) & 0x8000) == 0 ||
            !SplitScene(owner, pid, island, viewport, first, second, frame, bounds, dpi, documents) ||
            !MatchesSidebarDragGhost(ghost, owner, pid, generation)) return false;
        long[] queue = ProbeGuiState(owner);
        return queue.Length == 7 && queue[2] == owner.ToInt64() && queue[3] == focus.ToInt64() &&
            (capture == IntPtr.Zero ? queue[4] == 0 :
                DirectChild(owner, capture) == island &&
                SplitCaptureTransition(capture, capture, new IntPtr(queue[4]), true,
                    DirectChild(owner, new IntPtr(queue[4])) == island)) &&
            queue[5] == 0 && queue[6] == 0 && (queue[1] & 0x1e) == 0;
    }
    public static void MoveHeldSplitPointer(IntPtr owner, int pid, IntPtr island, IntPtr viewport,
        IntPtr first, IntPtr second, Rectangle bounds, IntPtr ghost, long generation, int x, int y, Func<bool> held) {
        MoveExactPointer(viewport, x, y, () => held != null && held()
            ? SplitHeldPoint(owner, pid, island, viewport, first, second, bounds, ghost, generation, x, y) : IntPtr.Zero);
    }
    public static Rectangle SplitRendererFrame(IntPtr viewport, IntPtr first, IntPtr second, IntPtr renderer,
        Rectangle bounds, Func<bool> held) {
        NativeRect rect;
        if (held == null || !held() || !SplitRendererMember(first, second, renderer) ||
            GetParent(renderer) != viewport || !IsWindowVisible(renderer) || !GetWindowRect(renderer, out rect))
            throw new InvalidOperationException("The held Split renderer has no exact capture bounds.");
        Rectangle area = Rectangle.FromLTRB(rect.Left + 4, rect.Top + 4, rect.Right - 4, rect.Bottom - 4);
        if (area.Width < 8 || area.Height < 8 || !bounds.Contains(area) || !held())
            throw new InvalidOperationException("The held Split capture left its unchanged native viewport.");
        return area;
    }
    public static Bitmap CaptureHeldSplit(IntPtr owner, int pid, IntPtr island, IntPtr viewport,
        IntPtr first, IntPtr second, Rectangle bounds, IntPtr ghost, long generation, Rectangle area, Func<bool> held) {
        return CaptureOwnedArea(owner, pid, viewport, area, false, point => held != null && held()
            ? SplitHeldPoint(owner, pid, island, viewport, first, second, bounds, ghost, generation, point.X, point.Y) : IntPtr.Zero);
    }
}
