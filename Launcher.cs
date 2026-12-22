using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
class XiaoFu {
 [STAThread] static void Main(){
  string dir=AppDomain.CurrentDomain.BaseDirectory;
  string node=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),@"hermes\node\node.exe");
  if(!File.Exists(node)) node="node.exe";
  try{
   var info=new ProcessStartInfo(node,"app.cjs open"){WorkingDirectory=dir,UseShellExecute=false,CreateNoWindow=true};
   using(var p=Process.Start(info)){
    if(p.WaitForExit(1700)&&p.ExitCode!=0)MessageBox.Show("请检查小付 VPN 是否已打开。也可以用同目录的 CMD 启动查看错误。","小付 VPN");
   }
  }catch(Exception){MessageBox.Show("请安装 Node.js 22 并检查程序目录。","小付 VPN");}
 }
}
