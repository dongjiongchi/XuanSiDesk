; Inno Setup Script for XuanSiDesk (悬丝桌面) Windows One-Click Installer
#define MyAppName "悬丝桌面 (XuanSiDesk)"
#define MyAppVersion "0.1.0"
#define MyAppPublisher "XuanSiDesk"
#define MyAppExeName "XuanSiDesk.App.exe"

[Setup]
AppId={{8D6B2A14-3F4E-4C12-9B8A-1234XUANSI01}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\XuanSiDesk
DefaultGroupName=悬丝桌面
AllowNoIcons=yes
OutputDir=..\..\BuildArtifacts
OutputBaseFilename=XuanSiDesk-{#MyAppVersion}-Windows-x64-Setup
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin

[Languages]
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\apps\windows\publish\win-x64\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\悬丝桌面"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\悬丝桌面"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
