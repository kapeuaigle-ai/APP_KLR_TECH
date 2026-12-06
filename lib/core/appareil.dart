import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dossier_donnees.dart';

/// Réglages propres à CET appareil, rangés à part du fichier de données.
///
/// La clé API, le dossier de sauvegarde secondaire et le consentement ne
/// voyagent pas avec les données : ils ne figurent ni dans `klr_data.json`,
/// ni dans les sauvegardes quotidiennes, ni dans un transfert vers le
/// téléphone. Copier ses données à quelqu'un ne lui donne donc jamais la clé
/// qui facture les appels à l'IA.
class ReglagesAppareil {
  /// Adresse de base de l'API d'IA (format « Chat Completions »), par
  /// exemple `https://…/v1`. Vide = IA non configurée.
  String iaAdresse;
  /// Clé API du fournisseur choisi. Peut rester vide pour un serveur local.
  String iaCle;
  /// Nom exact du modèle, tel que l'indique le fournisseur.
  String iaModele;
  /// Le manager a accepté que les données nécessaires à une demande
  /// (clients, montants, lignes…) partent vers le fournisseur d'IA choisi.
  bool iaConsentement;
  /// Les images (photos de proformas, reçus) partent vers un AUTRE
  /// fournisseur/modèle que le texte : beaucoup de modèles peu chers ou
  /// rapides ne lisent pas les images.
  bool iaImageSepare;
  /// Adresse, clé et modèle du fournisseur réservé aux images. Clé vide
  /// avec la même adresse que le fournisseur principal = même clé.
  String iaImageAdresse;
  String iaImageCle;
  String iaImageModele;
  /// Second dossier de sauvegarde quotidienne (clé USB, OneDrive…). Vide =
  /// seulement le dossier de l'application.
  String dossierSauvegarde;
  /// Dernière adresse du PC saisie pour un transfert (côté téléphone).
  String synchroAdresse;
  /// Profil d'entreprise signé (contenu du `.klrprofil` importé). Vérifié à
  /// chaque démarrage : le modifier à la main le rend simplement invalide.
  String profil;

  ReglagesAppareil({
    this.iaAdresse = '',
    this.iaCle = '',
    this.iaModele = '',
    this.iaConsentement = false,
    this.iaImageSepare = false,
    this.iaImageAdresse = '',
    this.iaImageCle = '',
    this.iaImageModele = '',
    this.dossierSauvegarde = '',
    this.synchroAdresse = '',
    this.profil = '',
  });

  /// Adresse renseignée, avec une clé OU un modèle. Une clé suffit : sans
  /// modèle, il est choisi automatiquement au premier envoi
  /// (`ClientIa.assurerModele`). Un modèle sans clé : serveur installé en
  /// local, qui n'en demande pas.
  bool get iaConfiguree =>
      iaAdresse.trim().isNotEmpty && (iaCle.trim().isNotEmpty || iaModele.trim().isNotEmpty);

  /// Vrai quand une demande à l'IA peut partir : l'un OU l'autre des deux
  /// fournisseurs suffit (le seul réglé sert alors à tout).
  bool get iaPrete => (iaConfiguree || iaImageConfiguree) && iaConsentement;

  /// Un fournisseur distinct est choisi ET renseigné (adresse, avec une clé
  /// ou un modèle) pour les images ; sinon elles passent par le principal.
  bool get iaImageConfiguree =>
      iaImageSepare && iaImageAdresse.trim().isNotEmpty &&
      (iaImageCleEffective.trim().isNotEmpty || iaImageModele.trim().isNotEmpty);

  /// Clé effective du fournisseur d'images (voir [iaImageCle]).
  String get iaImageCleEffective =>
      iaImageCle.trim().isEmpty && iaImageAdresse.trim() == iaAdresse.trim() ? iaCle : iaImageCle;

  ReglagesAppareil copie() => ReglagesAppareil(
        iaAdresse: iaAdresse, iaCle: iaCle, iaModele: iaModele,
        iaConsentement: iaConsentement, dossierSauvegarde: dossierSauvegarde,
        synchroAdresse: synchroAdresse, profil: profil, iaImageSepare: iaImageSepare,
        iaImageAdresse: iaImageAdresse, iaImageCle: iaImageCle, iaImageModele: iaImageModele,
      );

