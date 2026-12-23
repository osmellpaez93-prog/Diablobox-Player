; DiabloBox Player installer — genera build\windows\DiabloBox-Setup.exe
#define MyAppName "DiabloBox Player"
#define MyAppExeName "diablobox_player.exe"
#define MyAppPublisher "Mell'O / D-Mell'o Studios"
#define MyAppURL "https://github.com/osmellpaez93-prog/Diablobox-Player"

[Setup]
AppId={{E7B3A1F9-4D2C-4A8E-9C11-D3F5A7B9E0C4}
AppName={#MyAppName}
AppVersion=1.1.37
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
OutputDir=..\..\windows_installer_output
OutputBaseFilename=DiabloBox-Setup
SetupIconFile=assets\icon\diablobox_icon.ico
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english";  MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Crear acceso directo en el escritorio"; GroupDescription: "Accesos directos:"
Name: "startmenu";   Description: "Crear entrada en el menú Inicio";        GroupDescription: "Accesos directos:"

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\Uninstall {#MyAppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Iniciar {#MyAppName}"; Flags: nowait postinstall skipifsilent
