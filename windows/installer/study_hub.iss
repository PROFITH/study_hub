; Installer of study_hub for Windows (Inno Setup 6).
; Built by .github/workflows/release-windows.yml after `flutter build windows`:
;   iscc /DAppVersion=0.1.0 windows/installer/study_hub.iss
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{A58D8A9F-6624-4C32-871E-035DBD05266D}
AppName=study_hub
AppVersion={#AppVersion}
AppPublisher=PROFITH, Universidad de Granada
DefaultDirName={autopf}\study_hub
DefaultGroupName=study_hub
UninstallDisplayIcon={app}\study_hub.exe
OutputDir=..\..\build\installer
OutputBaseFilename=study_hub_setup_{#AppVersion}
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Excludes: "*.pdb"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\study_hub"; Filename: "{app}\study_hub.exe"
Name: "{autodesktop}\study_hub"; Filename: "{app}\study_hub.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\study_hub.exe"; Description: "{cm:LaunchProgram,study_hub}"; Flags: nowait postinstall skipifsilent
