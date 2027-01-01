[Setup]
AppId=chensar1438.xiaofuVPN
AppName=小付 VPN
AppVersion={#Tag}
AppPublisher=chensar1438
AppPublisherURL=https://github.com/chensar1438/xiaofuVPN
DefaultDirName={localappdata}\Programs\XiaoFuVPN
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
DisableProgramGroupPage=yes
UsePreviousAppDir=yes
SetupIconFile=..\cat.ico
UninstallDisplayIcon={app}\小付VPN.exe
OutputDir=site
OutputBaseFilename=XiaoFuVPN-Windows-x64-{#Tag}-Setup
Compression=lzma2/fast
SolidCompression=yes
CloseApplications=no
RestartApplications=no
#ifdef OfflineTest
Uninstallable=no
UsePreviousTasks=no
#else
AppMutex=Local\XiaoFuVpnRunning
#endif
[Languages]
Name: "zh"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"
[Files]
Source: "stage\XiaoFu\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
#ifndef OfflineTest
[Icons]
Name: "{userprograms}\小付 VPN"; Filename: "{app}\小付VPN.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\小付VPN.exe"; Filename: "{app}\小付VPN.exe"; WorkingDir: "{app}"; Tasks: desktopicon
[Run]
Filename: "{app}\小付VPN.exe"; WorkingDir: "{app}"; Flags: nowait; Check: IsUpdate
Filename: "{app}\小付VPN.exe"; WorkingDir: "{app}"; Description: "启动小付 VPN"; Flags: nowait postinstall skipifsilent
#endif
[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var ResultCode: Integer;
    Stage: String;
begin
 Result := '客户端文件校验失败，已停止安装。';
 try
  ExtractTemporaryFiles('{app}\*');
  Stage := ExpandConstant('{tmp}') + '\{app}';
  if Exec(Stage + '\node.exe', 'check.cjs', Stage, SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0) then
   Result := '';
 except
  Log(GetExceptionMessage);
 end;
end;

function IsUpdate: Boolean;
begin
 Result := WizardSilent and (ExpandConstant('{param:XFUPDATE|0}') = '1');
end;
