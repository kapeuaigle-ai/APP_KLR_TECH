import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;

/// Port d'écoute du PC pendant un transfert.
const kPortSynchro = 8787;

class SynchroException implements Exception {
  final String message;
  const SynchroException(this.message);
  @override
  String toString() => message;
}

/// Côté PC : un petit serveur sur le réseau local, ouvert seulement pendant
/// que l'écran « Recevoir le téléphone » est affiché.
///
/// Chaque demande doit porter le code à 6 chiffres affiché à l'écran ; cinq
/// codes faux arrêtent le serveur. Le transfert est COMPLET : les données
/// reçues remplacent celles du PC (une copie de sécurité est faite avant).
/// Il n'y a pas de fusion fine — les numéros internes de deux appareils
/// modifiés séparément peuvent se chevaucher, et fusionner à l'aveugle
/// risquerait de mélanger deux clients ou deux règlements.
class ServeurSynchro {
  ServeurSynchro({
    required this.lireDonnees,
    required this.recevoirDonnees,
    required this.resume,
  });

  final String Function() lireDonnees;
  /// Applique des données reçues ; `false` si elles sont refusées.
  final bool Function(String) recevoirDonnees;
  final Map<String, dynamic> Function() resume;
  void Function(String message)? onEvenement;

  HttpServer? _srv;
  String code = '';
  int _echecs = 0;

  bool get actif => _srv != null;
  int? get port => _srv?.port;

  Future<void> demarrer({int port = kPortSynchro}) async {
    await arreter();
    code = (Random.secure().nextInt(900000) + 100000).toString();
    _echecs = 0;
    _srv = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _srv!.listen(_traiter, onError: (_) {});
  }

  Future<void> arreter() async {
    final s = _srv;
    _srv = null;
    await s?.close(force: true);
  }

  Future<void> _traiter(HttpRequest req) async {
    final rep = req.response;
    try {
      if (req.headers.value('x-klr-code') != code) {
        _echecs++;
        rep.statusCode = HttpStatus.unauthorized;
        if (_echecs >= 5) {
          // Arrêt décidé AVANT de répondre : aucune demande suivante ne
          // doit plus être acceptée, même pendant la fermeture.
          final s = _srv;
          _srv = null;
          onEvenement?.call('Cinq codes erronés : la réception a été arrêtée par sécurité.');
          await rep.close();
          await s?.close(force: true);
          return;
        }
        await rep.close();
        return;
      }
      final chemin = req.uri.path;
      if (req.method == 'GET' && chemin == '/klr/v1/info') {
        _json(rep, resume());
      } else if (req.method == 'GET' && chemin == '/klr/v1/donnees') {
        rep.headers.contentType = ContentType.json;
        rep.write(lireDonnees());
        onEvenement?.call('Données envoyées au téléphone.');
      } else if (req.method == 'POST' && chemin == '/klr/v1/donnees') {
        final corps = await utf8.decoder.bind(req).join();
        if (recevoirDonnees(corps)) {
          _json(rep, {'ok': true});
          onEvenement?.call('Données reçues du téléphone : elles remplacent celles du PC.');
        } else {
          rep.statusCode = HttpStatus.unprocessableEntity;
          _json(rep, {'ok': false});
        }
      } else {
        rep.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      rep.statusCode = HttpStatus.internalServerError;
    }
    await rep.close();
  }

  static void _json(HttpResponse rep, Object v) {
    rep.headers.contentType = ContentType.json;
    rep.write(jsonEncode(v));
  }

  /// Adresses IPv4 du PC sur le réseau local, à saisir sur le téléphone.
  static Future<List<String>> adressesLocales() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      return [
        for (final i in interfaces)
          for (final a in i.addresses)
            if (!a.isLoopback) a.address,
      ];
    } catch (_) {
      return const [];
    }
  }
}

/// Côté téléphone : parle au [ServeurSynchro] du PC.
class ClientSynchro {
  ClientSynchro({required String adresse, required this.code, http.Client? client})
      : _client = client ?? http.Client(),
        _base = _baseDepuis(adresse);

  final String code;
  final http.Client _client;
  final Uri _base;

  static Uri _baseDepuis(String adresse) {
    final a = adresse.trim().replaceFirst(RegExp(r'^https?://'), '');
    final aPort = a.contains(':');
    return Uri.parse('http://${aPort ? a : '$a:$kPortSynchro'}');
  }

  Map<String, String> get _entetes => {'x-klr-code': code.trim()};

  Future<Map<String, dynamic>> info() async =>
      jsonDecode(await _get('/klr/v1/info')) as Map<String, dynamic>;

  Future<String> recuperer() => _get('/klr/v1/donnees');

  Future<void> envoyer(String donnees) async {
    final r = await _appel(() => _client.post(_base.replace(path: '/klr/v1/donnees'),
        headers: {..._entetes, 'content-type': 'application/json'}, body: donnees));
    if (r.statusCode == 422) {
      throw const SynchroException('Le PC a refusé ces données (fichier illisible ou trop récent).');
    }
    _verifier(r);
  }

  Future<String> _get(String chemin) async {
    final r = await _appel(() => _client.get(_base.replace(path: chemin), headers: _entetes));
    _verifier(r);
    return utf8.decode(r.bodyBytes);
  }

  Future<http.Response> _appel(Future<http.Response> Function() f) async {
    try {
      return await f().timeout(const Duration(seconds: 30));
    } catch (_) {
      throw const SynchroException(
          'PC injoignable. Vérifiez que le PC affiche « Recevoir le téléphone », '
          'que les deux appareils sont sur le même Wi-Fi, et l\'adresse saisie.');
    }
  }

  static void _verifier(http.Response r) {
    if (r.statusCode == 401) throw const SynchroException('Code refusé par le PC.');
    if (r.statusCode != 200) throw SynchroException('Erreur du PC (${r.statusCode}).');
  }
}
