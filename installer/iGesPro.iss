; Installateur Windows d'iGesPro.
;
; Se compile avec Inno Setup 6 (ISCC.exe). Ne PAS lancer directement : passer
; par `installer/build_installer.ps1`, qui reconstruit d'abord l'application en
; release — sans quoi l'installateur empaquetterait un build périmé, voire
; inexistant.
;
; Installation PAR UTILISATEUR (`PrivilegesRequired=lowest`) : l'application
; est mono-utilisateur et n'écrit que dans le profil du manager, elle n'a donc
; aucune raison de réclamer des droits administrateur ni d'afficher une
; invite UAC. `{autopf}` se résout alors en %LOCALAPPDATA%\Programs.

#define AppName        "iGesPro"
; Reçue de `build_installer.ps1` (/DAppVersion=...), qui la lit dans
; pubspec.yaml : pas de numéro de version à tenir à jour ici. La valeur de
; repli ne sert qu'à une compilation lancée à la main, hors du script.
#ifndef AppVersion
  #define AppVersion   "0.0.0"
#endif
#define AppPublisher   "Kapeu"
#define AppExe         "iGesPro.exe"
#define SourceDir      "..\build\windows\x64\runner\Release"

[Setup]
; GUID FIXE — ne jamais le changer : c'est lui qui permet à une nouvelle
; version de remplacer l'ancienne au lieu de s'installer à côté. Il est
; DISTINCT de celui de « KLR TECH - Gestion » (7B3C1E42-…, branche
; `klr-tech`) : les deux logiciels sont séparés et peuvent cohabiter sur un
; même poste sans que l'un remplace l'autre.
AppId={{ED04051C-EA47-4224-8338-26C06B07CE75}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
VersionInfoVersion={#AppVersion}

DefaultDirName={autopf}\iGesPro
DefaultGroupName=iGesPro
DisableProgramGroupPage=yes
; Aucune licence à faire accepter ici : la licence est le profil signé,
; importé au premier lancement.
DisableWelcomePage=no

PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

OutputDir=output
OutputBaseFilename=iGesPro-Setup-{#AppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}

Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Le runner, ses DLL et tout le dossier `data` (snapshot Dart, polices,
; assets). `recursesubdirs` est indispensable : `data\flutter_assets` a
; plusieurs niveaux.
Source: "{#SourceDir}\{#AppExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\*.dll";     DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\data\*";    DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Ne retire QUE ce que l'installateur a posé. Les données du manager
; (clients, documents, comptabilité, profil de licence) vivent dans
; %APPDATA%\iGesPro — hors de {app}, donc jamais touchées par la
; désinstallation. C'est délibéré : désinstaller l'application ne doit pas
; effacer la comptabilité de l'entreprise.
Type: dirifempty; Name: "{app}"
