import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../core/app_state.dart';
import '../core/catalogue.dart';
import '../core/ia/assistant_ia.dart';
import '../core/ia/client_ia.dart';
import '../core/models.dart';
import '../core/moteur_dictee.dart' show TranscrireAudio;
import '../core/theme.dart';
import '../core/utils.dart';
import '../screens/projets_screen.dart' show ouvrirFormulaireProjet;
import 'common.dart';
import 'dictee_vocale.dart';
import 'responsive.dart';

/// L'assistant IA, ou `null` après avoir expliqué au manager comment
/// l'activer (fournisseur, modèle et consentement dans Paramètres → IA).
AssistantIa? assistantOuInviter(BuildContext context) {
  final state = context.read<AppState>();
  if (!state.moduleActif('assistant')) {
    afficherErreurIa(context, const IaException(
        "L'assistant IA n'est pas inclus dans votre licence. Contactez votre administrateur."));
    return null;
  }
  if (state.iaPrete) return AssistantIa(state);
  if (state.iaParAdministrateur && state.profil!.ia == null) {
    afficherErreurIa(context, const IaException(
        "L'assistant IA n'a pas encore été configuré par votre administrateur. "
        'Contactez-le pour lui transmettre la clé API de votre compte.'));
    return null;
  }
  final nonConfiguree = !state.appareil.iaConfiguree;
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text("Activer l'assistant IA", style: GoogleFonts.dmSans(
          fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
      content: SizedBox(
        width: dialogWidth(ctx, 380),
        child: Text(
          nonConfiguree
              ? "Cette fonction utilise un service d'IA. Choisissez votre "
                'fournisseur, votre clé API et le modèle dans Paramètres → IA '
                "pour l'activer. Le reste de l'application fonctionne sans."
              : "Le service d'IA est configuré, mais l'envoi de données au "
                "fournisseur n'est pas encore autorisé. Cochez l'autorisation "
                'dans Paramètres → IA.',
          style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2, height: 1.5),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text('Plus tard', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
        ),
        TextButton(
          onPressed: () {
            // Ferme aussi le formulaire d'où vient la demande.
            Navigator.of(ctx).popUntil((r) => r.isFirst);
            state.setCreating(false);
            state.ouvrirParametres('IA');
          },
          child: Text('Ouvrir les paramètres', style: GoogleFonts.dmSans(
              fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary)),
        ),
      ],
    ),
  );
  return null;
}

/// Exécute [tache] derrière une boîte d'attente. Une [IaException] est
/// affichée au manager et donne `null`.
Future<T?> avecAttente<T>(BuildContext context, String message, Future<T> Function() tache) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        content: Row(children: [
          const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 16),
          Expanded(child: Text(message, style: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text1))),
        ]),
      ),
    ),
  );
  try {
    final r = await tache();
    nav.pop();
    return r;
  } catch (e) {
    nav.pop();
    if (context.mounted) afficherErreurIa(context, e);
    return null;
  }
}

void afficherErreurIa(BuildContext context, Object e) {
  final msg = e is IaException ? e.message : 'Erreur inattendue : $e';
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(msg, style: const TextStyle(fontSize: 13)),
    backgroundColor: AppColors.red,
    duration: const Duration(seconds: 6),
    behavior: SnackBarBehavior.floating,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    margin: const EdgeInsets.all(16),
  ));
}

/// Bandeau « proposé par l'IA, à vérifier ».
class BandeauIa extends StatelessWidget {
  final String texte;
  const BandeauIa(this.texte, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.purpleBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.purple.withValues(alpha: 0.25)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.auto_awesome, size: 15, color: AppColors.purple),
          const SizedBox(width: 8),
          Expanded(child: Text(texte, style: GoogleFonts.dmSans(
              fontSize: 12.5, color: AppColors.text1, height: 1.45))),
        ]),
      );
}

