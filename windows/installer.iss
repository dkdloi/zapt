; Instalador do Zapt para Windows (Inno Setup 6).
; A versão {{VERSION}} é trocada pelo workflow .github/workflows/windows.yml.

#define MyAppName "Zapt"
#define MyAppVersion "{{VERSION}}"
#define MyAppPublisher "dkdloi"
#define MyAppURL "https://github.com/dkdloi/zapt"

[Setup]
AppId={{9C0F4D2A-6B7E-4A1B-9F3C-2D8E5A7B1C40}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={localappdata}\Programs\Zapt
DefaultGroupName=Zapt
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=dist
OutputBaseFilename=Zapt-{#MyAppVersion}-setup
SetupIconFile=zapt.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\Zapt.exe
UninstallDisplayName=Zapt

[Languages]
Name: "brazilianportuguese"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"

[Tasks]
Name: "desktopicon"; Description: "Criar atalho na área de trabalho"; GroupDescription: "Atalhos:"; Flags: unchecked

[Files]
Source: "dist\Zapt.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "dist\zapt-cli.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\THIRD_PARTY_NOTICES.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\packaging\licenses\GPL-3.0.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\Zapt"; Filename: "{app}\Zapt.exe"
Name: "{group}\Zapt (linha de comando)"; Filename: "{app}\zapt-cli.exe"
Name: "{autodesktop}\Zapt"; Filename: "{app}\Zapt.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Zapt.exe"; Description: "Abrir o Zapt"; Flags: nowait postinstall skipifsilent
