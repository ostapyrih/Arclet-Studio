; Built by tools/make_installer.py, which passes Version, Bundle, Toolchain and Out.
[Setup]
AppId={{B1C5C2F4-6D0B-4E53-9B0E-0C1D5E7A9A31}
AppName=Arclet Studio
AppVersion={#Version}
AppPublisher=Arclet
AppPublisherURL=https://github.com/ostapyrih/Arclet-Studio
VersionInfoVersion={#Version}
; For the current user only: no administrator prompt, and updates need no rights.
PrivilegesRequired=lowest
DefaultDirName={autopf}\Arclet Studio
DisableProgramGroupPage=yes
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
Compression=lzma2/max
SolidCompression=yes
LZMANumBlockThreads=4
WizardStyle=modern
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\ArcletStudio.exe
CloseApplications=yes
OutputDir={#Out}
OutputBaseFilename=ArcletStudio-Setup-{#Version}

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "uk"; MessagesFile: "compiler:Languages\Ukrainian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"

[InstallDelete]
; Installing over an older version must not leave its files behind.
Type: filesandordirs; Name: "{app}\core"; Check: Installed
Type: filesandordirs; Name: "{app}\data"; Check: Installed
Type: filesandordirs; Name: "{app}\toolchain"; Check: Installed
Type: filesandordirs; Name: "{app}\updater"; Check: Installed

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
Source: "{#Toolchain}\*"; DestDir: "{app}\toolchain"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Arclet Studio"; Filename: "{app}\ArcletStudio.exe"
Name: "{autodesktop}\Arclet Studio"; Filename: "{app}\ArcletStudio.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\ArcletStudio.exe"; Description: "{cm:LaunchProgram,Arclet Studio}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
; Downloaded updates live in the profile. Projects, saves and SDKs stay.
Filename: "{app}\updater\python\python.exe"; Parameters: "-IB ""{app}\updater\updater.py"" forget"; Flags: runhidden; RunOnceId: "Updates"

[Code]
function Installed: Boolean;
begin
  Result := FileExists(ExpandConstant('{app}\updater\install.json'));
end;
