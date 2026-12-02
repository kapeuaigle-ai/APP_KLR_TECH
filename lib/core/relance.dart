import 'models.dart';
import 'utils.dart';

/// Relance d'une créance en retard : message prêt à envoyer et liens
/// WhatsApp / e-mail. Rien n'est envoyé automatiquement — le lien ouvre
/// l'application du manager, message prérempli, et c'est lui qui envoie.
class Relance {
  static int joursRetard(Engagement e, DateTime now) {
    final j = DateTime(now.year, now.month, now.day);
    final ech = DateTime(e.echeance.year, e.echeance.month, e.echeance.day);
    return j.difference(ech).inDays;
  }

  /// Message type, sans IA. Le ton monte avec le retard.
  static String messageType(Engagement e,
      {required String entreprise, required DateTime now, String? contact}) {
    final jours = joursRetard(e, now);
    final salutation = (contact != null && contact.trim().isNotEmpty)
        ? 'Bonjour ${contact.trim()},'
        : 'Bonjour,';
    final piece = e.documentNumero != null ? ' (facture ${e.documentNumero})' : '';
    final objet = e.description.isNotEmpty ? ' pour « ${e.description} »' : '';
    final montant = Fmt.money(e.reste);
    final String corps;
    if (jours <= 0) {
      corps = 'Nous vous rappelons que le règlement de $montant$piece$objet '
          'arrive à échéance le ${Fmt.jour(e.echeance)}.';
    } else if (jours < 15) {
      corps = 'Sauf erreur de notre part, le règlement de $montant$piece$objet, '
          'échu le ${Fmt.jour(e.echeance)}, ne nous est pas encore parvenu. '
          'Pourriez-vous nous indiquer la date prévue de paiement ?';
    } else {
      corps = 'Malgré notre précédent rappel, le règlement de $montant$piece$objet '
          'reste en attente depuis le ${Fmt.jour(e.echeance)} ($jours jours). '
          'Nous vous remercions de bien vouloir régulariser cette situation dans '
          'les meilleurs délais, ou de nous contacter pour convenir d\'un échéancier.';
    }
    return '$salutation\n\n$corps\n\nCordialement,\n$entreprise';
  }

  /// Numéro au format international sans « + », ou `null` s'il est
  /// inexploitable. Un numéro ivoirien à 10 chiffres reçoit l'indicatif 225.
  static String? numeroWhatsApp(String tel) {
    var t = tel.trim();
    if (t.isEmpty) return null;
    final international = t.startsWith('+') || t.startsWith('00');
    var chiffres = t.replaceAll(RegExp(r'\D'), '');
    if (t.startsWith('00')) chiffres = chiffres.substring(2);
    if (!international && chiffres.length == 10) chiffres = '225$chiffres';
    if (chiffres.length < 8 || chiffres.length > 15) return null;
    return chiffres;
  }

  static Uri lienWhatsApp(String numero, String message) =>
      Uri.https('wa.me', '/$numero', {'text': message});

  /// `mailto:` encodé à la main : `queryParameters` remplace les espaces
  /// par des « + », que les messageries affichent tels quels.
  static Uri lienEmail(String destinataire, String sujet, String corps) => Uri.parse(
      'mailto:${Uri.encodeComponent(destinataire)}'
      '?subject=${Uri.encodeComponent(sujet)}&body=${Uri.encodeComponent(corps)}');

  static String sujet(Engagement e, String entreprise) =>
      'Relance de paiement${e.documentNumero != null ? ' — ${e.documentNumero}' : ''} — $entreprise';
}
