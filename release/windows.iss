; Makes the Windows installer, for one person and without administrator rights.
; Compile with: ISCC /DVersion=0.3.0 /DAppFolder=<the built app> release\windows.iss
; A test version, such as 0.3.0-test.57, also needs its plain numbers: /DNumbers=0.3.0.57

#ifndef Numbers
  #define Numbers Version
#endif

[Setup]
; Windows finds the installed copy by this ID. Never change it.
AppId={{E1976696-1A58-47FF-91E9-43CD8B67C18F}
AppName=Null9
AppVersion={#Version}
AppVerName=Null9 {#Version}
AppPublisher=nullHybrid
AppPublisherURL=https://github.com/Sinoffate/null9
VersionInfoVersion={#Numbers}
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
; With /INSTALLEDBY=winget, the app leaves updates to winget. Its page "Updates" says so.
Source: "installed-by\winget"; DestDir: "{app}"; DestName: "installed-by"; Flags: ignoreversion; Check: ByWinget

[InstallDelete]
; Whoever runs the installer by hand gets the app that updates itself again.
Type: files; Name: "{app}\installed-by"

[Icons]
Name: "{autoprograms}\Null9"; Filename: "{app}\null9.exe"; AppUserModelID: "io.github.sinoffate.null9"
Name: "{autodesktop}\Null9"; Filename: "{app}\null9.exe"; AppUserModelID: "io.github.sinoffate.null9"; Tasks: desktop

[Registry]
; The links of invites, which the page of a server opens.
Root: HKA; Subkey: "Software\Classes\null9"; ValueType: string; ValueData: "Null9 invite"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\null9"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\null9\shell\open\command"; ValueType: string; ValueData: """{app}\null9.exe"" ""%1"""

[Tasks]
Name: desktop; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Run]
Filename: "{app}\null9.exe"; Description: "{cm:LaunchProgram,Null9}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\null9.exe"; Flags: nowait; Check: Relaunch

[Code]
var
  Installed: Boolean;

function Relaunch: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:RELAUNCH|0}') = '1');
end;

function ByWinget: Boolean;
begin
  Result := ExpandConstant('{param:INSTALLEDBY|}') = 'winget';
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    Installed := True;
end;

{ Someone who pressed Update should get the app back also when the update fails. }
procedure DeinitializeSetup;
var
  App: String;
  ErrorCode: Integer;
begin
  App := ExpandConstant('{autopf}\Null9\null9.exe');
  if Relaunch and not Installed and FileExists(App) then
    Exec(App, '', '', SW_SHOWNORMAL, ewNoWait, ErrorCode);
end;
