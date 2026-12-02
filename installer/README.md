# Installateur Windows — iGesPro

## Fabriquer l'installateur

```powershell
powershell -ExecutionPolicy Bypass -File installer\build_installer.ps1
```

Le script recompile l'application en release, puis produit
`installer/output/iGesPro-Setup-<version>.exe` (~13 Mo).

Prérequis, une fois par machine de build :

```powershell
winget install JRSoftware.InnoSetup
```

`-SkipBuild` saute la recompilation Flutter — à réserver au cas où le build
release vient d'être fait à la main dans la même session.

`build_portable.ps1` produit à la place une archive ZIP à décompresser, sans
installation (`iGesPro-<version>-portable.zip`).

## Installer chez un client

1. Double-cliquer sur `iGesPro-Setup-<version>.exe`, puis suivre l'assistant
   (en français).
2. Au premier lancement, importer le fichier de profil de l'entreprise
   (`.klrprofil`, signé avec `tool/klr_admin.dart`). Sans lui, seul l'écran
   d'activation s'affiche.
3. Se connecter avec `admin` / `admin`, puis changer le mot de passe dans
   **Paramètres → Sécurité** (une alerte reste affichée tant que l'accès
   d'usine est en place).

- **Aucun droit administrateur requis** : l'installation se fait dans le
  profil de l'utilisateur (`%LOCALAPPDATA%\Programs\iGesPro`), donc pas
  d'invite UAC.
- Raccourci menu Démarrer créé ; raccourci Bureau proposé en option.
- Désinstallation depuis *Paramètres → Applications*, comme n'importe quel
  logiciel.

Windows SmartScreen affichera probablement « Éditeur inconnu » au premier
lancement (l'exécutable n'est pas signé) : *Informations complémentaires →
Exécuter quand même*. Signer l'installateur demanderait un certificat de
signature de code payant.

## Où vivent les données

`%APPDATA%\iGesPro\` :

- `klr_data.json` — clients, documents, projets, comptabilité, réglages ;
- `klr_appareil.json` — profil de licence et réglages propres au poste ;
- `sauvegardes\` — une sauvegarde par jour, 30 jours conservés.

**La désinstallation ne touche pas ce dossier** — désinstaller l'application
ne doit pas effacer la comptabilité de l'entreprise.

Ce dossier est fixé dans le code (`lib/core/dossier_donnees.dart`), et non
déduit du nom du produit inscrit dans l'exe comme le fait `path_provider` :
renommer le logiciel ne déplace donc plus les données.

## iGesPro et « KLR TECH - Gestion » : deux logiciels séparés

La version propre à KLR TECH vit à part, dans
`C:\Users\HP\Documents\KLR_TECH\KLR_TECH_Gestion` (branche `klr-tech`). Les
deux ne partagent rien, et peuvent être installés sur le même poste :

|                         | iGesPro (ce dossier)            | KLR TECH - Gestion                           |
|-------------------------|---------------------------------|----------------------------------------------|
| Branche                 | `igespro`                       | `klr-tech`                                   |
| Exe                     | `iGesPro.exe`                   | `klr_tech_app.exe`                           |
| `AppId` de l'installateur | `ED04051C-…`                  | `7B3C1E42-…`                                 |
| Données Windows         | `%APPDATA%\iGesPro`             | `%APPDATA%\ci.klrtech\KLR TECH - Gestion`    |
| Android                 | `com.kapeu.igespro`             | `com.klrtech.klr_tech_app`                   |
| Activation              | profil `.klrprofil` signé       | aucune                                       |

iGesPro ne lit ni ne recopie jamais les données de KLR TECH.

## Publier une nouvelle version

1. Monter `version:` dans `pubspec.yaml` et `kAppVersion` dans
   `lib/core/version.dart` (le script refuse de construire s'ils divergent).
2. Relancer `build_installer.ps1`.

Ne **jamais** changer l'`AppId` (le GUID en tête du `.iss`) : c'est lui qui
identifie l'application d'une version à l'autre. Ne jamais changer non plus
`kDossierDonneesWindows`.
