import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/appareil.dart';
import 'package:klr_tech_app/core/ia/assistant_ia.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/core/utils.dart';
import 'package:klr_tech_app/screens/assistant_screen.dart';
import 'package:klr_tech_app/screens/document_create_screen.dart';
import 'package:klr_tech_app/screens/projets_screen.dart';
import 'package:klr_tech_app/widgets/dictee_vocale.dart';
import 'package:klr_tech_app/widgets/ia_widgets.dart';
import 'support/test_fonts.dart';

http.Response _texte(String t) => http.Response.bytes(utf8.encode(jsonEncode({
      'choices': [
        {'message': {'role': 'assistant', 'content': t}, 'finish_reason': 'stop'},
      ],
    })), 200, headers: {'content-type': 'application/json'});

AppState _etat() => AppState()
  ..appareil = ReglagesAppareil(
      iaAdresse: 'https://ia.exemple.test/v1', iaCle: 'k', iaModele: 'm', iaConsentement: true);

Future<void> _taille(WidgetTester tester, Size s) async {
  tester.view.physicalSize = s;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _monter(WidgetTester tester, AppState state, Widget enfant) =>
    tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(home: Scaffold(body: enfant)),
    ));

void main() {
  setUpAll(loadTestFonts);

  group('proforma par l\'IA', () {
    test('image envoyée avec les précisions ; adresse lue gardée pour un client inconnu', () async {
      late Map<String, dynamic> corps;
      final ia = AssistantIa(_etat(), client: MockClient((r) async {
        corps = jsonDecode(r.body) as Map<String, dynamic>;
        return _texte(jsonEncode({
          'client': 'Société Nouvelle', 'adresse_client': 'Cocody, Abidjan',
          'objet': 'Câblage', 'remarques': '',
          'lignes': [{'designation': 'Câble RJ45', 'quantite': 0, 'prix_unitaire': 500.4}],
        }));
      }));
      final p = await ia.proposerProforma('prix du câble : 500', image: [1, 2], typeMime: 'image/png');
      final contenu = (corps['messages'] as List).last['content'] as List;
      expect(contenu.first['image_url']['url'], startsWith('data:image/png;base64,'));
      expect(contenu.last['text'], contains('prix du câble : 500'));
      expect(p.clientId, isNull);
      expect(p.clientAdresse, 'Cocody, Abidjan');
      expect(p.lignes.single.qte, 1, reason: 'quantité ramenée à 1');
      expect(p.lignes.single.pu, 500);
    });

    test("client connu : son adresse enregistrée prime sur celle lue par l'IA", () async {
      final s = _etat();
      final c = s.clients.firstWhere((c) => c.address.isNotEmpty);
      final ia = AssistantIa(s, client: MockClient((_) async => _texte(jsonEncode({
        'client': c.name, 'adresse_client': 'autre adresse', 'objet': 'x', 'remarques': '',
        'lignes': [{'designation': 'a', 'quantite': 1, 'prix_unitaire': 1}],
      }))));
      final p = await ia.proposerProforma('a pour ${c.name}');
      expect(p.clientId, c.id);
      expect(p.clientAdresse, c.address);
    });
  });

  group('projet par l\'IA', () {
    test('client reconnu, dates, jalons bornés à la période', () async {
      final s = _etat();
      final c = s.clients.first;
      final ia = AssistantIa(s, client: MockClient((_) async => _texte(jsonEncode({
        'nom': 'Vidéosurveillance', 'client': c.name.toLowerCase(), 'type': 'Installation',
        'debut': '2026-12-02', 'fin_prevue': '2026-12-20', 'mode': 'jalons', 'remarques': '',
        'jalons': [
          {'nom': 'Câblage', 'date_prevue': '2026-11-01'},
          {'nom': 'Mise en service', 'date_prevue': '2026-12-28'},
          {'nom': ' ', 'date_prevue': ''},
        ],
      }))));
      final p = await ia.proposerProjet('…', maintenant: DateTime(2026, 11, 30));
      expect(p.clientId, c.id);
      expect(p.debut, DateTime(2026, 12, 2));
      expect(p.mode, ModeAvancement.jalons);
      expect(p.jalons.map((j) => j.nom), ['Câblage', 'Mise en service']);
      expect(p.jalons.first.prevue, DateTime(2026, 12, 2), reason: 'jalon avant le début ramené au début');
      expect(p.finPrevue, DateTime(2026, 12, 28), reason: 'la fin couvre le dernier jalon');
    });

    test('fin absente : 30 jours supposés ; « jalons » sans jalon ; client inconnu signalé', () async {
      final ia = AssistantIa(_etat(), client: MockClient((_) async => _texte(jsonEncode({
        'nom': 'Maintenance', 'client': 'Inconnu SARL', 'type': '', 'debut': '',
        'fin_prevue': 'bientôt', 'mode': 'jalons', 'jalons': [], 'remarques': '',
      }))));
      final p = await ia.proposerProjet('…', maintenant: DateTime(2026, 11, 30, 15));
      expect(p.debut, DateTime(2026, 11, 30));
      expect(p.finPrevue, DateTime(2026, 12, 30));
      expect(p.mode, ModeAvancement.quantites);
      expect(p.clientId, isNull);
      expect(p.client, isEmpty);
      expect(p.remarques, allOf(contains('30 jours'), contains('Inconnu SARL')));
    });
  });

  testWidgets('« Enregistrer + facture et BL » : proforma validée, facture, BL et créance générés', (tester) async {
    await _taille(tester, const Size(1440, 1400));
    final state = AppState();
    final client = state.clients.first;
    final nbFactures = state.documents['facture']!.length;
    final nbEngagements = state.engagements.length;
    await _monter(tester, state, DocumentCreateScreen(modele: DocumentItem(
      id: 0, numero: '', date: '', clientId: client.id, client: client.name,
      objet: 'Caméras', montant: 0, statut: 'cours',
      lines: [LineItem(ref: '01', designation: 'Caméra', qte: 4, pu: 45000)],
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer + facture et BL'));
    await tester.pumpAndSettle();
    expect(find.text('Générer la facture et le BL ?'), findsOneWidget);
    await tester.tap(find.text('Générer'));
    await tester.pumpAndSettle();

    final p = state.documents['proforma']!.firstWhere((d) => d.objet == 'Caméras');
    expect(p.statut, 'validee');
    expect(state.documents['facture']!.length, nbFactures + 1);
    final facture = state.documents['facture']!.last;
    expect(facture.numero, DocNumero.retype(p.numero, 'facture'));
    expect(facture.montant, 180000);
    expect(state.documents['bl']!.any((d) => d.numero == DocNumero.retype(p.numero, 'bl')), isTrue);
    expect(state.engagements.length, nbEngagements + 1);
    expect(state.creating, isFalse);
  });

  testWidgets('« Enregistrer + facture et BL » refusé sans client', (tester) async {
    await _taille(tester, const Size(1440, 1400));
    final state = AppState();
    final n = state.documents['proforma']!.length;
    await _monter(tester, state, DocumentCreateScreen(modele: DocumentItem(
      id: 0, numero: '', date: '', clientId: null, client: '', objet: 'x', montant: 0,
      statut: 'cours', lines: [LineItem(ref: '01', designation: 'a', qte: 1, pu: 10)],
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer + facture et BL'));
    await tester.pumpAndSettle();
    expect(find.text('Générer la facture et le BL ?'), findsNothing);
    expect(state.documents['proforma']!.length, n);
  });

  testWidgets('téléphone : le bouton tient dans la barre basse', (tester) async {
    await _taille(tester, const Size(360, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _monter(tester, AppState(), const DocumentCreateScreen());
    await tester.pumpAndSettle();
    expect(find.text('Enregistrer + facture et BL'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('boîte projet préremplie par l\'IA : jalons retirables, projet créé avec eux', (tester) async {
    await _taille(tester, const Size(1440, 1400));
    final state = AppState();
    final client = state.clients.first;
    final brouillon = ProjetPropose(
      nom: 'Vidéosurveillance', type: 'Installation', clientId: client.id, client: client.name,
      debut: DateTime(2026, 12, 2), finPrevue: DateTime(2026, 12, 20), mode: ModeAvancement.jalons,
      jalons: [Jalon(nom: 'Câblage', prevue: DateTime(2026, 12, 5)), Jalon(nom: 'Recette', prevue: DateTime(2026, 12, 19))],
      remarques: 'Dates supposées.',
    );
    Projet? cree;
    await _monter(tester, state, Builder(builder: (ctx) => TextButton(
      onPressed: () async => cree = await ouvrirFormulaireProjet(ctx, state, brouillon: brouillon),
      child: const Text('ouvrir'),
    )));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dates supposées.'), findsOneWidget);
    expect(find.text('JALONS (2)'), findsOneWidget);
    await tester.tap(find.byTooltip('Retirer ce jalon').last);
    await tester.pumpAndSettle();
    expect(find.text('JALONS (1)'), findsOneWidget);
    await tester.tap(find.text('Créer'));
    await tester.pumpAndSettle();

    expect(cree, isNotNull);
    final p = state.projets.firstWhere((p) => p.id == cree!.id);
    expect(p.nom, 'Vidéosurveillance');
    expect(p.clientId, client.id);
    expect(p.mode, ModeAvancement.jalons);
    expect(p.jalons.map((j) => j.nom), ['Câblage']);
    expect(p.finPrevue, DateTime(2026, 12, 20));
  });

  testWidgets('boîte de création : trois modes, « Préparer » attend un texte ou une image', (tester) async {
    await _taille(tester, const Size(360, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final state = _etat();
    await _monter(tester, state, Builder(builder: (ctx) => TextButton(
      onPressed: () => ouvrirCreationIa(ctx, CibleIa.proforma),
      child: const Text('ouvrir'),
    )));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    expect(find.text("Proforma par l'IA"), findsOneWidget);

    ElevatedButton preparer() => tester.widget<ElevatedButton>(find.ancestor(
        of: find.text('Préparer'), matching: find.byWidgetPredicate((w) => w is ElevatedButton)));
    expect(preparer().onPressed, isNull);

    await tester.tap(find.text('Voix'));
    await tester.pumpAndSettle();
    expect(find.byType(DicteeVocale), findsOneWidget);
    await tester.enterText(find.byType(TextField), '2 caméras');
    await tester.pumpAndSettle();
    expect(preparer().onPressed, isNotNull);

    await tester.tap(find.text('Image'));
    await tester.pumpAndSettle();
    expect(find.text('Choisir une image'), findsOneWidget);
    expect(preparer().onPressed, isNull, reason: "en mode image, il faut l'image");
    expect(tester.takeException(), isNull);
  });

  testWidgets("assistant : l'onglet Créer propose les trois modes pour la proforma et le projet", (tester) async {
    await _taille(tester, const Size(1440, 1400));
    await _monter(tester, _etat(), const AssistantScreen());
    await tester.pumpAndSettle();
    expect(find.text('Proforma, facture et BL'), findsOneWidget);
    expect(find.text('Projet'), findsOneWidget);
    expect(find.text('Texte'), findsNWidgets(2));
    expect(find.text('Voix'), findsNWidgets(2));
    expect(find.text('Image'), findsNWidgets(2));
  });
}
