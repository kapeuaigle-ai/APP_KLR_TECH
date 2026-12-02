import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../core/app_state.dart';
import '../core/appareil.dart';
import '../core/ia/client_ia.dart';
import '../core/profil.dart';
import '../core/sauvegarde_auto.dart';
import '../core/synchro.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../widgets/common.dart';
import '../widgets/responsive.dart';

Widget _titre(String t) => Text(t, style: GoogleFonts.dmSans(
    fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1));
Widget _aide(String t) => Text(t, style: GoogleFonts.dmSans(
    fontSize: 12.5, color: AppColors.text3, height: 1.5));

InputDecoration _deco(String hint) => InputDecoration(
      hintText: hint, isDense: true, filled: true, fillColor: AppColors.bg,
      hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border)),
    );

void _message(BuildContext context, String texte, {bool erreur = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(texte, style: const TextStyle(fontSize: 13)),
    backgroundColor: erreur ? AppColors.red : AppColors.green,
    behavior: SnackBarBehavior.floating,
    duration: Duration(seconds: erreur ? 6 : 4),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    margin: const EdgeInsets.all(16),
  ));
}

Future<bool> _confirmer(BuildContext context, String titre, String texte, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(titre, style: GoogleFonts.dmSans(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
        content: SizedBox(width: dialogWidth(ctx, 420),
            child: Text(texte, style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2, height: 1.5))),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Annuler', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2))),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(action, style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary))),
        ],
      ),
    ) ==
    true;

// ─────────────────────────────────────────────────────────
//  Onglet IA
// ─────────────────────────────────────────────────────────
class IaReglagesTab extends StatefulWidget {
  const IaReglagesTab({super.key});
  @override
  State<IaReglagesTab> createState() => _IaReglagesTabState();
}

/// Petite image blanche (PNG 32×32) envoyée par « Tester la lecture
/// d'images » : un modèle qui ne lit pas les images la refuse.
const _kImageTest =
    'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAAJklEQVR42u3NMQ0AAAwDoPo33arYsQQMkB6LQCAQCAQCgUAg+BIMi1X0ptsIcT0AAAAASUVORK5CYII=';

/// Les champs d'un fournisseur (adresse, clé, modèle) et l'état de leurs
/// boutons. L'onglet en a deux : le principal et celui des images.
class _Fournisseur {
  _Fournisseur(String adresse, String cle, String modele)
      : adresse = TextEditingController(text: adresse),
        cle = TextEditingController(text: cle),
        modele = TextEditingController(text: modele);

  final TextEditingController adresse;
  final TextEditingController cle;
  final TextEditingController modele;
  bool voir = false;
  bool liste = false;
  bool test = false;

  bool get renseigne => adresse.text.trim().isNotEmpty && modele.text.trim().isNotEmpty;

  /// Le fournisseur courant de la liste, ou `null` pour une autre adresse.
  String? get preset {
    final a = ClientIa.normaliserAdresse(adresse.text);
    for (final (_, url) in kFournisseursIa) {
      if (url == a) return url;
    }
    return null;
  }

  void dispose() {
    adresse.dispose();
    cle.dispose();
    modele.dispose();
  }
}

class _IaReglagesTabState extends State<IaReglagesTab> {
  late final _Fournisseur _principal;
  late final _Fournisseur _image;
  late bool _imageSepare;
  late bool _consentement;
  bool _testImage = false;

  @override
  void initState() {
    super.initState();
    final a = context.read<AppState>().appareil;
    _principal = _Fournisseur(a.iaAdresse, a.iaCle, a.iaModele);
    _image = _Fournisseur(a.iaImageAdresse, a.iaImageCle, a.iaImageModele);
    _imageSepare = a.iaImageSepare;
    _consentement = a.iaConsentement;
  }

  @override
  void dispose() {
    _principal.dispose();
    _image.dispose();
    super.dispose();
  }

