import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/appareil.dart';
import 'package:klr_tech_app/core/ia/assistant_ia.dart';
import 'package:klr_tech_app/core/ia/client_ia.dart';

// Retour du manager (02/12/2026) : l'IA restait « Désactivée » avec deux
// clés enregistrées, parce que les champs Modèle étaient vides. Une clé
// suffit désormais : le modèle est choisi parmi ceux qu'elle donne.

http.Response _json(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200,
    headers: {'content-type': 'application/json'});

http.Response _modeles(List<String> ids) => _json({'data': [for (final i in ids) {'id': i}]});

http.Response _proforma() => _json({
      'choices': [
        {
          'message': {
            'role': 'assistant',
            'content': jsonEncode({
              'client': '', 'adresse_client': '', 'objet': 'Test', 'remarques': '',
              'questions': [], 'lignes': [{'designation': 'Câble', 'quantite': 1, 'prix_unitaire': 0}],
            }),
          },
          'finish_reason': 'stop',
        },
      ],
    });

void main() {
  group('activation', () {
    test('une clé sans modèle suffit', () {
      final a = ReglagesAppareil(
          iaAdresse: 'https://api.groq.com/openai/v1', iaCle: 'k', iaConsentement: true);
      expect(a.iaConfiguree, isTrue);
      expect(a.iaPrete, isTrue);
    });

    test('deux clés sans modèle : activée, images sur leur propre fournisseur', () {
      final a = ReglagesAppareil(
        iaAdresse: 'https://api.groq.com/openai/v1', iaCle: 'k1',
        iaImageSepare: true,
        iaImageAdresse: 'https://generativelanguage.googleapis.com/v1beta/openai', iaImageCle: 'k2',
        iaConsentement: true,
      );
      expect(a.iaPrete, isTrue);
      expect(a.iaImageConfiguree, isTrue);
    });

    test('seule la clé des images : activée quand même', () {
      final a = ReglagesAppareil(
        iaImageSepare: true, iaImageAdresse: 'https://vision.exemple.test/v1', iaImageCle: 'k2',
        iaConsentement: true,
      );
      expect(a.iaConfiguree, isFalse);
      expect(a.iaPrete, isTrue);
    });

    test('ni clé ni modèle : désactivée', () {
      final a = ReglagesAppareil(iaAdresse: 'https://api.openai.com/v1', iaConsentement: true);
      expect(a.iaPrete, isFalse);
    });
  });

  group('choix du modèle', () {
    test('préfère un modèle connu, écarte audio et embeddings', () {
      expect(ClientIa.choisirModele(['whisper-large-v3', 'llama-3.3-70b-versatile', 'llama-3.1-8b-instant']),
          'llama-3.3-70b-versatile');
      expect(ClientIa.choisirModele(['text-embedding-004', 'models/gemini-flash-latest'], images: true),
          'gemini-flash-latest', reason: 'le préfixe « models/ » de Gemini est retiré');
    });

    test('images : un modèle qui lit les images', () {
      expect(
          ClientIa.choisirModele(
              ['llama-3.3-70b-versatile', 'meta-llama/llama-4-scout-17b-16e-instruct'], images: true),
          'meta-llama/llama-4-scout-17b-16e-instruct');
    });

    test('rien de connu : le premier modèle de conversation', () {
      expect(ClientIa.choisirModele(['tts-1', 'zeta-chat']), 'zeta-chat');
      expect(ClientIa.choisirModele(['tts-1', 'whisper-1']), isNull);
    });
  });

  group('modèle saturé ou retiré (constaté chez Google le 02/12/2026)', () {
    http.Response erreur(int code) => http.Response.bytes(
        utf8.encode(jsonEncode([{'error': {'code': code, 'message': 'high demand'}}])), code,
        headers: {'content-type': 'application/json'});
    const listeGoogle = [
      'models/gemini-2.5-flash-preview-tts', 'models/gemini-flash-latest',
      'models/gemini-flash-lite-latest', 'models/gemini-embedding-001',
    ];

    test('Gemini : Flash en premier, Flash-Lite ensuite, ni audio ni embeddings', () {
      expect(ClientIa.classerModeles(listeGoogle, images: true).take(2),
          ['gemini-flash-latest', 'gemini-flash-lite-latest']);
    });

    for (final code in [503, 404, 429]) {
      test('$code : bascule sur le modèle suivant, gardé ensuite', () async {
        final state = AppState()
          ..appareil = ReglagesAppareil(
            iaAdresse: 'https://api.groq.com/openai/v1', iaCle: 'k1', iaModele: 'openai/gpt-oss-120b',
            iaImageSepare: true,
            iaImageAdresse: 'https://generativelanguage.googleapis.com/v1beta/openai',
            iaImageCle: 'k2', iaImageModele: 'gemini-flash-latest', iaConsentement: true,
          );
        final essais = <String>[];
        final client = MockClient((r) async {
          if (r.url.path.endsWith('/models')) return _modeles(listeGoogle);
          final m = jsonDecode(r.body)['model'] as String;
          essais.add(m);
          return m == 'gemini-flash-latest' ? erreur(code) : _proforma();
        });
        await AssistantIa(state, client: client).proposerProforma('', image: [0xFF, 0xD8, 0xFF, 0]);
        expect(essais, ['gemini-flash-latest', 'gemini-flash-lite-latest']);
        expect(state.appareil.iaImageModele, 'gemini-flash-lite-latest');
      });
    }

    test("tous saturés : l'erreur d'origine est rendue, le réglage inchangé", () async {
      final state = AppState()
        ..appareil = ReglagesAppareil(
            iaAdresse: 'https://ia.exemple.test/v1', iaCle: 'k', iaModele: 'gemini-flash-latest',
            iaConsentement: true);
      final client = MockClient((r) async =>
          r.url.path.endsWith('/models') ? _modeles(listeGoogle) : erreur(503));
      await expectLater(AssistantIa(state, client: client).proposerProforma('un câble'),
          throwsA(isA<IaModeleIndisponible>()));
      expect(state.appareil.iaModele, 'gemini-flash-latest');
    });
  });

  test('au premier envoi, le modèle est choisi puis gardé dans les réglages', () async {
    final state = AppState()
      ..appareil = ReglagesAppareil(
          iaAdresse: 'https://api.groq.com/openai/v1', iaCle: 'k', iaConsentement: true);
    final modelesEnvoyes = <String>[];
    var listes = 0;
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/models')) {
        listes++;
        return _modeles(['whisper-large-v3', 'llama-3.3-70b-versatile']);
      }
      modelesEnvoyes.add(jsonDecode(r.body)['model'] as String);
      return _proforma();
    });

    await AssistantIa(state, client: client).proposerProforma('un câble');
    expect(modelesEnvoyes, ['llama-3.3-70b-versatile']);
    expect(state.appareil.iaModele, 'llama-3.3-70b-versatile');

    await AssistantIa(state, client: client).proposerProforma('un câble');
    expect(listes, 1, reason: 'le choix est fait une seule fois');
  });
}
