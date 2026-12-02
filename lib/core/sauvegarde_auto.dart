import 'dart:io';
import 'dossier_donnees.dart';

/// Une sauvegarde disponible à la restauration.
class SauvegardeDispo {
  final String chemin;
  final DateTime date;
  final int taille;
  final bool secondaire;
  const SauvegardeDispo({
    required this.chemin, required this.date,
    required this.taille, required this.secondaire,
  });
}

/// Sauvegardes quotidiennes du fichier de données.
abstract class Sauvegardes {
  /// Appelée après chaque écriture réussie : ne fait quelque chose qu'une
  /// fois par jour (la première modification de la journée).
  void quotidienne(String data, DateTime now);
  /// Écrit (ou réécrit) la sauvegarde du jour tout de suite.
  void maintenant(String data, DateTime now);
  Future<List<SauvegardeDispo>> lister();
  Future<String> lire(SauvegardeDispo s);
  String get dossierPrincipal;
  String get dossierSecondaire;
  set dossierSecondaire(String chemin);
  /// Dernière erreur rencontrée (dossier secondaire débranché…), `null` si
  /// tout s'est bien passé.
  String? get derniereErreur;
}

/// Sauvegardes en double : le dossier de l'application, et en option un
/// second dossier choisi par le manager (clé USB, dossier OneDrive…).
/// 30 jours sont conservés dans chacun, les plus anciens partent.
class DossierSauvegardes implements Sauvegardes {
  DossierSauvegardes(this.dossierPrincipal, {this.garder = 30});

  static Future<DossierSauvegardes> ouvrir() async {
    final dir = await dossierDonnees();
    return DossierSauvegardes('${dir.path}${Platform.pathSeparator}sauvegardes');
  }

  @override
  final String dossierPrincipal;
  final int garder;
  String _secondaire = '';
  String? _dernierJour;
  String? _erreur;

  static final _motif = RegExp(r'^klr_sauvegarde-(\d{4})-(\d{2})-(\d{2})\.json$');

  @override
  String get dossierSecondaire => _secondaire;
  @override
  set dossierSecondaire(String chemin) {
    if (chemin == _secondaire) return;
    _secondaire = chemin;
    _dernierJour = null; // le nouveau dossier doit recevoir la sauvegarde du jour
  }

  @override
  String? get derniereErreur => _erreur;

  List<(String, bool)> get _dossiers => [
        (dossierPrincipal, false),
        if (_secondaire.trim().isNotEmpty) (_secondaire.trim(), true),
      ];

  static String _jour(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void quotidienne(String data, DateTime now) {
    final jour = _jour(now);
    if (_dernierJour == jour) return;
    _ecrire(data, jour, ecraser: false);
    _dernierJour = jour;
  }

  @override
  void maintenant(String data, DateTime now) {
    final jour = _jour(now);
    _ecrire(data, jour, ecraser: true);
    _dernierJour = jour;
  }

  void _ecrire(String data, String jour, {required bool ecraser}) {
    String? erreur;
    for (final (dossier, secondaire) in _dossiers) {
      try {
        final dir = Directory(dossier);
        if (!dir.existsSync()) dir.createSync(recursive: true);
        final f = File('${dir.path}${Platform.pathSeparator}klr_sauvegarde-$jour.json');
        if (ecraser || !f.existsSync()) {
          final tmp = File('${f.path}.tmp');
          tmp.writeAsStringSync(data, flush: true);
          tmp.renameSync(f.path);
        }
        _rotation(dir);
      } catch (e) {
        erreur = secondaire
            ? 'Le dossier de sauvegarde secondaire ($dossier) est inaccessible : '
              'clé USB débranchée ou dossier déplacé ?'
            : "La sauvegarde quotidienne n'a pas pu être écrite ($e).";
      }
    }
    _erreur = erreur;
  }

  void _rotation(Directory dir) {
    final fichiers = dir
        .listSync()
        .whereType<File>()
        .where((f) => _motif.hasMatch(_nom(f.path)))
        .toList()
      ..sort((a, b) => _nom(b.path).compareTo(_nom(a.path)));
    for (final f in fichiers.skip(garder)) {
      try { f.deleteSync(); } catch (_) {}
    }
  }

  static String _nom(String chemin) => chemin.split(RegExp(r'[\\/]')).last;

  @override
  Future<List<SauvegardeDispo>> lister() async {
    final res = <SauvegardeDispo>[];
    for (final (dossier, secondaire) in _dossiers) {
      final dir = Directory(dossier);
      if (!await dir.exists()) continue;
      try {
        await for (final e in dir.list()) {
          if (e is! File) continue;
          final m = _motif.firstMatch(_nom(e.path));
          if (m == null) continue;
          res.add(SauvegardeDispo(
            chemin: e.path,
            date: DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)),
            taille: await e.length(),
            secondaire: secondaire,
          ));
        }
      } catch (_) {}
    }
    res.sort((a, b) => b.date.compareTo(a.date));
    return res;
  }

  @override
  Future<String> lire(SauvegardeDispo s) => File(s.chemin).readAsString();
}