  /// Client d'un fournisseur ; pour celui des images, une clé vide avec la
  /// même adresse que le principal reprend la clé du principal.
  ClientIa _client(_Fournisseur f) {
    var cle = f.cle.text.trim();
    if (identical(f, _image) && cle.isEmpty &&
        ClientIa.normaliserAdresse(_image.adresse.text) ==
            ClientIa.normaliserAdresse(_principal.adresse.text)) {
      cle = _principal.cle.text.trim();
    }
    return ClientIa(adresse: f.adresse.text, cle: cle, modele: f.modele.text.trim());
  }

  /// Le fournisseur qui recevra les images avec les réglages affichés.
  _Fournisseur get _fournisseurImages => _imageSepare && _image.renseigne ? _image : _principal;

  void _enregistrer() {
    final state = context.read<AppState>();
    final r = state.appareil.copie()
      ..iaAdresse = ClientIa.normaliserAdresse(_principal.adresse.text)
      ..iaCle = _principal.cle.text.trim()
      ..iaModele = _principal.modele.text.trim()
      ..iaImageSepare = _imageSepare
      ..iaImageAdresse = _image.adresse.text.trim().isEmpty
          ? '' : ClientIa.normaliserAdresse(_image.adresse.text)
      ..iaImageCle = _image.cle.text.trim()
      ..iaImageModele = _image.modele.text.trim()
      ..iaConsentement = _consentement;
    _principal.adresse.text = r.iaAdresse;
    _image.adresse.text = r.iaImageAdresse;
    final ok = state.majReglagesAppareil(r);
    if (!ok) {
      _message(context, "Les réglages n'ont pas pu être écrits sur le disque.", erreur: true);
    } else if (_imageSepare && !_image.renseigne) {
      _message(context, 'Réglages enregistrés. Fournisseur des images incomplet (adresse '
          'ou modèle manquant) : les images passeront par le fournisseur principal.');
    } else {
      _message(context, 'Réglages de l\'IA enregistrés sur cet appareil.');
    }
  }

  Future<void> _tester(_Fournisseur f) async {
    if (!f.renseigne) {
      _message(context, "Renseignez d'abord l'adresse de l'API et le modèle.", erreur: true);
      return;
    }
    setState(() => f.test = true);
    try {
      await _client(f).envoyer(
          messages: [{'role': 'user', 'content': 'Réponds simplement : OK'}]);
      if (mounted) _message(context, 'Connexion réussie avec ce modèle.');
    } on IaException catch (e) {
      if (mounted) _message(context, e.message, erreur: true);
    } finally {
      if (mounted) setState(() => f.test = false);
    }
  }

