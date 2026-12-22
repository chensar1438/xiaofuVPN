using System;
using System.Management;
using System.Runtime.InteropServices;
using System.IO;
using System.Collections.Generic;
class CloseWindow {
 delegate bool Visitor(IntPtr window,IntPtr unused);
 [DllImport("user32.dll")]static extern bool EnumWindows(Visitor visit,IntPtr unused);
 [DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
 [DllImport("user32.dll")]static extern bool PostMessage(IntPtr hwnd,uint msg,IntPtr w,IntPtr l);
 [DllImport("user32.dll")]static extern bool IsWindowVisible(IntPtr hwnd);
 static void Main(){
  try{
   var ids=new HashSet<uint>();
   var profile="--user-data-dir="+Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"XiaoFuVPN","window");
   using(var query=new ManagementObjectSearcher("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='msedge.exe'")){
    foreach(ManagementObject row in query.Get()){
     string cmd=((string)row["CommandLine"]??"").Replace("\"","")+" ";
     if(cmd.IndexOf(profile+" ",StringComparison.OrdinalIgnoreCase)>=0&&cmd.Contains("--app=http://127.0.0.1:")&&!cmd.Contains("--type="))ids.Add((uint)row["ProcessId"]);
    }
   }
   EnumWindows((hwnd,unused)=>{uint pid;GetWindowThreadProcessId(hwnd,out pid);
    if(ids.Contains(pid)&&IsWindowVisible(hwnd))PostMessage(hwnd,0x10,IntPtr.Zero,IntPtr.Zero);
    return true;},IntPtr.Zero);
  }catch{}
 }
}
