import 'models.dart';
import 'comptabilite.dart';

/// Un article déjà vendu, avec le dernier prix pratiqué.
class ArticleCatalogue {
  final String designation;
  final double dernierPrix;
  final int occurrences;
  final DateTime? derniereDate;
  const ArticleCatalogue({
    required this.designation, required this.dernierPrix,
    required this.occurrences, required this.derniereDate,
  });
}

/// Catalogue DÉDUIT de l'historique : il n'y a rien à tenir à jour, chaque
/// proforma ou facture enregistrée l'enrichit. Deux désignations qui ne
/// diffèrent que par la casse ou les espaces sont le même article ; le prix
/// retenu est celui du document le plus récent.
class Catalogue {
  static List<ArticleCatalogue> depuis(Map<String, List<DocumentItem>> documents) {
    final parCle = <String, _Accu>{};
    for (final type in const ['proforma', 'facture']) {
      for (final d in documents[type] ?? const <DocumentItem>[]) {
        final date = Comptabilite.parseJour(d.date);
        for (final l in d.lines) {
          final nom = l.designation.trim();
          if (nom.isEmpty || l.pu <= 0) continue;
          final cle = normaliser(nom);
          final a = parCle.putIfAbsent(cle, () => _Accu(nom));
          a.occurrences++;
          final plusRecent = a.date == null || (date != null && !date.isBefore(a.date!));
          if (plusRecent) {
            a.date = date;
            a.prix = l.pu;
            a.nom = nom;
          }
        }
      }
    }
    final res = parCle.values
        .map((a) => ArticleCatalogue(
              designation: a.nom, dernierPrix: a.prix,
              occurrences: a.occurrences, derniereDate: a.date))
        .toList()
      ..sort((a, b) {
        final c = b.occurrences.compareTo(a.occurrences);
        return c != 0 ? c : a.designation.compareTo(b.designation);
      });
    return res;
  }

  /// Articles dont la désignation contient [texte] (sans accents ni casse).
  static List<ArticleCatalogue> rechercher(
      List<ArticleCatalogue> catalogue, String texte, {int limite = 8}) {
    final q = normaliser(texte);
    if (q.length < 2) return const [];
    return catalogue.where((a) => normaliser(a.designation).contains(q)).take(limite).toList();
  }

  /// Minuscules, sans accents, espaces réduits — clé de comparaison.
  static String normaliser(String s) {
    const avec = 'àâäáãéèêëíìîïóòôöõúùûüçñÿ';
    const sans = 'aaaaaeeeeiiiiooooouuuucny';
    final b = StringBuffer();
    for (final ch in s.toLowerCase().split('')) {
      final i = avec.indexOf(ch);
      b.write(i >= 0 ? sans[i] : ch);
    }
    return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

class _Accu {
  _Accu(this.nom);
  String nom;
  double prix = 0;
  int occurrences = 0;
  DateTime? date;
}
