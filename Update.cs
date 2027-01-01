using System;
using System.IO;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Threading;

[assembly:System.Reflection.AssemblyTitle("小付 VPN 更新")]
class Update {
 static int Main(string[] args){
  if(args.Length!=4 || !Regex.IsMatch(args[1],@"^setup-[0-9a-f-]{36}\.exe$"))return 2;
  var home=AppDomain.CurrentDomain.BaseDirectory;
  var file=Path.Combine(home,args[1]);
  bool closed=false;
  try{
   using(var parent=Process.GetProcessById(int.Parse(args[0])))
   using(var stream=File.OpenRead(file))
   using(var sha=SHA256.Create()){
    if(BitConverter.ToString(sha.ComputeHash(stream)).Replace("-","")!=args[2])return 3;
    Console.WriteLine("READY");
    Console.Out.Flush();
    if(!parent.WaitForExit(45000))return 4;
    closed=true;
    Thread.Sleep(1000);
    var start=new ProcessStartInfo(file,"/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /XFUPDATE=1 /DIR=\""+args[3]+"\""){
     WorkingDirectory=home,UseShellExecute=false,CreateNoWindow=true
    };
    using(var setup=Process.Start(start)){
     setup.WaitForExit();
     if(setup.ExitCode==2){
      Process.Start(new ProcessStartInfo(Path.Combine(args[3],"小付VPN.exe")){WorkingDirectory=args[3],UseShellExecute=false});
      return 0;
     }
     if(setup.ExitCode!=0)throw new IOException();
    }
   }
   return 0;
  }catch{
   if(closed)try{
    File.WriteAllText(Path.Combine(home,"update-failed"),"failed");
    Process.Start(new ProcessStartInfo(Path.Combine(args[3],"小付VPN.exe")){WorkingDirectory=args[3],UseShellExecute=false});
   }catch{}
   return 1;
  }finally{
   try{File.Delete(file);}catch{}
  }
 }
}
