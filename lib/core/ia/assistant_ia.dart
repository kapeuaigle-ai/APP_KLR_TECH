import 'dart:convert';
import 'package:http/http.dart' as http;
import '../app_state.dart';
import '../avancement.dart';
import '../catalogue.dart';
import '../comptabilite.dart';
import '../models.dart';
import '../relance.dart';
import '../synthese.dart';
import '../utils.dart';
import 'client_ia.dart';

/// Proforma proposée par l'IA. Rien n'est enregistré : elle ouvre l'écran de
/// création prérempli, où le manager relit, corrige et enregistre lui-même.
class ProformaProposee {
  final String client;
  final int? clientId;
  final String clientAdresse;
  final String objet;
  final List<LineItem> lignes;
  /// Ce que l'IA n'a pas pu établir (prix inconnus, client ambigu…).
  final String remarques;
  /// Informations à demander au manager. Les prix inconnus n'y figurent
  /// pas : une ligne à 0 FCFA les signale déjà.
  final List<String> questions;
  /// Indices des lignes dont le prix est une estimation de l'IA (ni dans la
  /// demande ni dans le catalogue) : à vérifier par le manager.
  final List<int> prixEstimes;
  const ProformaProposee({
    required this.client, required this.clientId, required this.clientAdresse,
    required this.objet, required this.lignes, required this.remarques,
    this.questions = const [], this.prixEstimes = const [],
  });
}

/// Projet proposé par l'IA. Rien n'est enregistré : il ouvre la boîte
/// « Nouveau projet » préremplie, où le manager relit et crée lui-même.
class ProjetPropose {
  final String nom;
  final String type;
  final int? clientId;
  /// Nom du client CONNU, ou vide (projet interne).
  final String client;
  final DateTime debut;
  final DateTime finPrevue;
  final ModeAvancement mode;
  final List<Jalon> jalons;
  final String remarques;
  /// Informations à demander au manager (dates, client, étapes…).
  final List<String> questions;
  const ProjetPropose({
    required this.nom, required this.type, required this.clientId, required this.client,
    required this.debut, required this.finPrevue, required this.mode,
    required this.jalons, required this.remarques, this.questions = const [],
  });
}

/// Reçu fournisseur lu sur une photo. Prérempli dans « Nouvelle dette »,
/// jamais enregistré directement.
class RecuLu {
  final String fournisseur;
  final double montant;
  final DateTime? date;
  final String reference;
  final String description;
  final String categorie;
  const RecuLu({
    required this.fournisseur, required this.montant, required this.date,
    required this.reference, required this.description, required this.categorie,
  });
}

class TacheProposee {
  final String titre;
  final String priorite;
  bool retenue = true;
  TacheProposee(this.titre, this.priorite);
}

class NoteProposee {
  final String titre;
  final String contenu;
  bool retenue = true;
  NoteProposee(this.titre, this.contenu);
}

/// Les fonctions d'IA de l'application. Principe commun : l'IA PROPOSE, le
/// manager valide. Aucune de ces fonctions n'écrit dans les données — même
/// les questions passent par des outils en lecture seule.
class AssistantIa {
  factory AssistantIa(AppState state, {http.Client? client}) {
    final a = state.appareil;
    final http0 = client ?? clientDeTest;
    // Un modèle choisi automatiquement (champ Modèle laissé vide) est gardé
    // dans les réglages : le choix n'est fait qu'une fois.
    ClientIa principal() => ClientIa(
          adresse: a.iaAdresse, cle: a.iaCle, modele: a.iaModele, client: http0,
          surModeleChoisi: (m) => state.majReglagesAppareil(state.appareil.copie()..iaModele = m),
        );
    ClientIa images() => ClientIa(
          adresse: a.iaImageAdresse, cle: a.iaImageCleEffective, modele: a.iaImageModele,
          client: http0,
          surModeleChoisi: (m) => state.majReglagesAppareil(state.appareil.copie()..iaImageModele = m),
        );
    final apiImage = a.iaImageConfiguree ? images() : null;
    // Seul le fournisseur des images est réglé : il sert aussi au texte.
    final api = !a.iaConfiguree && apiImage != null ? apiImage : principal();
    return AssistantIa._(state, api, apiImage);
  }

  AssistantIa._(this.state, this.api, this.apiImage);

  /// Réservé aux tests : client HTTP simulé utilisé par les écrans, qui
  /// construisent l'assistant eux-mêmes. Toujours `null` dans l'application.
  static http.Client? clientDeTest;

  final AppState state;
  final ClientIa api;
  /// Fournisseur réservé aux images, ou `null` : les images passent alors
  /// par [api].
  final ClientIa? apiImage;

  String get _entreprise => state.settings.company;

  // ── 0. Dictée : la voix transcrite par le fournisseur (Whisper) ──
  /// Fournisseur qui sait transcrire la voix, ou `null`.
  ClientIa? get _transcripteur => api.transcriptionPossible
      ? api
      : (apiImage != null && apiImage!.transcriptionPossible ? apiImage : null);

  bool get peutTranscrire => _transcripteur != null;

  /// Texte de la dictée enregistrée dans [audio], en deux temps :
  /// 1. Whisper transcrit la voix, guidé par le vocabulaire de l'entreprise ;
  /// 2. le modèle de langage relit cette transcription avec la liste
  ///    COMPLÈTE des clients et des articles, et corrige les mots mal
  ///    entendus, les noms propres et les nombres (voir [corrigerDictee]).
  /// Si la relecture échoue, la transcription de Whisper est rendue telle
  /// quelle : la dictée n'est jamais perdue.
  Future<String> transcrire(List<int> audio, String nomFichier) async {
    final t = _transcripteur;
    if (t == null) {
      throw const IaException("Le fournisseur d'IA choisi ne transcrit pas la voix.");
    }
    final brut = await t.transcrire(audio, nomFichier: nomFichier, consigne: vocabulaireDictee());
    if (brut.isEmpty) return brut;
    try {
      return await corrigerDictee(brut).timeout(const Duration(seconds: 20));
    } catch (_) {
      return brut;
    }
  }

