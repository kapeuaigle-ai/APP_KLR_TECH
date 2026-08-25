import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/comptabilite.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/core/utils.dart';
import 'package:klr_tech_app/screens/suivi_screen.dart';
import 'support/test_fonts.dart';

/// Deux défauts trouvés en relisant la base de code après l'ajout de la
/// suppression de documents.
void main() {
  setUpAll(loadTestFonts);

  // ── 1. Numérotation ────────────────────────────────────
  //
  // `DocNumero.next` comptait les documents du jour. Tant que rien ne pouvait
  // disparaître, compte et plus-grand-numéro coïncidaient ; depuis
  // `AppState.supprimerDocument`, effacer un document du MILIEU faisait
  // redescendre le compte et le document suivant reprenait un numéro déjà
  // porté par un document vivant.
  group('DocNumero.next ne réattribue jamais un numéro encore en usage', () {
    final now = DateTime(2026, 8, 8);
    final aujourdhui = Fmt.jour(now);

    DocumentItem doc(int id, String numero, {String? date}) => DocumentItem(
          id: id, numero: numero, date: date ?? aujourdhui, clientId: null,
          client: 'Client', objet: 'Objet', montant: 1000, statut: 'cours',
        );

    test('sans document du jour, le compteur part du numéro de départ', () {
      expect(DocNumero.next('KLR', 'proforma', [], now), 'KLR-P01-08082026');
      expect(DocNumero.next('KLR', 'proforma', [], now, startNum: '5'),
          'KLR-P05-08082026');
    });

    test('le compteur suit le plus grand numéro du jour', () {
      final docs = [doc(1, 'KLR-P01-08082026'), doc(2, 'KLR-P02-08082026')];
      expect(DocNumero.next('KLR', 'proforma', docs, now), 'KLR-P03-08082026');
    });

    test('supprimer un document du milieu ne fait pas collisionner le suivant', () {
      // P01 supprimée, P02 toujours là : l'ancienne règle (compte + 1)
      // redonnait « P02 ».
      final docs = [doc(2, 'KLR-P02-08082026')];
      expect(DocNumero.next('KLR', 'proforma', docs, now), 'KLR-P03-08082026');
    });

    test('les documents des autres jours ne comptent pas', () {
      final docs = [
        doc(1, 'KLR-P07-07082026', date: '07/08/2026'),
        doc(2, 'KLR-P01-08082026'),
      ];
      expect(DocNumero.next('KLR', 'proforma', docs, now), 'KLR-P02-08082026');
    });

    test('un numéro illisible reste compté, jamais ignoré', () {
      // Sauvegarde héritée ou corrigée à la main : `compteur` ne sait pas le
      // lire, mais il occupe quand même une place dans la journée.
      final docs = [doc(1, 'brouillon'), doc(2, 'KLR-P01-08082026')];
      expect(DocNumero.next('KLR', 'proforma', docs, now), 'KLR-P03-08082026');
    });

    test('un préfixe contenant un tiret reste lisible', () {
      final docs = [doc(1, 'KLR-TECH-P04-08082026')];
      expect(DocNumero.next('KLR-TECH', 'proforma', docs, now),
          'KLR-TECH-P05-08082026');
    });

    test('bout en bout : créer, supprimer, recréer sans doublon', () {
      final s = AppState()..viderDonnees();
      String suivant() => DocNumero.next(
          s.settings.prefix, 'proforma', s.documents['proforma']!, now);

      final n1 = suivant();
      s.saveOrUpdateProforma(doc(1, n1));
      final n2 = suivant();
      s.saveOrUpdateProforma(doc(2, n2));

      expect(s.supprimerDocument('proforma', 1), SuppressionDocument.ok);

      final n3 = suivant();
      final numeros = s.documents['proforma']!.map((d) => d.numero).toSet();
      expect(numeros.contains(n3), isFalse,
          reason: '$n3 est déjà porté par un document vivant');
    });
  });

  // ── 2. Comptabilité : le mois doit se justifier ────────
  //
  // La section listait les ENGAGEMENTS soldés dont le dernier règlement
  // tombait dans le mois, en affichant leur montant TOTAL. Le bandeau du
  // dessus, lui, somme les RÈGLEMENTS du mois (`Comptabilite.bilanMensuel`) :
  // un acompte n'apparaissait donc nulle part, et le mois du solde annonçait
  // le montant entier.
  group('Comptabilité — les lignes du mois expliquent le total du mois', () {
    Future<void> pump(WidgetTester tester, AppState state) async {
      tester.view.physicalSize = const Size(1400, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state,
        child: const MaterialApp(home: Scaffold(body: SuiviScreen())),
      ));
      await tester.tap(find.text('Comptabilité'));
      await tester.pumpAndSettle();
    }

    /// Une créance de 1 000 000 réglée en deux fois, dont un acompte le mois
    /// en cours. Le solde reste dû : l'engagement n'est PAS soldé.
    AppState avecAcompteCeMois() {
      final now = DateTime.now();
      final s = AppState()..viderDonnees();
      s.addEngagement(Engagement(
        id: 1, sens: 'entrant', tiers: 'Advans', description: 'Tranche 1',
        montant: 1000000, echeance: DateTime(now.year, now.month, 28),
      ));
      s.ajouterReglement(1, 400000, DateTime(now.year, now.month, 5));
      return s;
    }

    testWidgets('un acompte apparaît, alors qu\'il ne soldait rien', (tester) async {
      final s = avecAcompteCeMois();
      await pump(tester, s);

      expect(find.text('Advans'), findsOneWidget,
          reason: 'l\'acompte compte dans le revenu du mois, il doit se voir');
      expect(find.text('+ ${Fmt.money(400000)}'), findsOneWidget,
          reason: 'le montant du RÈGLEMENT, pas celui de l\'engagement');
      expect(find.text('+ ${Fmt.money(1000000)}'), findsNothing);
    });

    testWidgets('la somme des lignes vaut exactement le revenu affiché',
        (tester) async {
      final now = DateTime.now();
      final s = avecAcompteCeMois();
      // Une dépense du même mois, et un règlement d'un AUTRE mois qui ne doit
      // pas venir polluer celui-ci.
      s.addEngagement(Engagement(
        id: 2, sens: 'sortant', tiers: 'Fournisseur', montant: 150000,
        echeance: DateTime(now.year, now.month, 3),
      ));
      s.ajouterReglement(2, 150000, DateTime(now.year, now.month, 3));
      s.ajouterReglement(1, 600000, DateTime(now.year - 1, 1, 15));

      await pump(tester, s);

      final bilan = Comptabilite.ligneMois(
        Comptabilite.monthKeyFromDate(now),
        Comptabilite.bilanMensuel(s.engagements, const {}, const {}),
      );
      expect(bilan!.revenu, 400000);
      expect(bilan.depenses, 150000);

      // Les deux mouvements du mois, et eux seuls.
      expect(find.text('+ ${Fmt.money(400000)}'), findsOneWidget);
      expect(find.text('− ${Fmt.money(150000)}'), findsOneWidget);
      expect(find.text('+ ${Fmt.money(600000)}'), findsNothing,
          reason: 'ce règlement appartient à un autre mois');
    });

    testWidgets('supprimer une ligne retire le règlement, pas l\'engagement',
        (tester) async {
      final s = avecAcompteCeMois();
      await pump(tester, s);

      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      expect(find.text('Supprimer ce règlement ?'), findsOneWidget);
      await tester.tap(find.text('Supprimer'));
      await tester.pumpAndSettle();

      expect(s.engagements, hasLength(1),
          reason: 'la créance de 1 000 000 reste due');
      expect(s.engagements.first.reglements, isEmpty);
      expect(s.engagements.first.reste, 1000000);
    });
  });
}
