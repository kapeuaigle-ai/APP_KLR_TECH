import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/appareil.dart';
import 'package:klr_tech_app/core/ia/assistant_ia.dart';
import 'package:klr_tech_app/core/ia/client_ia.dart';
import 'package:klr_tech_app/core/models.dart';

const _adresse = 'https://ia.exemple.test/v1';

/// Réponse « Chat Completions », texte seul.
http.Response _texte(String? t, {String fin = 'stop', String? refus}) => _json({
      'id': 'rep_1', 'object': 'chat.completion', 'model': 'modele-test',
      'choices': [
        {
          'index': 0,
          'message': {'role': 'assistant', 'content': t, 'refusal': ?refus},
          'finish_reason': fin,
        },
      ],
    });

http.Response _json(Object m, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(m)), code, headers: {'content-type': 'application/json'});

AppState _etat() {
  final s = AppState();
  s.appareil = ReglagesAppareil(
      iaAdresse: _adresse, iaCle: 'cle-test-secrete', iaModele: 'modele-test', iaConsentement: true);
  return s;
}

ClientIa _client(http.Client c) => ClientIa(adresse: _adresse, cle: 'k', modele: 'modele-test', client: c);

void main() {
  group('ClientIa', () {
    test('adresse, en-têtes, modèle, consignes et schéma', () async {
      late http.Request req;
      final api = ClientIa(adresse: ' https://ia.exemple.test/v1/ ', cle: ' cle-x ', modele: 'modele-test',
          client: MockClient((r) async { req = r; return _texte('{"a":1}'); }));
      final rep = await api.envoyer(system: 'consignes', messages: [{'role': 'user', 'content': 'x'}],
          schema: {'type': 'object'});
      expect(req.url.toString(), 'https://ia.exemple.test/v1/chat/completions');
      expect(req.headers['authorization'], 'Bearer cle-x');
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      expect(b['model'], 'modele-test');
      expect((b['messages'] as List).first, {'role': 'system', 'content': 'consignes'});
      expect(b['response_format']['type'], 'json_schema');
      expect(b['response_format']['json_schema']['schema'], {'type': 'object'});
      expect(ClientIa.json(rep), {'a': 1});
    });

    test("adresse complète collée, clé vide : pas d'en-tête d'autorisation", () async {
      late http.Request req;
      final api = ClientIa(adresse: 'http://localhost:11434/v1/chat/completions', cle: '', modele: 'm',
          client: MockClient((r) async { req = r; return _texte('ok'); }));
      await api.envoyer(messages: [{'role': 'user', 'content': 'x'}]);
      expect(req.url.toString(), 'http://localhost:11434/v1/chat/completions');
      expect(req.headers.containsKey('authorization'), isFalse);
      expect((jsonDecode(req.body) as Map).containsKey('response_format'), isFalse);
    });

    test('sorties structurées refusées : second essai avec le schéma dans les consignes', () async {
      final corps = <Map<String, dynamic>>[];
      final api = _client(MockClient((r) async {
        corps.add(jsonDecode(r.body) as Map<String, dynamic>);
        if (corps.length == 1) {
          return _json({'error': {'message': 'response_format json_schema not supported'}}, 400);
        }
        return _texte('Voici :\n```json\n{"a": 2}\n```');
      }));
      final rep = await api.envoyer(messages: [{'role': 'user', 'content': 'x'}],
          schema: {'type': 'object'});
      expect(corps, hasLength(2));
      expect(corps[1].containsKey('response_format'), isFalse);
      expect((corps[1]['messages'] as List).first['content'], contains('schéma JSON'));
      expect(ClientIa.json(rep), {'a': 2}, reason: 'bloc de code toléré');
    });

    test('erreurs traduites pour le manager', () async {
      Future<String> msg(http.Client c, {String adresse = _adresse}) async {
        try {
          await ClientIa(adresse: adresse, cle: 'k', modele: 'm', client: c)
              .envoyer(messages: [{'role': 'user', 'content': 'x'}]);
          return '';
        } on IaException catch (e) {
          return e.message;
        }
      }
      expect(await msg(MockClient((_) async => _json({'error': {'message': 'invalid'}}, 401))),
          contains('Clé API refusée'));
      expect(await msg(MockClient((_) async => _json([{'error': {'message': 'quota'}}], 429))),
          contains('Trop de demandes'));
      expect(await msg(MockClient((_) async => _json({'error': {'message': 'pas d\'images'}}, 400))),
          contains("pas d'images"));
      expect(await msg(MockClient((_) async => throw http.ClientException('hors ligne'))),
          contains('Impossible de joindre'));
      expect(await msg(MockClient((_) async => _texte(null, refus: 'non'))), contains('refusé'));
      expect(await msg(MockClient((_) async => _texte('', fin: 'content_filter'))), contains('refusé'));
      expect(await msg(MockClient((_) async => _texte('')), adresse: 'pas une adresse'),
          contains('Adresse de l\'API invalide'));
    });

    test('liste des modèles', () async {
      late http.Request req;
      final api = _client(MockClient((r) async {
        req = r;
        return _json({'object': 'list', 'data': [{'id': 'zeta'}, {'id': 'alpha'}, {'id': 'zeta'}]});
      }));
      expect(await api.listerModeles(), ['alpha', 'zeta']);
      expect(req.method, 'GET');
      expect(req.url.toString(), '$_adresse/models');
    });
  });

  group('AssistantIa', () {
    test('proforma : client reconnu, lignes et prix repris', () async {
      final s = _etat();
      final client = s.clients.first;
      final ia = AssistantIa(s, client: MockClient((r) async => _texte(jsonEncode({
        'client': client.name.toUpperCase(),
        'objet': 'Vidéosurveillance',
        'lignes': [
          {'designation': 'Caméra', 'quantite': 4, 'prix_unitaire': 45000},
          {'designation': '', 'quantite': 1, 'prix_unitaire': 1},
        ],
        'remarques': '',
      }))));
      final p = await ia.proposerProforma('4 caméras pour ${client.name}');
      expect(p.clientId, client.id, reason: 'correspondance sans casse');
      expect(p.lignes, hasLength(1), reason: 'ligne sans désignation écartée');
      expect(p.lignes.single.qte, 4);
      expect(p.lignes.single.pu, 45000);
    });

    test('reçu : image envoyée en data URL, catégorie hors liste ramenée à Autres', () async {
      final ia = AssistantIa(_etat(), client: MockClient((r) async {
        final b = jsonDecode(r.body) as Map<String, dynamic>;
        final contenu = (b['messages'] as List).last['content'] as List;
        expect(contenu.first['type'], 'image_url');
        expect(contenu.first['image_url']['url'], startsWith('data:image/jpeg;base64,'));
        return _texte(jsonEncode({
          'fournisseur': 'Total', 'montant': 25000, 'date': '12/11/2026',
          'reference': 'R-1', 'description': 'Carburant', 'categorie': 'Inconnue',
        }));
      }));
      final r = await ia.lireRecu([1, 2, 3], 'image/jpeg');
      expect(r.montant, 25000);
      expect(r.date, DateTime(2026, 11, 12));
      expect(r.categorie, 'Autres');
    });

    test("question : boucle d'outils, résultats renvoyés, réponse finale", () async {
      final corps = <Map<String, dynamic>>[];
      var n = 0;
      final ia = AssistantIa(_etat(), client: MockClient((r) async {
        corps.add(jsonDecode(r.body) as Map<String, dynamic>);
        n++;
        if (n == 1) {
          return _json({
            'choices': [
              {
                'message': {
                  'role': 'assistant', 'content': null,
                  'tool_calls': [
                    {'id': 'appel_a', 'type': 'function', 'function': {
                      'name': 'engagements', 'arguments': '{"sens":"entrant","filtre":"tous"}'}},
                    {'id': 'appel_b', 'type': 'function', 'function': {
                      'name': 'bilan_periode', 'arguments': '{"debut":"x"}'}},
                  ],
                },
                'finish_reason': 'tool_calls',
              },
            ],
          });
        }
        return _texte('Trois créances.');
      }));
      final historique = <Map<String, dynamic>>[];
      final rep = await ia.repondre(historique, 'Qui me doit ?');
      expect(rep, 'Trois créances.');
      expect(n, 2);
      expect((corps[0]['tools'] as List).first['type'], 'function');
      expect((corps[0]['messages'] as List).first['role'], 'system');
      final second = corps[1]['messages'] as List;
      final assistant = second[second.length - 3] as Map;
      expect(assistant['role'], 'assistant');
      expect((assistant['tool_calls'] as List).map((a) => a['id']), ['appel_a', 'appel_b']);
      final resultats = second.sublist(second.length - 2);
      expect(resultats.map((m) => m['role']), ['tool', 'tool']);
      expect(resultats.map((m) => m['tool_call_id']), ['appel_a', 'appel_b']);
      expect(jsonDecode(resultats.first['content'] as String), isA<List>());
      expect(jsonDecode(resultats.last['content'] as String), contains('erreur'),
          reason: "l'erreur d'un outil est renvoyée au modèle, pas levée");
      expect(historique.last['role'], 'assistant');
      expect(historique.where((m) => m['role'] == 'system'), isEmpty,
          reason: "les consignes ne sont pas stockées dans l'historique");
    });

    test("outils en lecture seule sur les données d'exemple", () {
      final s = _etat();
      final ia = AssistantIa(s);
      final now = DateTime.now();
      final avant = jsonEncode(s.toJson());
      expect(ia.outil('rechercher_clients', {'texte': ''}, now), isNotEmpty);
      final bilan = ia.outil('bilan_periode', {'debut': '2000-01-01', 'fin': '2100-01-01'}, now) as Map;
      expect(bilan['revenu'], isA<int>());
      expect(ia.outil('documents', {'type': 'proforma'}, now), isA<List>());
      expect(ia.outil('projets', {'filtre': 'tous'}, now), isA<List>());
      expect(ia.outil('encaissements_par_client', {}, now), isA<Map>());
      expect(() => ia.outil('bilan_periode', {'debut': 'x'}, now), throwsA(anything));
      expect(jsonEncode(s.toJson()), avant, reason: 'aucun outil ne modifie les données');
    });

    test('note dictée : tâches et notes vides écartées', () async {
      final ia = AssistantIa(_etat(), client: MockClient((r) async => _texte(jsonEncode({
        'taches': [{'titre': 'Rappeler Koné', 'priorite': 'haute'}, {'titre': ' ', 'priorite': 'basse'}],
        'notes': [{'titre': 'Stock', 'contenu': 'Câble presque fini'}],
      }))));
      final (taches, notes) = await ia.structurerNote('rappeler koné, câble presque fini');
      expect(taches.single.titre, 'Rappeler Koné');
      expect(notes.single.contenu, 'Câble presque fini');
    });

    test('la clé ne figure jamais dans le fichier de données', () {
      final s = _etat();
      expect(jsonEncode(s.toJson()), isNot(contains('cle-test-secrete')));
    });
  });

  group('réglages appareil', () {
    test('aller-retour, et prêts sans clé (serveur local)', () {
      final r = lireReglagesAppareil(jsonEncode(ReglagesAppareil(
          iaAdresse: 'http://localhost:11434/v1', iaModele: 'm', iaConsentement: true).toJson()));
      expect(r.iaAdresse, 'http://localhost:11434/v1');
      expect(r.iaPrete, isTrue);
      expect((r.copie()..iaModele = '').iaPrete, isFalse);
      expect(lireReglagesAppareil('pas du json').iaPrete, isFalse);
    });

    test("ancien format : clé gardée, modèle et autorisation à redonner", () {
      final r = lireReglagesAppareil('{"iaCle":"k","iaModele":"ancien-modele","iaConsentement":true}');
      expect(r.iaCle, 'k');
      expect(r.iaModele, isEmpty);
      expect(r.iaConsentement, isFalse);
      expect(r.iaPrete, isFalse);
    });
  });

  test("un brouillon modèle n'est pas enregistré à l'ouverture", () {
    final s = AppState();
    final n = s.documents['proforma']!.length;
    s.ouvrirProformaDepuisModele(DocumentItem(id: 0, numero: '', date: '', clientId: null,
        client: 'X', objet: 'Y', montant: 0, statut: 'cours'));
    expect(s.creating, isTrue);
    expect(s.documents['proforma']!.length, n);
    s.setCreating(false);
    expect(s.modeleProforma, isNull);
  });
}
