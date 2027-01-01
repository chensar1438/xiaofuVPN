using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("小付 VPN")]
[assembly: System.Reflection.AssemblyProduct("小付 VPN")]

static class XiaoFu {
    const string Title = "小付 VPN";
    static readonly string Dir = AppDomain.CurrentDomain.BaseDirectory;
    static readonly Encoding Utf8 = new UTF8Encoding(false);

    static string FindNode() {
        string local = Path.Combine(Dir, "node.exe");
        if (File.Exists(local)) return local;
        string hermes = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                                     @"hermes\node\node.exe");
        return File.Exists(hermes) ? hermes : "node.exe";
    }

    static void Send(Process child, string line) {
        if (child.HasExited) return;
        // Avoid the Windows OEM code page for the initial import and send no BOM.
        byte[] bytes = Utf8.GetBytes(line + "\n");
        try {
            Stream input = child.StandardInput.BaseStream;
            input.Write(bytes, 0, bytes.Length);
            input.Flush();
        } catch (IOException) {
            if (!child.HasExited) MessageBox.Show("无法向小付 VPN 后台发送指令。", Title);
        } finally {
            Array.Clear(bytes, 0, bytes.Length);
        }
    }

    static bool Activate() {
        try { return CloseWindow.Find(false)==0; }
        catch { return false; }
    }

    // During an in-place upgrade the old tray still listens on its directory key.
    static bool WakeLegacy() {
        foreach (var process in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(Application.ExecutablePath))) {
            using (process) {
                if (process.Id == Process.GetCurrentProcess().Id) continue;
                try {
                    var folder = Path.GetDirectoryName(process.MainModule.FileName) + Path.DirectorySeparatorChar;
                    using (var hash = SHA256.Create()) {
                        byte[] location = Utf8.GetBytes(Path.GetFullPath(folder).ToUpperInvariant());
                        string key = @"Local\XiaoFu-" + BitConverter.ToString(hash.ComputeHash(location));
                        using (var existing = EventWaitHandle.OpenExisting(key + "-show")) {
                            existing.Set();
                            return true;
                        }
                    }
                } catch (WaitHandleCannotBeOpenedException) {
                } catch (System.ComponentModel.Win32Exception) {
                } catch (InvalidOperationException) {
                } catch (UnauthorizedAccessException) {}
            }
        }
        return false;
    }

    static void Open(Process child) {
        if (!Activate()) Send(child, "show");
    }

    static void RunTray(Process child, EventWaitHandle show) {
        using (var menu = new ContextMenuStrip())
        using (var icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath))
        using (var tray = new NotifyIcon())
        using (var poll = new System.Windows.Forms.Timer()) {
            menu.Items.Add("打开小付 VPN", null, delegate { Open(child); });
            menu.Items.Add("断开连接", null, delegate { Send(child, "stop"); });
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("退出小付 VPN", null, delegate { Send(child, "quit"); });
            tray.Icon = icon ?? SystemIcons.Application;
            tray.Text = Title;
            tray.ContextMenuStrip = menu;
            tray.MouseClick += delegate(object sender, MouseEventArgs e) {
                if (e.Button == MouseButtons.Left) Open(child);
            };
            tray.Visible = true;
            poll.Interval = 400;
            int iconTick = 0;
            poll.Tick += delegate {
                if (++iconTick % 8 == 0) WindowIcons.Refresh();
                if (child.HasExited) Application.ExitThread();
                else if (show.WaitOne(0)) Open(child);
            };
            poll.Start();
            Application.Run();
            WindowIcons.Dispose();
            tray.Visible = false;
        }
    }

    [STAThread]
    static void Main(string[] args) {
        try {
            Application.EnableVisualStyles();
            using (var running = new Mutex(false, @"Local\XiaoFuVpnRunning")) {
            bool import = Array.IndexOf(args, "--import-stdin") >= 0;
            if (!import && (Activate() || WakeLegacy())) return;
            string key;
            using (var hash = SHA256.Create()) {
                byte[] location = Utf8.GetBytes(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData).ToUpperInvariant());
                key = @"Local\XiaoFu-" + BitConverter.ToString(hash.ComputeHash(location));
            }
            bool first;
            using (var show = new EventWaitHandle(false, EventResetMode.AutoReset, key + "-show"))
            using (var instance = new Mutex(false, key, out first)) {
                if (!first) {
                    if (!Activate()) show.Set();
                    if (import) MessageBox.Show("小付 VPN 已在运行，请在已打开的窗口中导入订阅。", Title);
                    return;
                }
                string line = null;
                if (import) {
                    using (var input = new StreamReader(Console.OpenStandardInput(), Utf8, true)) {
                        Console.SetIn(input);
                        line = Console.ReadLine();
                    }
                    if (String.IsNullOrWhiteSpace(line)) {
                        MessageBox.Show("未收到订阅内容，请检查输入。", Title);
                        return;
                    }
                }
                string command = "app.cjs open --tray" + (import ? " --tray-import" : "");
                var info = new ProcessStartInfo(FindNode(), command) {
                    WorkingDirectory = Dir, UseShellExecute = false,
                    CreateNoWindow = true, RedirectStandardInput = true
                };
                using (var child = Process.Start(info)) {
                    if (import) {
                        Send(child, line);
                        line = null;
                    }
                    RunTray(child, show);
                    if (child.HasExited && child.ExitCode != 0)
                        MessageBox.Show("小付 VPN 后台异常退出，请检查程序文件和 Node.js 22。", Title);
                }
            }
            }
        } catch (Exception) {
            MessageBox.Show("小付 VPN 启动失败，请检查程序目录和 Node.js 22。", Title);
        }
    }
}