/// Rappel des moyens de dicter, la saisie vocale passant par le clavier du
/// système (l'assistant ne reçoit pas d'audio).
String get astuceDictee {
  if (kIsWeb) return 'Astuce : dictez avec le micro de votre clavier ou de votre navigateur.';
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => 'Astuce : appuyez sur Windows + H pour dicter au lieu de taper.',
    TargetPlatform.android || TargetPlatform.iOS =>
      'Astuce : touchez le micro du clavier pour dicter au lieu de taper.',
    _ => 'Astuce : utilisez la dictée de votre système pour ne pas taper.',
  };
}

// ── Création par l'IA : proforma ou projet, en texte, voix ou image ──
enum CibleIa { proforma, projet }

enum ModeSaisieIa { texte, voix, image }

extension ModeSaisieIaLibelle on ModeSaisieIa {
  String get libelle => switch (this) {
        ModeSaisieIa.texte => 'Texte',
        ModeSaisieIa.voix => 'Voix',
        ModeSaisieIa.image => 'Image',
      };
  IconData get icone => switch (this) {
        ModeSaisieIa.texte => Icons.edit_note_rounded,
        ModeSaisieIa.voix => Icons.mic_none_rounded,
        ModeSaisieIa.image => Icons.image_outlined,
      };
}

/// Ce que le manager a fourni : un texte (tapé ou dicté) et/ou une image.
class SaisieIa {
  final String texte;
  final Uint8List? image;
  final String typeMime;
  const SaisieIa({required this.texte, this.image, this.typeMime = 'image/jpeg'});
}

/// Image choisie (PC) ou photographiée (téléphone), réduite pour l'envoi.
typedef ImageChoisie = ({Uint8List octets, String typeMime, String nom});

/// Ouvre l'appareil photo ou la galerie (téléphone) ou le sélecteur de
/// fichier (PC). `null` si le manager annule ; une erreur est affichée.
Future<ImageChoisie?> choisirImage(BuildContext context) async {
  final mobile = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  final ImageSource source;
  if (mobile) {
    final choix = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.white,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_camera_outlined),
          title: const Text('Prendre une photo'),
          onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: const Text('Choisir dans la galerie'),
          onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
        ),
      ])),
    );
    if (choix == null) return null;
    source = choix;
  } else {
    source = ImageSource.gallery;
  }
  final XFile? image;
  try {
    // 1600 px suffisent à lire un document et gardent l'envoi léger.
    image = await ImagePicker().pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
  } catch (e) {
    if (context.mounted) afficherErreurIa(context, IaException("Impossible d'ouvrir l'image : $e"));
    return null;
  }
  if (image == null) return null;
  final octets = await image.readAsBytes();
  // Le format se lit dans le contenu, pas dans l'extension : un fichier
  // HEIC ou BMP renommé partait comme « image/jpeg » et le fournisseur le
  // refusait sans explication.
  final mime = typeImage(octets);
  if (mime == null) {
    if (context.mounted) {
      afficherErreurIa(context, const IaException(
          "Format d'image non pris en charge (HEIC, BMP, TIFF…) : utilisez une "
          'photo ou une capture en JPG, PNG ou WEBP.'));
    }
    return null;
  }
  if (octets.length > 15 * 1024 * 1024) {
    if (context.mounted) {
      afficherErreurIa(context, const IaException(
          'Image trop lourde (plus de 15 Mo) : utilisez une capture ou une photo plus légère.'));
    }
    return null;
  }
  return (octets: octets, typeMime: mime, nom: image.name);
}

