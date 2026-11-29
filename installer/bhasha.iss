; Builds BhashaSetup.exe with Inno Setup.
; First build the app: flutter build windows --release

#define AppName "Bhasha Code Editor"
#define AppExe "Bhasha Code Editor.exe"
#define AppVersion "1.2.0"
#define Built "..\build\windows\x64\runner\Release"
; Microsoft's C++ files the app needs, taken from this computer.
#define Runtime GetEnv("SystemRoot") + "\System32"

[Setup]
AppId={{7C3B1F52-9A4E-4D8B-B6A1-2E5F0C9D7A34}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Vivek M
AppPublisherURL=https://github.com/Vivek76760/bhasha-code-editor
; For one person only, so no admin password is needed and the app can
; write its add-ons beside itself.
PrivilegesRequired=lowest
; Without this, an app started from the last page of Setup cannot follow
; links in the person's own folders, and builds such as Flutter fail.
; Setup has no admin rights, so the guard protects little here.
RedirectionGuard=no
DefaultDirName={localappdata}\Programs\{#AppName}
DisableProgramGroupPage=yes
; 64-bit Windows 10 (1809) or newer: the terminal needs it.
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
LicenseFile=LICENSE.txt
OutputDir=..\build\installer
OutputBaseFilename=BhashaSetup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#Built}\lite_editor.exe"; DestDir: "{app}"; DestName: "{#AppExe}"; Flags: ignoreversion
Source: "{#Built}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Built}\native_assets.json"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist
Source: "{#Built}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#Runtime}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Runtime}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Runtime}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion
; Indian words for all the computer languages, ready to use.
Source: "..\addons\indian_all.json"; DestDir: "{app}\extensions"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: files; Name: "{app}\trusted_folders.json"
Type: dirifempty; Name: "{app}\extensions"
Type: dirifempty; Name: "{app}"
