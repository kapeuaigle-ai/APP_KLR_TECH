/// Version affichée de l'application.
///
/// Doit rester ALIGNÉE sur `version:` dans `pubspec.yaml` (partie avant le
/// `+`). Dart ne sait pas lire le pubspec à l'exécution sans dépendance
/// supplémentaire (`package_info_plus`), et en ajouter une pour une chaîne de
/// six caractères ne se justifie pas ; `installer/build_installer.ps1`
/// compare les deux et REFUSE de fabriquer un installateur si elles ont
/// divergé — c'est ce contrôle, pas la discipline, qui tient l'alignement.
///
/// L'installateur, lui, ne porte pas de troisième copie : le script lui passe
/// la version lue dans le pubspec.
const kAppVersion = '1.0.0';

/// Nom du logiciel (fenêtre, icône Android, à-propos). La marque de
/// l'entreprise cliente, elle, vient de ses réglages.
const kNomLogiciel = 'KLR TECH - Gestion';

/// Auteur de l'application, affiché en pied des Paramètres.
const kAppAuthor = 'Powered by Kapeu';
