import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:klr_tech_app/main.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/screens/assistant_screen.dart';
import 'package:klr_tech_app/screens/document_create_screen.dart';
import 'package:klr_tech_app/screens/parametres_screen.dart';
import 'package:klr_tech_app/screens/suivi_screen.dart';
import 'support/test_fonts.dart';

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

  testWidgets('Ctrl+K ouvre la recherche globale et mène au client', (tester) async {
    await _taille(tester, const Size(1440, 900));
    final state = AppState()..login('admin', 'admin');
    state.navigate(NavScreen.documents);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: state, child: const KlrTechApp()));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('Client, n° de document, projet, fournisseur…'), findsOneWidget);

    final client = state.clients.first;
    await tester.enterText(find.byType(TextField).last, client.name);
    await tester.pumpAndSettle();
    await tester.tap(find.text(client.name).last);
    await tester.pumpAndSettle();
    expect(state.screen, NavScreen.clients);
  });

  testWidgets('Paramètres : onglets IA et Synchronisation, IA désactivée par défaut', (tester) async {
    await _taille(tester, const Size(1440, 1400));
    final state = AppState();
    await _monter(tester, state, const ParametresScreen());
    await tester.pumpAndSettle();
    expect(find.text('Synchronisation'), findsOneWidget);
    await tester.tap(find.text('IA'));
    await tester.pumpAndSettle();
    expect(find.text('Désactivé'), findsOneWidget);
    expect(find.text('CLÉ API'), findsOneWidget);
  });

  testWidgets("Paramètres sur téléphone : IA présente, Données absente", (tester) async {
    await _taille(tester, const Size(411, 914));
    final state = AppState();
    await _monter(tester, state, const ParametresScreen());
    await tester.pumpAndSettle();
    expect(find.text('IA'), findsOneWidget);
    expect(find.text('Données'), findsNothing);
  });

  testWidgets("onglet IA sur petit téléphone en texte 200 % : choisir un fournisseur remplit l'adresse", (tester) async {
    await _taille(tester, const Size(360, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final state = AppState()..ouvrirParametres('IA');
    await _monter(tester, state, const ParametresScreen());
    await tester.pumpAndSettle();
    expect(find.text("ADRESSE DE L'API"), findsOneWidget);
    await tester.ensureVisible(find.text('Autre (adresse à saisir)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Autre (adresse à saisir)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mistral AI').last);
    await tester.pumpAndSettle();
    final adresse = tester.widget<TextField>(find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'https://…/v1'));
    expect(adresse.controller!.text, 'https://api.mistral.ai/v1');
    expect(tester.takeException(), isNull);
  });

  testWidgets("onglet IA : fournisseur d'images séparé, enregistré sur l'appareil", (tester) async {
    await _taille(tester, const Size(360, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final state = AppState()..ouvrirParametres('IA');
    await _monter(tester, state, const ParametresScreen());
    await tester.pumpAndSettle();
    expect(find.text('MODÈLE'), findsOneWidget);
    final bascule = find.text('Utiliser un autre fournisseur ou modèle pour les images');
    await tester.ensureVisible(bascule);
    await tester.pumpAndSettle();
    await tester.tap(bascule);
    await tester.pumpAndSettle();
    expect(find.text('MODÈLE'), findsNWidgets(2));
    final champs = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Nom exact du modèle');
    await tester.ensureVisible(champs.last);
    await tester.enterText(champs.last, 'modele-vision');
    final adresses = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'https://…/v1');
    await tester.enterText(adresses.last, 'https://vision.exemple.test/v1/');
    await tester.pumpAndSettle();
    // Édition KLR : onglet épuré, sans textes d'aide ni case d'autorisation.
    expect(find.textContaining("J'autorise"), findsNothing);
    expect(find.textContaining('Chat Completions'), findsNothing);
    await tester.ensureVisible(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(state.appareil.iaConsentement, isTrue,
        reason: "l'autorisation est implicite, sans case à cocher");
    expect(state.appareil.iaImageSepare, isTrue);
    expect(state.appareil.iaImageModele, 'modele-vision');
    expect(state.appareil.iaImageAdresse, 'https://vision.exemple.test/v1');
    expect(tester.takeException(), isNull);
  });

  testWidgets("l'invitation « Ouvrir les paramètres » mène à l'onglet IA", (tester) async {
    await _taille(tester, const Size(1440, 1400));
    final state = AppState()..ouvrirParametres('IA');
    await _monter(tester, state, const ParametresScreen());
    await tester.pumpAndSettle();
    expect(find.text('CLÉ API'), findsOneWidget);
  });

  testWidgets('brouillon dupliqué : lignes reprises, nouveau numéro, rien d\'enregistré', (tester) async {
    await _taille(tester, const Size(1400, 2400));
    final state = AppState();
    final source = state.documents['proforma']!.first;
    final n = state.documents['proforma']!.length;
    await _monter(tester, state, DocumentCreateScreen(modele: DocumentItem(
      id: 0, numero: '', date: '', clientId: source.clientId, client: source.client,
      clientAddr: source.clientAddr, objet: source.objet, montant: 0, statut: 'cours',
      lines: [for (final l in source.lines) l.copie()],
    )));
    await tester.pumpAndSettle();
    final designations = tester.widgetList<TextField>(find.byWidgetPredicate((w) =>
        w is TextField && w.decoration?.hintText == 'Désignation du produit/service'));
    expect(designations.map((t) => t.controller!.text), source.lines.map((l) => l.designation));
    expect(find.textContaining(source.numero), findsNothing);
    expect(state.documents['proforma']!.length, n);
  });

  testWidgets('Assistant sans clé : synthèse calculée, question → invitation', (tester) async {
    await _taille(tester, const Size(1440, 1600));
    final state = AppState();
    await _monter(tester, state, const AssistantScreen());
    await tester.pumpAndSettle();
    expect(find.textContaining("L'IA n'est pas encore activée"), findsOneWidget);

    await tester.tap(find.text('Synthèse'));
    await tester.pumpAndSettle();
    expect(find.text('Retards de paiement'), findsOneWidget);

    await tester.tap(find.text('Questions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ActionChip).first);
    await tester.pumpAndSettle();
    expect(find.text("Activer l'assistant IA"), findsOneWidget);
  });

  testWidgets('créance en cours : « Relancer le client » dans le menu', (tester) async {
    await _taille(tester, const Size(1440, 1600));
    final state = AppState();
    await _monter(tester, state, const SuiviScreen());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz).first);
    await tester.pumpAndSettle();
    expect(find.text('Relancer le client'), findsOneWidget);
    await tester.tap(find.text('Relancer le client'));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.textContaining('Bonjour'), findsWidgets);
  });
}