  /// Envoie une petite image au modèle qui recevra les images : vérifie
  /// qu'il les lit, avant d'essayer sur une vraie photo.
  Future<void> _testerImages() async {
    final f = _fournisseurImages;
    if (!f.renseigne) {
      _message(context, "Renseignez d'abord l'adresse de l'API et le modèle.", erreur: true);
      return;
    }
    final client = _client(f);
    setState(() => _testImage = true);
    try {
      await client.envoyer(messages: [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': "Quelle est la couleur de cette image ? Réponds en un mot."},
            {'type': 'image_url', 'image_url': {'url': 'data:image/png;base64,$_kImageTest'}},
          ],
        },
      ]);
      if (mounted) _message(context, 'Le modèle « ${client.modele} » lit bien les images.');
    } on IaRequeteRefusee catch (e) {
      if (mounted) {
        _message(context, 'Le modèle « ${client.modele} » refuse les images : choisissez '
            'un modèle « vision » ou « multimodal ».'
            '${e.detail.isEmpty ? '' : '\nDétail du fournisseur : ${e.detail}'}', erreur: true);
      }
    } on IaException catch (e) {
      if (mounted) _message(context, e.message, erreur: true);
    } finally {
      if (mounted) setState(() => _testImage = false);
    }
  }

  Future<void> _choisirModele(_Fournisseur f) async {
    if (f.adresse.text.trim().isEmpty) {
      _message(context, "Renseignez d'abord l'adresse de l'API.", erreur: true);
      return;
    }
    setState(() => f.liste = true);
    List<String> noms;
    try {
      noms = await _client(f).listerModeles();
    } on IaException catch (e) {
      if (mounted) _message(context, e.message, erreur: true);
      return;
    } finally {
      if (mounted) setState(() => f.liste = false);
    }
    if (!mounted) return;
    if (noms.isEmpty) {
      _message(context, 'Aucun modèle disponible avec cette clé.', erreur: true);
      return;
    }
    final choix = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Modèles disponibles', style: GoogleFonts.dmSans(
            fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
        content: SizedBox(
          width: dialogWidth(ctx, 420),
          height: 360,
          child: ListView(children: [
            for (final n in noms)
              ListTile(
                dense: true,
                title: Text(n, style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1)),
                trailing: n == f.modele.text.trim()
                    ? Icon(Icons.check, size: 18, color: AppColors.primary) : null,
                onTap: () => Navigator.of(ctx).pop(n),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(),
              child: Text('Annuler', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2))),
        ],
      ),
    );
    if (choix != null) setState(() => f.modele.text = choix);
  }

  /// Fournisseur, adresse, clé et modèle d'un fournisseur.
  List<Widget> _champs(_Fournisseur f, {required String aideCle, required String aideModele,
      String? indiceCle}) {
    final style = GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1);
    return [
      Text('FOURNISSEUR', style: AppTheme.label),
      const SizedBox(height: 6),
      DropdownButtonFormField<String?>(
        // La clé reconstruit la liste quand l'adresse saisie à la main
        // correspond (ou plus) à un fournisseur connu.
        key: ValueKey((identical(f, _image), f.preset)),
        initialValue: f.preset,
        isExpanded: true,
        decoration: _deco(''),
        items: [
          for (final (nom, url) in kFournisseursIa)
            DropdownMenuItem(value: url, child: Text(nom, overflow: TextOverflow.ellipsis, style: style)),
          DropdownMenuItem(value: null, child: Text('Autre (adresse à saisir)', style: style)),
        ],
        onChanged: (v) => setState(() {
          f.adresse.text = v ?? '';
          f.modele.clear();
        }),
      ),
      const SizedBox(height: 14),
      Text("ADRESSE DE L'API", style: AppTheme.label),
      const SizedBox(height: 6),
      TextField(
        controller: f.adresse,
        autocorrect: false, enableSuggestions: false,
        keyboardType: TextInputType.url,
        style: style,
        decoration: _deco('https://…/v1'),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 18),
      Text('CLÉ API', style: AppTheme.label),
      const SizedBox(height: 6),
      TextField(
        controller: f.cle,
        obscureText: !f.voir,
        autocorrect: false, enableSuggestions: false,
        style: style,
        decoration: _deco(indiceCle ?? 'Clé fournie par votre fournisseur').copyWith(
          suffixIcon: IconButton(
            tooltip: f.voir ? 'Masquer' : 'Afficher',
            icon: Icon(f.voir ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
            onPressed: () => setState(() => f.voir = !f.voir),
          ),
        ),
      ),
      const SizedBox(height: 6),
      _aide(aideCle),
      const SizedBox(height: 18),
      Text('MODÈLE', style: AppTheme.label),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: TextField(
          controller: f.modele,
          autocorrect: false, enableSuggestions: false,
          style: style,
          decoration: _deco('Nom exact du modèle'),
          onChanged: (_) => setState(() {}),
        )),
        const SizedBox(width: 8),
        SecondaryBtn(label: f.liste ? 'Chargement…' : 'Choisir', icon: Icons.list_alt_outlined,
            onTap: f.liste ? null : () => _choisirModele(f)),
      ]),
      const SizedBox(height: 6),
      _aide(aideModele),
    ];
  }

  /// IA fournie par l'administrateur (profil d'entreprise) : rien à régler
  /// ici, sauf l'autorisation d'envoi, qui reste la décision de l'entreprise.
  Widget _imposee(IaImposee ia, bool pret) {
    return CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: _titre('Assistant IA')),
        StatusBadge(status: pret ? 'on' : 'off', config: const {
          'on': BadgeCfg(AppColors.green, AppColors.greenBg, 'Activé'),
          'off': BadgeCfg(AppColors.text2, AppColors.grayBg, 'Désactivé'),
        }),
      ]),
      const SizedBox(height: 6),
      _aide("Le service d'IA est fourni et réglé par votre administrateur : "
          'fournisseur, modèles et clé ne se modifient pas ici.'),
      const SizedBox(height: 14),
      _aide('Texte et voix : ${ia.modele}'),
      _aide('Images : ${ia.imageSeparee ? ia.imageModele : ia.modele}'),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.end, children: [
        SecondaryBtn(label: _principal.test ? 'Test en cours…' : 'Tester la connexion',
            icon: Icons.wifi_tethering, onTap: _principal.test ? null : () => _tester(_principal)),
        SecondaryBtn(label: _testImage ? 'Test en cours…' : "Tester la lecture d'images",
            icon: Icons.image_search_outlined, onTap: _testImage ? null : _testerImages),
      ]),
      const SizedBox(height: 14),
      CheckboxListTile(
        value: _consentement,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        onChanged: (v) => setState(() => _consentement = v ?? false),
        title: Text("J'autorise l'envoi au service d'IA des données nécessaires à chaque demande",
            style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
        subtitle: Text('Selon la fonction : noms de clients, montants, lignes de '
            'documents, photo jointe, texte de votre note. Rien ne part sans '
            'une action de votre part.',
            style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text3, height: 1.4)),
      ),
      const SizedBox(height: 10),
      Align(alignment: Alignment.centerRight, child: PrimaryBtn(
        label: 'Enregistrer', icon: Icons.save_outlined, onTap: () {
          final state = context.read<AppState>();
          final ok = state.majReglagesAppareil(state.appareil.copie()..iaConsentement = _consentement);
          _message(context, ok ? 'Autorisation enregistrée sur cet appareil.'
              : "Les réglages n'ont pas pu être écrits sur le disque.", erreur: !ok);
        })),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final pret = state.iaPrete;
    final imposee = state.profil?.ia;
    if (imposee != null) return _imposee(imposee, pret);
    if (state.iaParAdministrateur) {
      return CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _titre('Assistant IA'),
        const SizedBox(height: 6),
        _aide("L'assistant IA est configuré par votre administrateur, avec la clé API "
            'de votre propre compte chez le fournisseur d\'IA. Il n\'est pas encore '
            'réglé : contactez votre administrateur pour lui transmettre cette clé.'),
      ]));
    }
    final modeleImages = _fournisseurImages.modele.text.trim();
    return CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: _titre('Assistant IA')),
        StatusBadge(status: pret ? 'on' : 'off', config: const {
          'on': BadgeCfg(AppColors.green, AppColors.greenBg, 'Activé'),
          'off': BadgeCfg(AppColors.text2, AppColors.grayBg, 'Désactivé'),
        }),
      ]),
      const SizedBox(height: 6),
      _aide("L'IA prépare des proformas et des projets à partir d'un texte, d'une "
          'dictée ou d\'une photo, lit les reçus fournisseurs, répond à vos questions '
          'sur vos chiffres, rédige les relances et la synthèse du lundi, et range vos '
          'notes dictées. Elle propose toujours : rien n\'est enregistré sans votre '
          'validation. Le reste de l\'application fonctionne sans elle, y compris hors ligne.'),
      const SizedBox(height: 20),
      _titre('Texte et voix'),
      const SizedBox(height: 4),
      _aide("N'importe quel service compatible avec le format « Chat Completions » "
          '(la plupart des fournisseurs, ou un serveur installé en local). '
          "L'adresse figure dans la documentation de votre fournisseur."),
      const SizedBox(height: 14),
      ..._champs(_principal,
          aideCle: "À créer dans l'espace client de votre fournisseur ; les appels lui "
              'sont facturés sur ce compte. Facultative pour un serveur local. La '
              'clé reste sur CET appareil, hors du fichier de données : elle '
              'n\'est copiée ni dans les sauvegardes, ni lors d\'un transfert vers '
              'le téléphone.',
          aideModele: '« Choisir » affiche les modèles accessibles avec votre clé.'),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerRight,
        child: SecondaryBtn(label: _principal.test ? 'Test en cours…' : 'Tester la connexion',
            icon: Icons.wifi_tethering, onTap: _principal.test ? null : () => _tester(_principal)),
      ),
      const SizedBox(height: 14),
      const Divider(height: 1),
      const SizedBox(height: 18),
      _titre('Images'),
      const SizedBox(height: 4),
      _aide('Photos de bons de commande, de listes manuscrites, de devis ou de reçus. '
          "Il faut un modèle qui lit les images (dit « vision » ou « multimodal ») ; "
          'beaucoup de modèles rapides ou peu chers ne le font pas.'),
      SwitchListTile(
        value: _imageSepare,
        contentPadding: EdgeInsets.zero,
        onChanged: (v) => setState(() => _imageSepare = v),
        title: Text('Utiliser un autre fournisseur ou modèle pour les images',
            style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
        subtitle: Text(_imageSepare
            ? 'Les images partent vers le fournisseur ci-dessous ; le texte et la voix restent sur le fournisseur principal.'
            : 'Désactivé : les images partent vers le fournisseur « Texte et voix », dont le modèle doit alors lire les images.',
            style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text3, height: 1.4)),
      ),
      if (_imageSepare) ...[
        const SizedBox(height: 10),
        ..._champs(_image,
            indiceCle: 'Vide = même clé que ci-dessus (même fournisseur)',
            aideCle: 'Avec le même fournisseur que ci-dessus, laissez vide pour reprendre '
                'la même clé. Elle reste, elle aussi, sur cet appareil seulement.',
            aideModele: 'Par exemple un modèle « vision » de votre fournisseur. « Choisir » '
                'affiche les modèles accessibles avec cette clé.'),
      ],
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerRight,
        child: SecondaryBtn(
            label: _testImage ? 'Test en cours…' : "Tester la lecture d'images",
            icon: Icons.image_search_outlined,
            onTap: _testImage ? null : _testerImages),
      ),
      if (modeleImages.isNotEmpty) ...[
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerRight,
          child: _aide('Modèle utilisé pour les images : $modeleImages'),
        ),
      ],
      const SizedBox(height: 14),
      const Divider(height: 1),
      const SizedBox(height: 14),
      CheckboxListTile(
        value: _consentement,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        onChanged: (v) => setState(() => _consentement = v ?? false),
        title: Text("J'autorise l'envoi aux fournisseurs d'IA choisis des données nécessaires à chaque demande",
            style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
        subtitle: Text('Selon la fonction : noms de clients, montants, lignes de '
            'documents, photo jointe, texte de votre note. Rien ne part sans '
            'une action de votre part.',
            style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text3, height: 1.4)),
      ),
      const SizedBox(height: 16),
      Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.end, children: [
        SecondaryBtn(label: 'Effacer les clés', icon: Icons.delete_outline, onTap: () {
          setState(() {
            _principal.cle.clear();
            _image.cle.clear();
          });
          _enregistrer();
        }),
        PrimaryBtn(label: 'Enregistrer', icon: Icons.save_outlined, onTap: _enregistrer),
      ]),
    ]));
  }
}

