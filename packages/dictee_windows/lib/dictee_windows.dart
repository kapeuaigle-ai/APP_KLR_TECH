import 'package:flutter/services.dart';

/// Dictée vocale continue de Windows (voir `windows/dictee_windows_plugin.cpp`).
///
/// Le paquet `speech_to_text` ne garde qu'UN résultat définitif par écoute,
/// alors qu'une dictée Windows en produit un par phrase. Sous Windows, il
/// perdait donc tout ce qui suivait la première phrase. Ce plugin transmet
/// chaque phrase.
///
/// Il utilise le moteur moderne de Windows (WinRT, celui de la
/// « Reconnaissance vocale en ligne »). Si ce moteur est refusé, il se
/// rabat sur l'ancien moteur SAPI, moins précis.
class DicteeWindows {
  static const MethodChannel _canal = MethodChannel('klr_tech/dictee_windows');

  /// Reçoit les évènements de l'écoute :
  /// - `partiel` (texte provisoire de la phrase en cours) ;
  /// - `phrase` (texte définitif d'une phrase) ;
  /// - `niveau` (0 à 10 : parole détectée ou non) ;
  /// - `fin` (l'écoute s'est arrêtée), avec la raison : `ok`, `silence`,
  ///   `annule`, `reseau`, `micro` ou `autre`.
  static set ecouteur(void Function(String evenement, Object? valeur)? f) {
    _canal.setMethodCallHandler(
        f == null ? null : (appel) async => f(appel.method, appel.arguments));
  }

  /// Démarre l'écoute dans [langue] (par exemple `fr-FR`).
  ///
  /// Renvoie `moteur` (`winrt` ou `sapi`) et `confidentialite` (vrai si le
  /// moteur moderne est refusé par les réglages de Windows). Lève une
  /// [PlatformException] de code `confidentialite` ou `indisponible` si
  /// aucun moteur ne démarre.
  static Future<Map<String, Object?>> demarrer(String langue) async {
    final r = await _canal.invokeMapMethod<String, Object?>('demarrer', {'langue': langue});
    return r ?? const {};
  }

  /// Arrête l'écoute. La phrase en cours est encore rendue (`phrase`).
  static Future<void> arreter() => _canal.invokeMethod<void>('arreter');

  /// Abandonne l'écoute sans rien rendre.
  static Future<void> annuler() => _canal.invokeMethod<void>('annuler');
}
