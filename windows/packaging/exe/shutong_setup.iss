; 书童 AI 写作 Windows 安装包模板。
; 由 tools/pack.ps1 复制到 release\windows\<版本>\ 并替换占位符。
; 注意：AppId、安装目录、内部 EXE 名和更新通道保持兼容，不能在普通版本中直接改。

[Setup]
AppId=ai.reveric
AppVersion={{APP_VERSION}}
AppName=书童AI写作
AppPublisher=Reveric
DefaultDirName={autopf}\Reveric
DisableProgramGroupPage=yes
OutputDir={{OUTPUT_DIR}}
OutputBaseFilename={{OUTPUT_BASE_FILENAME}}
Compression=lzma
SolidCompression=yes
SetupLogging=yes
SetupIconFile={{SETUP_ICON_FILE}}
WizardStyle=modern
PrivilegesRequired=admin
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
UninstallDisplayIcon={app}\reveric.exe

; 安装时展示许可与来源声明（AGPL + 第三方 Apache-2.0 归属），必须接受才能继续
LicenseFile=D:\shutong studio\reveric\licenses\INSTALL-LICENSE.txt

; 覆盖安装时先关闭正在运行的本程序，装完不自动重启，避免打断用户正在写的稿子
CloseApplications=yes
CloseApplicationsFilter=reveric.exe
RestartApplications=no

[Languages]
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
AppDisplayName=书童AI写作
english.AppDisplayName=Shutong AI Writer
LaunchApp=启动 书童AI写作
english.LaunchApp=Launch Shutong AI Writer
DesktopIcon=创建桌面快捷方式
english.DesktopIcon=Create a desktop shortcut

[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{{SOURCE_DIR}}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

; 许可与第三方声明随包分发：AGPL 全文、shuohao-skills 的 Apache-2.0 与 NOTICE
Source: "D:\shutong studio\reveric\LICENSE"; DestDir: "{app}\licenses"; DestName: "LICENSE-AGPL-3.0.txt"; Flags: ignoreversion
Source: "D:\shutong studio\reveric\licenses\*"; DestDir: "{app}\licenses"; Flags: ignoreversion
Source: "D:\shutong studio\reveric\THIRD_PARTY_NOTICES.md"; DestDir: "{app}\licenses"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\书童AI写作"; Filename: "{app}\reveric.exe"
Name: "{autodesktop}\书童AI写作"; Filename: "{app}\reveric.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\reveric.exe"; Description: "{cm:LaunchApp}"; Flags: nowait postinstall skipifsilent

[Code]
procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpSelectTasks then
    WizardSelectTasks('desktopicon');
end;