  Map<String, dynamic> toJson() => {
        'iaAdresse': iaAdresse, 'iaCle': iaCle, 'iaModele': iaModele,
        'iaConsentement': iaConsentement, 'dossierSauvegarde': dossierSauvegarde,
        'synchroAdresse': synchroAdresse, 'profil': profil, 'iaImageSepare': iaImageSepare,
        'iaImageAdresse': iaImageAdresse, 'iaImageCle': iaImageCle, 'iaImageModele': iaImageModele,
      };

  factory ReglagesAppareil.fromJson(Map<String, dynamic> j) {
    // Ancien format, lié à un seul fournisseur : sans adresse enregistrée,
    // l'autorisation d'envoi (donnée pour ce fournisseur-là) ne vaut pas
    // pour celui qui sera choisi ensuite.
    final ancien = !j.containsKey('iaAdresse');
    return ReglagesAppareil(
      iaAdresse: j['iaAdresse'] as String? ?? '',
      iaCle: j['iaCle'] as String? ?? '',
      iaModele: ancien ? '' : j['iaModele'] as String? ?? '',
      iaConsentement: !ancien && (j['iaConsentement'] as bool? ?? false),
      dossierSauvegarde: j['dossierSauvegarde'] as String? ?? '',
      synchroAdresse: j['synchroAdresse'] as String? ?? '',
      profil: j['profil'] as String? ?? '',
      iaImageSepare: j['iaImageSepare'] as bool? ?? false,
      iaImageAdresse: j['iaImageAdresse'] as String? ?? '',
      iaImageCle: j['iaImageCle'] as String? ?? '',
      iaImageModele: j['iaImageModele'] as String? ?? '',
    );
  }
}

/// Adresses d'API courantes au format « Chat Completions », proposées pour
/// éviter de les recopier. N'importe quelle autre adresse compatible convient.
const kFournisseursIa = <(String, String)>[
  ('OpenAI', 'https://api.openai.com/v1'),
  ('Mistral AI', 'https://api.mistral.ai/v1'),
  ('Google Gemini', 'https://generativelanguage.googleapis.com/v1beta/openai'),
  ('DeepSeek', 'https://api.deepseek.com/v1'),
  ('Groq', 'https://api.groq.com/openai/v1'),
  ('OpenRouter', 'https://openrouter.ai/api/v1'),
  ('Ollama (sur cet ordinateur)', 'http://localhost:11434/v1'),
];

/// Stockage des [ReglagesAppareil]. Interface distincte de `Store` : ce
/// fichier-là ne doit jamais se retrouver dans une sauvegarde de données.
abstract class AppareilStore {
  Future<String?> read();
  void write(String data);
}

class NoopAppareilStore implements AppareilStore {
  const NoopAppareilStore();
  @override
  Future<String?> read() async => null;
  @override
  void write(String data) {}
}

/// `klr_appareil.json`, à côté du fichier de données mais distinct de lui.
class FileAppareilStore implements AppareilStore {
  File? _f;

  Future<File> _file() async {
    if (_f != null) return _f!;
    final dir = await dossierDonnees();
    return _f = File('${dir.path}${Platform.pathSeparator}klr_appareil.json');
  }

  @override
  Future<String?> read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      return await f.readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  void write(String data) {
    final f = _f;
    if (f == null) return; // read() n'a pas encore résolu le chemin
    final tmp = File('${f.path}.tmp');
    tmp.writeAsStringSync(data, flush: true);
    tmp.renameSync(f.path);
  }
}

AppareilStore defaultAppareilStore() =>
    kIsWeb ? const NoopAppareilStore() : FileAppareilStore();

/// Lecture tolérante : un fichier absent ou abîmé donne des réglages vides.
ReglagesAppareil lireReglagesAppareil(String? brut) {
  if (brut == null || brut.isEmpty) return ReglagesAppareil();
  try {
    return ReglagesAppareil.fromJson(jsonDecode(brut) as Map<String, dynamic>);
  } catch (_) {
    return ReglagesAppareil();
  }
}
