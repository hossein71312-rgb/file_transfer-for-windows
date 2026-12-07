#define AppExe "file_transfer.exe"

[Setup]
AppId={{B7A1C9D2-4E55-4B7B-9A0E-5F1C2D3E4A61}
AppName=File Transfer
AppVersion=1.0.0
DefaultDirName={autopf}\FileTransfer
DefaultGroupName=FileTransfer
OutputDir=Output
OutputBaseFilename=FileTransfer-Setup
Compression=lzma2
SolidCompression=yes
PrivilegesRequired=admin
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
UninstallDisplayIcon={app}\{#AppExe}

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "{#SourcePath}\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\انتقال فایل"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\انتقال فایل"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""FileTransfer"" dir=in action=allow program=""{app}\{#AppExe}"" enable=yes profile=any"; Flags: runhidden
Filename: "{app}\{#AppExe}"; Description: "Run File Transfer"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""FileTransfer"""; Flags: runhidden
