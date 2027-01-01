param([int]$Client,[int]$Core,[int]$Port,[switch]$System,[switch]$Recover)
$ErrorActionPreference='Stop'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$record=Join-Path $env:LOCALAPPDATA 'XiaoFuVPN\proxy-owner.json'
function Initialize-XFNotify {
 if(!('XFNotify' -as [type])){
  Add-Type 'using System;using System.Runtime.InteropServices;public class XFNotify{[DllImport("wininet.dll")]public static extern bool InternetSetOption(IntPtr h,int opt,IntPtr p,int len);}'
 }
}
function Update-XFSettings {
 foreach($i in 39,37){[void][XFNotify]::InternetSetOption(0,$i,0,0)}
}
function Enter-XFProxyLock {
 $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
 $lock=[Threading.Mutex]::new($false,"Global\XiaoFuVPN.Proxy.$sid")
 try{if($lock.WaitOne(0)){return $lock}}catch [Threading.AbandonedMutexException]{return $lock}
 $lock.Dispose()
}
function Exit-XFProxyLock {
 if($mutex){$mutex.ReleaseMutex();$mutex.Dispose()}
}
function Test-XFProcess($idNumber,$ticks) {
 if($idNumber -isnot [int] -and $idNumber -isnot [long] -or $idNumber -le 0 -or
    $ticks -isnot [string] -or $ticks -notmatch '^[0-9]{15,19}$'){throw 'Invalid process identity'}
 try{$process=[Diagnostics.Process]::GetProcessById($idNumber)}catch [ArgumentException]{return $false}
 try{return $process.StartTime.ToUniversalTime().Ticks.ToString() -ceq $ticks}
 finally{$process.Dispose()}
}
function Test-XFListener($number) {
 # A different local proxy may have taken over the same endpoint.
 foreach($ep in [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()){
  if($ep.Port -eq $number -and $ep.Address.ToString() -in '127.0.0.1','0.0.0.0','::'){return $true}
 }
 return $false
}
function Save-XFOwner($owner) {
 # Publish a complete snapshot before touching either registry value.
 Add-Type -AssemblyName System.Security
 $bytes=[Text.Encoding]::UTF8.GetBytes(($owner | ConvertTo-Json -Compress))
 $sealed=[Security.Cryptography.ProtectedData]::Protect($bytes,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
 [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($record))
 $temp=$record+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
 try{
  [IO.File]::WriteAllText($temp,(@{Data=[Convert]::ToBase64String($sealed)} | ConvertTo-Json -Compress))
  [IO.File]::Move($temp,$record)
 }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}
function Restore-XFProxy($owner) {
 $recovering=$null -eq $owner
 if($recovering){
  if(![IO.File]::Exists($record)){return 'NONE'}
  Add-Type -AssemblyName System.Security
  $envelope=[IO.File]::ReadAllText($record) | ConvertFrom-Json
  $sealed=[Convert]::FromBase64String($envelope.Data)
  $bytes=[Security.Cryptography.ProtectedData]::Unprotect($sealed,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
  $owner=[Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
  foreach($field in 'Version','GuardId','GuardStart','CoreId','CoreStart','Port','ProxyEnable','ProxyServer'){
   if(!$owner.PSObject.Properties[$field]){throw 'Incomplete proxy snapshot'}
  }
  if($owner.Version -ne 1 -or ($owner.Port -isnot [int] -and $owner.Port -isnot [long]) -or
     $owner.Port -lt 1 -or $owner.Port -gt 65535 -or
     ($null -ne $owner.ProxyEnable -and (($owner.ProxyEnable -isnot [int] -and $owner.ProxyEnable -isnot [long]) -or $owner.ProxyEnable -ne 0)) -or
     ($null -ne $owner.ProxyServer -and $owner.ProxyServer -isnot [string])){throw 'Invalid proxy snapshot'}
  if((Test-XFProcess $owner.GuardId $owner.GuardStart) -or (Test-XFProcess $owner.CoreId $owner.CoreStart)){return 'ACTIVE'}
 }
 $address="127.0.0.1:$($owner.Port)"
 $current=Get-ItemProperty -LiteralPath $key
 $status='NONE'
 if(!$current.AutoConfigURL -and $current.ProxyServer -ceq $address -and
    ($current.ProxyEnable -eq 1 -or $current.ProxyEnable -eq $owner.ProxyEnable)){
  if($recovering -and (Test-XFListener $owner.Port)){return 'ACTIVE'}
  Initialize-XFNotify
  foreach($n in 'ProxyEnable','ProxyServer'){
   $current=Get-ItemProperty -LiteralPath $key
   if($current.AutoConfigURL -or $current.ProxyServer -cne $address -or
      ($current.ProxyEnable -ne $owner.ProxyEnable -and ($n -ne 'ProxyEnable' -or $current.ProxyEnable -ne 1))){break}
   if($current.$n -ceq $owner.$n){continue}
   if($null -eq $owner.$n){Remove-ItemProperty -LiteralPath $key -Name $n}
   else{Set-ItemProperty -LiteralPath $key -Name $n -Value $owner.$n -Type (@{ProxyEnable='DWord';ProxyServer='String'}[$n])}
   $status='RESTORED'
  }
  if($status -eq 'RESTORED'){Update-XFSettings}
 }
 [IO.File]::Delete($record)
 return $status
}
$mutex=$null
if($Recover){
 try{
  if(![IO.File]::Exists($record)){'NONE';return}
  $mutex=Enter-XFProxyLock
  if(!$mutex){'ACTIVE';return}
  Restore-XFProxy
 }catch{'FAILED'}finally{Exit-XFProxyLock}
 return
}
$child=Get-Process -Id $Core
if($child.ProcessName -ne 'mihomo' -or $Port -lt 1 -or $Port -gt 65535){exit 2}
$addr="127.0.0.1:$Port"
$active=$false
try{
 if($System){
 $mutex=Enter-XFProxyLock
 if(!$mutex -or (Restore-XFProxy) -eq 'ACTIVE'){throw 'Proxy owner still active'}
 Initialize-XFNotify
 $old=Get-ItemProperty -LiteralPath $key
 if($old.AutoConfigURL -or $old.ProxyEnable -or ($null -ne $old.ProxyServer -and $old.ProxyServer -isnot [string])){throw 'Other proxy active'}
 $owner=[pscustomobject]@{
  Version=1;GuardId=$PID;GuardStart=(Get-Process -Id $PID).StartTime.ToUniversalTime().Ticks.ToString()
  CoreId=$Core;CoreStart=$child.StartTime.ToUniversalTime().Ticks.ToString();Port=$Port
  ProxyEnable=$old.ProxyEnable;ProxyServer=$old.ProxyServer
 }
 Save-XFOwner $owner
 $check=Get-ItemProperty -LiteralPath $key
 if($check.AutoConfigURL -or $check.ProxyEnable -ne $old.ProxyEnable -or $check.ProxyServer -cne $old.ProxyServer){
  [IO.File]::Delete($record)
  throw 'Proxy settings changed'
 }
 $active=$true
 Set-ItemProperty -LiteralPath $key -Name ProxyServer -Value $addr -Type String
 Set-ItemProperty -LiteralPath $key -Name ProxyEnable -Value 1 -Type DWord
 Update-XFSettings
 }
 'READY'
 $stop=[Console]::OpenStandardInput().ReadAsync([byte[]]::new(1),0,1)
 while(!$stop.IsCompleted -and !$child.HasExited -and (Get-Process -Id $Client -ErrorAction SilentlyContinue)){Start-Sleep -Milliseconds 250}
}finally{
 try{
 if($active){[void](Restore-XFProxy $owner)}
 }finally{
  Exit-XFProxyLock
  if(!$child.HasExited){$child.Kill()}
 }
}
