import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/appareil.dart';
import 'package:klr_tech_app/core/ia/assistant_ia.dart';
import 'package:klr_tech_app/core/ia/client_ia.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/widgets/ia_widgets.dart';
import 'support/test_fonts.dart';

http.Response _texte(String t) => http.Response.bytes(utf8.encode(jsonEncode({
      'choices': [
        {'message': {'role': 'assistant', 'content': t}, 'finish_reason': 'stop'},
      ],
    })), 200, headers: {'content-type': 'application/json'});

http.Response _proforma({List<Map<String, dynamic>>? lignes, List<String> questions = const [], String client = ''}) =>
    _texte(jsonEncode({
      'client': client, 'adresse_client': '', 'objet': 'Vidéosurveillance', 'remarques': '',
      'questions': questions,
      'lignes': lignes ?? [{'designation': 'Caméra', 'quantite': 4, 'prix_unitaire': 0}],
    }));

AppState _etat() => AppState()
  ..appareil = ReglagesAppareil(
      iaAdresse: 'https://ia.exemple.test/v1', iaCle: 'k', iaModele: 'modele-texte', iaConsentement: true);

/// Le dernier message utilisateur envoyé, sous forme de texte.
String _demande(http.Request r) {
  final m = (jsonDecode(r.body)['messages'] as List).last['content'];
  return m is String ? m : (m as List).map((b) => b['text'] ?? '').join();
}