/// Type d'une image d'après ses premiers octets, parmi les formats que les
/// fournisseurs d'IA acceptent ; `null` pour tout autre format.
String? typeImage(List<int> o) {
  bool debut(List<int> sig, [int depuis = 0]) {
    if (o.length < depuis + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (o[depuis + i] != sig[i]) return false;
    }
    return true;
  }

  if (debut([0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (debut([0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (debut([0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (debut([0x52, 0x49, 0x46, 0x46]) && debut([0x57, 0x45, 0x42, 0x50], 8)) return 'image/webp';
  return null;
}

/// Proforma ou projet préparé par l'IA à partir d'un texte, d'une dictée ou
/// d'une image. Rien n'est enregistré : la proforma s'ouvre préremplie dans
/// l'écran de création (où « Enregistrer + facture et BL » génère aussi la
/// facture et le bon de livraison), le projet dans la boîte « Nouveau projet ».
Future<void> ouvrirCreationIa(BuildContext context, CibleIa cible,
    {ModeSaisieIa mode = ModeSaisieIa.texte}) async {
  final ia = assistantOuInviter(context);
  if (ia == null) return;
  final saisie = await showDialog<SaisieIa>(
    context: context,
    builder: (_) => _CreationIaDialog(
        cible: cible, mode: mode,
        transcrire: ia.peutTranscrire ? ia.transcrire : null),
  );
  if (saisie == null || !context.mounted) return;
  final state = context.read<AppState>();

  // Réponses du manager aux questions de l'IA, renvoyées avec la demande
  // d'origine à chaque nouvel essai.
  final precisions = <String>[];
  // L'adresse du client n'est demandée qu'une fois ; celle saisie est
  // gardée d'un tour à l'autre, même si l'IA ne la reprend pas.
  var adresseProposee = false;
  var adresseSaisie = '';
  for (var tour = 0; tour < 4; tour++) {
    if (!context.mounted) return;
    final texte = texteAvecPrecisions(saisie.texte, precisions);
    // Au dernier tour, plus de questions : on ouvre le brouillon tel quel.
    final dernier = tour == 3;

    if (cible == CibleIa.proforma) {
      final r = await avecAttente(context, 'Préparation de la proforma…', () => _ouQuestion(
          () => ia.proposerProforma(texte, image: saisie.image, typeMime: saisie.typeMime)));
      if (r == null || !context.mounted) return;
      if (r.question != null) {
        final reponse = await _repondre(context, r.question!);
        if (reponse == null || !context.mounted) return;
        if (reponse.isEmpty) {
          // Sans réponse : la proforma s'ouvre avec ce que l'IA a pu établir.
          _ouvrirProforma(context, state, r.brouillon as ProformaProposee? ??
              const ProformaProposee(client: '', clientId: null, clientAdresse: '',
                  objet: '', lignes: [], remarques: ''));
          return;
        }
        precisions.add('${r.question} → $reponse');
        continue;
      }
      final p = r.valeur!;
      final sansPrix = [for (var i = 0; i < p.lignes.length; i++) if (p.lignes[i].pu <= 0) i];
      final questions = dernier ? const <String>[] : p.questions;
      ComplementIa? c = const ComplementIa();
      final demanderAdresse = p.clientAdresse.isEmpty && !adresseProposee;
      if (sansPrix.isNotEmpty || p.prixEstimes.isNotEmpty || p.client.isEmpty ||
          demanderAdresse || questions.isNotEmpty) {
        c = await showDialog<ComplementIa>(
          context: context,
          builder: (_) => _CompleterDialog(
            titre: 'Compléter la proforma',
            lignes: p.lignes, sansPrix: sansPrix, prixEstimes: p.prixEstimes,
            demanderClient: p.client.isEmpty, demanderAdresse: demanderAdresse,
            client: p.client, clients: state.clients, questions: questions,
          ),
        );
        if (demanderAdresse) adresseProposee = true;
      }
      if (c == null || !context.mounted) return;
      if (c.adresse.isNotEmpty) adresseSaisie = c.adresse;
      if (c.adresse.isEmpty && adresseSaisie.isNotEmpty && p.clientAdresse.isEmpty) {
        c = ComplementIa(prix: c.prix, client: c.client, adresse: adresseSaisie, reponses: c.reponses);
      }
      if (c.reponses.isNotEmpty) {
        precisions.addAll(c.enPrecisions(p.lignes));
        continue;
      }
      _ouvrirProforma(context, state, c.appliquer(p, state.clients));
      return;
    }

    final r = await avecAttente(context, 'Préparation du projet…', () => _ouQuestion(
        () => ia.proposerProjet(texte, image: saisie.image, typeMime: saisie.typeMime)));
    if (r == null || !context.mounted) return;
    if (r.question != null) {
      final reponse = await _repondre(context, r.question!);
      if (reponse == null || !context.mounted) return;
      if (reponse.isEmpty) {
        // Sans réponse : la boîte « Nouveau projet » s'ouvre avec ce que
        // l'IA a pu établir.
        final cree = await ouvrirFormulaireProjet(context, state, brouillon: r.brouillon as ProjetPropose?);
        if (cree != null && state.screen != NavScreen.projets) state.navigate(NavScreen.projets);
        return;
      }
      precisions.add('${r.question} → $reponse');
      continue;
    }
    final p = r.valeur!;
    if (!dernier && p.questions.isNotEmpty) {
      final c = await showDialog<ComplementIa>(
        context: context,
        builder: (_) => _CompleterDialog(titre: 'Compléter le projet', questions: p.questions),
      );
      if (c == null || !context.mounted) return;
      if (c.reponses.isNotEmpty) {
        precisions.addAll(c.enPrecisions(const []));
        continue;
      }
    }
    final cree = await ouvrirFormulaireProjet(context, state, brouillon: p);
    if (cree != null && state.screen != NavScreen.projets) state.navigate(NavScreen.projets);
    return;
  }
}

/// La demande d'origine suivie des précisions déjà données par le manager.
String texteAvecPrecisions(String texte, List<String> precisions) => precisions.isEmpty
    ? texte
    : '${texte.trim()}\n\nPrécisions données par le manager :\n${precisions.join('\n')}'.trim();

Future<({T? valeur, String? question, Object? brouillon})> _ouQuestion<T>(
    Future<T> Function() tache) async {
  try {
    return (valeur: await tache(), question: null, brouillon: null);
  } on IaQuestion catch (q) {
    return (valeur: null, question: q.message, brouillon: q.brouillon);
  }
}

void _ouvrirProforma(BuildContext context, AppState state, ProformaProposee p) {
  state.ouvrirProformaDepuisModele(DocumentItem(
    id: 0, numero: '', date: '', clientId: p.clientId,
    client: p.client, clientAddr: p.clientAdresse, objet: p.objet,
    montant: 0, statut: 'cours', lines: p.lignes,
  ));
  final aZero = p.lignes.where((l) => l.pu <= 0).length;
  final estimes = p.prixEstimes.length;
  final avis = [
    if (aZero > 0) '$aZero ligne${aZero > 1 ? 's' : ''} encore à 0 FCFA',
    if (estimes > 0) '$estimes prix estimé${estimes > 1 ? 's' : ''} par l\'IA, à vérifier',
    if (p.clientId == null && p.client.isNotEmpty) 'client « ${p.client} » inconnu',
    if (p.remarques.isNotEmpty) p.remarques,
  ].join(' · ');
  _avisIa(context, 'Proforma préparée par l\'IA : relisez-la, puis « Enregistrer + facture '
      'et BL » pour générer aussi la facture et le bon de livraison.${avis.isEmpty ? '' : '\n$avis'}');
}

/// Question libre de l'IA (elle n'a rien pu préparer sans réponse).
/// Renvoie la réponse, `''` pour continuer sans répondre (la réponse n'est
/// jamais obligatoire), ou `null` si le manager abandonne.
Future<String?> _repondre(BuildContext context, String question) async {
  final ctrl = TextEditingController();
  final r = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text("L'IA a besoin d'une précision", style: GoogleFonts.dmSans(
          fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
      content: SizedBox(
        width: dialogWidth(ctx, 460),
        child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          BandeauIa(question),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            minLines: 2, maxLines: 6,
            onChanged: (_) => setLocal(() {}),
            style: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text1),
            decoration: _decoChamp('Votre réponse'),
          ),
          const SizedBox(height: 8),
          Text(astuceDictee, style: GoogleFonts.dmSans(fontSize: 11.5, color: AppColors.text3)),
        ])),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text('Annuler', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(''),
          child: Text('Continuer sans répondre', style: GoogleFonts.dmSans(
              fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
        ),
        PrimaryBtn(
          label: 'Répondre', icon: Icons.send_rounded,
          onTap: ctrl.text.trim().isEmpty ? null : () => Navigator.of(ctx).pop(ctrl.text.trim()),
        ),
      ],
    )),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.dispose());
  return r;
}

InputDecoration _decoChamp(String hint, {String? suffixe}) => InputDecoration(
      hintText: hint, isDense: true, filled: true, fillColor: AppColors.bg,
      suffixText: suffixe,
      hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border)),
    );

/// Ce que le manager a complété après le brouillon de l'IA. Vide = garder
/// les valeurs par défaut (prix à 0, client à saisir, réponses de l'IA).
class ComplementIa {
  /// Indice de ligne → prix unitaire saisi.
  final Map<int, double> prix;
  final String client;
  /// Adresse du client saisie par le manager (vide = celle du brouillon, ou
  /// celle de la fiche du client).
  final String adresse;
  /// Question → réponse (seulement les réponses données). Non vide = l'IA
  /// refait le brouillon avec ces réponses.
  final Map<String, String> reponses;
  const ComplementIa(
      {this.prix = const {}, this.client = '', this.adresse = '', this.reponses = const {}});

  /// Les compléments sous forme de précisions pour un nouvel essai de l'IA.
  List<String> enPrecisions(List<LineItem> lignes) => [
        for (final e in prix.entries)
          if (e.key < lignes.length)
            'Prix unitaire de « ${lignes[e.key].designation} » : ${e.value.round()} FCFA',
        if (client.isNotEmpty) 'Client : $client',
        if (adresse.isNotEmpty) 'Adresse du client : $adresse',
        for (final e in reponses.entries) '${e.key} → ${e.value}',
      ];

  /// Applique prix et client au brouillon, sans rappeler l'IA.
  ProformaProposee appliquer(ProformaProposee p, List<Client> clients) {
    final lignes = [
      for (var i = 0; i < p.lignes.length; i++)
        prix.containsKey(i) ? (p.lignes[i].copie()..pu = prix[i]!) : p.lignes[i],
    ];
    var nom = p.client;
    var clientId = p.clientId;
    var adresse = p.clientAdresse;
    if (client.isNotEmpty) {
      final connu = clients.where((c) => Catalogue.normaliser(c.name) == Catalogue.normaliser(client)).firstOrNull;
      nom = connu?.name ?? client;
      clientId = connu?.id;
      adresse = (connu?.address ?? '').isNotEmpty ? connu!.address : adresse;
    }
    if (this.adresse.isNotEmpty) adresse = this.adresse;
    return ProformaProposee(
      client: nom, clientId: clientId, clientAdresse: adresse, objet: p.objet,
      lignes: lignes, remarques: p.remarques, questions: p.questions,
      // Un prix saisi par le manager n'est plus une estimation.
      prixEstimes: [for (final i in p.prixEstimes) if (!prix.containsKey(i)) i],
    );
  }
}

/// Étape « Compléter » : prix manquants ou estimés, client absent, questions
/// de l'IA. Rien n'est obligatoire : « Garder les valeurs par défaut » ouvre
/// le brouillon avec les valeurs retenues par l'IA, à corriger ensuite dans
/// le formulaire.
class _CompleterDialog extends StatefulWidget {
  final String titre;
  final List<LineItem> lignes;
  final List<int> sansPrix;
  final List<int> prixEstimes;
  final bool demanderClient;
  final bool demanderAdresse;
  /// Nom du client retenu par l'IA (vide s'il est à saisir).
  final String client;
  /// Clients connus : l'adresse d'un client choisi par son nom est reprise
  /// de sa fiche, sans la redemander.
  final List<Client> clients;
  final List<String> questions;
  const _CompleterDialog({
    required this.titre, this.lignes = const [], this.sansPrix = const [],
    this.prixEstimes = const [], this.demanderClient = false, this.demanderAdresse = false,
    this.client = '', this.clients = const [], this.questions = const [],
  });
  @override
  State<_CompleterDialog> createState() => _CompleterDialogState();
}

class _CompleterDialogState extends State<_CompleterDialog> {
  // Prix estimés : préremplis avec l'estimation, modifiables.
  late final _aRevoir = [...widget.sansPrix, ...widget.prixEstimes.where((i) => !widget.sansPrix.contains(i))]
    ..sort();
  late final _prix = {
    for (final i in _aRevoir)
      i: TextEditingController(text: widget.prixEstimes.contains(i) ? widget.lignes[i].pu.round().toString() : ''),
  };
  final _client = TextEditingController();
  final _adresse = TextEditingController();
  late final _reponses = [for (final _ in widget.questions) TextEditingController()];

  @override
  void initState() {
    super.initState();
    for (final c in [..._prix.values, _client, _adresse, ..._reponses]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [..._prix.values, _client, _adresse, ..._reponses]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _repondu => _reponses.any((c) => c.text.trim().isNotEmpty);

  /// Client connu dont le nom vient d'être saisi : son adresse est reprise
  /// de sa fiche, le champ Adresse devient inutile.
  Client? get _clientConnu {
    final nom = Catalogue.normaliser(_client.text);
    if (nom.isEmpty) return null;
    return widget.clients.where((c) => Catalogue.normaliser(c.name) == nom).firstOrNull;
  }

  bool get _champAdresse =>
      widget.demanderAdresse && (_clientConnu?.address ?? '').isEmpty;

  ComplementIa _resultat() => ComplementIa(
        prix: {
          for (final e in _prix.entries)
            // Une estimation laissée telle quelle n'est pas un prix du manager.
            if ((double.tryParse(e.value.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0) > 0 &&
                double.parse(e.value.text.replaceAll(RegExp(r'[^0-9]'), '')) != widget.lignes[e.key].pu)
              e.key: double.parse(e.value.text.replaceAll(RegExp(r'[^0-9]'), '')),
        },
        client: _client.text.trim(),
        adresse: _champAdresse ? _adresse.text.trim() : '',
        reponses: {
          for (var i = 0; i < widget.questions.length; i++)
            if (_reponses[i].text.trim().isNotEmpty) widget.questions[i]: _reponses[i].text.trim(),
        },
      );

  Widget _libelle(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(t, style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.text1)),
      );

  @override
  Widget build(BuildContext context) {
    final style = GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1);
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(widget.titre, style: GoogleFonts.dmSans(
          fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
      content: SizedBox(
        width: dialogWidth(context, 480),
        child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text("L'IA a préparé un brouillon et a mis des valeurs par défaut là où "
              'des informations manquaient. Corrigez ce que vous savez ; le reste '
              'garde la valeur proposée.',
              style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2, height: 1.45)),
          if (_aRevoir.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(widget.sansPrix.isEmpty ? 'PRIX ESTIMÉS' : widget.prixEstimes.isEmpty
                ? 'PRIX MANQUANTS' : 'PRIX MANQUANTS OU ESTIMÉS', style: AppTheme.label),
            const SizedBox(height: 8),
            for (final i in _aRevoir) ...[
              _libelle('${widget.lignes[i].designation} × ${widget.lignes[i].qte}'
                  '${widget.prixEstimes.contains(i) ? ' — estimé par l\'IA' : ''}'),
              TextField(
                controller: _prix[i],
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: style,
                decoration: _decoChamp('Prix unitaire', suffixe: 'FCFA'),
              ),
              const SizedBox(height: 10),
            ],
          ],
          if (widget.demanderClient || widget.demanderAdresse) ...[
            const SizedBox(height: 10),
            Text('CLIENT', style: AppTheme.label),
            const SizedBox(height: 8),
            if (widget.demanderClient) ...[
              TextField(controller: _client, style: style, decoration: _decoChamp('Nom du client')),
              const SizedBox(height: 10),
            ] else
              _libelle(widget.client),
            if (_champAdresse) ...[
              TextField(
                controller: _adresse, style: style, minLines: 1, maxLines: 2,
                decoration: _decoChamp('Adresse du client (ville, commune, quartier…)'),
              ),
              const SizedBox(height: 10),
            ],
          ],
          if (widget.questions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text("QUESTIONS DE L'IA", style: AppTheme.label),
            const SizedBox(height: 8),
            for (var i = 0; i < widget.questions.length; i++) ...[
              _libelle(widget.questions[i]),
              TextField(
                controller: _reponses[i], style: style, minLines: 1, maxLines: 3,
                decoration: _decoChamp('Réponse (facultative)'),
              ),
              const SizedBox(height: 10),
            ],
            Text("Si vous répondez à une question, l'IA refait le brouillon avec vos réponses.",
                style: GoogleFonts.dmSans(fontSize: 11.5, color: AppColors.text3)),
          ],
        ])),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Annuler', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(const ComplementIa()),
          child: Text('Garder les valeurs par défaut', style: GoogleFonts.dmSans(
              fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
        ),
        PrimaryBtn(
          label: _repondu ? 'Envoyer les réponses' : 'Appliquer',
          icon: _repondu ? Icons.auto_awesome : Icons.check,
          onTap: () => Navigator.of(context).pop(_resultat()),
        ),
      ],
    );
  }
}

void _avisIa(BuildContext context, String texte) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(texte, style: const TextStyle(fontSize: 13)),
    backgroundColor: AppColors.purple,
    duration: const Duration(seconds: 9),
    behavior: SnackBarBehavior.floating,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    margin: const EdgeInsets.all(16),
  ));
}

