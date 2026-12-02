import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Dossier de données sous Windows, relatif à `%APPDATA%`.
///
/// ÉDITION KLR TECH : c'est le dossier où la version 1.0.0 installée chez
/// KLR TECH range déjà ses données (`path_provider` le déduisait alors de
/// `CompanyName\ProductName` de l'exe : « ci.klrtech », « KLR TECH -
/// Gestion »). NE JAMAIS LE CHANGER, sous peine de faire repartir le manager
/// d'une base vide.
///
/// Il est fixé ici plutôt que laissé à `path_provider` : renommer le
/// produit dans l'exe ne déplace donc plus les données. iGesPro (branche
/// `igespro`) a son propre dossier, `%APPDATA%\iGesPro`.
const kDossierDonneesWindows = r'ci.klrtech\KLR TECH - Gestion';

Future<Directory>? _dossier;

/// Dossier où vivent les données, les réglages de l'appareil et les
/// sauvegardes. Résolu une fois par lancement.
///
/// Sous Windows : `%APPDATA%\ci.klrtech\KLR TECH - Gestion`. Ailleurs
/// (Android) : le dossier privé de l'application, propre à son
/// `applicationId`.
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
