import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter/material.dart' show Color;
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/appareil.dart';
import 'package:klr_tech_app/core/ia/assistant_ia.dart';
import 'package:klr_tech_app/core/ia/client_ia.dart';
import 'package:klr_tech_app/core/models.dart';

/// Transcription de la dictée par le fournisseur d'IA (Whisper).
void main() {
  group('modeleTranscription', () {
    test('Groq et OpenAI transcrivent, les autres non', () {
      expect(ClientIa.modeleTranscription('https://api.groq.com/openai/v1'), 'whisper-large-v3');
      expect(ClientIa.modeleTranscription('https://api.groq.com/openai/v1/chat/completions'),
          'whisper-large-v3');
      expect(ClientIa.modeleTranscription('https://api.openai.com/v1'), 'whisper-1');
      expect(ClientIa.modeleTranscription(
          'https://generativelanguage.googleapis.com/v1beta/openai'), isNull);
      expect(ClientIa.modeleTranscription('https://faux-groq.com.exemple.net/v1'), isNull);
      expect(ClientIa.modeleTranscription(''), isNull);
    });
  });

  group('transcrire', () {
    test('envoie l\'audio, la langue et le vocabulaire, et rend le texte', () async {
      late http.Request recue;
      final client = ClientIa(
        adresse: 'https://api.groq.com/openai/v1/',
        cle: 'cle-secrete',
        modele: '',
        client: MockClient((r) async {
          recue = r;
          return http.Response(jsonEncode({'text': ' Dix caméras à 45 000 francs. '}), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
      final texte = await client.transcrire([1, 2, 3],
          nomFichier: 'dictee.m4a', consigne: 'Clients : Groupe Alpha.');
      expect(texte, 'Dix caméras à 45 000 francs.');
      expect(recue.url.toString(), 'https://api.groq.com/openai/v1/audio/transcriptions');
      expect(recue.headers['authorization'], 'Bearer cle-secrete');
      final corps = latin1.decode(recue.bodyBytes);
      expect(corps, contains('name="model"\r\n\r\nwhisper-large-v3'));
      expect(corps, contains('name="language"\r\n\r\nfr'));
      expect(corps, contains('name="response_format"\r\n\r\nverbose_json'));
      expect(corps, contains('name="prompt"'));
      expect(corps, contains('filename="dictee.m4a"'));
    });

    test('fournisseur sans transcription : erreur claire, aucun envoi', () async {
      var appels = 0;
      final client = ClientIa(
        adresse: 'https://generativelanguage.googleapis.com/v1beta/openai',
        cle: 'x',
        modele: '',
        client: MockClient((_) async {
          appels++;
          return http.Response('{}', 200);
        }),
      );
      await expectLater(client.transcrire([1], nomFichier: 'a.wav'), throwsA(isA<IaException>()));
      expect(appels, 0);
    });

    test('clé refusée et dictée trop longue : messages lisibles', () async {
      ClientIa avec(int code) => ClientIa(
            adresse: 'https://api.groq.com/openai/v1',
            cle: 'x',
            modele: '',
            client: MockClient((_) async =>
                http.Response(jsonEncode({'error': {'message': 'non'}}), code)),
          );
      await expectLater(
          avec(401).transcrire([1], nomFichier: 'a.wav'),
          throwsA(predicate((e) => e is IaException && e.message.contains('Clé API refusée'))));
      await expectLater(
          avec(413).transcrire([1], nomFichier: 'a.wav'),
          throwsA(predicate((e) => e is IaException && e.message.contains('plusieurs parties'))));
    });
  });

  test('textePrononce écarte les passages inventés par Whisper', () {
    Map<String, Object> passage(String t, double lp, double nsp, [double cr = 1.2]) =>
        {'text': t, 'avg_logprob': lp, 'no_speech_prob': nsp, 'compression_ratio': cr};
    // Indices réels mesurés chez Groq (06/12/2026).
    expect(
        ClientIa.textePrononce({
          'text': 'tout',
          'segments': [
            passage(" Proforma pour Orange Côte d'Ivoire.", -0.14, 0.0),
            passage(' Le projet de la CAC est un projet de collaboration.', -1.538, 0.303),
            passage(' ...', -0.972, 0.811),
            passage(' Merci merci merci merci merci merci.', -0.3, 0.01, 3.1),
            passage(' Paiement à 30 jours.', -0.6, 0.02),
          ],
        }),
        "Proforma pour Orange Côte d'Ivoire. Paiement à 30 jours.");
    expect(ClientIa.textePrononce({'text': ' Sans détail. '}), ' Sans détail. ');
    expect(ClientIa.textePrononce({'segments': [passage(' ...', -0.9, 0.8)], 'text': '...'}), '');
    expect(ClientIa.textePrononce({}), isNull);
  });

  test('nettoyerTranscription retire les génériques entendus dans le silence', () {
    expect(ClientIa.nettoyerTranscription("Sous-titres réalisés par la communauté d'Amara.org"), '');
    expect(
        ClientIa.nettoyerTranscription(
            'Trois imprimantes laser. Merci d\'avoir regardé cette vidéo !'),
        'Trois imprimantes laser.');
    expect(ClientIa.nettoyerTranscription('  Livraison lundi.  '), 'Livraison lundi.');
  });

  group('relecture de la transcription', () {
    AppState etat() => AppState()
      ..appareil = ReglagesAppareil(
          iaAdresse: 'https://api.groq.com/openai/v1', iaCle: 'k', iaModele: 'llama-3.3-70b-versatile',
          iaConsentement: true)
      ..addClient(Client(id: 4242, initials: 'SM', color: const Color(0xFF112233),
          name: 'Sotra Mobilité', contact: '', email: '', phone: ''));

    http.Response json(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200,
        headers: {'content-type': 'application/json'});

    test('Whisper, puis relecture avec les clients et les nombres en chiffres', () async {
      Map<String, dynamic>? relecture;
      final client = MockClient((r) async {
        if (r.url.path.endsWith('/audio/transcriptions')) {
          return json({'text': 'Proforma pour sautra mobilité, dix caméras.'});
        }
        relecture = jsonDecode(r.body) as Map<String, dynamic>;
        return json({
          'choices': [
            {'message': {'role': 'assistant', 'content': 'Proforma pour Sotra Mobilité, 10 caméras.'}}
          ]
        });
      });
      final ia = AssistantIa(etat(), client: client);
      expect(ia.vocabulaireDictee(), contains('Sotra Mobilité'));
      expect(await ia.transcrire([1, 2, 3], 'dictee.flac'), 'Proforma pour Sotra Mobilité, 10 caméras.');
      expect(relecture!['temperature'], 0);
      final demande = (relecture!['messages'] as List).last['content'] as String;
      expect(demande, contains('Sotra Mobilité'));
      expect(demande, contains('Proforma pour sautra mobilité, dix caméras.'));
    });

    test("relecture en échec : la transcription de Whisper est gardée", () async {
      final client = MockClient((r) async => r.url.path.endsWith('/audio/transcriptions')
          ? json({'text': 'Trois imprimantes laser.'})
          : http.Response('{"error":{"message":"surcharge"}}', 500));
      expect(await AssistantIa(etat(), client: client).transcrire([1], 'dictee.flac'),
          'Trois imprimantes laser.');
    });

    test('une relecture qui réécrit ou résume est écartée', () {
      const brut = 'Dix ordinateurs portables à quatre cent mille francs, livraison lundi.';
      expect(AssistantIa.garderCorrection(brut, 'Ordinateurs.'), brut);
      expect(AssistantIa.garderCorrection(brut, ''), brut);
      expect(AssistantIa.garderCorrection(brut, brut * 2), brut);
      expect(AssistantIa.garderCorrection(brut, '« 10 ordinateurs portables à 400 000 francs, livraison lundi. »'),
          '10 ordinateurs portables à 400 000 francs, livraison lundi.');
    });
  });
}
