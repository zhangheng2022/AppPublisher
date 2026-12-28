[Setup]
#ifdef Smoke
AppId=AppPublisher-Test
Uninstallable=no
CreateUninstallRegKey=no
#else
AppId=AppPublisher
#endif
AppName=AppPublisher
AppPublisher=AppPublisher
AppVersion={#Version}
DefaultDirName={localappdata}\Programs\AppPublisher
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableWelcomePage=no
WizardStyle=modern
UninstallDisplayIcon={app}\current\app_publisher.exe
SetupIconFile={#SourcePath}\..\..\windows\runner\resources\app_icon.ico
OutputBaseFilename=AppPublisher-{#Version}-Windows-x64-Setup
Compression=lzma2/fast
SolidCompression=yes
CloseApplications=no
RestartApplications=no
AppMutex=Local\AppPublisher.Installed
SetupMutex=Local\AppPublisher.Setup
UsePreviousTasks=yes

[Files]
Source: "{#Payload}\current\*"; DestDir: "{app}\current"; Flags: ignoreversion recursesubdirs

#ifndef Smoke
[UninstallDelete]
Type: files; Name: "{app}\updates\AppPublisher-Setup.exe"
Type: files; Name: "{app}\updates\AppPublisher-Setup.exe.part"
Type: files; Name: "{app}\updates\windows-x64.p7m"
Type: files; Name: "{app}\updates\failed"
Type: files; Name: "{app}\updates\preferences.json"
Type: dirifempty; Name: "{app}\updates"

[Tasks]
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"

[Icons]
Name: "{userprograms}\AppPublisher"; Filename: "{app}\current\app_publisher.exe"
Name: "{userdesktop}\AppPublisher"; Filename: "{app}\current\app_publisher.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\current\app_publisher.exe"; Description: "AppPublisher"; Flags: postinstall nowait skipifsilent
#endif