Future<void> _ouvrir(WidgetTester tester, AppState state, {String texte = '4 caméras'}) async {
  tester.view.physicalSize = const Size(1440, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(home: Scaffold(body: Builder(builder: (ctx) => TextButton(
      onPressed: () => ouvrirCreationIa(ctx, CibleIa.proforma),
      child: const Text('ouvrir'),
    )))),
  ));
  await tester.tap(find.text('ouvrir'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), texte);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Préparer'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AssistantIa.clientDeTest = null);

  group('ne refuse pas faute d\'information', () {
    test('réponse en phrase au lieu du brouillon : transmise comme question', () async {
      final ia = AssistantIa(_etat(), client: MockClient((_) async =>
          _texte('Pourriez-vous préciser le prix des caméras ?')));
      expect(() => ia.proposerProforma('4 caméras'),
          throwsA(isA<IaQuestion>().having((q) => q.message, 'message', contains('prix des caméras'))));
    });

    test('aucun article reconnu : question au lieu d\'une erreur', () async {
      final ia = AssistantIa(_etat(), client: MockClient((_) async => _proforma(lignes: [])));
      expect(() => ia.proposerProforma('bonjour'), throwsA(isA<IaQuestion>()));
    });

    test('questions de l\'IA reprises, au plus 5', () async {
      final ia = AssistantIa(_etat(), client: MockClient((_) async =>
          _proforma(questions: ['a', ' ', 'b', 'c', 'd', 'e', 'f'])));
      final p = await ia.proposerProforma('4 caméras');
      expect(p.questions, ['a', 'b', 'c', 'd', 'e']);
      expect(p.lignes.single.pu, 0, reason: 'prix inconnu laissé à 0, pas de refus');
    });

    test("image refusée par le modèle : message clair qui nomme le modèle", () async {
      final ia = AssistantIa(_etat(), client: MockClient((_) async => http.Response(
          jsonEncode({'error': {'message': 'image_url is not supported'}}), 400)));
      expect(() => ia.proposerProforma('', image: [0xFF, 0xD8, 0xFF, 0]),
          throwsA(isA<IaException>().having((e) => e.message, 'message',
              allOf(contains('modele-texte'), contains('images'), contains('image_url is not supported')))));
    });
  });

  group('fournisseur réservé aux images', () {
    AppState etat({String cle = '', String adresse = 'https://vision.exemple.test/v1', bool separe = true}) =>
        AppState()
          ..appareil = ReglagesAppareil(
              iaAdresse: 'https://ia.exemple.test/v1', iaCle: 'k', iaModele: 'modele-texte',
              iaConsentement: true, iaImageSepare: separe, iaImageAdresse: adresse,
              iaImageCle: cle, iaImageModele: 'modele-vision');

    test("l'image part vers le fournisseur d'images, le texte vers le principal", () async {
      final appels = <(String, String, String?)>[];
      final ia = AssistantIa(etat(cle: 'kv'), client: MockClient((r) async {
        appels.add((r.url.host, jsonDecode(r.body)['model'] as String, r.headers['authorization']));
        return _proforma();
      }));
      await ia.proposerProforma('', image: [0xFF, 0xD8, 0xFF, 0]);
      await ia.proposerProforma('4 caméras');
      expect(appels, [
        ('vision.exemple.test', 'modele-vision', 'Bearer kv'),
        ('ia.exemple.test', 'modele-texte', 'Bearer k'),
      ]);
    });

    test('même adresse et clé vide : la clé du principal est reprise', () {
      final a = etat(adresse: 'https://ia.exemple.test/v1').appareil;
      expect(a.iaImageCleEffective, 'k');
      expect(etat().appareil.iaImageCleEffective, isEmpty, reason: 'autre fournisseur : pas de clé prêtée');
    });

    test("désactivé ou incomplet : les images restent sur le principal", () async {
      for (final s in [etat(separe: false), etat(adresse: '')]) {
        String? hote;
        final ia = AssistantIa(s, client: MockClient((r) async { hote = r.url.host; return _proforma(); }));
        await ia.proposerProforma('', image: [0xFF, 0xD8, 0xFF, 0]);
        expect(hote, 'ia.exemple.test');
      }
    });

    test('aller-retour des réglages', () {
      final r = lireReglagesAppareil(jsonEncode(etat(cle: 'kv').appareil.toJson()));
      expect((r.iaImageSepare, r.iaImageAdresse, r.iaImageCle, r.iaImageModele),
          (true, 'https://vision.exemple.test/v1', 'kv', 'modele-vision'));
      expect(r.copie().iaImageModele, 'modele-vision');
    });

    test("refus de l'image : le message nomme le modèle d'images", () async {
      final ia = AssistantIa(etat(), client: MockClient((_) async => http.Response('{}', 400)));
      expect(() => ia.proposerProforma('', image: [0xFF, 0xD8, 0xFF, 0]),
          throwsA(isA<IaException>().having((e) => e.message, 'message', contains('modele-vision'))));
    });
  });

  test('format d\'image lu dans le contenu', () {
    expect(typeImage([0xFF, 0xD8, 0xFF, 0xE0]), 'image/jpeg');
    expect(typeImage([0x89, 0x50, 0x4E, 0x47, 0x0D]), 'image/png');
    expect(typeImage(utf8.encode('RIFF1234WEBPVP8 ')), 'image/webp');
    expect(typeImage(utf8.encode('BM......')), isNull, reason: 'BMP refusé');
    expect(typeImage(utf8.encode('....ftypheic')), isNull, reason: 'HEIC refusé');
  });

  test('compléments : prix et client appliqués, ou renvoyés en précisions', () {
    final s = _etat();
    final client = s.clients.first;
    final p = ProformaProposee(client: '', clientId: null, clientAdresse: '', objet: 'x', remarques: '',
        lignes: [LineItem(ref: '01', designation: 'Caméra', qte: 4, pu: 0), LineItem(ref: '02', designation: 'Pose', qte: 1, pu: 30000)]);
    final c = ComplementIa(prix: {0: 45000}, client: client.name.toUpperCase());
    final r = c.appliquer(p, s.clients);
    expect(r.lignes.map((l) => l.pu), [45000, 30000]);
    expect(p.lignes.first.pu, 0, reason: 'le brouillon d\'origine reste intact');
    expect(r.clientId, client.id);
    expect(r.client, client.name);
    expect(ComplementIa(prix: {0: 45000}, reponses: {'Marque ?': 'Hikvision'}).enPrecisions(p.lignes),
        ['Prix unitaire de « Caméra » : 45000 FCFA', 'Marque ? → Hikvision']);
  });

  testWidgets('prix manquant : demandé, puis la proforma s\'ouvre avec le prix saisi', (tester) async {
    final state = _etat();
    var appels = 0;
    AssistantIa.clientDeTest = MockClient((_) async { appels++; return _proforma(client: state.clients.first.name); });
    await _ouvrir(tester, state);

    expect(find.text('Compléter la proforma'), findsOneWidget);
    expect(find.text('PRIX MANQUANTS'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '45000');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appliquer'));
    await tester.pumpAndSettle();

    expect(appels, 1, reason: "un prix saisi s'applique sans rappeler l'IA");
    expect(state.creating, isTrue);
    expect(state.modeleProforma!.lines.single.pu, 45000);
  });

  testWidgets('« Garder les valeurs par défaut » : la proforma s\'ouvre avec le prix à 0', (tester) async {
    final state = _etat();
    AssistantIa.clientDeTest = MockClient((_) async => _proforma(client: state.clients.first.name));
    await _ouvrir(tester, state);
    await tester.tap(find.text('Garder les valeurs par défaut'));
    await tester.pumpAndSettle();
    expect(state.modeleProforma!.lines.single.pu, 0);
  });

  testWidgets("réponse à une question : l'IA refait le brouillon avec la réponse", (tester) async {
    final state = _etat();
    final demandes = <String>[];
    AssistantIa.clientDeTest = MockClient((r) async {
      demandes.add(_demande(r));
      return demandes.length == 1
          ? _proforma(client: 'x', questions: ['Quelle marque de caméra ?'])
          : _proforma(client: 'x', lignes: [{'designation': 'Caméra Hikvision', 'quantite': 4, 'prix_unitaire': 45000}]);
    });
    await _ouvrir(tester, state);
    expect(find.text('Quelle marque de caméra ?'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Hikvision');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Envoyer les réponses'));
    await tester.pumpAndSettle();

    expect(demandes, hasLength(2));
    expect(demandes[1], contains('Quelle marque de caméra ? → Hikvision'));
    expect(state.modeleProforma!.lines.single.designation, 'Caméra Hikvision');
  });

  testWidgets("l'IA répond par une question : le manager répond, la demande repart", (tester) async {
    final state = _etat();
    final demandes = <String>[];
    AssistantIa.clientDeTest = MockClient((r) async {
      demandes.add(_demande(r));
      return demandes.length == 1
          ? _texte('Pour quel client est cette proforma ?')
          : _proforma(client: state.clients.first.name,
              lignes: [{'designation': 'Caméra', 'quantite': 4, 'prix_unitaire': 45000}]);
    });
    await _ouvrir(tester, state);
    expect(find.text("L'IA a besoin d'une précision"), findsOneWidget);
    expect(find.text('Pour quel client est cette proforma ?'), findsOneWidget);
    await tester.enterText(find.byType(TextField), state.clients.first.name);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Répondre'));
    await tester.pumpAndSettle();

    expect(demandes[1], contains('Pour quel client est cette proforma ? → ${state.clients.first.name}'));
    expect(state.creating, isTrue);
    expect(state.modeleProforma!.clientId, state.clients.first.id);
  });
}