class _CreationIaDialog extends StatefulWidget {
  final CibleIa cible;
  final ModeSaisieIa mode;
  /// Transcription de la dictée par le fournisseur d'IA, s'il le permet.
  final TranscrireAudio? transcrire;
  const _CreationIaDialog({required this.cible, required this.mode, this.transcrire});
  @override
  State<_CreationIaDialog> createState() => _CreationIaDialogState();
}

class _CreationIaDialogState extends State<_CreationIaDialog> {
  late ModeSaisieIa _mode = widget.mode;
  final _texte = TextEditingController();
  ImageChoisie? _image;

  bool get _proforma => widget.cible == CibleIa.proforma;

  @override
  void initState() {
    super.initState();
    _texte.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _texte.dispose();
    super.dispose();
  }

  bool get _pret => _mode == ModeSaisieIa.image
      ? _image != null
      : _texte.text.trim().isNotEmpty;

  void _preparer() {
    if (!_pret) return;
    Navigator.of(context).pop(SaisieIa(
      texte: _texte.text.trim(),
      image: _mode == ModeSaisieIa.image ? _image!.octets : null,
      typeMime: _image?.typeMime ?? 'image/jpeg',
    ));
  }

  Future<void> _choisir() async {
    final i = await choisirImage(context);
    if (i != null && mounted) setState(() => _image = i);
  }

