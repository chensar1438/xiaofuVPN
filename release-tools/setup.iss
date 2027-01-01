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
DisableDirPage=no
SetupIconFile=..\XiaoFu\cat.ico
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
var
  LocationPage: TInputOptionWizardPage;
  PreviousDir: String;

procedure InitializeWizard;
begin
  PreviousDir := WizardForm.DirEdit.Text;
  LocationPage := CreateInputOptionPage(wpWelcome, '选择安装方式',
    '选择小付 VPN 的安装位置',
    '覆盖会更新原目录；新目录会保留旧目录文件。两种方式共用 Windows 的卸载登记。下一步可修改路径。', True, False);
  LocationPage.Add('使用原安装目录（未安装时使用默认目录）');
  LocationPage.Add('安装到新目录');
  LocationPage.SelectedValueIndex := 0;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if CurPageID = LocationPage.ID then begin
    if LocationPage.SelectedValueIndex = 0 then
      WizardForm.DirEdit.Text := PreviousDir
    else
      WizardForm.DirEdit.Text := ExpandConstant('{localappdata}\Programs\XiaoFuVPN-{#Tag}');
  end;
end;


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
 Result := ExpandConstant('{param:XFUPDATE|0}') = '1';
end;
