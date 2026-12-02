import 'package:intl/intl.dart';
import 'models.dart';

/// Numérotation des documents : `PREFIX-{L}{NN}-JJMMAAAA`.
/// L = lettre de type (P proforma, F facture, B bon de livraison),
/// NN = n° de ce type DU JOUR (repart à 01 chaque jour), date sur 8 chiffres.
/// Ex. `KLR-P01-25072026`.
class DocNumero {
  static const _letters = {'proforma': 'P', 'facture': 'F', 'bl': 'B'};
  static const _labels = {'proforma': 'Proforma', 'facture': 'Facture', 'bl': 'BL'};

  /// Numéro d'un nouveau document. [sameType] = les documents DÉJÀ existants du
  /// MÊME type (l'appelant passe `documents[type]`) : NN = ceux du jour + 1, ce
  /// qui donne le reset quotidien automatique (aucun doc du jour → repart à
  /// `startNum`).
  ///
  /// [startNum] est le numéro du PREMIER document du jour (défaut 1) — c'est
  /// la seule lecture de « numéro de départ » qui tient à côté d'un compteur
  /// remis à zéro chaque jour : un compteur qui ne repart jamais de zéro,
  /// lui, ne se « démarre » qu'une fois dans la vie de l'app, ce qu'aucune
  /// donnée persistée ne distingue d'un jour ordinaire (défaut F5, Lot F).
  /// Une valeur absente ou invalide retombe sur 1, jamais sur 0 : le premier
  /// document ne peut pas porter le numéro « 00 ».
  static String next(String prefix, String type, List<DocumentItem> sameType, DateTime now,
      {String startNum = '1'}) {
    final dd = now.day.toString().padLeft(2, '0');
    final mm = now.month.toString().padLeft(2, '0');
    final today = '$dd/$mm/${now.year}';
    final depart = int.tryParse(startNum.trim());
    final floor = (depart == null || depart < 1) ? 1 : depart;

    // Le compteur part du plus GRAND numéro déjà attribué aujourd'hui, pas du
    // NOMBRE de documents du jour.
    //
    // Compter suffisait tant qu'aucun document ne pouvait disparaître. Depuis
    // que la suppression existe (`AppState.supprimerDocument`), effacer un
    // document du milieu rendait le numéro suivant COLLISIONNANT : avec P01 et
    // P02 émis le même jour, supprimer P01 ramenait le compte à 1, donc le
    // document suivant reprenait « P02 » — déjà porté par un document vivant.
    //
    // Le maximum des deux règles est retenu : un numéro au format inattendu
    // (sauvegarde héritée, corrigée à la main) n'est pas lisible par
    // `compteur`, mais reste compté — on ne redescend jamais en dessous de ce
    // que l'ancienne règle garantissait.
    var maxDuJour = 0;
    var nbDuJour = 0;
    for (final d in sameType) {
      if (d.date != today) continue;
      nbDuJour++;
      final n = compteur(d.numero);
      if (n != null && n > maxDuJour) maxDuJour = n;
    }
    final parMax = maxDuJour + 1;
    final parCompte = nbDuJour + floor;
    var count = parMax > parCompte ? parMax : parCompte;
    if (count < floor) count = floor;

    final letter = _letters[type] ?? '';
    return '$prefix-$letter${count.toString().padLeft(2, '0')}-$dd$mm${now.year}';
  }

  /// Le compteur NN d'un numéro (`KLR-P02-08082026` → 2), ou `null` si le
  /// format ne se laisse pas lire. Même découpage que [retype] : le préfixe
  /// peut lui-même contenir des tirets, seuls les deux derniers segments sont
  /// le compteur et la date.
  static int? compteur(String numero) {
    final parts = numero.split('-');
    if (parts.length < 3) return null;
    final nn = parts[parts.length - 2].replaceAll(RegExp(r'\D'), '');
    return nn.isEmpty ? null : int.tryParse(nn);
  }

  /// Décline un numéro vers un autre type en gardant compteur ET date : seule la
  /// lettre change (`KLR-P02-25072026` → facture `KLR-F02-25072026`). Sert à
  /// générer la facture et le BL appariés à leur proforma. Un ancien numéro
  /// (sans lettre, année sur 2 chiffres) est normalisé au passage.
  static String retype(String numero, String toType) {
    final parts = numero.split('-');
    if (parts.length < 3) return numero; // format inattendu : inchangé
    final prefix = parts.sublist(0, parts.length - 2).join('-');
    final nn = parts[parts.length - 2].replaceAll(RegExp(r'\D'), '');
    var date = parts.last;
    if (date.length == 6) date = '${date.substring(0, 4)}20${date.substring(4)}';
    if (nn.isEmpty || int.tryParse(date) == null) return numero;
    return '$prefix-${_letters[toType] ?? ''}$nn-$date';
  }

