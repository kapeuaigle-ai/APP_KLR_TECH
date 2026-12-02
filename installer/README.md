# Installateur Windows — KLR TECH · Gestion

## Fabriquer l'installateur

```powershell
powershell -ExecutionPolicy Bypass -File installer\build_installer.ps1
```

Le script recompile l'application en release, puis produit
`installer/output/KLR-TECH-Gestion-Setup-<version>.exe` (~13 Mo).

Prérequis, une fois par machine de build :

```powershell
winget install JRSoftware.InnoSetup
```

`-SkipBuild` saute la recompilation Flutter — à réserver au cas où le build
release vient d'être fait à la main dans la même session.

## Installer chez le manager

Double-cliquer sur `KLR-TECH-Gestion-Setup-1.0.0.exe`, puis suivre
l'assistant (en français).

- **Aucun droit administrateur requis** : l'installation se fait dans le
  profil de l'utilisateur (`%LOCALAPPDATA%\Programs\KLR TECH Gestion`), donc
  pas d'invite UAC.
- Raccourci menu Démarrer créé ; raccourci Bureau proposé en option.
- Désinstallation depuis *Paramètres → Applications*, comme n'importe quel
  logiciel.

Windows SmartScreen affichera probablement « Éditeur inconnu » au premier
lancement (l'exécutable n'est pas signé) : *Informations complémentaires →
Exécuter quand même*. Signer l'installateur demanderait un certificat de
signature de code payant.

### Accès par défaut

Identifiant `admin`, mot de passe `admin`. À changer immédiatement depuis
**Paramètres → Sécurité** : l'écran affiche une alerte tant que l'accès
d'usine est en place.

## Où vivent les données

`%APPDATA%\ci.klrtech\KLR TECH - Gestion\klr_data.json`

Ce fichier porte tout : clients, documents, projets, comptabilité, réglages.
**La désinstallation ne le touche pas** — désinstaller l'application ne doit
pas effacer la comptabilité de l'entreprise. Une sauvegarde de l'entreprise
se fait donc en copiant ce seul fichier.

Réinstaller par-dessus une version existante conserve les données : l'`AppId`
du script Inno est fixe, la nouvelle version remplace l'ancienne au lieu de
s'installer à côté.

## Publier une nouvelle version

1. Monter `version:` dans `pubspec.yaml`.
2. Monter `AppVersion` dans `installer/klr_tech_app.iss` (même numéro).
3. Relancer `build_installer.ps1`.

Ne **jamais** changer l'`AppId` (le GUID en tête du `.iss`) : c'est lui qui
identifie l'application d'une version à l'autre.