// ─────────────────────────────────────────────────────────
//  Onglet Synchronisation (transfert PC ↔ téléphone)
// ─────────────────────────────────────────────────────────
class SynchroTab extends StatelessWidget {
  const SynchroTab({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return CardBox(child: _aide(
          "Le transfert entre appareils n'est pas disponible dans la version web."));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _titre('Comment ça marche'),
        const SizedBox(height: 6),
        _aide('1. Sur le PC : Paramètres → Synchronisation → « Recevoir le téléphone ».\n'
            '2. Sur le téléphone, connecté au MÊME Wi-Fi : saisissez l\'adresse et le '
            'code affichés par le PC, puis récupérez ou envoyez les données.\n\n'
            'Le transfert est complet : les données reçues REMPLACENT celles de '
            "l'appareil qui les reçoit (une copie de sécurité est faite avant). "
            'Travaillez donc sur un appareil à la fois, et transférez en changeant '
            'd\'appareil. Le mot de passe de connexion voyage avec les données ; '
            "la clé de l'IA, non."),
      ])),
      if (!isCompactDevice(context)) ...[
        const SizedBox(height: 16),
        const _ServeurCard(),
      ],
      const SizedBox(height: 16),
      const _ClientCard(),
    ]);
  }
}

class _ServeurCard extends StatefulWidget {
  const _ServeurCard();
  @override
  State<_ServeurCard> createState() => _ServeurCardState();
}

