import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

/// Erreur présentable telle quelle au manager.
class IaException implements Exception {
  final String message;
  const IaException(this.message);
  @override
  String toString() => message;
}

/// Demande refusée par le fournisseur (codes 400/422) : option ou contenu
/// que le modèle ne prend pas en charge, par exemple une image.
class IaRequeteRefusee extends IaException {
  final String detail;
  const IaRequeteRefusee(super.message, this.detail);
}

/// L'IA a besoin d'une précision du manager avant de pouvoir proposer quoi
/// que ce soit : [message] est sa question.
class IaQuestion extends IaException {
  const IaQuestion(super.message);
}

/// Accès générique à un service d'IA au format « Chat Completions »
/// (`POST {adresse}/chat/completions`), le format que proposent la plupart
/// des fournisseurs, ainsi que les serveurs installés en local. Le
/// fournisseur n'est donc qu'un réglage : adresse de l'API, clé et nom du
/// modèle, saisis dans Paramètres → IA.
///
/// Les erreurs sont traduites en [IaException] lisibles : une clé refusée, un
/// réseau absent ou un service saturé ne doivent jamais remonter en trace
/// technique dans l'interface.
class ClientIa {
  ClientIa({
    required this.adresse,
    required this.cle,
    required this.modele,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String adresse;
  final String cle;
  final String modele;
  final http.Client _client;

  /// Adresse de base nettoyée : sans espace, sans `/` final, et sans
  /// `/chat/completions` si le manager a collé l'adresse complète.
  static String normaliserAdresse(String brut) {
    var a = brut.trim();
    while (a.endsWith('/')) {
      a = a.substring(0, a.length - 1);
    }
    for (final suffixe in const ['/chat/completions', '/models']) {
      if (a.endsWith(suffixe)) a = a.substring(0, a.length - suffixe.length);
    }
    return a;
  }

  Uri _url(String chemin) {
    final base = normaliserAdresse(adresse);
    final u = Uri.tryParse('$base$chemin');
    if (base.isEmpty || u == null || !(u.scheme == 'https' || u.scheme == 'http') || u.host.isEmpty) {
      throw const IaException(
          "Adresse de l'API invalide. Vérifiez-la dans Paramètres → IA "
          '(elle commence par https://).');
    }
    return u;
  }

  Map<String, String> get _entetes => {
        'content-type': 'application/json',
        if (cle.trim().isNotEmpty) 'authorization': 'Bearer ${cle.trim()}',
      };

  /// Envoie une conversation et renvoie la réponse JSON brute.
  ///
  /// [system] : consignes, envoyées en tête comme message `system`.
  /// [tools] : outils au format `{type: function, function: {...}}`.
  /// [schema] : réponse demandée en JSON conforme à ce schéma. Tous les
  /// fournisseurs ne gèrent pas les sorties structurées : en cas de refus,
  /// la demande est rejouée une fois avec le schéma décrit dans les
  /// consignes, et [json] lit la réponse avec tolérance.
  Future<Map<String, dynamic>> envoyer({
    String? system,
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    Map<String, dynamic>? schema,
  }) async {
    Map<String, dynamic> corps({required bool formatStrict}) {
      var consignes = system;
      if (schema != null && !formatStrict) {
        consignes = '${consignes == null ? '' : '$consignes\n\n'}'
            'Réponds UNIQUEMENT par un objet JSON valide, sans texte autour, '
            'conforme à ce schéma JSON :\n${jsonEncode(schema)}';
      }
      return {
        'model': modele.trim(),
        'messages': [
          if (consignes != null) {'role': 'system', 'content': consignes},
          ...messages,
        ],
        if (tools != null && tools.isNotEmpty) 'tools': tools,
        if (schema != null && formatStrict)
          'response_format': {
            'type': 'json_schema',
            'json_schema': {'name': 'reponse', 'strict': true, 'schema': schema},
          },
      };
    }

    try {
      return await _poster(corps(formatStrict: true), avecSchema: schema != null);
    } on _RequeteRefusee catch (e) {
      // Sorties structurées non prises en charge par ce fournisseur ou ce
      // modèle : on rejoue avec le schéma dans les consignes.
      if (schema == null) throw e.erreur;
      try {
        return await _poster(corps(formatStrict: false), avecSchema: true);
      } on _RequeteRefusee catch (e2) {
        throw e2.erreur;
      }
    }
  }

  Future<Map<String, dynamic>> _poster(Map<String, dynamic> body, {required bool avecSchema}) async {
    final url = _url('/chat/completions');
    final http.Response rep;
    try {
      rep = await _client
          .post(url, headers: _entetes, body: jsonEncode(body))
          .timeout(const Duration(minutes: 3));
    } on TimeoutException {
      throw const IaException(
          "L'IA met trop de temps à répondre. Réessayez dans un instant.");
    } catch (_) {
      throw const IaException(
          "Impossible de joindre l'IA : vérifiez la connexion internet et "
          "l'adresse de l'API. Le reste de l'application fonctionne normalement "
          'hors ligne.');
    }

    Object? decode;
    try {
      decode = jsonDecode(utf8.decode(rep.bodyBytes));
    } catch (_) {
      decode = null;
    }
    final json = decode is Map<String, dynamic> ? decode : null;

    if (rep.statusCode != 200 || json == null || json['error'] != null) {
      if (rep.statusCode == 200 && json == null) {
        throw const IaException("Réponse illisible du service d'IA.");
      }
      final erreur = _erreurHttp(rep.statusCode, decode);
      if (rep.statusCode == 400 || rep.statusCode == 422) throw _RequeteRefusee(erreur);
      throw erreur;
    }

    final choix = json['choices'];
    if (choix is! List || choix.isEmpty || choix.first is! Map) {
      throw const IaException("Réponse inattendue du service d'IA. Réessayez.");
    }
    final premier = choix.first as Map;
    final message = premier['message'];
    final fin = premier['finish_reason'];
    if (fin == 'content_filter' ||
        (message is Map && message['refusal'] is String && (message['refusal'] as String).isNotEmpty)) {
      throw const IaException(
          "L'IA a refusé de traiter cette demande. Reformulez-la ou saisissez "
          "l'information à la main.");
    }
    if (fin == 'length' && avecSchema) {
      throw const IaException(
          'La réponse de l\'IA est incomplète (demande trop longue). '
          'Découpez-la en plusieurs parties.');
    }
    return json;
  }

  /// Noms des modèles proposés par le fournisseur (`GET {adresse}/models`),
  /// pour aider à choisir sans recopier un identifiant à la main.
  Future<List<String>> listerModeles() async {
    final http.Response rep;
    try {
      rep = await _client
          .get(_url('/models'), headers: _entetes)
          .timeout(const Duration(seconds: 30));
    } on IaException {
      rethrow;
    } catch (_) {
      throw const IaException(
          "Impossible de joindre l'IA : vérifiez la connexion internet et "
          "l'adresse de l'API.");
    }
    Object? decode;
    try {
      decode = jsonDecode(utf8.decode(rep.bodyBytes));
    } catch (_) {}
    if (rep.statusCode != 200) throw _erreurHttp(rep.statusCode, decode);
    final liste = decode is Map ? decode['data'] ?? decode['models'] : decode;
    if (liste is! List) {
      throw const IaException(
          "Ce fournisseur ne publie pas la liste de ses modèles : saisissez "
          'le nom du modèle à la main.');
    }
    final noms = <String>{
      for (final m in liste)
        if (m is Map && (m['id'] ?? m['name']) is String) (m['id'] ?? m['name']) as String
        else if (m is String) m,
    }.toList()
      ..sort();
    return noms;
  }

  static IaException _erreurHttp(int code, Object? json) {
    Object? err = json is Map ? json['error'] : (json is List && json.isNotEmpty ? json.first : null);
    if (err is Map && err['error'] != null) err = err['error'];
    final detail = (err is Map ? err['message'] : err is String ? err : null)?.toString() ?? '';
    switch (code) {
      case 401:
        return const IaException(
            'Clé API refusée. Vérifiez-la dans Paramètres → IA.');
      case 402:
        return const IaException(
            'Crédit épuisé sur le compte du fournisseur d\'IA.');
      case 403:
        return const IaException(
            "Cette clé API n'a pas accès à ce modèle. Choisissez-en un autre "
            'dans Paramètres → IA.');
      case 404:
        return const IaException(
            "Modèle ou adresse introuvable. Vérifiez l'adresse de l'API et le "
            'nom du modèle dans Paramètres → IA.');
      case 413:
        return const IaException('Demande trop volumineuse (photo trop lourde ?).');
      case 429:
        return const IaException(
            "Trop de demandes en peu de temps, ou crédit épuisé chez le "
            "fournisseur d'IA. Réessayez dans une minute.");
      case 400:
      case 422:
        return IaRequeteRefusee(
            "Le modèle a refusé la demande${detail.isEmpty ? '' : ' : $detail'}. "
            "Vérifiez qu'il gère cette fonction (lecture d'images, outils) ou "
            'choisissez-en un autre dans Paramètres → IA.', detail);
      case 500:
      case 502:
      case 503:
      case 504:
      case 529:
        return const IaException(
            "Le service d'IA est momentanément surchargé. Réessayez dans un instant.");
      default:
        return IaException("Erreur du service d'IA ($code)${detail.isEmpty ? '' : ' : $detail'}.");
    }
  }

  /// Le message de l'assistant dans la réponse.
  static Map<String, dynamic> message(Map<String, dynamic> reponse) {
    final choix = reponse['choices'];
    if (choix is List && choix.isNotEmpty && choix.first is Map) {
      final m = (choix.first as Map)['message'];
      if (m is Map) return m.cast<String, dynamic>();
    }
    return const {};
  }

  /// Le texte de la réponse.
  static String texte(Map<String, dynamic> reponse) {
    final c = message(reponse)['content'];
    if (c is String) return c.trim();
    // Quelques fournisseurs renvoient le contenu en morceaux.
    if (c is List) {
      return c
          .whereType<Map>()
          .where((b) => b['type'] == 'text' || b['type'] == 'output_text')
          .map((b) => b['text'] as String? ?? '')
          .join()
          .trim();
    }
    return '';
  }

  /// Les appels d'outils demandés par le modèle, normalisés au format
  /// `{id, type: function, function: {name, arguments}}` pour être renvoyés
  /// tels quels dans l'historique.
  static List<Map<String, dynamic>> appelsOutils(Map<String, dynamic> reponse) {
    final appels = message(reponse)['tool_calls'];
    if (appels is! List) return const [];
    final res = <Map<String, dynamic>>[];
    for (final a in appels) {
      if (a is! Map || a['function'] is! Map) continue;
      final f = a['function'] as Map;
      final nom = f['name'];
      if (nom is! String || nom.isEmpty) continue;
      final args = f['arguments'];
      res.add({
        'id': a['id'] is String && (a['id'] as String).isNotEmpty ? a['id'] : 'appel_${res.length + 1}',
        'type': 'function',
        'function': {
          'name': nom,
          'arguments': args is String ? args : jsonEncode(args ?? const {}),
        },
      });
    }
    return res;
  }

  /// Les arguments d'un appel d'outil, décodés (vide s'ils sont illisibles).
  static Map<String, dynamic> arguments(Map<String, dynamic> appel) {
    final brut = (appel['function'] as Map?)?['arguments'];
    try {
      final v = brut is String ? (brut.trim().isEmpty ? const {} : jsonDecode(brut)) : brut;
      return v is Map ? v.cast<String, dynamic>() : const {};
    } catch (_) {
      return const {};
    }
  }

  /// La réponse décodée, pour une demande faite avec un `schema`. Tolère un
  /// bloc de code Markdown ou du texte autour de l'objet JSON.
  static Map<String, dynamic> json(Map<String, dynamic> reponse) {
    final t = texte(reponse);
    Map<String, dynamic>? essai(String s) {
      try {
        final v = jsonDecode(s);
        return v is Map<String, dynamic> ? v : null;
      } catch (_) {
        return null;
      }
    }

    final direct = essai(t);
    if (direct != null) return direct;
    final debut = t.indexOf('{');
    final fin = t.lastIndexOf('}');
    if (debut >= 0 && fin > debut) {
      final extrait = essai(t.substring(debut, fin + 1));
      if (extrait != null) return extrait;
    }
    throw const IaException("L'IA a renvoyé une réponse inexploitable. Réessayez.");
  }
}

/// Requête refusée (400/422) : peut venir d'une option non prise en charge,
/// d'où un second essai sans sorties structurées.
class _RequeteRefusee implements Exception {
  final IaException erreur;
  const _RequeteRefusee(this.erreur);
}