  @override
  Widget build(BuildContext context) {
    final style = GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text1);
    final exemple = _proforma
        ? 'Ex : 4 caméras Hikvision à 45 000, un enregistreur 8 voies et la pose chez Groupe Alpha'
        : 'Ex : vidéosurveillance chez Groupe Alpha du 2 au 20 décembre ; étapes : câblage, '
            'pose des caméras, mise en service';
    final champTexte = TextField(
      controller: _texte,
      autofocus: _mode == ModeSaisieIa.texte,
      minLines: _mode == ModeSaisieIa.image ? 2 : 4,
      maxLines: 8,
      style: style,
      decoration: InputDecoration(
        hintText: _mode == ModeSaisieIa.image ? 'Précisions (facultatif) : client, prix, délais…' : exemple,
        hintMaxLines: 3,
        hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
        filled: true, fillColor: AppColors.bg,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.border)),
      ),
    );

    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(_proforma ? 'Proforma par l\'IA' : 'Projet par l\'IA', style: GoogleFonts.dmSans(
          fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
      content: SizedBox(
        width: dialogWidth(context, 500),
        child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            _proforma
                ? 'L\'IA prépare la proforma (client, objet, lignes, prix repris de vos '
                  'documents). Vous la relisez, puis « Enregistrer + facture et BL » '
                  'génère aussi la facture et le bon de livraison.'
                : 'L\'IA prépare la fiche projet (nom, client, type, dates, jalons, '
                  'mode d\'avancement). Vous la relisez avant de la créer.',
            style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2, height: 1.45)),
          const SizedBox(height: 14),
          Row(children: [
            for (final m in ModeSaisieIa.values) ...[
              if (m != ModeSaisieIa.values.first) const SizedBox(width: 8),
              Expanded(child: _ChoixMode(
                mode: m, actif: _mode == m,
                onTap: () => setState(() => _mode = m),
              )),
            ],
          ]),
          const SizedBox(height: 14),
          if (_mode == ModeSaisieIa.voix) ...[
            DicteeVocale(controller: _texte, transcrire: widget.transcrire),
            const SizedBox(height: 10),
            Text('Texte reconnu, modifiable :', style: GoogleFonts.dmSans(
                fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text2)),
            const SizedBox(height: 6),
          ],
          if (_mode == ModeSaisieIa.image) ...[
            Text(
              _proforma
                  ? 'Photo ou capture d\'un bon de commande, d\'une liste écrite à la main, '
                    'd\'un devis ou d\'un message.'
                  : 'Photo ou capture d\'un cahier des charges, d\'un bon de commande, '
                    'd\'un planning ou de notes.',
              style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text3, height: 1.4)),
            const SizedBox(height: 8),
            if (_image != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  color: AppColors.bg,
                  height: 160, width: double.infinity,
                  child: Image.memory(_image!.octets, fit: BoxFit.contain),
                ),
              ),
              const SizedBox(height: 8),
            ],
            SecondaryBtn(
              label: _image == null ? 'Choisir une image' : 'Changer d\'image',
              icon: Icons.add_photo_alternate_outlined,
              onTap: _choisir,
            ),
            const SizedBox(height: 12),
          ],
          champTexte,
          if (_mode == ModeSaisieIa.texte) ...[
            const SizedBox(height: 8),
            Text(astuceDictee, style: GoogleFonts.dmSans(fontSize: 11.5, color: AppColors.text3)),
          ],
        ])),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Annuler', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
        ),
        PrimaryBtn(label: 'Préparer', icon: Icons.auto_awesome, onTap: _pret ? _preparer : null),
      ],
    );
  }
}

