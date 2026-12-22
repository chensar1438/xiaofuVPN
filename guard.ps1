param([int]$Client,[int]$Core,[int]$Port,[switch]$System)
$ErrorActionPreference='Stop'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$child=Get-Process -Id $Core
if($child.ProcessName -ne 'mihomo'){exit 2}
function Update-XFSettings {
 foreach($i in 39,37){[void][XFNotify]::InternetSetOption(0,$i,0,0)}
}
$addr="127.0.0.1:$Port"
$active=$false
try{
 if($System){
 Add-Type 'using System;using System.Runtime.InteropServices;public class XFNotify{[DllImport("wininet.dll")]public static extern bool InternetSetOption(IntPtr h,int opt,IntPtr p,int len);}'
 $old=Get-ItemProperty $key
 if($old.AutoConfigURL -or $old.ProxyEnable){throw 'Other proxy active'}
 $active=$true
 Set-ItemProperty $key ProxyServer $addr -Type String
 Set-ItemProperty $key ProxyEnable 1 -Type DWord
 Update-XFSettings
 }
 'READY'
 $stop=[Console]::OpenStandardInput().ReadAsync([byte[]]::new(1),0,1)
 while(!$stop.IsCompleted -and !$child.HasExited -and (Get-Process -Id $Client -ErrorAction SilentlyContinue)){Start-Sleep -Milliseconds 250}
}finally{
 try{
 if($active -and (Get-ItemProperty $key).ProxyServer -eq $addr){
 foreach($n in 'ProxyEnable','ProxyServer'){
 if($null -eq $old.$n){Remove-ItemProperty $key $n -ErrorAction SilentlyContinue}else{Set-ItemProperty $key $n $old.$n}
 }
 Update-XFSettings
 }
 }finally{if(!$child.HasExited){$child.Kill()}}
}
