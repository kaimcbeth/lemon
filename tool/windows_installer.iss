; Lemon's Windows installer (Inno Setup 6).
; Built on GitHub by .github/workflows/build.yml:
;   iscc /DAppVersion=0.17 /DBuildNumber=123 /DSourceDir=build\windows\x64\runner\Release tool\windows_installer.iss
;
; Installs for the current user only, so it never asks for an administrator
; password, and in-app updates can run it quietly (/SILENT) to replace Lemon.

#ifndef AppVersion
  #define AppVersion "0.0"
#endif
#ifndef BuildNumber
  #define BuildNumber "0"
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif

[Setup]
; Never change AppId: Windows uses it to know a new Lemon replaces the old one.
AppId={{6E3B2F4A-9C1D-4E5B-8A7F-1C2D3E4F5A6B}
AppName=Lemon
AppVersion={#AppVersion}
AppVerName=Lemon {#AppVersion}
VersionInfoVersion={#AppVersion}.0.{#BuildNumber}
AppPublisher=Lemon
AppPublisherURL=https://lemonmusic.app
AppSupportURL=https://lemonmusic.app
AppUpdatesURL=https://lemonmusic.app
DefaultDirName={localappdata}\Programs\Lemon
DefaultGroupName=Lemon
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=.
OutputBaseFilename=Lemon-windows-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Lemon.exe
UninstallDisplayName=Lemon
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Close a running Lemon before replacing it (in-app updates rely on this).
CloseApplications=force
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "Put Lemon on the desktop"; GroupDescription: "Shortcuts:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Lemon"; Filename: "{app}\Lemon.exe"
Name: "{autodesktop}\Lemon"; Filename: "{app}\Lemon.exe"; Tasks: desktopicon

[Run]
; Opens Lemon when setup finishes, including after a quiet in-app update.
Filename: "{app}\Lemon.exe"; Description: "Open Lemon"; Flags: nowait postinstall
