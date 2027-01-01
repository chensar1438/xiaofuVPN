param([string]$Compiler='ISCC.exe',[string]$Node=(Get-Command node.exe).Source)
$ErrorActionPreference='Stop'
$tag=(Get-Content -LiteralPath "$PSScriptRoot\..\XiaoFu\VERSION" -Raw).Trim()
if($tag -notmatch '^v\d+\.\d+\.\d+$'){throw 'Invalid VERSION'}
$signature=Get-AuthenticodeSignature $Node
if($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notlike 'CN=OpenJS Foundation,*'){throw 'Use an official signed Node.js build'}
if((& $Node -p 'process.arch') -ne 'x64'){throw 'Expected x64 Node.js'}
$stage=Join-Path $PSScriptRoot 'stage'
if(Test-Path -LiteralPath $stage){throw 'Use a clean release-tools/stage directory'}
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory("$PSScriptRoot\site\XiaoFuVPN-Windows-x64-$tag.zip",$stage)
try {
 $app=Join-Path $stage 'XiaoFu'
 if((Get-Content "$app\VERSION" -Raw).Trim() -ne $tag){throw 'Wrong ZIP version'}
 Copy-Item -LiteralPath $Node -Destination "$app\node.exe"
 Copy-Item -LiteralPath (Join-Path (Split-Path $Node) 'LICENSE') -Destination "$app\Node-LICENSE.txt"
 & $Compiler /Qp "/DTag=$tag" "$PSScriptRoot\setup.iss"
 if($LASTEXITCODE){throw 'Inno Setup failed'}
} finally {
 if((Resolve-Path -LiteralPath $stage).Path -eq "$PSScriptRoot\stage"){Remove-Item -LiteralPath $stage -Recurse -Force}
}
