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
            poll.Tick += delegate {
                if (child.HasExited) Application.ExitThread();
                else if (show.WaitOne(0)) Open(child);
            };
            poll.Start();
            Application.Run();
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
