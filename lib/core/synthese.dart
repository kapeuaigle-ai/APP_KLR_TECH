import 'models.dart';
import 'avancement.dart';
import 'catalogue.dart';
import 'comptabilite.dart';
import 'utils.dart';

/// Un point à vérifier, repéré par des règles simples et explicables.
class Anomalie {
  final String titre;
  final String detail;
  const Anomalie(this.titre, this.detail);
}

/// La synthèse du lundi, calculée SANS IA : chiffres et anomalies viennent
/// de règles déterministes sur les données. L'IA, si elle est configurée,
/// ne fait que la rédiger en quelques phrases — elle ne calcule rien.
class SyntheseHebdo {
  final DateTime debut, fin; // semaine écoulée (7 jours jusqu'à hier inclus)
  final double encaisseSemaine;
  final double decaisseSemaine;
  final List<EcheanceAttendue> aEncaisser7j;
  final List<EcheanceAttendue> retards;
  final List<Engagement> dettesAPayer7j;
  final List<String> projetsEnRetard;
  final List<Anomalie> anomalies;

  const SyntheseHebdo({
    required this.debut, required this.fin,
    required this.encaisseSemaine, required this.decaisseSemaine,
    required this.aEncaisser7j, required this.retards,
    required this.dettesAPayer7j, required this.projetsEnRetard,
    required this.anomalies,
  });

  double get totalAEncaisser => aEncaisser7j.fold(0.0, (s, e) => s + e.montant);
  double get totalRetards => retards.fold(0.0, (s, e) => s + e.montant);
  double get totalDettes => dettesAPayer7j.fold(0.0, (s, e) => s + e.reste);

  static SyntheseHebdo calculer({
    required List<Engagement> engagements,
    required Map<String, List<DocumentItem>> documents,
    required List<Projet> projets,
    required Avancement Function(Projet) avancement,
    required DateTime now,
  }) {
    final jour = DateTime(now.year, now.month, now.day);
    final debut = jour.subtract(const Duration(days: 7));
    final fin = jour.subtract(const Duration(days: 1));
    final dans7 = jour.add(const Duration(days: 7));

    var enc = 0.0, dec = 0.0;
    for (final e in engagements) {
      for (final r in e.reglements) {
        if (!Comptabilite.dansPeriode(r.date, debut, fin)) continue;
        if (e.estEntrant) { enc += r.montant; } else { dec += r.montant; }
      }
    }

    final previsions = Avancement.tresoreriePrevisionnelle(engagements, now: now);
    final aEncaisser = previsions
        .where((p) => !p.enRetard && !p.echeance.isAfter(dans7))
        .toList();
    final retards = previsions.where((p) => p.enRetard).toList();

    final dettes = engagements
        .where((e) => !e.estEntrant && !e.annule && !e.solde && !e.echeance.isAfter(dans7))
        .toList()
      ..sort((a, b) => a.echeance.compareTo(b.echeance));

    final enRetard = <String>[];
    for (final p in projets.where((p) => !p.annule)) {
      final a = avancement(p);
      if (a.enRetardLivraison) {
        enRetard.add('${p.nom} (fin prévue le ${Fmt.jour(p.finPrevue)}, '
            '${(a.physique * 100).round()} % réalisé)');
      }
    }

    return SyntheseHebdo(
      debut: debut, fin: fin,
      encaisseSemaine: enc, decaisseSemaine: dec,
      aEncaisser7j: aEncaisser, retards: retards,
      dettesAPayer7j: dettes, projetsEnRetard: enRetard,
      anomalies: detecterAnomalies(engagements: engagements, documents: documents, now: now),
    );
  }