class _ServeurCardState extends State<_ServeurCard> {
  ServeurSynchro? _srv;
  List<String> _ips = const [];
  final _journal = <String>[];

  @override
  void dispose() {
    _srv?.arreter();
    super.dispose();
  }

  Future<void> _demarrer() async {
    final state = context.read<AppState>();
    final srv = ServeurSynchro(
      lireDonnees: () => jsonEncode(state.toJson()),
      recevoirDonnees: (b) => state.restaurer(b, origine: 'Données reçues du téléphone'),
      resume: state.resumeDonnees,
    )..onEvenement = (m) {
        if (mounted) setState(() => _journal.insert(0, '${TimeOfDay.now().format(context)} — $m'));
      };
    try {
      await srv.demarrer();
      final ips = await ServeurSynchro.adressesLocales();
      if (mounted) setState(() { _srv = srv; _ips = ips; });
    } catch (e) {
      if (mounted) _message(context, "Impossible d'ouvrir le port $kPortSynchro : $e", erreur: true);
    }
  }

  Future<void> _arreter() async {
    await _srv?.arreter();
    if (mounted) setState(() => _srv = null);
  }

  @override
  Widget build(BuildContext context) {
    final actif = _srv?.actif ?? false;
    return CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _titre('Ce PC'),
      const SizedBox(height: 6),
      _aide('Ouvre une connexion le temps du transfert. Windows peut demander '
          "l'autorisation du pare-feu : acceptez pour les réseaux privés."),
      const SizedBox(height: 14),
      if (actif) ...[
        Text('ADRESSE DU PC', style: AppTheme.label),
        const SizedBox(height: 4),
        SelectableText(
          _ips.isEmpty ? '(aucune adresse réseau trouvée)' : _ips.map((ip) => '$ip:${_srv!.port}').join('   ou   '),
          style: GoogleFonts.dmSans(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.text1)),
        const SizedBox(height: 10),
        Text('CODE', style: AppTheme.label),
        const SizedBox(height: 4),
        SelectableText(_srv!.code, style: GoogleFonts.dmSans(
            fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 4, color: AppColors.primary)),
        const SizedBox(height: 12),
        for (final l in _journal.take(5))
          Text(l, style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text2)),
        const SizedBox(height: 12),
        SecondaryBtn(label: 'Arrêter la réception', icon: Icons.stop_circle_outlined, onTap: _arreter),
      ] else
        PrimaryBtn(label: 'Recevoir le téléphone', icon: Icons.wifi_tethering, onTap: _demarrer),
    ]));
  }
}

