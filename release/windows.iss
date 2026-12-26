; Makes the Windows installer, for one person and without administrator rights.
; Compile with: ISCC /DVersion=0.3.0 /DAppFolder=<the built app> release\windows.iss

[Setup]
; Windows finds the installed copy by this ID. Never change it.
AppId={{E1976696-1A58-47FF-91E9-43CD8B67C18F}
AppName=Null9
AppVersion={#Version}
AppVerName=Null9 {#Version}
AppPublisher=nullHybrid
AppPublisherURL=https://github.com/Sinoffate/null9
VersionInfoVersion={#Version}
PrivilegesRequired=lowest
DefaultDirName={autopf}\Null9
DisableDirPage=yes
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Flutter needs Windows 10 or newer.
MinVersion=10.0
WizardStyle=modern
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\null9.exe
Compression=lzma2
SolidCompression=yes
; The app updates itself by starting this installer and closing:
; null9-windows-x64.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1
CloseApplications=yes
RestartApplications=no
OutputDir=..\out
OutputBaseFilename=null9-windows-x64

[Files]
Source: "{#AppFolder}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Null9"; Filename: "{app}\null9.exe"; AppUserModelID: "io.github.sinoffate.null9"
Name: "{autodesktop}\Null9"; Filename: "{app}\null9.exe"; AppUserModelID: "io.github.sinoffate.null9"; Tasks: desktop

[Tasks]
Name: desktop; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Run]
Filename: "{app}\null9.exe"; Description: "{cm:LaunchProgram,Null9}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\null9.exe"; Flags: nowait; Check: Relaunch

[Code]
function Relaunch: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:RELAUNCH|0}') = '1');
end;
