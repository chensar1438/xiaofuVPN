using System;
using System.IO;
using System.IO.Pipes;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Security.Principal;
using System.Security.Cryptography;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

[assembly:System.Reflection.AssemblyTitle("小付 VPN · TUN")]
class TunBridge {
 static readonly Encoding Utf8=new UTF8Encoding(false);
 static readonly string Dir=AppDomain.CurrentDomain.BaseDirectory;
 [DllImport("kernel32.dll")] static extern bool GetNamedPipeClientProcessId(SafePipeHandle h,out uint id);
 [DllImport("kernel32.dll")] static extern bool GetNamedPipeServerProcessId(SafePipeHandle h,out uint id);
 static int Main(string[] args){
  try{
   if(args.Length==2)return Worker(args[0],uint.Parse(args[1]));
   if(args.Length!=0)return 1;
   string name="XiaoFuVPN-"+Guid.NewGuid().ToString("N");
   using(var pipe=new NamedPipeServerStream(name,PipeDirection.InOut,1,PipeTransmissionMode.Byte,PipeOptions.Asynchronous)){
    var start=new ProcessStartInfo(Process.GetCurrentProcess().MainModule.FileName,name+" "+Process.GetCurrentProcess().Id){
     UseShellExecute=true,Verb="runas",WorkingDirectory=Dir,WindowStyle=ProcessWindowStyle.Hidden};
    using(var worker=Process.Start(start)){
     var wait=pipe.BeginWaitForConnection(null,null);
     if(!wait.AsyncWaitHandle.WaitOne(10000))return 3;
     pipe.EndWaitForConnection(wait);
     uint pid;
     if(!GetNamedPipeClientProcessId(pipe.SafePipeHandle,out pid)||pid!=worker.Id)return 4;
     var output=Console.OpenStandardOutput();
     var read=pipe.CopyToAsync(output);
     var write=Console.OpenStandardInput().CopyToAsync(pipe);
     Task.WaitAny(write,read);
     if(write.IsCompleted&&pipe.IsConnected){pipe.WriteByte(10);pipe.Flush();}
     worker.WaitForExit(4500);
     return worker.HasExited?worker.ExitCode:5;
    }
   }
  }catch(System.ComponentModel.Win32Exception e){return e.NativeErrorCode==1223?1223:6;}catch{return 7;}
 }
 static int Worker(string name,uint pid){
  if(!new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator))return 8;
  if(!System.Text.RegularExpressions.Regex.IsMatch(name,@"^XiaoFuVPN-[a-f0-9]{32}$"))return 9;
  using(var pipe=new NamedPipeClientStream(".",name,PipeDirection.InOut,PipeOptions.Asynchronous,TokenImpersonationLevel.Identification)){
   pipe.Connect(5000);
   uint parent;
   if(!GetNamedPipeServerProcessId(pipe.SafePipeHandle,out parent)||parent!=pid)return 10;
   if(!String.Equals(Process.GetProcessById((int)pid).MainModule.FileName,Process.GetCurrentProcess().MainModule.FileName,StringComparison.OrdinalIgnoreCase))return 11;
   var exe=Path.Combine(Dir,"mihomo.exe");
   using(var binary=File.OpenRead(exe))
   using(var hash=SHA256.Create()){
    if(BitConverter.ToString(hash.ComputeHash(binary)).Replace("-","")!="C9FD94DDD922BBF0151D046F3B3DB4F4BE02DA9F8BFC32CF288ACDE0CD507F27")return 12;
    var input=new StreamReader(pipe,Utf8);
    var status=new StreamWriter(pipe,Utf8){AutoFlush=true};
    status.WriteLine("READY");
    var receive=input.ReadLineAsync();
    if(!receive.Wait(180000)||String.IsNullOrEmpty(receive.Result))return 0;
    var home=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"XiaoFuVPN");
    Directory.CreateDirectory(home);
    var start=new ProcessStartInfo(exe,"-d \""+home+"\" -f -"){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=Dir,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true};
    using(var core=Process.Start(start)){
     try{
      DataReceivedEventHandler forward=(s,e)=>{if(e.Data!=null)try{lock(status){status.WriteLine(e.Data);}}catch{}};
      core.OutputDataReceived+=forward;core.ErrorDataReceived+=forward;
      core.BeginOutputReadLine();core.BeginErrorReadLine();
      byte[] bytes=Utf8.GetBytes(receive.Result);
      core.StandardInput.BaseStream.Write(bytes,0,bytes.Length);
      core.StandardInput.Close();Array.Clear(bytes,0,bytes.Length);
      var stop=input.ReadLineAsync();
      while(!stop.IsCompleted&&!core.WaitForExit(150)){}
     }finally{if(!core.HasExited){core.Kill();core.WaitForExit(3000);}}
    }
   }
  }
  return 0;
 }
}
