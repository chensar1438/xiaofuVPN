using System;
using System.IO;
using System.Management;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;

static class CloseWindow {
    delegate bool Visitor(IntPtr window, IntPtr unused);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visitor visit, IntPtr unused);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd, int cmd);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder text, int max);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);

    // The app has its own Edge profile. Never match another browser by title alone.
    public static int Find(bool close, Action<IntPtr> decorate = null) {
        var candidates = new List<IntPtr>();
        var windows = new Dictionary<uint,List<IntPtr>>();
        EnumWindows((hwnd,unused) => {
            uint pid;
            GetWindowThreadProcessId(hwnd, out pid);
            if (!IsWindowVisible(hwnd)) return true;
            var name = new StringBuilder(128);
            GetClassName(hwnd,name,name.Capacity);
            if (!name.ToString().StartsWith("Chrome_WidgetWin_")) return true;
            if (!windows.ContainsKey(pid)) windows[pid] = new List<IntPtr>();
            windows[pid].Add(hwnd);
            return true;
        }, IntPtr.Zero);
        if (windows.Count == 0) return 1;
        string profile = "--user-data-dir=" + Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"XiaoFuVPN","window");
        using (var query = new ManagementObjectSearcher("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='msedge.exe'")) {
            foreach (ManagementObject row in query.Get()) {
                List<IntPtr> handles;
                if (!windows.TryGetValue((uint)row["ProcessId"],out handles)) continue;
                string cmd = ((string)row["CommandLine"]??"").Replace("\"","")+" ";
                if (cmd.IndexOf(profile+" ",StringComparison.OrdinalIgnoreCase)<0 || cmd.Contains("--type=")) continue;
                foreach (var hwnd in handles) {
                    var title = new StringBuilder(256);
                    GetWindowText(hwnd,title,title.Capacity);
                    if (title.ToString().Contains("小付 VPN") || (title.Length==0 && cmd.Contains("--app=http://127.0.0.1:"))) candidates.Add(hwnd);
                }
            }
        }
        if (candidates.Count==0) return 1;
        if (decorate != null) { foreach (var h in candidates) decorate(h); return 0; }
        if (close) {
            foreach (var h in candidates) PostMessage(h,0x10,IntPtr.Zero,IntPtr.Zero);
        } else {
            var h=GetForegroundWindow();
            if (!candidates.Contains(h)) h=candidates[0];
            if (IsIconic(h)) ShowWindowAsync(h,9);
            SetForegroundWindow(h);
        }
        return 0;
    }
    static int Main(string[] args) {
        try { return Find(args.Length==0); } catch { return 2; }
    }
}