class _ClientCard extends StatefulWidget {
  const _ClientCard();
  @override
  State<_ClientCard> createState() => _ClientCardState();
}

class _ClientCardState extends State<_ClientCard> {
  late final TextEditingController _adresse;
  final _code = TextEditingController();
  Map<String, dynamic>? _distant;
  bool _occupe = false;

  @override
  void initState() {
    super.initState();
    _adresse = TextEditingController(text: context.read<AppState>().appareil.synchroAdresse);
  }

  @override
  void dispose() {
    _adresse.dispose();
    _code.dispose();
    super.dispose();
  }

  ClientSynchro? _client() {
    if (_adresse.text.trim().isEmpty || _code.text.trim().length != 6) {
      _message(context, "Saisissez l'adresse du PC et le code à 6 chiffres.", erreur: true);
      return null;
    }
    final state = context.read<AppState>();
    if (state.appareil.synchroAdresse != _adresse.text.trim()) {
      state.majReglagesAppareil(state.appareil.copie()..synchroAdresse = _adresse.text.trim());
    }
    return ClientSynchro(adresse: _adresse.text, code: _code.text);
  }

  Future<void> _executer(Future<void> Function() f) async {
    setState(() => _occupe = true);
    try {
      await f();
    } on SynchroException catch (e) {
      if (mounted) _message(context, e.message, erreur: true);
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  String _resume(Map<String, dynamic> r) =>
      '${r['clients']} clients · ${r['documents']} documents · ${r['engagements']} engagements · '
      '${r['projets']} projets${(r['derniereActivite'] as String? ?? '').isEmpty ? '' : '\nDernière activité : ${r['derniereActivite']}'}';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _titre(isCompactDevice(context) ? 'Ce téléphone' : 'Depuis cet appareil'),
      const SizedBox(height: 12),
      FieldPair(
        left: TextField(controller: _adresse, keyboardType: TextInputType.url,
            style: GoogleFonts.dmSans(fontSize: 13), decoration: _deco('Adresse du PC (ex. 192.168.1.20:8787)')),
        right: TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6,
            style: GoogleFonts.dmSans(fontSize: 13), decoration: _deco('Code').copyWith(counterText: '')),
      ),
      const SizedBox(height: 12),
      _aide('Cet appareil : ${_resume(state.resumeDonnees())}'),
      if (_distant != null) ...[
        const SizedBox(height: 6),
        _aide('PC : ${_resume(_distant!)}'),
      ],
      const SizedBox(height: 14),
      Wrap(spacing: 10, runSpacing: 10, children: [
        SecondaryBtn(label: 'Comparer', icon: Icons.compare_arrows, onTap: _occupe ? null : () {
          final c = _client();
          if (c == null) return;
          _executer(() async {
            final i = await c.info();
            if (mounted) setState(() => _distant = i);
          });
        }),
        SecondaryBtn(label: 'Récupérer les données du PC', icon: Icons.download, onTap: _occupe ? null : () async {
          final c = _client();
          if (c == null) return;
          if (!await _confirmer(context, 'Récupérer les données du PC ?',
              'Les données de cet appareil seront REMPLACÉES par celles du PC '
              '(une copie de sécurité est faite avant). Le mot de passe de '
              'connexion devient celui du PC.', 'Récupérer')) { return; }
          await _executer(() async {
            final brut = await c.recuperer();
            final ok = state.restaurer(brut, origine: 'Données récupérées depuis le PC');
            if (mounted) _message(this.context, ok ? 'Données du PC récupérées.' : 'Données du PC illisibles : rien n\'a changé.', erreur: !ok);
          });
        }),
        PrimaryBtn(label: 'Envoyer mes données au PC', icon: Icons.upload, onTap: _occupe ? null : () async {
          final c = _client();
          if (c == null) return;
          if (!await _confirmer(context, 'Envoyer vos données au PC ?',
              'Les données du PC seront REMPLACÉES par celles de cet appareil '
              '(le PC fait une copie de sécurité avant).', 'Envoyer')) { return; }
          await _executer(() async {
            await c.envoyer(jsonEncode(state.toJson()));
            if (mounted) _message(this.context, 'Données envoyées au PC.');
          });
        }),
      ]),
    ]));
  }
}