static class WindowIcons {
    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
    static extern IntPtr LoadImage(IntPtr instance, string file, uint type, int cx, int cy, uint flags);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool DestroyIcon(IntPtr icon);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern bool IsWindow(IntPtr hwnd);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern IntPtr SendMessageTimeout(IntPtr hwnd, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential, Pack=4)]
    struct Key { public Guid format; public uint id; }
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    struct Value { public ushort vt, r1, r2, r3; public IntPtr data, extra; }
    [System.Runtime.InteropServices.ComImport, System.Runtime.InteropServices.Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), System.Runtime.InteropServices.InterfaceType(System.Runtime.InteropServices.ComInterfaceType.InterfaceIsIUnknown)]
    interface Store {
        void GetCount(out uint count);
        void GetAt(uint index, out Key key);
        void GetValue(ref Key key, out Value value);
        void SetValue(ref Key key, ref Value value);
        void Commit();
    }
    [System.Runtime.InteropServices.DllImport("shell32.dll")]
    static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid iid, out Store store);
    [System.Runtime.InteropServices.DllImport("ole32.dll")]
    static extern int PropVariantClear(ref Value value);
    static IntPtr small, large, window;
    static void Property(Store store, uint id, string text) {
        var key=new Key { format=new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), id=id };
        var value=new Value { vt=31, data=System.Runtime.InteropServices.Marshal.StringToCoTaskMemUni(text) };
        try { store.SetValue(ref key,ref value); } finally { PropVariantClear(ref value); }
    }
    static void Apply(IntPtr hwnd) {
        IntPtr ignored;
        SendMessageTimeout(hwnd,0x80,IntPtr.Zero,small,2,500,out ignored);
        SendMessageTimeout(hwnd,0x80,new IntPtr(1),large,2,500,out ignored);
        if (window==hwnd) return;
        window=hwnd;
        Store store=null;
        try {
            var iid=new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            if (SHGetPropertyStoreForWindow(hwnd,ref iid,out store)!=0) return;
            string exe=Application.ExecutablePath;
            Property(store,2,((char)34).ToString()+exe+(char)34);
            Property(store,3,exe+",0");
            Property(store,4,"小付 VPN");
            Property(store,5,"chensar1438.xiaofuVPN");
            store.Commit();
        } catch { } finally {
            if(store!=null) System.Runtime.InteropServices.Marshal.ReleaseComObject(store);
        }
    }
    public static void Refresh() {
        try {
            if(small==IntPtr.Zero || large==IntPtr.Zero) {
                string file=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"cat.ico");
                if(small==IntPtr.Zero) small=LoadImage(IntPtr.Zero,file,1,16,16,0x10);
                if(large==IntPtr.Zero) large=LoadImage(IntPtr.Zero,file,1,32,32,0x10);
                if(small==IntPtr.Zero || large==IntPtr.Zero) return;
            }
            if(window!=IntPtr.Zero && IsWindow(window)) { Apply(window); return; }
            window=IntPtr.Zero;
            CloseWindow.Find(false,Apply);
        } catch { }
    }
    public static void Dispose() {
        if(small!=IntPtr.Zero) DestroyIcon(small);
        if(large!=IntPtr.Zero) DestroyIcon(large);
    }
}
