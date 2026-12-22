; Built by CI: iscc /DAppVersion=1.0.0 installer\landrop.iss
#ifndef AppVersion
  #error Define AppVersion on the command line
#endif

[Setup]
AppId={{6E0D5F0B-6B0B-4B0C-9E57-7B6A6C1D9C41}
AppName=LanDrop
AppVersion={#AppVersion}
AppPublisher=LanDrop
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\LanDrop
DisableProgramGroupPage=yes
; The firewall rule needs administrator rights.
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir=..\dist
OutputBaseFilename=LanDrop-{#AppVersion}-windows-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\landrop.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
; The tray keeps LanDrop running, so updates have to close it.
CloseApplications=force
RestartApplications=no
; Per-user entries are created by the app itself; only clean-up is done here.
UsedUserAreasWarning=no

[Languages]
Name: "sk"; MessagesFile: "compiler:Languages\Slovak.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
sk.Firewall=Nastavuje sa brána firewall pre súkromné siete...
en.Firewall=Configuring the firewall for private networks...

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{autoprograms}\LanDrop"; Filename: "{app}\landrop.exe"
Name: "{autodesktop}\LanDrop"; Filename: "{app}\landrop.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "LanDrop"; Flags: uninsdeletevalue dontcreatekey

[Run]
; A dismissed Windows prompt leaves a blocking rule, which would win over ours.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=all program=""{app}\landrop.exe"""; Flags: runhidden; StatusMsg: "{cm:Firewall}"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""LanDrop"" dir=in action=allow program=""{app}\landrop.exe"" profile=private enable=yes"; Flags: runhidden; StatusMsg: "{cm:Firewall}"
Filename: "{app}\landrop.exe"; Description: "{cm:LaunchProgram,LanDrop}"; Flags: nowait postinstall skipifsilent runasoriginaluser

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/im landrop.exe /f"; Flags: runhidden; RunOnceId: "StopApp"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=all program=""{app}\landrop.exe"""; Flags: runhidden; RunOnceId: "FirewallRule"

[UninstallDelete]
Type: files; Name: "{usersendto}\LanDrop.lnk"