  /// Règles d'anomalie. Chacune doit pouvoir s'expliquer en une phrase au
  /// manager : on préfère manquer un cas douteux que d'en signaler de faux.
  static List<Anomalie> detecterAnomalies({
    required List<Engagement> engagements,
    required Map<String, List<DocumentItem>> documents,
    required DateTime now,
  }) {
    final res = <Anomalie>[];

    // 1. Doublon probable : même sens, même tiers, même montant, échéances
    //    à moins de 7 jours d'écart.
    final actifs = engagements.where((e) => !e.annule).toList();
    final vus = <String>{};
    for (var i = 0; i < actifs.length; i++) {
      for (var j = i + 1; j < actifs.length; j++) {
        final a = actifs[i], b = actifs[j];
        if (a.sens != b.sens || a.montant != b.montant) continue;
        if (Catalogue.normaliser(a.tiers) != Catalogue.normaliser(b.tiers)) continue;
        if (a.echeance.difference(b.echeance).inDays.abs() > 7) continue;
        final cle = '${a.sens}|${Catalogue.normaliser(a.tiers)}|${a.montant}';
        if (!vus.add(cle)) continue;
        res.add(Anomalie(
          'Doublon probable — ${a.tiers}',
          'Deux ${a.estEntrant ? 'créances' : 'dettes'} de ${Fmt.money(a.montant)} '
          'aux échéances du ${Fmt.jour(a.echeance)} et du ${Fmt.jour(b.echeance)}.',
        ));
      }
    }

    // 2. Dépense sans justification : ni pièce, ni description.
    for (final e in engagements) {
      if (e.estEntrant || e.annule) continue;
      final sansPiece = (e.documentNumero ?? '').trim().isEmpty;
      if (sansPiece && e.description.trim().isEmpty) {
        res.add(Anomalie(
          'Dépense sans justificatif — ${e.tiers}',
          '${Fmt.money(e.montant)} (${e.categorie}) sans référence ni description.',
        ));
      }
    }

    // 3. Proforma restée en cours plus de 30 jours : devis à relancer ou à
    //    annuler.
    for (final p in documents['proforma'] ?? const <DocumentItem>[]) {
      if (p.statut != 'cours') continue;
      final d = Comptabilite.parseJour(p.date);
      if (d == null) continue;
      final age = DateTime(now.year, now.month, now.day).difference(d).inDays;
      if (age > 30) {
        res.add(Anomalie(
          'Proforma sans suite — ${p.numero}',
          '${p.client}, ${Fmt.money(p.montant)}, en cours depuis $age jours.',
        ));
      }
    }
    return res;
  }

  /// Version texte, lisible telle quelle et servant d'entrée à l'IA.
  String texte(DateTime now) {
    final b = StringBuffer()
      ..writeln('Semaine du ${Fmt.jour(debut)} au ${Fmt.jour(fin)}')
      ..writeln('Encaissé : ${Fmt.money(encaisseSemaine)} · Décaissé : ${Fmt.money(decaisseSemaine)}')
      ..writeln();
    b.writeln('À encaisser dans les 7 prochains jours : ${Fmt.money(totalAEncaisser)}');
    for (final e in aEncaisser7j) {
      b.writeln('  - ${e.tiers} : ${Fmt.money(e.montant)} le ${Fmt.jour(e.echeance)}');
    }
    b.writeln('Retards de paiement : ${Fmt.money(totalRetards)}');
    for (final e in retards) {
      b.writeln('  - ${e.tiers} : ${Fmt.money(e.montant)} (J+${e.joursRetard(now)})');
    }
    b.writeln('Dettes à payer d\'ici 7 jours : ${Fmt.money(totalDettes)}');
    for (final e in dettesAPayer7j) {
      b.writeln('  - ${e.tiers} : ${Fmt.money(e.reste)} le ${Fmt.jour(e.echeance)}');
    }
    if (projetsEnRetard.isNotEmpty) {
      b.writeln('Projets en retard de livraison :');
      for (final p in projetsEnRetard) {
        b.writeln('  - $p');
      }
    }
    if (anomalies.isNotEmpty) {
      b.writeln('Points à vérifier :');
      for (final a in anomalies) {
        b.writeln('  - ${a.titre} : ${a.detail}');
      }
    }
    return b.toString().trim();
  }
}
