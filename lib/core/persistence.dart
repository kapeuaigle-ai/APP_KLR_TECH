import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dossier_donnees.dart';

/// Abstraction du stockage : une seule chaîne JSON lue et écrite. Le
/// découpage en interface permet d'injecter un store mémoire dans les tests.
/// (Pas de méthode « effacer » : `AppState.resetData()` réinitialise en
/// mémoire puis écrit l'état vide — voir son commentaire — plutôt que de
/// supprimer le fichier ; un `Store.clear()` avait existé pour ça mais
/// n'était jamais appelé, lot G défaut 4.)
///
/// `write` est SYNCHRONE (`void`, pas `Future<void>`) — décision du lot G
/// (défaut 1, revue hygiène) : `AppState._persist()` écrivait auparavant en
/// fire-and-forget via une file d'attente (`_writeChain`), et rien sur
/// Windows ne pouvait la drainer avant la fermeture de la fenêtre (voir
/// l'ancien `AppExitFlusher`, supprimé — `didRequestAppExit` n'est jamais
/// appelé par `windows/runner/win32_window.cpp`). Plutôt que d'essayer de
/// vidanger la file à la fermeture, on l'a supprimée : une écriture
/// synchrone d'environ 74 Ko (la taille réelle de la sauvegarde utilisateur)
/// prend quelques millisecondes, mesuré sur cette machine — voir le rapport
/// du lot G — imperceptible pour une mutation déclenchée par un geste
/// discret (ajouter un client, enregistrer un règlement). Le seul appelant
/// où c'était sensible (le curseur d'avancement manuel, `Slider.onChanged`,
/// qui pouvait tirer des dizaines de fois par seconde pendant un
/// glissement) a été corrigé pour ne persister qu'au relâchement — voir
/// `_SectionManuel` dans `screens/projets_screen.dart`.
abstract class Store {
  Future<String?> read();
  void write(String data);
  /// Conserve une copie de sauvegarde distincte du fichier principal — voir
  /// [FileStore.writeBackup]. Ne fait rien tant qu'aucun appelant n'en a
  /// besoin (`NoopStore`, ou avant qu'une migration ne l'appelle).
  Future<void> writeBackup(String data);

  /// Met de côté, intact, un contenu que l'application n'a PAS su charger
  /// (fichier illisible, ou écrit par une version plus récente), AVANT que
  /// la première écriture ne le remplace. Rend le chemin de la copie, ou
  /// `null` si rien n'a pu être conservé.
  ///
  /// Sans elle, la première modification du manager — ou la clôture
  /// mensuelle lancée au démarrage — écrasait le vrai fichier avec les
  /// données d'exemple : la perte était totale et silencieuse.
  Future<String?> mettreDeCote(String data, String motif);
}

/// Store neutre : ne persiste rien. Utilisé tant que l'app n'est pas
/// initialisée, et sur le web où l'écriture fichier n'est pas disponible.
class NoopStore implements Store {
  const NoopStore();
  @override
  Future<String?> read() async => null;
  @override
  void write(String data) {}
  @override
  Future<void> writeBackup(String data) async {}
  @override
  Future<String?> mettreDeCote(String data, String motif) async => null;
}

/// Persistance disque : un fichier JSON dans le dossier applicatif de l'OS
/// (hors du répertoire du projet, propre à l'utilisateur Windows).
class FileStore implements Store {
  static const _fileName = 'klr_data.json';
  // Sauvegarde de la dernière donnée v1, avant sa conversion en v2 — voir
  // spec § 8 : « pour que la conversion reste réversible en cas d'anomalie
  // découverte tardivement ».
  static const _backupFileName = 'klr_data.v1.json';
  File? _cached;

  Future<File> _file() async {
    if (_cached != null) return _cached!;
    final dir = await dossierDonnees();
    return _cached = File('${dir.path}${Platform.pathSeparator}$_fileName');
  }

  @override
  Future<String?> read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      final s = await f.readAsString();
      return s.isEmpty ? null : s;
    } catch (_) {
      return null; // sauvegarde illisible : on repart du premier lancement.
    }
  }

  @override
  void write(String data) {
    // Synchrone à dessein — voir le commentaire de `Store`. `_cached` est
    // déjà résolu ici : `AppState.init()` attend `read()` avant que la
    // moindre mutation ne soit possible (voir `main.dart`), et `read()`
    // passe systématiquement par `_file()`, qui le renseigne. S'il ne
    // l'était pas (mauvais usage du store hors de ce chemin normal), on
    // échoue franchement — `AppState._persist` transforme ça en bannière,
    // jamais en écriture silencieusement perdue ou en chemin deviné.
    final f = _cached;
    if (f == null) {
      throw StateError(
          'FileStore.write appelé avant que read() ait résolu le chemin du fichier.');
    }
    // Écriture ATOMIQUE : le contenu complet part dans un fichier temporaire,
    // qui remplace ensuite l'original d'un seul renommage. Écrire en place
    // laissait, sur une coupure de courant ou un plantage en cours
    // d'écriture, un JSON tronqué — illisible au démarrage suivant.
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(data, flush: true);
    tmp.renameSync(f.path);
  }

  @override
  Future<String?> mettreDeCote(String data, String motif) async {
    try {
      final f = await _file();
      final n = DateTime.now();
      String p2(int v) => v.toString().padLeft(2, '0');
      final horodatage = '${n.year}${p2(n.month)}${p2(n.day)}-'
          '${p2(n.hour)}${p2(n.minute)}${p2(n.second)}';
      final base = f.path.substring(0, f.path.length - '.json'.length);
      final copie = File('$base.$motif-$horodatage.json');
      await copie.writeAsString(data, flush: true);
      return copie.path;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeBackup(String data) async {
    try {
      final dir = await dossierDonnees();
      final f = File('${dir.path}${Platform.pathSeparator}$_backupFileName');
      // Un second lancement ne doit jamais écraser la première v1 : c'est
      // elle, et elle seule, qui garantit la réversibilité.
      if (await f.exists()) return;
      await f.writeAsString(data, flush: true);
    } catch (_) {
      // Le filet de sécurité ne doit jamais empêcher l'application de
      // démarrer — même règle que `read()` ci-dessus.
    }
  }
}

/// Store adapté à la plateforme : fichier sur desktop, neutre sur le web.
Store defaultStore() => kIsWeb ? const NoopStore() : FileStore();
