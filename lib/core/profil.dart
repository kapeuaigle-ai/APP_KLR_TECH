import 'dart:convert';
import 'package:cryptography/cryptography.dart';

// Pas d'import Flutter ici : l'outil d'administration (`tool/klr_admin.dart`)
// réutilise ce fichier en ligne de commande.

/// Clé publique (Ed25519, base64) qui vérifie les profils d'entreprise.
///
/// La clé privée correspondante reste chez l'administrateur central, hors du
/// dépôt : sans elle, personne ne peut fabriquer ni modifier un profil que
/// l'application accepte. Modifiable uniquement par les tests.
String kClePubliqueProfils = 'EMejFDkD2SaPGETEto6jBfyCihjamMXJs4IpWym+wUA=';

/// Format des fichiers `.klrprofil`.
const kFormatProfil = 'klr-profil-1';

/// Modules activables par entreprise : identifiant → libellé.
const kModules = <String, String>{
  'projets': 'Projets et planning (Gantt)',
  'assistant': 'Assistant IA',
  'rapports': 'Rapports',
  'synchro': 'Transfert PC ↔ téléphone',
};

/// Réglage de l'IA imposé par l'administrateur. Absent du profil : chaque
/// appareil règle lui-même son fournisseur (Paramètres → IA).
class IaImposee {
  final String adresse, cle, modele;
  final String imageAdresse, imageCle, imageModele;

  const IaImposee({
    required this.adresse, this.cle = '', required this.modele,
    this.imageAdresse = '', this.imageCle = '', this.imageModele = '',
  });

  bool get imageSeparee => imageAdresse.trim().isNotEmpty && imageModele.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
        'adresse': adresse, 'cle': cle, 'modele': modele,
        'imageAdresse': imageAdresse, 'imageCle': imageCle, 'imageModele': imageModele,
      };

  factory IaImposee.fromJson(Map<String, dynamic> j) => IaImposee(
        adresse: _texte(j['adresse']), cle: _texte(j['cle']), modele: _texte(j['modele']),
        imageAdresse: _texte(j['imageAdresse']), imageCle: _texte(j['imageCle']),
        imageModele: _texte(j['imageModele']),
      );
}

/// Licence d'une entreprise cliente, émise et signée par l'administrateur
/// central : modules, durée, réglage de l'IA (imposés), et identité de
/// départ (nom, logo, couleurs…) que le manager peut ensuite modifier.
class ProfilEntreprise {
  /// Identifiant stable de l'entreprise chez l'administrateur (ex. `klr-tech`).
  final String id;
  /// Nom court affiché dans l'application et en tête des documents.
  final String marque;
  /// Raison sociale complète (pied de page légal des documents).
  final String raisonSociale;
  final String adresse, bp, rccm, regime, tel, email;
  /// Logo en PNG/JPG encodé en base64 ; vide = initiales de la marque.
  final String logo;
  /// Préfixe et numéro de départ de la numérotation des documents.
  final String prefixe, numeroDepart;
  final String conditions, garantie;
  /// Palette de départ (ARGB), `null` = celle d'origine.
  final int? couleur, couleurMenu;
  /// Modules inclus (clés de [kModules]).
  final Set<String> modules;
  final IaImposee? ia;
  /// Fin de licence (incluse) ; `null` = sans limite.
  final DateTime? expiration;
  /// Nombre de postes prévus (indicatif tant qu'aucun serveur ne le contrôle).
  final int postes;
  /// Date d'émission : entre deux profils, le plus récent l'emporte.
  final DateTime emisLe;

  const ProfilEntreprise({
    required this.id,
    required this.marque,
    required this.raisonSociale,
    this.adresse = '', this.bp = '', this.rccm = '', this.regime = '',
    this.tel = '', this.email = '',
    this.logo = '',
    required this.prefixe,
    this.numeroDepart = '01',
    this.conditions = '',
    this.garantie = '',
    this.couleur, this.couleurMenu,
    this.modules = const {},
    this.ia,
    this.expiration,
    this.postes = 1,
    required this.emisLe,
  });

  bool module(String m) => modules.contains(m);

  /// État de la licence au [jour] donné.
  StatutLicence statut(DateTime jour) {
    final fin = expiration;
    if (fin == null) return StatutLicence.valide;
    final j = DateTime(jour.year, jour.month, jour.day);
    final f = DateTime(fin.year, fin.month, fin.day);
    if (j.isAfter(f)) return StatutLicence.expiree;
    if (f.difference(j).inDays <= 30) return StatutLicence.bientotExpiree;
    return StatutLicence.valide;
  }

  Map<String, dynamic> toJson() => {
        'id': id, 'marque': marque, 'raisonSociale': raisonSociale,
        'adresse': adresse, 'bp': bp, 'rccm': rccm, 'regime': regime,
        'tel': tel, 'email': email, 'logo': logo,
        'prefixe': prefixe, 'numeroDepart': numeroDepart,
        'conditions': conditions, 'garantie': garantie,
        if (couleur != null) 'couleur': _hex(couleur!),
        if (couleurMenu != null) 'couleurMenu': _hex(couleurMenu!),
        'modules': modules.toList()..sort(),
        if (ia != null) 'ia': ia!.toJson(),
        'expiration': expiration == null ? null : _jour(expiration!),
        'postes': postes,
        'emisLe': emisLe.toUtc().toIso8601String(),
      };