  /// Nom du fichier PDF proposé au téléchargement : le numéro exact du document
  /// suivi de `.pdf` (ex. `KLR-F02-25072026.pdf`). La lettre indique déjà le
  /// type, donc pas de libellé ajouté ; deux documents d'une même journée
  /// donnent bien deux fichiers distincts.
  ///
  /// Si le numéro est absent ou inattendu (brouillon), on retombe sur un nom
  /// daté du jour portant le libellé du type.
  static String fileName(String type, String numero, DateTime now, {String prefixe = 'Document'}) {
    final parts = numero.split('-');
    if (parts.length >= 3) {
      final seq = parts[parts.length - 2];
      final date = parts.last;
      final looksLikeNumero = seq.contains(RegExp(r'\d')) &&
          (date.length == 6 || date.length == 8) && int.tryParse(date) != null;
      if (looksLikeNumero) return '$numero.pdf';
    }

    // Numéro absent ou inattendu : nom daté du jour, avec le libellé du type.
    final label = _labels[type] ?? type;
    final d = '${now.day.toString().padLeft(2, '0')}'
              '${now.month.toString().padLeft(2, '0')}'
              '${now.year}';
    return '$prefixe-$label-$d.pdf';
  }
}

class Fmt {
  static final _nf = NumberFormat('#,##0', 'fr_FR');

  static String money(double n) {
    // `round()` lève sur l'infini : on n'affiche rien plutôt que de planter
    // tout l'écran sur une saisie aberrante.
    if (!n.isFinite) return '— FCFA';
    if (n == 0) return '0 FCFA';
    return '${_nf.format(n.round())} FCFA';
  }

  static String number(double n) => n.isFinite ? _nf.format(n.round()) : '—';

  /// 'dd/MM/yyyy' — le format de date utilisé partout dans l'app.
  static String jour(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class NumberToWords {
  static const _units = ['', 'UN', 'DEUX', 'TROIS', 'QUATRE', 'CINQ', 'SIX', 'SEPT', 'HUIT', 'NEUF',
    'DIX', 'ONZE', 'DOUZE', 'TREIZE', 'QUATORZE', 'QUINZE', 'SEIZE', 'DIX-SEPT', 'DIX-HUIT', 'DIX-NEUF'];
  static const _tens = ['', '', 'VINGT', 'TRENTE', 'QUARANTE', 'CINQUANTE', 'SOIXANTE', 'SOIXANTE', 'QUATRE-VINGT', 'QUATRE-VINGT'];

  /// 0..99. [pluriel] : « quatre-vingts » ne prend son s qu'en fin de
  /// nombre ou devant un nom (millions, milliards), jamais devant « mille ».
  static String _h(int n, {bool pluriel = true}) {
    if (n < 20) return _units[n];
    final t = n ~/ 10, r = n % 10;
    if (t == 7) return r == 1 ? 'SOIXANTE-ET-ONZE' : 'SOIXANTE-${_units[10 + r]}';
    // 90-99 se construisent comme 70-79, sur QUATRE-VINGT + 10..19. L'ancien
    // cas `r == 0` rendait 90 par « QUATRE-VINGT » : une facture de 90 000
    // FCFA était arrêtée à « QUATRE-VINGT MILLE ».
    if (t == 9) return 'QUATRE-VINGT-${_units[10 + r]}';
    if (t == 8 && r == 0) return pluriel ? 'QUATRE-VINGTS' : 'QUATRE-VINGT';
    final sep = r == 1 && t != 8 ? ' ET ' : r > 0 ? '-' : '';
    return '${_tens[t]}$sep${_units[r]}';
  }

  /// 0..999. Même règle d'accord pour « cents » que pour « quatre-vingts ».
  static String _hundred(int n, {bool pluriel = true}) {
    if (n < 100) return _h(n, pluriel: pluriel);
    final c = n ~/ 100, r = n % 100;
    final prefix = c > 1 ? '${_units[c]} ' : '';
    if (r > 0) return '${prefix}CENT ${_h(r, pluriel: pluriel)}';
    return c > 1 && pluriel ? '${prefix}CENTS' : '${prefix}CENT';
  }

  static String convert(double amount) {
    if (!amount.isFinite) return '';
    final n = amount.round();
    if (n == 0) return 'ZÉRO';
    if (n < 0) return 'MOINS ${convert(-amount)}';
    // Milliards : sans eux, 2 000 000 000 lisait `_units[20]` et faisait
    // planter l'aperçu et le PDF ; dès 1 000 000 000 le texte était faux.
    final g = n ~/ 1000000000, restG = n % 1000000000;
    final mi = restG ~/ 1000000, rest = restG % 1000000;
    final m = rest ~/ 1000, r = rest % 1000;
    var s = '';
    if (g > 0) s += '${g == 1 ? 'UN MILLIARD' : '${convert(g.toDouble())} MILLIARDS'} ';
    if (mi > 0) s += '${mi == 1 ? 'UN MILLION' : '${_hundred(mi)} MILLIONS'} ';
    if (m > 0) s += '${m == 1 ? 'MILLE' : '${_hundred(m, pluriel: false)} MILLE'} ';
    if (r > 0) s += _hundred(r);
    return s.trim();
  }

  /// La phrase « montant en lettres » telle qu'affichée en bas d'une facture
  /// ou d'une proforma non nulle. Source unique — recopiée verbatim à quatre
  /// endroits entre l'aperçu et le PDF avant cette factorisation (Lot F,
  /// F10) : un changement de formulation ne peut plus désynchroniser l'un
  /// des deux de l'autre.
  static String montantEnLettres(double montant) =>
      'Arrêté la présente facture à la somme de : ${convert(montant)} FRANCS CFA.';
}
