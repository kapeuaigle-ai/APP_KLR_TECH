import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:klr_tech_app/main.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/comptabilite.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/core/persistence.dart';
import 'package:klr_tech_app/core/migration.dart';
import 'package:klr_tech_app/core/utils.dart';
import 'package:klr_tech_app/screens/document_create_screen.dart';
import 'support/test_fonts.dart';

// Correctifs de l'audit du 24/11/2026 : chaque test fige un défaut réellement
// constaté, pour qu'il ne revienne pas.

class _Store implements Store {
  _Store(this.data);
  String? data;
  int writes = 0;
  String? misDeCote;
  @override
  Future<String?> read() async => data;
  @override
  void write(String d) { data = d; writes++; }
  @override
  Future<void> writeBackup(String d) async {}
  @override
  Future<String?> mettreDeCote(String d, String motif) async {
    misDeCote = d;
    return 'copie-$motif.json';
  }
}

void main() {
  group('montant en lettres', () {
    final cas = <double, String>{
      90: 'QUATRE-VINGT-DIX',
      90000: 'QUATRE-VINGT-DIX MILLE',
      190: 'CENT QUATRE-VINGT-DIX',
      80: 'QUATRE-VINGTS',
      80000: 'QUATRE-VINGT MILLE',
      81: 'QUATRE-VINGT-UN',
      200: 'DEUX CENTS',
      200000: 'DEUX CENT MILLE',
      250: 'DEUX CENT CINQUANTE',
      300000000: 'TROIS CENTS MILLIONS',
      1000000000: 'UN MILLIARD',
      2000000000: 'DEUX MILLIARDS',
      1500000000: 'UN MILLIARD CINQ CENTS MILLIONS',
      1250000: 'UN MILLION DEUX CENT CINQUANTE MILLE',
    };
    cas.forEach((n, attendu) {
      test('${n.toInt()} → $attendu', () {
        expect(NumberToWords.convert(n), attendu);
      });
    });

    test('un montant infini ne fait plus planter le formatage', () {
      expect(() => Fmt.money(double.infinity), returnsNormally);
      expect(NumberToWords.convert(double.infinity), '');
    });
  });

  group('sauvegarde non chargée', () {
    test('JSON tronqué : copie mise de côté, alerte levée, écritures actives',
        () async {
      const brut = '{"version": 4, "clients": [';
      final store = _Store(brut);
      final s = AppState(store: store);
      await s.init();

      expect(s.sauvegardeIllisible, isTrue);
      expect(s.alerteSauvegarde, isTrue);
      expect(store.misDeCote, brut, reason: 'le fichier d\'origine doit être conservé intact');
      expect(s.copieSauvegardeMiseDeCote, isNotNull);

      s.ignorerAlerteSauvegarde();
      expect(s.alerteSauvegarde, isFalse);
    });

    test('structure inattendue en plein chargement : la session écrit quand même',
        () async {
      // `clients` se charge, `documents` lève : avant le correctif,
      // `_restoring` restait à vrai et plus rien n'était jamais écrit.
      final brut = jsonEncode({
        'version': kVersionSauvegarde,
        'clients': [],
        'documents': 'pas une map',
      });
      final store = _Store(brut);
      final s = AppState(store: store);
      await s.init();
      expect(s.sauvegardeIllisible, isTrue);
      expect(s.clients, isNotEmpty, reason: 'état de démarrage cohérent');

      final avant = store.writes;
      s.addTask(Task(id: s.nextId(), texte: '', titre: 'Test', priorite: 'normale'));
      expect(store.writes, greaterThan(avant));
    });
  });

  test('projet d\'un jour : la fin le jour même du début est valide', () {
    final debut = DateTime(2026, 11, 24, 14, 30);
    final fin = DateTime(2026, 11, 24);
    expect(Projet.periodeEstValide(debut, fin), isTrue);
    expect(Projet.periodeEstValide(debut, DateTime(2026, 11, 23)), isFalse);
  });

  test('un jalon ajouté avec un poids nul est ramené à 1', () {
    final s = AppState()..viderDonnees();
    final p = Projet(id: s.nextId(), nom: 'P', type: '', mode: ModeAvancement.jalons,
        clientId: null, client: '', debut: DateTime(2026, 1, 1), finPrevue: DateTime(2026, 2, 1));
    s.addProjet(p);
    s.ajouterJalon(p.id, Jalon(nom: 'J', prevue: DateTime(2026, 1, 10), poids: 0));
    expect(p.jalons.single.poids, 1);
  });

  test('renommer un client renomme ses projets, pas ses documents', () {
    final s = AppState()..viderDonnees();
    final c = Client(id: s.nextId(), initials: 'AC', color: const Color(0xFF123456),
        name: 'ACME', contact: '', email: '', phone: '');
    s.addClient(c);
    final p = Projet(id: s.nextId(), nom: 'P', type: '', mode: ModeAvancement.manuel,
        clientId: c.id, client: 'ACME', debut: DateTime(2026, 1, 1), finPrevue: DateTime(2026, 2, 1));
    s.addProjet(p);
    s.updateClient(Client(id: c.id, initials: 'AC', color: c.color,
        name: 'ACME SA', contact: '', email: '', phone: ''));
    expect(p.client, 'ACME SA');
  });

  test('rapport sur une partie de mois : dîme et détail limités à la période', () {
    final e = Engagement(id: 1, sens: 'entrant', tiers: 'X', montant: 2000000,
        echeance: DateTime(2026, 3, 1), reglements: [
      Reglement(id: 2, date: DateTime(2026, 3, 5), montant: 1000000),
      Reglement(id: 3, date: DateTime(2026, 3, 15), montant: 100000),
    ]);
    final r = Comptabilite.rapport(
        debut: DateTime(2026, 3, 10), fin: DateTime(2026, 3, 20), engagements: [e]);
    expect(r.revenu, 100000);
    expect(r.mois.single.revenu, 100000);
    expect(r.dime, closeTo(10000, 0.01));

    // Mois entier : identique au bilan mensuel.
    final (d, f) = Comptabilite.bornesMois('2026-03');
    final complet = Comptabilite.rapport(debut: d, fin: f, engagements: [e]);
    final ligne = Comptabilite.bilanMensuel([e], const {}, const {}).single;
    expect(complet.dime, ligne.dime);
  });

  test('abréviations de mois distinctes pour juin et juillet', () {
    expect(Comptabilite.monthAbrev('2026-06'), isNot(Comptabilite.monthAbrev('2026-07')));
  });

  group('écran de création', () {
    setUpAll(loadTestFonts);

    Future<AppState> monter(WidgetTester tester, {DocumentItem? existing}) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final state = AppState()..viderDonnees();
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(home: Scaffold(body: DocumentCreateScreen(existing: existing))),
      ));
      await tester.pumpAndSettle();
      return state;
    }

    Finder designations() => find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.hintText == 'Désignation du produit/service');

    testWidgets('supprimer la 1re ligne laisse la 2e afficher SES textes', (tester) async {
      await monter(tester);
      await tester.tap(find.text('Ajouter une ligne'));
      await tester.pumpAndSettle();
      await tester.enterText(designations().at(0), 'Ligne A');
      await tester.enterText(designations().at(1), 'Ligne B');
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();

      final restant = tester.widget<TextField>(designations().first);
      expect(restant.controller!.text, 'Ligne B');
    });

    testWidgets('modifier une proforma conserve les quantités livrées', (tester) async {
      final doc = DocumentItem(id: 99, numero: 'KLR-P01-24112026', date: '24/11/2026',
          clientId: null, client: 'Client', objet: 'Objet', montant: 1000, statut: 'cours',
          lines: [LineItem(ref: '01', designation: 'Câble', qte: 10, pu: 100, qteLivree: 4)]);
      final state = await monter(tester, existing: doc);
      state.documents['proforma']!.add(doc);

      await tester.tap(find.text('Enregistrer').first);
      await tester.pumpAndSettle();
      expect(state.documents['proforma']!.single.lines.single.qteLivree, 4);
    });
  });

  testWidgets('téléphone : « Modifier » ouvre la proforma existante, pas un formulaire vierge',
      (tester) async {
    await loadTestFonts();
    tester.view.physicalSize = const Size(411, 914);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final state = AppState()..login('admin', 'admin');
    final doc = state.documents['proforma']!.firstWhere((d) => d.statut != 'validee');
    state.navigate(NavScreen.documents);
    state.startEditProforma(doc);

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state, child: const KlrTechApp(),
    ));
    await tester.pumpAndSettle();

    final screen = tester.widget<DocumentCreateScreen>(find.byType(DocumentCreateScreen));
    expect(screen.existing?.id, doc.id);
  });
}
