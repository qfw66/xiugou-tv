; Script generated for XiugouTV Windows x64 Installer
#ifndef AppVersion
  #define AppVersion "1.6.0"
#endif
#ifndef SourceDir
  #error SourceDir must be the clean application stage created by scripts/package_tree.ps1
#endif
#ifndef PackageFilesInclude
  #error PackageFilesInclude must be the explicit file list generated from that stage
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

[Setup]
AppId={{E88D6F21-6A2F-4E8C-B8FB-5A86FA8F0C42}}
AppName=XiugouTV
AppVersion={#AppVersion}
; 安装包自身的版本资源（FileVersion / ProductVersion），发布门禁据此核对版本号。
VersionInfoVersion={#AppVersion}
VersionInfoProductVersion={#AppVersion}
AppPublisher=XiugouTV Project
AppPublisherURL=https://github.com/qfw66/xiugou-tv
AppSupportURL=https://github.com/qfw66/xiugou-tv
AppUpdatesURL=https://github.com/qfw66/xiugou-tv
DefaultDirName={autopf}\XiugouTV
DefaultGroupName=XiugouTV
DisableProgramGroupPage=yes
DisableDirPage=no
; 默认仍按管理员装到 Program Files；仅允许命令行 /CURRENTUSER 免提权安装，
; 供发布门禁静默装到临时目录做启动冒烟（向导界面不变）。
PrivilegesRequiredOverridesAllowed=commandline
LicenseFile=
OutputDir={#OutputDir}
OutputBaseFilename=xiugou-tv-windows-x64-v{#AppVersion}-setup
Compression=lzma2/ultra64
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\xiugou_tv.exe

[Languages]
; 默认使用仓内可复现的 Inno Setup 简体中文翻译；目录页保持可选路径安装。
Name: "chinesesimplified"; MessagesFile: "ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
[Dirs]
; 安装版默认落到 Program Files 时，为普通用户授予 user_data 写入权限，
; 使安装版与便携版一致将应用数据与 .xiugou_tv_companion 放入安装目录下的 user_data。
Name: "{app}\user_data"; Permissions: users-modify

[Files]
; Exact staged files only: no recursive wildcard over a developer's Release tree.
#include PackageFilesInclude

[Icons]
Name: "{group}\XiugouTV"; Filename: "{app}\xiugou_tv.exe"
Name: "{group}\{cm:UninstallProgram,XiugouTV}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\XiugouTV"; Filename: "{app}\xiugou_tv.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\xiugou_tv.exe"; Description: "{cm:LaunchProgram,XiugouTV}"; Flags: nowait postinstall skipifsilent
