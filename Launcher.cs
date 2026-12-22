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

    static void RunTray(Process child, EventWaitHandle show) {
        using (var menu = new ContextMenuStrip())
        using (var icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath))
        using (var tray = new NotifyIcon())
        using (var poll = new System.Windows.Forms.Timer()) {
            menu.Items.Add("打开小付 VPN", null, delegate { Send(child, "show"); });
            menu.Items.Add("断开连接", null, delegate { Send(child, "stop"); });
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("退出小付 VPN", null, delegate { Send(child, "quit"); });
            tray.Icon = icon ?? SystemIcons.Application;
            tray.Text = Title;
            tray.ContextMenuStrip = menu;
            tray.MouseDoubleClick += delegate(object sender, MouseEventArgs e) {
                if (e.Button == MouseButtons.Left) Send(child, "show");
            };
            tray.Visible = true;
            poll.Interval = 400;
            poll.Tick += delegate {
                if (child.HasExited) Application.ExitThread();
                else if (show.WaitOne(0)) Send(child, "show");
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
            bool import = Array.IndexOf(args, "--import-stdin") >= 0;
            string key;
            using (var hash = SHA256.Create()) {
                byte[] location = Utf8.GetBytes(Path.GetFullPath(Dir).ToUpperInvariant());
                key = @"Local\XiaoFu-" + BitConverter.ToString(hash.ComputeHash(location));
            }
            bool first;
            using (var show = new EventWaitHandle(false, EventResetMode.AutoReset, key + "-show"))
            using (var instance = new Mutex(false, key, out first)) {
                if (!first) {
                    show.Set();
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
        } catch (Exception) {
            MessageBox.Show("小付 VPN 启动失败，请检查程序目录和 Node.js 22。", Title);
        }
    }
}