  /// Noms des clients, les plus actifs (le plus de documents) d'abord.
  List<String> _clientsParActivite() {
    final compte = <String, int>{};
    for (final docs in state.documents.values) {
      for (final d in docs) {
        final n = Catalogue.normaliser(d.client);
        compte[n] = (compte[n] ?? 0) + 1;
      }
    }
    final noms = state.clients.map((c) => c.name.trim()).where((n) => n.isNotEmpty).toList();
    final rang = {for (var i = 0; i < noms.length; i++) noms[i]: i};
    noms.sort((a, b) {
      final c = (compte[Catalogue.normaliser(b)] ?? 0)
          .compareTo(compte[Catalogue.normaliser(a)] ?? 0);
      return c != 0 ? c : rang[a]!.compareTo(rang[b]!);
    });
    return noms;
  }

  static String _jusqua(Iterable<String> noms, int longueur) {
    final liste = StringBuffer();
    for (final n in noms) {
      if (liste.length + n.length + 2 > longueur) break;
      liste.write(liste.isEmpty ? n : ', $n');
    }
    return liste.toString();
  }

  /// Consigne de Whisper. Il la lit comme le DÉBUT du texte : elle est donc
  /// rédigée comme une dictée bien transcrite (chiffres, ponctuation), suivie
  /// des noms propres attendus. Whisper n'en lit qu'environ 224 jetons, d'où
  /// la longueur bornée (les listes complètes servent à [corrigerDictee]).
  String vocabulaireDictee() {
    final consigne = StringBuffer(
        'Dictée pour $_entreprise, en Côte d\'Ivoire : proforma, facture, bon de livraison. '
        'Exemple : 10 ordinateurs portables à 400 000 F CFA l\'unité, livraison sous 7 jours.');
    final clients = _jusqua(_clientsParActivite(), 280);
    if (clients.isNotEmpty) consigne.write(' Clients : $clients.');
    final articles = _jusqua(
        Catalogue.depuis(state.documents).map((a) => a.designation.trim()).where((n) => n.isNotEmpty),
        200);
    if (articles.isNotEmpty) consigne.write(' Articles : $articles.');
    return consigne.toString();
  }

  /// Relit la transcription [brut] de Whisper et corrige ses erreurs de
  /// reconnaissance, sans reformuler. Une réponse vide ou trop différente
  /// (l'IA aurait réécrit ou résumé) est écartée au profit de [brut].
  Future<String> corrigerDictee(String brut) async {
    final clients = _clientsParActivite().take(300).join(' | ');
    final articles = Catalogue.depuis(state.documents)
        .take(300)
        .map((a) => a.designation.trim())
        .where((n) => n.isNotEmpty)
        .join(' | ');
    final rep = await api.envoyer(
      temperature: 0,
      system: 'Tu relis la transcription automatique d\'une dictée vocale du manager de '
          '$_entreprise (Côte d\'Ivoire) : description d\'une proforma, d\'une facture, '
          'd\'un bon de livraison ou d\'une note. La reconnaissance vocale fait des erreurs ; '
          'corrige UNIQUEMENT celles-ci :\n'
          '- mots mal entendus, qui n\'ont pas de sens dans le contexte (remplace-les par '
          'le mot qui se prononce de façon proche et qui a du sens) ;\n'
          '- noms de clients et d\'articles : quand un mot se prononce comme un nom des '
          'listes fournies, écris-le exactement comme dans la liste ;\n'
          '- TOUS les nombres (quantités, prix, montants, délais, dates) s\'écrivent en '
          'chiffres, avec une espace entre les milliers : « dix ordinateurs » devient '
          '« 10 ordinateurs », « quatre cent mille francs » devient « 400 000 francs », '
          '« trente jours » devient « 30 jours » ;\n'
          '- ponctuation et majuscules.\n'
          'Ne reformule pas, ne résume pas, ne complète pas : garde les mêmes mots, dans le '
          'même ordre, sans rien ajouter ni retirer. Si un passage reste incompréhensible, '
          'laisse-le tel quel. Réponds uniquement par le texte corrigé, sans guillemets ni '
          'commentaire.',
      messages: [
        {
          'role': 'user',
          'content': 'Clients connus : ${clients.isEmpty ? '(aucun)' : clients}\n'
              'Articles déjà vendus : ${articles.isEmpty ? '(aucun)' : articles}\n\n'
              'Transcription à corriger :\n$brut',
        },
      ],
    );
    return garderCorrection(brut, ClientIa.texte(rep));
  }

  /// [corrige] si c'est bien une relecture de [brut], sinon [brut].
  static String garderCorrection(String brut, String corrige) {
    var t = corrige.trim();
    // Guillemets ou balises ajoutés autour du texte malgré la consigne.
    t = t.replaceFirst(RegExp(r'^(transcription corrigée\s*:\s*)', caseSensitive: false), '');
    final guillemets = RegExp(r'^[«"“]\s*([\s\S]*?)\s*[»"”]$').firstMatch(t);
    if (guillemets != null) t = guillemets.group(1)!.trim();
    if (t.isEmpty) return brut;
    final rapport = t.length / brut.length;
    if (rapport < 0.7 || rapport > 1.4) return brut;
    return t;
  }