class _ChoixMode extends StatelessWidget {
  final ModeSaisieIa mode;
  final bool actif;
  final VoidCallback onTap;
  const _ChoixMode({required this.mode, required this.actif, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true, selected: actif, label: 'Mode ${mode.libelle}',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: actif ? AppColors.primary.withValues(alpha: 0.1) : AppColors.bg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: actif ? AppColors.primary : AppColors.border),
            ),
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6, runSpacing: 2,
              children: [
                Icon(mode.icone, size: 18, color: actif ? AppColors.primary : AppColors.text2),
                Text(mode.libelle, style: GoogleFonts.dmSans(
                    fontSize: 12.5, fontWeight: FontWeight.w700,
                    color: actif ? AppColors.primary : AppColors.text2)),
              ],
            ),
          ),
        ),
      );
}

// ── Reçu fournisseur ──────────────────────────────────────
/// Photographie (téléphone) ou choisit (PC) un reçu, puis le fait lire par
/// l'IA. `null` si le manager annule ou en cas d'erreur (déjà affichée).
Future<RecuLu?> lireRecuIa(BuildContext context) async {
  final ia = assistantOuInviter(context);
  if (ia == null) return null;
  final image = await choisirImage(context);
  if (image == null || !context.mounted) return null;
  return avecAttente(context, 'Lecture du reçu…', () => ia.lireRecu(image.octets, image.typeMime));
}

/// Résumé lisible d'un reçu lu, pour le bandeau du formulaire.
String resumeRecu(RecuLu r) => [
      if (r.fournisseur.isNotEmpty) r.fournisseur,
      if (r.montant > 0) Fmt.money(r.montant),
      if (r.date != null) Fmt.jour(r.date!),
    ].join(' · ');
