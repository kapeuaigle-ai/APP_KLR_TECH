import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/document_pagination.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/core/utils.dart';
import 'package:klr_tech_app/screens/clients_screen.dart';
import 'package:klr_tech_app/screens/document_create_screen.dart';
import 'package:klr_tech_app/screens/projets_screen.dart';
import 'support/test_fonts.dart';

/// Retours de relecture du manager sur l'application installée.
void main() {
  setUpAll(loadTestFonts);

  Future<void> pump(WidgetTester tester, AppState state, Widget ecran,
      {Size taille = const Size(1400, 2600)}) async {
    tester.view.physicalSize = taille;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(home: Scaffold(body: ecran)),
    ));
    await tester.pumpAndSettle();
  }

  Client unClient(int id, String nom) => Client(
        id: id, initials: nom.substring(0, 2).toUpperCase(), color: Colors.blue,
        name: nom, contact: 'M. Contact', email: 'contact@exemple.ci',
        phone: '0700000000', address: 'Abidjan',
      );

  Projet unProjet(int id, String nom, {int? clientId, bool annule = false}) => Projet(
        id: id, nom: nom, type: 'Fourniture', mode: ModeAvancement.quantites,
        clientId: clientId, client: clientId == null ? '' : 'Client $clientId',
        debut: DateTime(2026, 3, 1), finPrevue: DateTime(2026, 9, 30),
        annule: annule,
      );

  // ── 1. Zébrures du tableau de lignes ───────────────────
  group('Lisibilité du tableau de lignes', () {
    test('la teinte des rangées paires se distingue nettement du blanc', () {
      const alt = DocumentPagination.rowAltValue;
      final r = (alt >> 16) & 0xFF, g = (alt >> 8) & 0xFF, b = alt & 0xFF;
      final ecart = 255 - ((r + g + b) / 3);

      expect(ecart, greaterThan(6),
          reason: '0xFFFAFAFA ne creusait que 5/255 — invisible à l\'œil');
      expect(ecart, lessThan(30),
          reason: 'au-delà, la bande concurrence le texte et noircit '
              'l\'impression');
    });
  });

  // ── 2. Sélecteur de projet ─────────────────────────────
  //
  // L'écran de création filtrait sur `p.clientId == clientId` : dès qu'un
  // client était choisi, les projets internes et ceux des autres clients
  // disparaissaient — le manager n'avait plus que « Aucun projet ».
  group('Projet.pourSelecteur', () {
    test('sans client connu, tous les projets actifs sont proposés', () {
      final projets = [unProjet(1, 'Interne'), unProjet(2, 'ACME', clientId: 7)];
      expect(Projet.pourSelecteur(projets).map((p) => p.nom),
          ['Interne', 'ACME']);
    });

    test('avec un client, les siens passent devant — sans exclure les autres', () {
      final projets = [
        unProjet(1, 'Interne'),
        unProjet(2, 'Autre client', clientId: 9),
        unProjet(3, 'Du client', clientId: 7),
      ];
      final res = Projet.pourSelecteur(projets, clientId: 7);
      expect(res.first.nom, 'Du client');
      expect(res.map((p) => p.nom), containsAll(['Interne', 'Autre client']),
          reason: 'aucun projet ne doit disparaître du menu');
      expect(res, hasLength(3));
    });

    test('un projet annulé sort, sauf s\'il est celui déjà rattaché', () {
      final projets = [unProjet(1, 'Vivant'), unProjet(2, 'Annulé', annule: true)];
      expect(Projet.pourSelecteur(projets).map((p) => p.nom), ['Vivant']);
      expect(Projet.pourSelecteur(projets, selectionne: 2).map((p) => p.nom),
          ['Vivant', 'Annulé']);
    });

    testWidgets('le menu de création liste les projets même après un choix de client',
        (tester) async {
      final state = AppState()..viderDonnees();
      state.addClient(unClient(7, 'ACME'));
      state.addProjet(unProjet(1, 'Chantier interne'));
      state.addProjet(unProjet(2, 'Fourniture ACME', clientId: 7));

      await pump(tester, state, const DocumentCreateScreen());

      // Choisir le client, comme le fait l'autocomplete.
      await tester.enterText(
          find.byType(Autocomplete<Client>), 'ACME');
      await tester.pumpAndSettle();
      await tester.tap(find.text('ACME').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byType(DropdownButtonFormField<int?>));
      await tester.pumpAndSettle();

      expect(find.text('Fourniture ACME'), findsWidgets);
      expect(find.text('Chantier interne'), findsWidgets,
          reason: 'un projet interne restait invisible dès qu\'un client '
              'était choisi');
    });
  });

  // ── 3. Fiche client ────────────────────────────────────
  group('Fiche client', () {
    AppState avecUnClientActif() {
      final s = AppState()..viderDonnees();
      s.addClient(unClient(7, 'ACME'));
      s.addProjet(unProjet(1, 'Fourniture ACME', clientId: 7));
      s.saveOrUpdateProforma(DocumentItem(
        id: 50, numero: 'KLR-P01-25072026', date: '25/07/2026', clientId: 7,
        client: 'ACME', objet: 'PC', montant: 900000, statut: 'cours',
        lines: [LineItem(ref: '01', designation: 'Ordinateur', qte: 1, pu: 900000)],
      ));
      s.addEngagement(Engagement(
        id: 60, sens: 'entrant', clientId: 7, tiers: 'ACME',
        montant: 900000, echeance: DateTime(2026, 8, 30),
      ));
      s.ajouterReglement(60, 350000, DateTime(2026, 8, 1));
      return s;
    }

    testWidgets('cliquer une ligne ouvre la fiche, pas le formulaire',
        (tester) async {
      final state = avecUnClientActif();
      await pump(tester, state, const ClientsScreen());

      await tester.tap(find.text('ACME'));
      await tester.pumpAndSettle();

      // Fiche de lecture, et non « Modifier le client ».
      expect(find.text('Modifier le client'), findsNothing);
      expect(find.text('COORDONNÉES'), findsOneWidget);
      expect(find.text('CA ENCAISSÉ'), findsOneWidget);
      expect(find.text('RESTE DÛ'), findsOneWidget);
    });

    testWidgets('la fiche montre les chiffres, les documents et les projets',
        (tester) async {
      final state = avecUnClientActif();
      await pump(tester, state, const ClientsScreen());
      await tester.tap(find.text('ACME'));
      await tester.pumpAndSettle();

      // Les mêmes montants figurent dans la liste restée derrière la boîte :
      // on interroge la fiche, pas l'écran entier.
      Finder dansLaFiche(String texte) => find.descendant(
          of: find.byType(AlertDialog), matching: find.text(texte));
      expect(dansLaFiche(Fmt.money(350000)), findsOneWidget, reason: 'CA encaissé');
      expect(dansLaFiche(Fmt.money(550000)), findsOneWidget, reason: 'reste dû');
      expect(find.text('DOCUMENTS (1)'), findsOneWidget);
      expect(find.text('KLR-P01-25072026'), findsOneWidget);
      expect(find.text('PROJETS (1)'), findsOneWidget);
      expect(find.text('Fourniture ACME'), findsOneWidget);
      expect(dansLaFiche('contact@exemple.ci'), findsOneWidget);
    });

    testWidgets('« Modifier » depuis la fiche ouvre bien le formulaire',
        (tester) async {
      final state = avecUnClientActif();
      await pump(tester, state, const ClientsScreen());
      await tester.tap(find.text('ACME'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Modifier'));
      await tester.pumpAndSettle();

      expect(find.text('Modifier le client'), findsOneWidget);
    });
  });

  // ── 5. Jalons ──────────────────────────────────────────
  group('Jalons', () {
    test('modifierJalon corrige nom, date et poids sans décocher', () {
      final s = AppState()..viderDonnees();
      s.addProjet(unProjet(1, 'Chantier'));
      s.ajouterJalon(1, Jalon(nom: 'Etude', prevue: DateTime(2026, 4, 1), poids: 1));
      s.marquerJalon(1, 0, DateTime(2026, 4, 3));

      s.modifierJalon(1, 0,
          nom: 'Étude technique', prevue: DateTime(2026, 4, 10), poids: 3);

      final j = s.projets.first.jalons.first;
      expect(j.nom, 'Étude technique');
      expect(j.prevue, DateTime(2026, 4, 10));
      expect(j.poids, 3);
      expect(j.realisee, DateTime(2026, 4, 3),
          reason: 'corriger un libellé ne doit pas perdre la réalisation');
    });

    test('un poids nul est ramené à 1 : c\'est le dénominateur de l\'avancement', () {
      final s = AppState()..viderDonnees();
      s.addProjet(unProjet(1, 'Chantier'));
      s.ajouterJalon(1, Jalon(nom: 'Etude', prevue: DateTime(2026, 4, 1), poids: 2));

      s.modifierJalon(1, 0, nom: 'Etude', prevue: DateTime(2026, 4, 1), poids: 0);
      expect(s.projets.first.jalons.first.poids, 1);
    });

    test('un index hors bornes ne fait rien', () {
      final s = AppState()..viderDonnees();
      s.addProjet(unProjet(1, 'Chantier'));
      s.ajouterJalon(1, Jalon(nom: 'Etude', prevue: DateTime(2026, 4, 1), poids: 1));

      s.modifierJalon(1, 5, nom: 'X', prevue: DateTime(2026, 4, 1), poids: 1);
      expect(s.projets.first.jalons.single.nom, 'Etude');
    });

    testWidgets('la liste offre un bouton Modifier et signale un jalon en retard',
        (tester) async {
      final state = AppState()..viderDonnees();
      state.addProjet(Projet(
        id: 1, nom: 'Chantier', type: 'Installation',
        mode: ModeAvancement.jalons, clientId: null, client: '',
        // Fin du projet LOIN devant : le projet n'est pas en retard, seul le
        // jalon l'est. C'est le cas que rien ne signalait auparavant.
        debut: DateTime(2020, 1, 1),
        finPrevue: DateTime.now().add(const Duration(days: 365)),
        jalons: [
          Jalon(nom: 'Étude', prevue: DateTime(2020, 6, 1), poids: 1),
        ],
      ));

      await pump(tester, state, const ProjetsScreen());
      await tester.tap(find.text('Chantier'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Modifier'), findsWidgets);
      expect(find.textContaining('en retard de'), findsOneWidget,
          reason: 'un jalon dépassé doit se voir, même si le projet ne l\'est pas');

      // L'avancement, lui, ne bouge pas : le retard est un avertissement,
      // pas un changement d'état.
      expect(state.avancementProjet(1).physique, 0);
      expect(state.avancementProjet(1).enRetardLivraison, isFalse);
    });
  });
}
