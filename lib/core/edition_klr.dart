import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'app_state.dart';

// ÉDITION KLR TECH (branche `klr-tech`).
//
// Cette branche reprend le code d'iGesPro (branche `igespro`) pour en garder
// l'assistant IA et les outils, mais reste le logiciel propre à KLR TECH :
//  · pas d'activation ni de profil signé (`activationRequise: false` dans
//    `main.dart`) — sans profil, tous les modules sont actifs et l'IA se
//    règle sur le poste, par le manager (Paramètres → IA), comme avant le
//    passage au multi-entreprises ;
//  · identité KLR : nom, exe, dossier de données, AppId, applicationId
//    d'origine (voir `version.dart`, `dossier_donnees.dart`, `windows/`,
//    `installer/`, `android/`) ;
//  · logo et marque KLR par défaut, ci-dessous.

/// Logo officiel (losange seul), tel que l'affichait la version 1.0.0.
const kLogoKlr = 'assets/logo/klr_mark.png';

/// Les données de la version 1.0.0 ne portent ni marque ni logo : iGesPro
/// afficherait alors la raison sociale et des initiales. Complète ce qui
/// manque, sans toucher à ce que le manager aurait lui-même réglé. Pas
/// d'écriture ici : la valeur partira avec la prochaine sauvegarde, et
/// d'ici là elle est réappliquée à chaque démarrage.
Future<void> appliquerIdentiteKlr(AppState state) async {
  // L'onglet IA de cette édition n'a plus de case « J'autorise l'envoi… » :
  // l'autorisation est implicite. Appliquée en mémoire à chaque démarrage,
  // pour qu'une clé enregistrée sans la case cochée serve quand même.
  state.appareil.iaConsentement = true;
  final s = state.settings;
  if (s.marque.trim().isEmpty) s.marque = 'KLR TECH';
  if (s.logo.isEmpty) {
    try {
      final octets = await rootBundle.load(kLogoKlr);
      s.logo = base64Encode(octets.buffer.asUint8List());
    } catch (_) {
      // Sans le fichier, les initiales s'affichent : rien de bloquant.
    }
  }
}