  /// Lecture stricte : un champ obligatoire manquant ou un module inconnu
  /// lève une [FormatException] au message lisible (affiché par l'outil
  /// d'administration avant de signer).
  factory ProfilEntreprise.fromJson(Map<String, dynamic> j) {
    String requis(String k) {
      final v = _texte(j[k]).trim();
      if (v.isEmpty) throw FormatException('Champ obligatoire manquant : « $k »');
      return v;
    }

    final modules = <String>{
      for (final m in (j['modules'] as List? ?? const [])) m.toString(),
    };
    final inconnus = modules.where((m) => !kModules.containsKey(m));
    if (inconnus.isNotEmpty) {
      throw FormatException('Module inconnu : ${inconnus.join(', ')} '
          '(possibles : ${kModules.keys.join(', ')})');
    }
    final exp = _texte(j['expiration']).trim();
    final emis = _texte(j['emisLe']).trim();
    return ProfilEntreprise(
      id: requis('id'),
      marque: requis('marque'),
      raisonSociale: _texte(j['raisonSociale']).trim(),
      adresse: _texte(j['adresse']), bp: _texte(j['bp']), rccm: _texte(j['rccm']),
      regime: _texte(j['regime']), tel: _texte(j['tel']), email: _texte(j['email']),
      logo: _texte(j['logo']),
      prefixe: _texte(j['prefixe']).trim(),
      numeroDepart: _texte(j['numeroDepart']).trim().isEmpty ? '01' : _texte(j['numeroDepart']).trim(),
      conditions: _texte(j['conditions']),
      garantie: _texte(j['garantie']),
      couleur: _couleur(j['couleur'], 'couleur'),
      couleurMenu: _couleur(j['couleurMenu'], 'couleurMenu'),
      modules: modules,
      ia: j['ia'] is Map ? IaImposee.fromJson((j['ia'] as Map).cast<String, dynamic>()) : null,
      expiration: exp.isEmpty ? null : DateTime.parse(exp),
      postes: (j['postes'] as num?)?.toInt() ?? 1,
      emisLe: emis.isEmpty ? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true) : DateTime.parse(emis),
    );
  }

  static String _hex(int c) => '#${(c & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  /// « #RRGGBB » → ARGB opaque ; vide → `null`.
  static int? _couleur(Object? v, String champ) {
    final t = _texte(v).trim().replaceFirst('#', '');
    if (t.isEmpty) return null;
    final n = t.length == 6 ? int.tryParse(t, radix: 16) : null;
    if (n == null) throw FormatException('« $champ » doit être une couleur #RRGGBB');
    return 0xFF000000 | n;
  }

  static String _jour(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

enum StatutLicence { valide, bientotExpiree, expiree }

String _texte(Object? v) => v == null ? '' : v.toString();

/// Profil refusé : fichier abîmé, signature fausse, mauvais format.
class ProfilInvalide implements Exception {
  final String message;
  const ProfilInvalide(this.message);
  @override
  String toString() => message;
}

/// Fichier `.klrprofil` : le profil en JSON (texte exact signé) et sa
/// signature Ed25519. Signer le TEXTE, et non l'objet relu, évite toute
/// ambiguïté d'ordre des clés ou d'espaces.
class ProfilSigne {
  final String donnees;
  final String signature;
  final ProfilEntreprise profil;

  const ProfilSigne._(this.donnees, this.signature, this.profil);

  String versFichier() => const JsonEncoder.withIndent('  ').convert({
        'format': kFormatProfil,
        'donnees': donnees,
        'signature': signature,
      });

  /// Vérifie [brut] (contenu d'un `.klrprofil`) avec [clePublique].
  static Future<ProfilSigne> lire(String brut, {String? clePublique}) async {
    final Map<String, dynamic> enveloppe;
    try {
      enveloppe = jsonDecode(brut) as Map<String, dynamic>;
    } catch (_) {
      throw const ProfilInvalide("Ce fichier n'est pas un profil d'entreprise.");
    }
    if (enveloppe['format'] != kFormatProfil ||
        enveloppe['donnees'] is! String || enveloppe['signature'] is! String) {
      throw const ProfilInvalide("Ce fichier n'est pas un profil d'entreprise valide.");
    }
    final donnees = enveloppe['donnees'] as String;
    final signature = enveloppe['signature'] as String;
    final bool ok;
    try {
      ok = await Ed25519().verify(
        utf8.encode(donnees),
        signature: Signature(base64Decode(signature),
            publicKey: SimplePublicKey(base64Decode(clePublique ?? kClePubliqueProfils),
                type: KeyPairType.ed25519)),
      );
    } catch (_) {
      throw const ProfilInvalide('Signature du profil illisible.');
    }
    if (!ok) {
      throw const ProfilInvalide("Signature invalide : ce profil n'a pas été émis par "
          "votre administrateur, ou il a été modifié.");
    }
    try {
      return ProfilSigne._(donnees, signature,
          ProfilEntreprise.fromJson(jsonDecode(donnees) as Map<String, dynamic>));
    } on FormatException catch (e) {
      throw ProfilInvalide('Profil incomplet : ${e.message}');
    }
  }

  /// Signe [profil] avec la graine privée [graine] (32 octets, base64).
  /// Réservé à l'outil d'administration et aux tests.
  static Future<ProfilSigne> signer(ProfilEntreprise profil, String graine) async {
    final donnees = jsonEncode(profil.toJson());
    final paire = await Ed25519().newKeyPairFromSeed(base64Decode(graine));
    final sig = await Ed25519().sign(utf8.encode(donnees), keyPair: paire);
    return ProfilSigne._(donnees, base64Encode(sig.bytes), profil);
  }

  /// Nouvelle paire de clés : (graine privée, clé publique), en base64.
  static Future<(String, String)> nouvellesCles() async {
    final paire = await Ed25519().newKeyPair();
    final graine = await paire.extractPrivateKeyBytes();
    final pub = await paire.extractPublicKey();
    return (base64Encode(graine), base64Encode(pub.bytes));
  }
}
