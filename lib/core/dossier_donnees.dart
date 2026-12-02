import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Nom du dossier de données sous Windows (`%APPDATA%\iGesPro`).
///
/// NE JAMAIS LE CHANGER, même si le logiciel est renommé : c'est lui, et lui
/// seul, qui fait retrouver ses données à une nouvelle version.
///
/// Il est fixé ici plutôt que laissé à `path_provider`, qui le déduit de
/// `CompanyName\ProductName` lus dans les ressources de l'exe : avec lui,
/// chaque renommage du produit déplaçait les données et faisait repartir le
/// manager d'une base vide.
///
/// Aucune reprise d'un autre dossier : celui de « KLR TECH - Gestion »
/// (`%APPDATA%\ci.klrtech\KLR TECH - Gestion`, branche `klr-tech`) appartient
/// à un AUTRE logiciel, qui peut être installé sur le même poste. iGesPro ne
/// doit ni le lire ni le recopier.
const kDossierDonneesWindows = 'iGesPro';

Future<Directory>? _dossier;

/// Dossier où vivent les données, les réglages de l'appareil et les
/// sauvegardes. Résolu une fois par lancement.
///
/// Sous Windows : `%APPDATA%\iGesPro`. Ailleurs (Android) : le dossier
/// privé de l'application, propre à son `applicationId`.
Future<Directory> dossierDonnees() => _dossier ??= _resoudre();

Future<Directory> _resoudre() async {
  final appData = Platform.isWindows ? Platform.environment['APPDATA'] : null;
  if (appData == null || appData.isEmpty) {
    return getApplicationSupportDirectory();
  }
  // Créé ici, comme le fait `getApplicationSupportDirectory` : les écritures
  // (synchrones, voir `FileStore.write`) supposent le dossier présent, et
  // échoueraient sur un poste neuf.
  return Directory('$appData\\$kDossierDonneesWindows').create(recursive: true);
}