  // ── 1. Proforma à partir d'un texte (tapé ou dicté) ou d'une image ──
  /// [texte] : la description du manager, tapée ou dictée. [image] : photo
  /// ou capture d'un bon de commande, d'une liste manuscrite, d'un devis…
  /// L'un des deux au moins est fourni ; avec les deux, le texte précise
  /// l'image.
  Future<ProformaProposee> proposerProforma(String texte,
      {List<int>? image, String typeMime = 'image/jpeg'}) async {
    final catalogue = Catalogue.depuis(state.documents).take(200).toList();
    final clients = state.clients.take(300).map((c) => c.name).toList();
    final contexte = StringBuffer()
      ..writeln('Clients connus :')
      ..writeln(clients.isEmpty ? '(aucun)' : clients.join(' | '))
      ..writeln()
      ..writeln('Catalogue (désignation => dernier prix unitaire en FCFA) :');
    for (final a in catalogue) {
      contexte.writeln('${a.designation} => ${a.dernierPrix.round()}');
    }
    if (catalogue.isEmpty) contexte.writeln('(vide)');
    contexte.writeln();
    if (texte.trim().isNotEmpty) {
      contexte
        ..writeln(image == null ? 'Demande du manager :' : 'Précisions du manager sur le document joint :')
        ..writeln(texte.trim());
    } else {
      contexte.writeln('Prépare la proforma à partir du document joint.');
    }

    final rep = await _envoyer(
      image: image,
      system: 'Tu prépares des brouillons de proformas pour $_entreprise, '
          'une entreprise de Côte d\'Ivoire. Les montants sont en FCFA, sans '
          'taxe, sans décimales. La demande vient d\'un texte tapé ou dicté '
          '(parfois sans ponctuation), ou d\'une image : bon de commande, '
          'liste manuscrite, devis, capture de message. Règles :\n'
          '- Ne refuse JAMAIS faute d\'information : prépare toujours un '
          'brouillon complet et utilisable tel quel. Pour chaque information '
          'manquante, mets la valeur la plus vraisemblable (voir ci-dessous) '
          'ET pose la question dans « questions ». Le manager peut ne pas '
          'répondre : le brouillon doit alors rester sensé.\n'
          '- Lignes : une par article ou prestation demandé. Si la demande '
          'nomme un type de travaux sans détailler (« installer la '
          'vidéosurveillance »), propose les lignes habituelles pour ce '
          'travail (matériel, accessoires, main-d\'œuvre), en t\'appuyant de '
          'préférence sur les articles du catalogue.\n'
          '- Quantité (entière) : celle demandée ; sinon une quantité cohérente '
          'avec le reste de la demande (un enregistreur pour les caméras, une '
          'pose forfaitaire, le câble en rapport avec le nombre de points…) ; '
          'sinon 1.\n'
          '- Prix unitaire : celui écrit dans la demande ou sur le document '
          's\'il y figure ; sinon celui du catalogue si l\'article y figure '
          '(même formulé autrement) ou celui d\'un article très proche du '
          'catalogue ; sinon une estimation du prix courant en Côte d\'Ivoire, '
          'arrondie, avec « prix_estime » à true. « prix_estime » est false '
          'pour un prix donné ou repris du catalogue. 0 seulement si aucune '
          'estimation raisonnable n\'est possible.\n'
          '- Client : reprends exactement le nom d\'un client connu s\'il '
          'correspond, sinon le nom tel que donné, sinon une chaîne vide '
          '(ne devine jamais un client). Adresse du client : celle donnée ou '
          'lisible, sinon chaîne vide.\n'
          '- Objet : une courte phrase, déduite de la demande.\n'
          '- Questions : au plus 5 questions courtes au manager, une par '
          'information manquante ou supposée (quantité, marque ou modèle, '
          'détail d\'un article, délai…), en citant la valeur retenue par '
          'défaut, par exemple « Combien de caméras ? (4 retenues) ». Chaque '
          'question porte sur une information DIFFÉRENTE. Aucune question sur '
          'le nom ni l\'adresse du client (l\'application les demande elle-même), '
          'ni sur un prix (un prix estimé est déjà signalé). Liste vide si rien '
          'ne manque.\n'
          '- Remarques : ce que le manager doit vérifier (lignes ou quantités '
          'supposées, passage illisible). Chaîne vide si rien.',
      messages: [
        {
          'role': 'user',
          'content': image == null
              ? contexte.toString()
              : [
                  _image(image, typeMime),
                  {'type': 'text', 'text': contexte.toString()},
                ],
        },
      ],
      schema: {
        'type': 'object',
        'properties': {
          'client': {'type': 'string'},
          'adresse_client': {'type': 'string'},
          'objet': {'type': 'string'},
          'lignes': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'designation': {'type': 'string'},
                'quantite': {'type': 'integer'},
                'prix_unitaire': {'type': 'number'},
                'prix_estime': {'type': 'boolean'},
              },
              'required': ['designation', 'quantite', 'prix_unitaire', 'prix_estime'],
              'additionalProperties': false,
            },
          },
          'questions': {'type': 'array', 'items': {'type': 'string'}},
          'remarques': {'type': 'string'},
        },
        'required': ['client', 'adresse_client', 'objet', 'lignes', 'questions', 'remarques'],
        'additionalProperties': false,
      },
    );
    final j = _lire(rep);
    final nom = (j['client'] as String? ?? '').trim();
    final client = _clientConnu(nom);
    final lignes = <LineItem>[];
    final estimes = <int>[];
    for (final l in (j['lignes'] as List? ?? const [])) {
      if (l is! Map) continue;
      final designation = (l['designation'] as String? ?? '').trim();
      if (designation.isEmpty) continue;
      final qte = (l['quantite'] as num? ?? 1).round();
      final pu = (l['prix_unitaire'] as num? ?? 0).toDouble();
      if (pu > 0 && l['prix_estime'] == true) estimes.add(lignes.length);
      lignes.add(LineItem(
        ref: (lignes.length + 1).toString().padLeft(2, '0'),
        designation: designation, qte: qte < 1 ? 1 : qte, pu: pu < 0 ? 0 : pu.roundToDouble(),
      ));
    }
    final questions = _questions(j);
    final adresseLue = (j['adresse_client'] as String? ?? '').trim();
    final proposee = ProformaProposee(
      client: client?.name ?? nom,
      clientId: client?.id,
      // L'adresse enregistrée du client prime sur celle que l'IA a lue.
      clientAdresse: (client?.address ?? '').isNotEmpty ? client!.address : adresseLue,
      objet: (j['objet'] as String? ?? '').trim(),
      lignes: lignes,
      remarques: (j['remarques'] as String? ?? '').trim(),
      // Le nom et l'adresse du client ont leurs propres champs dans
      // « Compléter la proforma » : les questions de l'IA à leur sujet les
      // feraient demander deux fois.
      questions: questionsHorsClient(questions),
      prixEstimes: estimes,
    );
    if (lignes.isEmpty) {
      // Rien à mettre dans la proforma : on demande au lieu d'échouer, en
      // gardant le client et l'objet si le manager ne veut pas répondre.
      throw IaQuestion(
          questions.isNotEmpty
              ? questions.join('\n')
              : image == null
                  ? 'Quels articles ou prestations faut-il mettre dans la proforma '
                    '(désignation, quantité, et prix si vous le connaissez) ?'
                  : "Je n'ai reconnu aucun article sur l'image. Quels articles faut-il "
                    'mettre dans la proforma (désignation, quantité, prix) ?',
          brouillon: proposee);
    }
    return proposee;
  }

  /// Envoi commun aux fonctions qui peuvent joindre une image : un refus
  /// du fournisseur alors qu'une image est jointe vient presque toujours
  /// d'un modèle qui ne lit pas les images — on le dit en clair.
  Future<Map<String, dynamic>> _envoyer({
    required List<int>? image,
    required String system,
    required List<Map<String, dynamic>> messages,
    required Map<String, dynamic> schema,
  }) async {
    final cible = image == null ? api : (apiImage ?? api);
    try {
      return await cible.envoyer(system: system, messages: messages, schema: schema);
    } on IaRequeteRefusee catch (e) {
      if (image == null) rethrow;
      throw IaException(
          'Le modèle « ${cible.modele} » a refusé l\'image : il ne lit sans doute pas '
          'les images. Dans Paramètres → IA, rubrique « Images », choisissez un '
          'modèle qui accepte les images (dit « vision » ou « multimodal »), ou '
          'décrivez la demande en texte.${e.detail.isEmpty ? '' : '\nDétail du fournisseur : ${e.detail}'}');
    }
  }

  /// La réponse JSON, ou — si le modèle a répondu par une phrase au lieu
  /// du brouillon demandé (souvent pour réclamer une information) — sa
  /// phrase, transmise au manager comme une question.
  static Map<String, dynamic> _lire(Map<String, dynamic> rep) {
    try {
      return ClientIa.json(rep);
    } on IaException {
      final t = ClientIa.texte(rep);
      if (t.isNotEmpty && t.length <= 1500) throw IaQuestion(t);
      rethrow;
    }
  }

  /// [questions] sans celles qui demandent le nom ou l'adresse du client
  /// (« Pour quel client ? », « Quelle est l'adresse du client ? »…), ni les
  /// doublons.
  static List<String> questionsHorsClient(List<String> questions) {
    // Limites de mot tenant compte des lettres accentuées (`\b` de Dart ne
    // connaît que l'ASCII).
    const d = r"(?<![\p{L}\p{N}])";
    const f = r"(?![\p{L}\p{N}])";
    RegExp motif(String m) => RegExp(m, caseSensitive: false, unicode: true);
    final surLeClient = [
      motif("$d(nom|adresse|identité|raison sociale|coordonnées|localisation|situé|situe|"
          "domicilié|siège)$f.{0,40}${d}client"),
      motif("${d}client$f.{0,25}$d(nom|adresse|s'appelle|appelé|situé|où)$f"),
      motif("$d(quel|quelle|quels)\\s+(est\\s+(le|la|l')\\s*)?(client|société|entreprise|destinataire)$f"),
      motif("$d(pour|à|a)\\s+qui$f"),
      motif("${d}pour\\s+(quel|quelle)\\s+(client|société|entreprise)$f"),
      motif(r"^\s*(client|adresse)\s*[?:(]"),
      motif("${d}adresse$f"),
    ];
    final vues = <String>{};
    return [
      for (final q in questions)
        if (!surLeClient.any((r) => r.hasMatch(q)) && vues.add(Catalogue.normaliser(q))) q,
    ];
  }

  static List<String> _questions(Map<String, dynamic> j) => [
        for (final q in (j['questions'] as List? ?? const []))
          if (q is String && q.trim().isNotEmpty) q.trim(),
      ].take(5).toList();

  // ── 1 bis. Projet à partir d'un texte ou d'une image ────
  Future<ProjetPropose> proposerProjet(String texte,
      {List<int>? image, String typeMime = 'image/jpeg', DateTime? maintenant}) async {
    final now = _auJour(maintenant ?? DateTime.now());
    final clients = state.clients.take(300).map((c) => c.name).toList();
    final types = state.suggestionsTypeProjet();
    final contexte = StringBuffer()
      ..writeln('Date du jour : ${_iso(now)}')
      ..writeln('Clients connus :')
      ..writeln(clients.isEmpty ? '(aucun)' : clients.join(' | '))
      ..writeln('Types de projet déjà utilisés : ${types.isEmpty ? '(aucun)' : types.join(' | ')}')
      ..writeln();
    if (texte.trim().isNotEmpty) {
      contexte
        ..writeln(image == null ? 'Description du manager :' : 'Précisions du manager sur le document joint :')
        ..writeln(texte.trim());
    } else {
      contexte.writeln('Prépare le projet à partir du document joint.');
    }

    final rep = await _envoyer(
      image: image,
      system: 'Tu prépares des fiches projet pour $_entreprise (Côte '
          'd\'Ivoire). La description vient d\'un texte tapé ou dicté, ou '
          'd\'une image (cahier des charges, bon de commande, planning, notes). '
          'Règles :\n'
          '- Ne refuse JAMAIS faute d\'information : prépare toujours une '
          'fiche complète et utilisable telle quelle. Pour chaque information '
          'manquante, mets la valeur la plus vraisemblable ET pose la question '
          'dans « questions ». Le manager peut ne pas répondre : la fiche doit '
          'alors rester sensée.\n'
          '- Nom : court et parlant, par exemple « Vidéosurveillance — Groupe Alpha ».\n'
          '- Client : reprends exactement le nom d\'un client connu s\'il '
          'correspond, sinon le nom tel que donné ; chaîne vide pour un projet interne.\n'
          '- Type : de préférence un type déjà utilisé s\'il convient, sinon une courte étiquette.\n'
          '- Dates au format AAAA-MM-JJ. Début : celui indiqué, sinon la date '
          'du jour. Fin prévue : celle indiquée ou déduite d\'une durée '
          '(« en trois semaines ») ; sinon une durée habituelle pour ce type '
          'de travaux et cette ampleur, comptée depuis le début.\n'
          '- Mode d\'avancement : « jalons » si des étapes datées ou nommées '
          'sont décrites, « duree » pour une prestation qui court sur une '
          'période (maintenance, location), « quantites » pour une livraison '
          'ou installation de matériel, « manuel » seulement si rien d\'autre ne convient.\n'
          '- Jalons : les étapes décrites, dans l\'ordre, avec leur date prévue '
          '(AAAA-MM-JJ). Si aucune étape n\'est décrite pour un travail qui en '
          'comporte habituellement (installation, câblage, déploiement…), '
          'propose les étapes usuelles de ce travail, réparties entre le début '
          'et la fin prévue (le mode d\'avancement suit la règle ci-dessus).\n'
          '- Questions : au plus 5 questions courtes au manager sur ce qui '
          'manque ou a été supposé (dates, client, étapes), en citant la '
          'valeur retenue, par exemple « Date de fin ? (20/12 retenue) ». '
          'Liste vide si rien.\n'
          '- Remarques : ce que le manager doit vérifier (dates ou étapes '
          'supposées, client nouveau, passage illisible). Chaîne vide si rien.',
      messages: [
        {
          'role': 'user',
          'content': image == null
              ? contexte.toString()
              : [
                  _image(image, typeMime),
                  {'type': 'text', 'text': contexte.toString()},
                ],
        },
      ],
      schema: {
        'type': 'object',
        'properties': {
          'nom': {'type': 'string'},
          'client': {'type': 'string'},
          'type': {'type': 'string'},
          'debut': {'type': 'string'},
          'fin_prevue': {'type': 'string'},
          'mode': {'type': 'string', 'enum': ['quantites', 'jalons', 'duree', 'manuel']},
          'jalons': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'nom': {'type': 'string'},
                'date_prevue': {'type': 'string'},
              },
              'required': ['nom', 'date_prevue'],
              'additionalProperties': false,
            },
          },
          'questions': {'type': 'array', 'items': {'type': 'string'}},
          'remarques': {'type': 'string'},
        },
        'required': ['nom', 'client', 'type', 'debut', 'fin_prevue', 'mode', 'jalons', 'questions', 'remarques'],
        'additionalProperties': false,
      },
    );
    final j = _lire(rep);
    final questions = _questions(j);
    final nom = (j['nom'] as String? ?? '').trim();
    final nomClient = (j['client'] as String? ?? '').trim();
    final client = _clientConnu(nomClient);

    // Dates : jamais de période négative (le formulaire la refuserait), et
    // une fin par défaut à 30 jours comme pour une saisie manuelle.
    final debut = _jour(j['debut']) ?? now;
    var fin = _jour(j['fin_prevue']);
    final finSupposee = fin == null || fin.isBefore(debut);
    if (finSupposee) fin = debut.add(const Duration(days: 30));
    final jalons = <Jalon>[];
    for (final x in (j['jalons'] as List? ?? const [])) {
      if (x is! Map) continue;
      final n = (x['nom'] as String? ?? '').trim();
      if (n.isEmpty) continue;
      var d = _jour(x['date_prevue']) ?? fin!;
      if (d.isBefore(debut)) d = debut;
      if (d.isAfter(fin!)) fin = d;
      jalons.add(Jalon(nom: n, prevue: d));
    }
    final mode = ModeAvancement.values.firstWhere(
        (m) => m.name == j['mode'], orElse: () => ModeAvancement.quantites);
    final remarques = [
      (j['remarques'] as String? ?? '').trim(),
      if (finSupposee && !(j['remarques'] as String? ?? '').contains('fin'))
        'Fin prévue supposée à 30 jours.',
      if (client == null && nomClient.isNotEmpty)
        'Client « $nomClient » absent de vos clients : projet enregistré comme interne, '
            'ajoutez d\'abord le client pour l\'y rattacher.',
    ].where((r) => r.isNotEmpty).join(' ');
    final propose = ProjetPropose(
      nom: nom,
      type: (j['type'] as String? ?? '').trim(),
      clientId: client?.id,
      client: client?.name ?? '',
      debut: debut,
      finPrevue: fin!,
      // « jalons » sans aucun jalon ne mesurerait rien.
      mode: mode == ModeAvancement.jalons && jalons.isEmpty ? ModeAvancement.quantites : mode,
      jalons: jalons,
      remarques: remarques,
      questions: questions,
    );
    if (nom.isEmpty) {
      throw IaQuestion(
          questions.isNotEmpty
              ? questions.join('\n')
              : 'De quel projet s\'agit-il : ce qu\'il faut réaliser, pour quel client, et quand ?',
          brouillon: propose);
    }
    return propose;
  }

  Client? _clientConnu(String nom) {
    if (nom.isEmpty) return null;
    for (final c in state.clients) {
      if (Catalogue.normaliser(c.name) == Catalogue.normaliser(nom)) return c;
    }
    return null;
  }

  static Map<String, dynamic> _image(List<int> octets, String typeMime) => {
        'type': 'image_url',
        'image_url': {'url': 'data:$typeMime;base64,${base64Encode(octets)}'},
      };

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Une date AAAA-MM-JJ (ou JJ/MM/AAAA), au jour, ou `null`.
  static DateTime? _jour(Object? v) {
    if (v is! String || v.trim().isEmpty) return null;
    final d = DateTime.tryParse(v.trim()) ?? Comptabilite.parseJour(v.trim());
    return d == null ? null : _auJour(d);
  }

  static DateTime _auJour(DateTime d) => DateTime(d.year, d.month, d.day);

  // ── 2. Reçu fournisseur en photo ───────────────────────
  Future<RecuLu> lireRecu(List<int> octets, String typeMime) async {
    final rep = await _envoyer(
      image: octets,
      system: 'Tu lis des reçus et factures de fournisseurs pour la '
          'comptabilité de $_entreprise (Côte d\'Ivoire, FCFA). Relève '
          'uniquement ce qui est écrit sur le document. Montant : le total '
          'payé TTC, en nombre sans séparateur. Date au format JJ/MM/AAAA, ou '
          'chaîne vide si illisible. Référence : numéro de facture ou de reçu, '
          'ou chaîne vide. Description : quelques mots sur ce qui a été acheté. '
          'Montant 0 si le document est illisible.',
      messages: [
        {
          'role': 'user',
          'content': [
            _image(octets, typeMime),
            {'type': 'text', 'text': 'Relève les informations de ce reçu.'},
          ],
        },
      ],
      schema: {
        'type': 'object',
        'properties': {
          'fournisseur': {'type': 'string'},
          'montant': {'type': 'number'},
          'date': {'type': 'string'},
          'reference': {'type': 'string'},
          'description': {'type': 'string'},
          'categorie': {'type': 'string', 'enum': kCategoriesDepense},
        },
        'required': ['fournisseur', 'montant', 'date', 'reference', 'description', 'categorie'],
        'additionalProperties': false,
      },
    );
    final j = ClientIa.json(rep);
    final cat = j['categorie'] as String? ?? 'Autres';
    return RecuLu(
      fournisseur: (j['fournisseur'] as String? ?? '').trim(),
      montant: ((j['montant'] as num?) ?? 0).toDouble().roundToDouble(),
      date: Comptabilite.parseJour((j['date'] as String? ?? '').trim()),
      reference: (j['reference'] as String? ?? '').trim(),
      description: (j['description'] as String? ?? '').trim(),
      categorie: kCategoriesDepense.contains(cat) ? cat : 'Autres',
    );
  }

  // ── 3. Questions sur les données ───────────────────────
  static const _definitions = <Map<String, dynamic>>[
    {
      'name': 'rechercher_clients',
      'description': 'Liste les clients dont le nom, le contact, le téléphone ou '
          "l'e-mail contient le texte donné (texte vide = tous les clients).",
      'parameters': {
        'type': 'object',
        'properties': {'texte': {'type': 'string'}},
      },
    },
    {
      'name': 'encaissements_par_client',
      'description': 'Sommes réellement encaissées (base caisse) par client sur '
          'une période. Sans client_id : tous les clients, du plus gros au plus '
          'petit. Dates au format AAAA-MM-JJ, facultatives (défaut : depuis toujours).',
      'parameters': {
        'type': 'object',
        'properties': {
          'client_id': {'type': 'integer'},
          'debut': {'type': 'string'},
          'fin': {'type': 'string'},
        },
      },
    },
    {
      'name': 'bilan_periode',
      'description': 'Revenu, dépenses, bénéfice, dîme et dépenses par catégorie '
          'entre deux dates (AAAA-MM-JJ, bornes incluses), en base caisse. '
          'Donne aussi le total des créances encore dues aujourd\'hui.',
      'parameters': {
        'type': 'object',
        'properties': {'debut': {'type': 'string'}, 'fin': {'type': 'string'}},
        'required': ['debut', 'fin'],
      },
    },
    {
      'name': 'engagements',
      'description': 'Créances (sens entrant : ce que les clients doivent) ou '
          'dettes (sens sortant : ce que l\'entreprise doit), avec reste dû, '
          'échéance et retard. filtre : en_retard, en_cours ou tous.',
      'parameters': {
        'type': 'object',
        'properties': {
          'sens': {'type': 'string', 'enum': ['entrant', 'sortant']},
          'filtre': {'type': 'string', 'enum': ['en_retard', 'en_cours', 'tous']},
        },
        'required': ['sens', 'filtre'],
      },
    },
    {
      'name': 'projets',
      'description': 'Projets avec statut, avancement physique et financier, '
          'fin prévue, montants attendu / encaissé / dépensé et retards. '
          'filtre : en_retard, actifs (non terminés, non annulés) ou tous.',
      'parameters': {
        'type': 'object',
        'properties': {'filtre': {'type': 'string', 'enum': ['en_retard', 'actifs', 'tous']}},
        'required': ['filtre'],
      },
    },
    {
      'name': 'documents',
      'description': 'Proformas, factures ou bons de livraison (type), filtrés '
          'par texte (numéro, client, objet) et statut (cours, validee, annulee). '
          'Au plus 40 résultats, les plus récents d\'abord.',
      'parameters': {
        'type': 'object',
        'properties': {
          'type': {'type': 'string', 'enum': ['proforma', 'facture', 'bl']},
          'texte': {'type': 'string'},
          'statut': {'type': 'string', 'enum': ['cours', 'validee', 'annulee']},
        },
        'required': ['type'],
      },
    },
  ];

  /// Les outils au format attendu par l'API (`type: function`).
  static final _outils = <Map<String, dynamic>>[
    for (final d in _definitions) {'type': 'function', 'function': d},
  ];

  /// Une question du manager. [historique] est la conversation au format
  /// de l'API ; elle est complétée sur place (question, consultations,
  /// réponse) pour que la question suivante garde le contexte.
  Future<String> repondre(List<Map<String, dynamic>> historique, String question) async {
    final now = DateTime.now();
    final system = 'Tu es l\'assistant de gestion de $_entreprise (Côte '
        'd\'Ivoire). Tu réponds en français, brièvement, au manager. Les montants '
        'sont en FCFA et la comptabilité est en base caisse (seules les sommes '
        'réellement encaissées ou payées comptent). Pour tout chiffre, consulte '
        'les outils : n\'invente jamais un montant, un client ou une date. Si '
        'les données ne permettent pas de répondre, dis-le. Tu ne peux rien '
        'modifier dans l\'application. Date du jour : ${Fmt.jour(now)}.';

    historique.add({'role': 'user', 'content': question});
    for (var tour = 0; tour < 8; tour++) {
      final rep = await api.envoyer(system: system, messages: historique, tools: _outils);
      final texte = ClientIa.texte(rep);
      final appels = ClientIa.appelsOutils(rep);
      historique.add({
        'role': 'assistant',
        'content': appels.isNotEmpty && texte.isEmpty ? null : texte,
        if (appels.isNotEmpty) 'tool_calls': appels,
      });

      if (appels.isEmpty) {
        return texte.isEmpty ? "Je n'ai pas de réponse à proposer." : texte;
      }
      // Un message `tool` par appel, dans l'ordre des appels.
      for (final a in appels) {
        historique.add(_executer(a['id'] as String,
            (a['function'] as Map)['name'] as String, ClientIa.arguments(a), now));
      }
    }
    return "La question demande trop de consultations. Essayez de la préciser.";
  }

  Map<String, dynamic> _executer(String id, String nom, Map<String, dynamic> e, DateTime now) {
    String contenu;
    try {
      contenu = jsonEncode(outil(nom, e, now));
    } catch (err) {
      contenu = jsonEncode({'erreur': '$err'});
    }
    return {'role': 'tool', 'tool_call_id': id, 'content': contenu};
  }

  static DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;

  /// Exécute un outil en LECTURE seule. Public pour les tests.
  Object outil(String nom, Map<String, dynamic> e, DateTime now) {
    switch (nom) {
      case 'rechercher_clients':
        final q = Catalogue.normaliser(e['texte'] as String? ?? '');
        return [
          for (final c in state.clients)
            if (q.isEmpty || Catalogue.normaliser('${c.name} ${c.contact} ${c.phone} ${c.email}').contains(q))
              {'id': c.id, 'nom': c.name, 'contact': c.contact, 'telephone': c.phone, 'email': c.email},
        ].take(50).toList();

      case 'encaissements_par_client':
        final debut = _date(e['debut']) ?? DateTime(2000);
        final fin = _date(e['fin']) ?? now;
        final cible = e['client_id'] as int?;
        final parClient = <String, double>{};
        for (final g in state.engagements.where((g) => g.estEntrant)) {
          if (cible != null && g.clientId != cible) continue;
          for (final r in g.reglements) {
            if (!Comptabilite.dansPeriode(r.date, debut, fin)) continue;
            parClient[g.tiers] = (parClient[g.tiers] ?? 0) + r.montant;
          }
        }
        final tri = parClient.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        return {
          'periode': '${Fmt.jour(debut)} – ${Fmt.jour(fin)}',
          'clients': [for (final t in tri.take(30)) {'client': t.key, 'encaisse': t.value.round()}],
          'total': tri.fold(0.0, (s, t) => s + t.value).round(),
        };

      case 'bilan_periode':
        final debut = _date(e['debut']);
        final fin = _date(e['fin']);
        if (debut == null || fin == null) throw 'dates attendues au format AAAA-MM-JJ';
        final r = Comptabilite.rapport(debut: debut, fin: fin, engagements: state.engagements);
        return {
          'revenu': r.revenu.round(), 'depenses': r.depenses.round(),
          'benefice': r.benefice.round(), 'dime': r.dime.round(),
          'depenses_par_categorie': r.depensesParCategorie.map((k, v) => MapEntry(k, v.round())),
          'creances_encore_dues_aujourdhui': r.creancesEnCours.round(),
          'nombre_de_mouvements': r.mouvements.length,
        };

      case 'engagements':
        final entrant = e['sens'] != 'sortant';
        final filtre = e['filtre'] as String? ?? 'en_cours';
        return [
          for (final g in state.engagements)
            if (g.estEntrant == entrant &&
                (filtre == 'tous' ||
                    (filtre == 'en_cours' && !g.solde && !g.annule) ||
                    (filtre == 'en_retard' && g.enRetard(now))))
              {
                'tiers': g.tiers, 'description': g.description,
                'piece': g.documentNumero, 'montant': g.montant.round(),
                'regle': g.regle.round(), 'reste': g.reste.round(),
                'echeance': Fmt.jour(g.echeance),
                'jours_de_retard': g.enRetard(now) ? Relance.joursRetard(g, now) : 0,
                'annule': g.annule,
              },
        ].take(60).toList();

      case 'projets':
        final filtre = e['filtre'] as String? ?? 'actifs';
        final res = <Map<String, dynamic>>[];
        for (final p in state.projets) {
          final a = state.avancementProjet(p.id, now: now);
          final garder = switch (filtre) {
            'en_retard' => a.enRetardLivraison || a.enRetardPaiement,
            'actifs' => a.statut != StatutProjet.termine && a.statut != StatutProjet.annule,
            _ => true,
          };
          if (!garder) continue;
          res.add({
            'nom': p.nom, 'client': p.client, 'statut': a.statut.libelle,
            'avancement_physique_pct': (a.physique * 100).round(),
            'avancement_financier_pct': (a.financier * 100).round(),
            'fin_prevue': Fmt.jour(p.finPrevue),
            'attendu': a.montantAttendu.round(), 'encaisse': a.montantEncaisse.round(),
            'depense': a.montantDepense.round(), 'marge': a.marge.round(),
            'retard_livraison': a.enRetardLivraison, 'retard_paiement': a.enRetardPaiement,
          });
        }
        return res.take(60).toList();

      case 'documents':
        final type = e['type'] as String? ?? 'proforma';
        final q = Catalogue.normaliser(e['texte'] as String? ?? '');
        final statut = e['statut'] as String?;
        return [
          for (final d in (state.documents[type] ?? const <DocumentItem>[]).reversed)
            if ((statut == null || d.statut == statut) &&
                (q.isEmpty || Catalogue.normaliser('${d.numero} ${d.client} ${d.objet}').contains(q)))
              {
                'numero': d.numero, 'date': d.date, 'client': d.client,
                'objet': d.objet, 'montant': d.montant.round(), 'statut': d.statut,
              },
        ].take(40).toList();
    }
    throw 'outil inconnu : $nom';
  }

  // ── 4. Relance rédigée ─────────────────────────────────
  Future<String> redigerRelance(Engagement e, {required String canal}) async {
    final now = DateTime.now();
    final client = e.clientId == null
        ? null
        : state.clients.where((c) => c.id == e.clientId).firstOrNull;
    // Historique du client : ses autres créances, pour adapter le ton (bon
    // payeur ponctuellement en retard, ou retards répétés).
    final autres = state.engagements
        .where((g) => g.estEntrant && g.id != e.id &&
            Catalogue.normaliser(g.tiers) == Catalogue.normaliser(e.tiers))
        .toList();
    final payeesALHeure = autres.where((g) => g.solde && g.reglements.isNotEmpty &&
        !g.reglements.last.date.isAfter(g.echeance.add(const Duration(days: 1)))).length;
    final rep = await api.envoyer(
      system: 'Tu rédiges des relances de paiement courtoises et fermes au nom '
          'de $_entreprise (Côte d\'Ivoire). Vouvoiement, français simple, '
          'aucun chiffre ni date qui ne figure pas dans les informations '
          'données. Réponds uniquement par le message, sans commentaire.',
      messages: [
        {
          'role': 'user',
          'content': 'Canal : ${canal == 'whatsapp' ? 'WhatsApp (court, 4 à 6 lignes)' : 'e-mail (sans ligne d\'objet)'}\n'
              'Client : ${e.tiers}${client != null && client.contact.isNotEmpty ? ' (contact : ${client.contact})' : ''}\n'
              'Pièce : ${e.documentNumero ?? 'aucune'}\n'
              'Objet : ${e.description.isEmpty ? 'non précisé' : e.description}\n'
              'Reste dû : ${Fmt.money(e.reste)} sur ${Fmt.money(e.montant)}\n'
              'Échéance : ${Fmt.jour(e.echeance)} (${Relance.joursRetard(e, now)} jours de retard)\n'
              'Historique : ${autres.length} autre(s) créance(s), dont $payeesALHeure réglée(s) à temps.\n'
              'Signature : $_entreprise${state.settings.tel.isNotEmpty ? ' — ${state.settings.tel}' : ''}',
        },
      ],
    );
    final t = ClientIa.texte(rep);
    if (t.isEmpty) throw const IaException("L'IA n'a pas rédigé de message.");
    return t;
  }

  // ── 5. Synthèse du lundi ───────────────────────────────
  Future<String> redigerSynthese(SyntheseHebdo s) async {
    final rep = await api.envoyer(
      system: 'Tu rédiges la synthèse hebdomadaire du manager de $_entreprise. '
          'À partir des seuls chiffres fournis, écris 4 à 8 phrases en français : '
          'd\'abord l\'essentiel de la semaine écoulée, puis les priorités de '
          'la semaine (relances, paiements, projets), puis les points à vérifier. '
          'N\'ajoute aucun chiffre qui ne figure pas dans les données.',
      messages: [{'role': 'user', 'content': s.texte(DateTime.now())}],
    );
    return ClientIa.texte(rep);
  }

  // ── 6. Note dictée → tâches et notes ───────────────────
  Future<(List<TacheProposee>, List<NoteProposee>)> structurerNote(String dictee) async {
    final rep = await api.envoyer(
      system: 'Le manager a dicté une note sur le terrain (texte brut, parfois '
          'sans ponctuation). Sépare les actions à faire (tâches courtes, à '
          "l'infinitif, priorité haute si urgent ou daté d'aujourd'hui/demain, "
          'basse si "un jour", sinon normale) des informations à garder '
          '(notes avec un titre court). Ne perds aucune information, n\'en '
          'invente aucune.',
      messages: [{'role': 'user', 'content': dictee}],
      schema: {
        'type': 'object',
        'properties': {
          'taches': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {
                'titre': {'type': 'string'},
                'priorite': {'type': 'string', 'enum': ['haute', 'normale', 'basse']},
              },
              'required': ['titre', 'priorite'],
              'additionalProperties': false,
            },
          },
          'notes': {
            'type': 'array',
            'items': {
              'type': 'object',
              'properties': {'titre': {'type': 'string'}, 'contenu': {'type': 'string'}},
              'required': ['titre', 'contenu'],
              'additionalProperties': false,
            },
          },
        },
        'required': ['taches', 'notes'],
        'additionalProperties': false,
      },
    );
    final j = ClientIa.json(rep);
    return (
      [
        for (final t in (j['taches'] as List? ?? const []))
          if (((t as Map)['titre'] as String? ?? '').trim().isNotEmpty)
            TacheProposee((t['titre'] as String).trim(), t['priorite'] as String? ?? 'normale'),
      ],
      [
        for (final n in (j['notes'] as List? ?? const []))
          if (((n as Map)['contenu'] as String? ?? '').trim().isNotEmpty)
            NoteProposee((n['titre'] as String? ?? '').trim(), (n['contenu'] as String).trim()),
      ],
    );
  }

  /// Petit appel de vérification pour le bouton « Tester la clé ».
  Future<void> tester() async {
    await api.envoyer(
      messages: [{'role': 'user', 'content': 'Réponds simplement : OK'}],
    );
  }
}