// ─────────────────────────────────────────────────────────
//  Sauvegardes quotidiennes (onglet Données, bureau)
// ─────────────────────────────────────────────────────────
class SauvegardesCard extends StatefulWidget {
  const SauvegardesCard({super.key});
  @override
  State<SauvegardesCard> createState() => _SauvegardesCardState();
}

class _SauvegardesCardState extends State<SauvegardesCard> {
  Future<List<SauvegardeDispo>>? _liste;

  void _rafraichir(Sauvegardes s) => setState(() => _liste = s.lister());

  Future<void> _choisirDossier(AppState state) async {
    final d = await FilePicker.platform.getDirectoryPath(dialogTitle: 'Dossier de sauvegarde secondaire');
    if (d == null) return;
    state.majReglagesAppareil(state.appareil.copie()..dossierSauvegarde = d);
    state.sauvegarderMaintenant();
    if (mounted) _rafraichir(state.sauvegardes!);
  }

  Future<void> _restaurer(AppState state, SauvegardeDispo s) async {
    if (!await _confirmer(context, 'Restaurer cette sauvegarde ?',
        'Toutes les données actuelles seront remplacées par celles du '
        '${Fmt.jour(s.date)}. Elles sont d\'abord mises de côté dans le dossier '
        "de l'application, pour pouvoir revenir en arrière.", 'Restaurer')) { return; }
    try {
      final brut = await state.sauvegardes!.lire(s);
      final ok = state.restaurer(brut, origine: 'Sauvegarde du ${Fmt.jour(s.date)} restaurée');
      if (mounted) {
        _message(context, ok ? 'Sauvegarde du ${Fmt.jour(s.date)} restaurée.'
            : 'Sauvegarde illisible : rien n\'a changé.', erreur: !ok);
      }
    } catch (e) {
      if (mounted) _message(context, 'Lecture impossible : $e', erreur: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final s = state.sauvegardes;
    if (s == null) return const SizedBox.shrink();
    _liste ??= s.lister();
    final secondaire = state.appareil.dossierSauvegarde;
    return CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _titre('Sauvegardes quotidiennes'),
      const SizedBox(height: 6),
      _aide('Une copie complète est faite chaque jour à la première modification, '
          'et les 30 derniers jours sont conservés. Ajoutez un second dossier '
          '(clé USB, OneDrive, disque externe) pour garder une copie hors de ce PC.'),
      const SizedBox(height: 14),
      Text('DOSSIER DE L\'APPLICATION', style: AppTheme.label),
      const SizedBox(height: 4),
      SelectableText(s.dossierPrincipal, style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2)),
      const SizedBox(height: 12),
      Text('DOSSIER SECONDAIRE', style: AppTheme.label),
      const SizedBox(height: 4),
      Text(secondaire.isEmpty ? 'Aucun' : secondaire,
          style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2)),
      if (s.derniereErreur != null) ...[
        const SizedBox(height: 8),
        Text(s.derniereErreur!, style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.red)),
      ],
      const SizedBox(height: 12),
      Wrap(spacing: 10, runSpacing: 10, children: [
        SecondaryBtn(label: secondaire.isEmpty ? 'Choisir un second dossier' : 'Changer de dossier',
            icon: Icons.folder_open, onTap: () => _choisirDossier(state)),
        if (secondaire.isNotEmpty)
          SecondaryBtn(label: 'Retirer', icon: Icons.close, onTap: () {
            state.majReglagesAppareil(state.appareil.copie()..dossierSauvegarde = '');
            _rafraichir(s);
          }),
        PrimaryBtn(label: 'Sauvegarder maintenant', icon: Icons.save_outlined, onTap: () {
          try {
            state.sauvegarderMaintenant();
            _message(context, s.derniereErreur ?? 'Sauvegarde du jour écrite.', erreur: s.derniereErreur != null);
          } catch (e) {
            _message(context, 'Échec de la sauvegarde : $e', erreur: true);
          }
          _rafraichir(s);
        }),
      ]),
      const SizedBox(height: 18),
      Text('RESTAURER', style: AppTheme.label),
      const SizedBox(height: 6),
      FutureBuilder<List<SauvegardeDispo>>(
        future: _liste,
        builder: (context, snap) {
          final l = snap.data ?? const <SauvegardeDispo>[];
          if (snap.connectionState != ConnectionState.done) {
            return const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator());
          }
          if (l.isEmpty) return _aide('Aucune sauvegarde pour le moment.');
          return Column(children: [
            for (final x in l.take(15))
              ListTile(
                dense: true, contentPadding: EdgeInsets.zero,
                leading: Icon(x.secondaire ? Icons.usb : Icons.history, size: 18, color: AppColors.text2),
                title: Text(Fmt.jour(x.date), style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600)),
                subtitle: Text('${(x.taille / 1024).toStringAsFixed(0)} Ko · ${x.secondaire ? 'dossier secondaire' : 'dossier de l\'application'}',
                    style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text3)),
                trailing: TextButton(onPressed: () => _restaurer(state, x),
                    child: Text('Restaurer', style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.primary))),
              ),
          ]);
        },
      ),
    ]));
  }
}
