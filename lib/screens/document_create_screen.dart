import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/models.dart';
import '../core/app_state.dart';
import '../core/utils.dart';
import '../core/document_pagination.dart';
import '../core/catalogue.dart';
import '../core/pdf_generator.dart';
import '../widgets/common.dart';
import '../widgets/document_preview.dart';
import '../widgets/responsive.dart';

// ─────────────────────────────────────────────────────────
//  Main Screen
// ─────────────────────────────────────────────────────────
class DocumentCreateScreen extends StatefulWidget {
  /// Proforma à modifier. `null` = création d'une nouvelle proforma.
  final DocumentItem? existing;
  /// Brouillon de NOUVELLE proforma (duplication, proposition de l'IA) :
  /// préremplit le formulaire sans reprendre ni numéro ni identifiant.
  /// Ignoré si [existing] est fourni.
  final DocumentItem? modele;
  const DocumentCreateScreen({super.key, this.existing, this.modele});

  @override
  State<DocumentCreateScreen> createState() => _DocumentCreateScreenState();
}

class _DocumentCreateScreenState extends State<DocumentCreateScreen> {
  // Seule la proforma se crée ici : la facture et le BL sont générés
  // automatiquement à la validation de la proforma (voir AppState).
  static const _type = 'proforma';
  final _clientCtrl    = TextEditingController();
  final _clientAddrCtrl = TextEditingController();
  final _objetCtrl     = TextEditingController();
  final _dateCtrl      = TextEditingController();
  final List<LineItem> _lines = [];
  // Client sélectionné dans l'autocomplete : sert à filtrer la liste des
  // projets proposés ET devient le `clientId` du document enregistré.
  // `null` tant qu'aucun client n'a été choisi dans l'autocomplete (nom saisi
  // librement, ou champ pas encore rempli).
  int? _clientId;
  int? _projetId;
  // Statut conservé tel quel à l'édition (§ défaut 2) : une nouvelle
  // proforma démarre à 'cours', une existante garde le sien, y compris
  // 'validee' — sans quoi l'enregistrer la dévaliderait silencieusement
  // alors que sa facture et son BL restent émis.
  String _statut = 'cours';

  bool get _isEdit => widget.existing != null;

  // Une proforma validée a déjà produit une facture, un BL et un engagement
  // rattachés à SON projet (§ défaut 2) : son lien de projet est figé avec
  // eux, la réassigner ici décrocherait silencieusement l'argent du physique.
  bool get _projetVerrouille => _statut == 'validee';

  // Toute la fiche est figée pour une proforma déjà validée (défaut critique,
  // revue Lot D), pas seulement son projet : sa facture, son BL et son
  // engagement ont été générés depuis CE contenu (client, lignes, montant...)
  // et restent figés dessus — le modifier ici les désynchroniserait sans que
  // rien ne le signale. En pratique cet écran ne devrait jamais s'ouvrir sur
  // un tel document : « Modifier » explique pourquoi au lieu d'y naviguer
  // (voir documents_list_screen.dart). Ce verrou visuel est la dernière ligne
  // de défense ; `AppState.saveOrUpdateProforma` refuse de toute façon
  // d'enregistrer quoi que ce soit dans ce cas.
  bool get _verrouillee => _statut == 'validee';

  // Seules les lignes portant une désignation comptent : ce sont les seules
  // que l'enregistrement conserve (`_commit`) et que l'aperçu et le PDF
  // impriment (`DocumentPagination.visible`). Sommer toutes les lignes
  // affichait un TOTAL sans ligne correspondante, et la facture générée à la
  // validation (qui resomme les lignes) ne valait plus la proforma.
  double get _montant =>
      DocumentPagination.visible(_lines).fold(0, (s, l) => s + l.total);

  /// Nom du client choisi dans la liste, pour savoir si le texte du champ le
  /// désigne encore (voir `_suivreClient`).
  String? _clientNom;

  bool _saving = false;
  bool _downloading = false;

  // Numéro/date/id verrouillés à la 1ʳᵉ génération : les téléchargements ou
  // impressions suivants réutilisent (et mettent à jour) le même document, au
  // lieu d'en créer un nouveau et de « brûler » un numéro à chaque fois.
  String? _committedNumero;
  String? _committedDate;
  int? _docId;

  String _refFor(int idx) => (idx + 1).toString().padLeft(2, '0');

  // Numéro affiché : celui déjà verrouillé s'il existe, sinon le prochain
  // disponible (compteur du jour, repart à 01 chaque jour). La facture et le BL
  // en sont dérivés à la validation (voir DocNumero).
  String _numeroFor(AppState state) =>
      _committedNumero ??
      DocNumero.next(state.settings.prefix, _type, state.documents['proforma'] ?? [], DateTime.now(),
          startNum: state.settings.startNum);

  // Fige numéro + date + id pour la session (sans encore enregistrer), pour que
  // le PDF et l'enregistrement portent le même numéro.
  void _lockNumero(AppState state) {
    if (_committedNumero != null) return;
    final now = DateTime.now();
    _docId = state.nextId();
    _committedDate = Fmt.jour(now);
    _committedNumero = DocNumero.next(
        state.settings.prefix, _type, state.documents['proforma'] ?? [], now,
        startNum: state.settings.startNum);
  }

  // Enregistre (ou met à jour) la proforma dans l'app avec le contenu courant.
  // C'est ce qui fait avancer le compteur du jour : le prochain document ce
  // jour-là prendra le numéro suivant.
  void _commit(AppState state) {
    _lockNumero(state);
    state.saveOrUpdateProforma(DocumentItem(
      id: _docId!,
      numero: _committedNumero!,
      date: _committedDate!,
      dateAffichee: _dateCtrl.text.trim(),
      clientId: _clientId,
      client: _clientCtrl.text.isNotEmpty ? _clientCtrl.text : 'Client non spécifié',
      clientAddr: _clientAddrCtrl.text,
      objet: _objetCtrl.text.isNotEmpty ? _objetCtrl.text : '—',
      montant: _montant,
      statut: _statut,
      projetId: _projetId,
      lines: _lines
          .where((l) => l.designation.trim().isNotEmpty)
          // `copie()` et non un LineItem reconstruit : la quantité livrée,
          // saisie depuis Projets, doit survivre à une modification de la
          // proforma — sans quoi l'avancement physique retombait à zéro.
          .map((l) => l.copie())
          .toList(),
    ));
  }

  // ── PDF helper ───────────────────────────────────────
  Future<List<int>> _buildPdf(AppState state) => PdfGenerator.generate(
    settings: state.settings,
    type: _type,
    numero: _numeroFor(state),
    date: _dateCtrl.text,
    client: _clientCtrl.text,
    clientAddr: _clientAddrCtrl.text,
    objet: _objetCtrl.text,
    lines: List.from(_lines),
    montant: _montant,
    conditions: state.settings.conditions,
  );

  // ── Enregistrer ──────────────────────────────────────
  Future<void> _saveDocument(AppState state) async {
    setState(() => _saving = true);
    _commit(state);
    state.setCreating(false);
  }

  // ── Enregistrer + facture et BL ──────────────────────
  // Une proforma annulée ou déjà validée ne se valide pas d'ici.
  bool get _peutValider => !_verrouillee && _statut == 'cours';

  /// Enregistre la proforma PUIS la valide : la facture et le bon de
  /// livraison sont générés avec le même numéro, et la créance naît — le
  /// même geste que « Validée » dans la liste des documents, en un clic
  /// depuis la proforma préparée (notamment par l'IA).
  Future<void> _enregistrerEtValider(AppState state) async {
    if (DocumentPagination.visible(_lines).isEmpty) {
      _showError('Ajoutez au moins une ligne avant de générer la facture.');
      return;
    }
    final client = _clientCtrl.text.trim();
    if (client.isEmpty) {
      _showError('Renseignez le client avant de générer la facture : la créance est à son nom.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Générer la facture et le BL ?', style: GoogleFonts.dmSans(
            fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
        content: SizedBox(
          width: dialogWidth(ctx, 420),
          child: Text(
            'La proforma est enregistrée puis validée : la facture et le bon de '
            'livraison sont générés avec le même numéro, et une créance de '
            '${Fmt.money(_montant)} sur $client entre dans le suivi.\n\n'
            "À faire une fois l'offre acceptée par le client. Tant qu'aucun "
            "règlement n'est enregistré, « Dévalider » dans la liste des "
            "documents défait l'opération.",
            style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2, height: 1.5)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Annuler', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2))),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true),
              child: Text('Générer', style: GoogleFonts.dmSans(
                  fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    _commit(state);
    state.validateProforma(_docId!);
    final n = _committedNumero!;
    _showSuccess('Proforma $n enregistrée — facture ${DocNumero.retype(n, 'facture')} '
        'et BL ${DocNumero.retype(n, 'bl')} générés.');
    state.setCreating(false);
  }

  // ── Imprimer ─────────────────────────────────────────
  Future<void> _print(AppState state) async {
    try {
      _lockNumero(state);
      final bytes = await _buildPdf(state);
      final imprime = await PdfGenerator.printDoc(bytes);
      // Imprimé = document enregistré. Une impression ANNULÉE ne consomme
      // pas le numéro du jour, comme un téléchargement abandonné.
      if (imprime) _commit(state);
    } catch (e) {
      if (mounted) _showError('Erreur impression : $e');
    }
  }

  // ── Télécharger (boîte "Enregistrer sous" → Téléchargements) ─────────
  Future<void> _download(AppState state) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      _lockNumero(state);
      final bytes = await _buildPdf(state);
      final path = await PdfGenerator.saveWithDialog(
          bytes: bytes, type: _type, numero: _committedNumero!,
          prefixe: state.settings.prefix);
      if (path != null) {
        _commit(state); // le PDF a bien été enregistré → on consigne le document
        if (mounted) _showSuccess('PDF enregistré :\n$path');
      }
    } catch (e) {
      if (mounted) _showError('Erreur téléchargement : $e');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _showSuccess(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        const Icon(Icons.check_circle_outline, color: Colors.white, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(msg,
            style: const TextStyle(fontSize: 13))),
      ]),
      backgroundColor: AppColors.green,
      duration: const Duration(seconds: 5),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      margin: const EdgeInsets.all(16),
    ));
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        const Icon(Icons.error_outline, color: Colors.white, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(msg,
            style: const TextStyle(fontSize: 13))),
      ]),
      backgroundColor: AppColors.red,
      duration: const Duration(seconds: 5),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      margin: const EdgeInsets.all(16),
    ));
  }

  @override
  void initState() {
    super.initState();
    final doc = widget.existing;
    if (doc != null) {
      // Modification : on reprend le document tel quel. Numéro, date de
      // création et id sont conservés, donc l'enregistrement met à jour la
      // proforma existante au lieu d'en créer une seconde.
      _committedNumero = doc.numero;
      _committedDate = doc.date;
      _docId = doc.id;
      _clientCtrl.text = doc.client;
      _clientAddrCtrl.text = doc.clientAddr;
      _objetCtrl.text = doc.objet;
      _dateCtrl.text = doc.dateAffichee;
      _clientId = doc.clientId;
      _clientNom = doc.client;
      _projetId = doc.projetId;
      _statut = doc.statut;
      _lines.addAll(doc.lines.map((l) => l.copie()));
    } else if (widget.modele != null) {
      final m = widget.modele!;
      _clientCtrl.text = m.client;
      _clientAddrCtrl.text = m.clientAddr;
      _objetCtrl.text = m.objet;
      _clientId = m.clientId;
      _clientNom = m.clientId != null ? m.client : null;
      _projetId = m.projetId;
      for (var i = 0; i < m.lines.length; i++) {
        _lines.add(m.lines[i].copie()..ref = _refFor(i));
      }
    }
    // Une ligne vide de départ, pour saisir sans avoir à cliquer « Ajouter ».
    if (_lines.isEmpty) _lines.add(LineItem(ref: '01', designation: '', qte: 1, pu: 0));
    _clientCtrl.addListener(_suivreClient);
    _clientCtrl.addListener(_rebuild);
    _clientAddrCtrl.addListener(_rebuild);
    _objetCtrl.addListener(_rebuild);
    _dateCtrl.addListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  /// Délie le client choisi dès que le nom saisi ne le désigne plus. Sans
  /// cela, choisir « Alpha » puis retaper « Beta SARL » enregistrait le nom
  /// de Beta avec l'id d'Alpha — et la créance générée à la validation était
  /// comptée dans le chiffre d'affaires d'Alpha.
  void _suivreClient() {
    if (_clientId != null && _clientCtrl.text.trim() != _clientNom?.trim()) {
      _clientId = null;
      _clientNom = null;
    }
  }

  @override
  void dispose() {
    _clientCtrl.dispose();
    _clientAddrCtrl.dispose();
    _objetCtrl.dispose();
    _dateCtrl.dispose();
    super.dispose();
  }

  void _addLine() {
    setState(() => _lines.add(LineItem(ref: _refFor(_lines.length), designation: '', qte: 1, pu: 0)));
  }

  void _removeLine(int i) {
    if (_lines.length > 1) {
      setState(() {
        _lines.removeAt(i);
        for (var j = 0; j < _lines.length; j++) {
          _lines[j].ref = _refFor(j);
        }
      });
    }
  }

  /// Construit l'aperçu A4. `showToolbar` est laissé à la charge de l'appelant :
  /// sur bureau la barre d'outils vit dans l'aperçu lui-même, sur téléphone
  /// elle est portée par la page plein écran.
  DocumentPreview _preview(AppState state, {bool showToolbar = true}) => DocumentPreview(
    type: _type,
    numero: _numeroFor(state),
    settings: state.settings,
    date: _dateCtrl.text,
    client: _clientCtrl.text,
    clientAddr: _clientAddrCtrl.text,
    objet: _objetCtrl.text,
    lines: List.from(_lines),
    montant: _montant,
    conditions: state.settings.conditions,
    showToolbar: showToolbar,
    onPrint: () => _print(state),
    onDownload: _downloading ? null : () => _download(state),
  );

  Widget _formPanel(AppState state) => _FormPanel(
    clientCtrl: _clientCtrl,
    clientAddrCtrl: _clientAddrCtrl,
    objetCtrl: _objetCtrl,
    dateCtrl: _dateCtrl,
    lines: _lines,
    onAddLine: _addLine,
    onRemoveLine: _removeLine,
    montant: _montant,
    onLineChanged: () => setState(() {}),
    clients: state.clients,
    onClientSelected: (c) {
      // L'id et le nom d'abord : changer le texte déclenche `_suivreClient`,
      // qui doit alors reconnaître le client qu'on vient de choisir.
      _clientId = c.id;
      _clientNom = c.name;
      _clientCtrl.text = c.name;
      if (c.address.isNotEmpty) _clientAddrCtrl.text = c.address;
      setState(() {});
    },
    projets: state.projets,
    clientId: _clientId,
    projetId: _projetId,
    projetVerrouille: _projetVerrouille,
    onProjetChanged: (v) => setState(() => _projetId = v),
  );

  /// Ouvre l'aperçu A4 en plein écran, zoomable.
  ///
  /// Sur téléphone l'aperçu ne peut pas rester à côté du formulaire : il
  /// ferait environ 330 px de large pour un texte composé en 8,5 pt.
  void _ouvrirApercu(AppState state) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (ctx) => _ApercuPleinEcran(
        titre: 'Aperçu · ${_numeroFor(state)}',
        preview: _preview(state, showToolbar: false),
        onPrint: () => _print(state),
        onDownload: _downloading ? null : () => _download(state),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final phone = isPhone(context);

    final form = SingleChildScrollView(
      padding: pagePadding(context),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1340),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header ──────────────────────────────────
            Row(children: [
              GestureDetector(
                onTap: () => state.setCreating(false),
                child: const Icon(Icons.arrow_back_ios_new_rounded, size: 16, color: AppColors.text2),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_isEdit ? 'Modifier la proforma' : 'Nouvelle Proforma', style: AppTheme.h1),
                const SizedBox(height: 3),
                Text(
                  _isEdit
                      ? 'Proforma ${widget.existing!.numero} — le numéro et la date de création sont conservés.'
                      : 'Remplissez la proforma : la facture et le BL seront générés à sa validation.',
                  style: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text3)),
              ])),
              // Sur téléphone, Annuler et Enregistrer descendent dans la
              // barre d'actions basse, toujours visible.
              if (!phone) ...[
                SecondaryBtn(label: 'Annuler', onTap: () => state.setCreating(false)),
                const SizedBox(width: 12),
                if (_peutValider) ...[
                  SecondaryBtn(
                    label: 'Enregistrer + facture et BL',
                    icon: Icons.receipt_long_outlined,
                    onTap: _saving ? null : () => _enregistrerEtValider(state),
                  ),
                  const SizedBox(width: 12),
                ],
                PrimaryBtn(
                  label: _saving ? 'Enregistrement...' : 'Enregistrer',
                  icon: Icons.save_outlined,
                  onTap: (_saving || _verrouillee) ? null : () => _saveDocument(state),
                ),
              ],
            ]),
            if (_verrouillee) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.orange.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.orange.withValues(alpha: 0.4)),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.lock_outline, size: 16, color: AppColors.orange),
                  const SizedBox(width: 8),
                  Expanded(child: Text(
                    'Proforma validée : lecture seule. La facture et le bon de '
                    'livraison sont déjà émis, et la créance figure en '
                    'comptabilité — les modifier ici les désynchroniserait. '
                    'Utilisez « Dévalider » depuis la liste des documents '
                    '(tant qu\'aucun règlement n\'est enregistré) pour corriger '
                    'cette proforma.',
                    style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text2, height: 1.4),
                  )),
                ]),
              ),
            ],
            const SizedBox(height: 24),

            // Une proforma validée est figée : IgnorePointer bloque toute
            // saisie (client, lignes, dates...) même si l'écran est atteint
            // par une autre voie que « Modifier » — voir `_verrouillee`.
            IgnorePointer(
              ignoring: _verrouillee,
              child: Opacity(
                opacity: _verrouillee ? 0.6 : 1,
                child: phone
                    // Formulaire seul : l'aperçu s'ouvre à la demande.
                    ? _formPanel(state)
                    // L'aperçu reste à droite et rétrécit avec l'écran (l'A4
                    // est en AspectRatio) ; il ne passe dessous que sur écran
                    // étroit.
                    : LayoutBuilder(builder: (context, constraints) => ResponsiveSplit(
                        sideWidth: math.min(530, constraints.maxWidth * 0.44),
                        breakpoint: 700,
                        spacing: 20,
                        main: _formPanel(state),
                        side: _preview(state),
                      )),
              ),
            ),
          ],
        ),
      ),
    );

    if (!phone) return form;

    // Barre d'actions basse : Aperçu / Annuler / Enregistrer restent
    // atteignables sans remonter tout le formulaire.
    return Column(children: [
      Expanded(child: form),
      Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_peutValider) ...[
            SecondaryBtn(
              label: 'Enregistrer + facture et BL',
              icon: Icons.receipt_long_outlined,
              onTap: _saving ? null : () => _enregistrerEtValider(state),
            ),
            const SizedBox(height: 8),
          ],
          Row(children: [
            Expanded(child: SecondaryBtn(
              label: 'Aperçu',
              icon: Icons.remove_red_eye_outlined,
              onTap: () => _ouvrirApercu(state),
            )),
            const SizedBox(width: 10),
            Expanded(child: PrimaryBtn(
              label: _saving ? 'Enregistrement...' : 'Enregistrer',
              icon: Icons.save_outlined,
              onTap: (_saving || _verrouillee) ? null : () => _saveDocument(state),
            )),
          ]),
        ]),
      ),
    ]);
  }
}

// ─────────────────────────────────────────────────────────
//  Aperçu A4 plein écran (téléphone)
// ─────────────────────────────────────────────────────────
class _ApercuPleinEcran extends StatelessWidget {
  final String titre;
  final Widget preview;
  final VoidCallback onPrint;
  final VoidCallback? onDownload;

  const _ApercuPleinEcran({
    required this.titre,
    required this.preview,
    required this.onPrint,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        surfaceTintColor: AppColors.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: const Border(bottom: BorderSide(color: AppColors.border)),
        title: Text(titre, style: GoogleFonts.dmSans(
            fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1)),
        actions: [
          IconButton(
            tooltip: 'Imprimer',
            icon: const Icon(Icons.print_outlined, size: 20, color: AppColors.text2),
            onPressed: onPrint,
          ),
          IconButton(
            tooltip: 'Enregistrer le PDF',
            icon: Icon(Icons.download_outlined, size: 20, color: AppColors.primary),
            onPressed: onDownload,
          ),
          const SizedBox(width: 4),
        ],
      ),
      // Le pincement permet d'agrandir le document, dont le texte est composé
      // à la taille réelle d'un A4 (8,5 pt) et donc minuscule à l'écran.
      body: InteractiveViewer(
        maxScale: 5,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: preview,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────
//  Form Panel  (conditions gérées dans Paramètres)
// ─────────────────────────────────────────────────────────
class _FormPanel extends StatelessWidget {
  final TextEditingController clientCtrl, clientAddrCtrl, objetCtrl, dateCtrl;
  final List<LineItem> lines;
  final VoidCallback onAddLine;
  final ValueChanged<int> onRemoveLine;
  final double montant;
  final VoidCallback onLineChanged;
  final List<Client> clients;
  final ValueChanged<Client> onClientSelected;
  final List<Projet> projets;
  final int? clientId;
  final int? projetId;
  final bool projetVerrouille;
  final ValueChanged<int?> onProjetChanged;

  const _FormPanel({
    required this.clientCtrl, required this.clientAddrCtrl,
    required this.objetCtrl, required this.dateCtrl,
    required this.lines, required this.onAddLine, required this.onRemoveLine,
    required this.montant,
    required this.onLineChanged, required this.clients,
    required this.onClientSelected,
    required this.projets, required this.clientId,
    required this.projetId, required this.projetVerrouille,
    required this.onProjetChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      // ── Infos générales ──────────────────────────────
      CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Informations générales',
            style: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1)),
        const SizedBox(height: 14),
        // Client autocomplete — auto-fills address
        _ClientAutocomplete(
          controller: clientCtrl,
          clients: clients,
          onSelected: onClientSelected,
        ),
        if (projets.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('PROJET', style: AppTheme.label),
          const SizedBox(height: 6),
          DropdownButtonFormField<int?>(
            initialValue: projetId,
            // Même raison que le menu Client du formulaire projet : sans
            // `isExpanded`, la largeur intrinsèque du plus long nom de projet
            // fait déborder le conteneur.
            isExpanded: true,
            decoration: _inputDeco('Aucun projet'),
            // Verrouillé : garde le projet courant même s'il ne passe plus
            // les filtres ci-dessous (client changé, projet entretemps
            // annulé), sinon la valeur affichée ne correspondrait à aucune
            // entrée de la liste.
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('Aucun projet')),
              // Les projets du client sélectionné d'abord, puis LES AUTRES :
              // c'est ce que promettait déjà ce commentaire, mais le code
              // filtrait au lieu de trier (`p.clientId == clientId`). Un
              // projet interne, ou d'un autre client, disparaissait donc du
              // menu dès qu'un client était choisi — et le manager n'avait
              // plus que « Aucun projet » à sélectionner. Règle unique
              // désormais, partagée avec les boîtes de Suivi.
              ...Projet.pourSelecteur(projets,
                      clientId: clientId, selectionne: projetId)
                  .map((p) => DropdownMenuItem<int?>(value: p.id, child: Text(p.nom))),
            ],
            // Une proforma validée a déjà produit sa facture, son BL et son
            // engagement rattachés à ce projet (§ défaut 2) : le lien est
            // figé, on ne le réassigne pas ici.
            onChanged: projetVerrouille ? null : onProjetChanged,
          ),
          if (projetVerrouille) ...[
            const SizedBox(height: 4),
            Text(
              'Proforma déjà validée : la facture et le BL sont émis, le projet ne peut plus changer.',
              style: GoogleFonts.dmSans(fontSize: 10.5, color: AppColors.text3),
            ),
          ],
        ],
        const SizedBox(height: 10),
        _LabelField(label: 'ADRESSE CLIENT', controller: clientAddrCtrl, hint: 'Adresse du client', maxLines: 2),
        const SizedBox(height: 10),
        _LabelField(label: 'OBJET', controller: objetCtrl, hint: 'Objet du document'),
        const SizedBox(height: 10),
        // Saisie libre : laissée vide, aucune date n'apparaît sur le document.
        _LabelField(label: 'DATE (OPTIONNELLE)', controller: dateCtrl,
            hint: 'Ex. 25 Juillet 2026 — vide : aucune date affichée'),
      ])),
      const SizedBox(height: 14),

      // ── Lignes de facturation ────────────────────────
      CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Lignes de facturation',
            style: GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1)),
        const SizedBox(height: 14),
        // Téléphone : chaque ligne porte ses propres libellés, la rangée
        // d'en-têtes n'a plus de sens et le défilement horizontal disparaît.
        if (isPhone(context))
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < lines.length; i++)
              _LineRow(
                // Clé liée à la LIGNE, pas à sa position : avec l'index,
                // supprimer la 1re ligne laissait ses textes affichés sur la
                // rangée désormais liée à la 2e, et la saisie suivante y
                // écrivait le mélange des deux.
                key: ObjectKey(lines[i]),
                line: lines[i],
                canRemove: lines.length > 1,
                onRemove: () => onRemoveLine(i),
                onChanged: onLineChanged,
              ),
          ])
        else
        // En-tête + lignes : défilement horizontal si le panneau est trop
        // étroit (zoom élevé, petite fenêtre) plutôt que d'écraser la colonne
        // Désignation.
        HScrollTable(
          minWidth: 470,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const SizedBox(width: 44, child: _ColHead('N°')),
              const SizedBox(width: 8),
              const Expanded(child: _ColHead('DÉSIGNATION')),
              const SizedBox(width: 8),
              const SizedBox(width: 50, child: _ColHead('QTÉ')),
              const SizedBox(width: 8),
              const SizedBox(width: 96, child: _ColHead('P.U. (FCFA)')),
              const SizedBox(width: 8),
              const SizedBox(width: 96, child: _ColHead('MONTANT')),
              const SizedBox(width: 28),
            ]),
            const SizedBox(height: 6),
            ...lines.asMap().entries.map((e) => _LineRow(
              key: ObjectKey(e.value), // voir la variante téléphone
              line: e.value,
              canRemove: lines.length > 1,
              onRemove: () => onRemoveLine(e.key),
              onChanged: onLineChanged,
            )),
          ]),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: onAddLine,
          child: Row(children: [
            Icon(Icons.add_circle_outline, size: 16, color: AppColors.primary),
            const SizedBox(width: 6),
            Text('Ajouter une ligne',
                style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.primary, fontWeight: FontWeight.w600)),
          ]),
        ),
        const SizedBox(height: 14),
        const Divider(color: AppColors.border),
        const SizedBox(height: 10),
        _TotalRow(label: 'TOTAL', value: Fmt.money(montant), bold: true),
      ])),
    ]);
  }
}

// ─────────────────────────────────────────────────────────
//  Client Autocomplete
// ─────────────────────────────────────────────────────────
/// Contrôleurs d'`Autocomplete` déjà reliés au champ client de l'écran.
final _ecouteurPose = Expando<bool>();

class _ClientAutocomplete extends StatelessWidget {
  final TextEditingController controller;
  final List<Client> clients;
  final ValueChanged<Client> onSelected;

  const _ClientAutocomplete({
    required this.controller,
    required this.clients,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('CLIENT', style: GoogleFonts.dmSans(
          fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.text3, letterSpacing: 0.8)),
      const SizedBox(height: 6),
      Autocomplete<Client>(
        optionsBuilder: (textEditingValue) {
          if (textEditingValue.text.isEmpty) return const [];
          return clients.where((c) =>
              c.name.toLowerCase().contains(textEditingValue.text.toLowerCase()));
        },
        displayStringForOption: (c) => c.name,
        onSelected: onSelected,
        fieldViewBuilder: (ctx, fieldCtrl, focusNode, onSubmit) {
          if (fieldCtrl.text != controller.text && controller.text.isNotEmpty) {
            fieldCtrl.text = controller.text;
          }
          // Un seul écouteur par contrôleur : ce constructeur est rappelé à
          // chaque reconstruction de l'écran (une par frappe), et chaque
          // appel en ajoutait un de plus.
          if (_ecouteurPose[fieldCtrl] != true) {
            _ecouteurPose[fieldCtrl] = true;
            fieldCtrl.addListener(() {
              if (fieldCtrl.text != controller.text) controller.text = fieldCtrl.text;
            });
          }
          return TextField(
            controller: fieldCtrl,
            focusNode: focusNode,
            style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1),
            decoration: _inputDeco('Nom du client...'),
          );
        },
        optionsViewBuilder: (ctx, onSelected2, options) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340, maxHeight: 200),
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: options.length,
                itemBuilder: (ctx, i) {
                  final c = options.elementAt(i);
                  return InkWell(
                    onTap: () => onSelected2(c),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      child: Row(children: [
                        AvatarCircle(initials: c.initials, color: c.color, size: 28, fontSize: 10),
                        const SizedBox(width: 10),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(c.name, style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
                          Text(c.email, style: GoogleFonts.dmSans(fontSize: 11, color: AppColors.text3)),
                          if (c.address.isNotEmpty)
                            Text(c.address, style: GoogleFonts.dmSans(fontSize: 10.5, color: AppColors.text3),
                                overflow: TextOverflow.ellipsis),
                        ])),
                      ]),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

// ─────────────────────────────────────────────────────────
//  Small helpers
// ─────────────────────────────────────────────────────────
InputDecoration _inputDeco(String hint) => InputDecoration(
  hintText: hint,
  hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
  filled: true, fillColor: AppColors.bg,
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border)),
  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border)),
  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: AppColors.primary)),
  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  isDense: true,
);

class _ColHead extends StatelessWidget {
  final String text;
  const _ColHead(this.text);
  @override
  Widget build(BuildContext context) => Text(text, style: GoogleFonts.dmSans(
      fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.text3, letterSpacing: 0.6));
}

class _LabelField extends StatelessWidget {
  final String label, hint;
  final TextEditingController controller;
  final int maxLines;
  const _LabelField({required this.label, required this.controller, required this.hint, this.maxLines = 1});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: GoogleFonts.dmSans(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppColors.text3, letterSpacing: 0.8)),
    const SizedBox(height: 6),
    TextField(controller: controller, maxLines: maxLines,
        style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1), decoration: _inputDeco(hint)),
  ]);
}

class _TotalRow extends StatelessWidget {
  final String label, value; final bool bold;
  const _TotalRow({required this.label, required this.value, this.bold = false});
  @override
  Widget build(BuildContext context) => Row(children: [
    Text(label, style: GoogleFonts.dmSans(
        fontSize: 12, fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
        color: bold ? AppColors.text1 : AppColors.text2, letterSpacing: 0.4)),
    const Spacer(),
    Text(value, style: GoogleFonts.dmSans(
        fontSize: bold ? 15 : 13, fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
        color: bold ? AppColors.primary : AppColors.text1)),
  ]);
}

// ─────────────────────────────────────────────────────────
//  Line Row (StatefulWidget — own controllers prevent cursor reset)
// ─────────────────────────────────────────────────────────
class _LineRow extends StatefulWidget {
  final LineItem line;
  /// Faux sur la dernière ligne restante : `onRemove` (`DocumentCreateScreen
  /// ._removeLine`) refuse alors silencieusement de vider la dernière ligne
  /// (une proforma doit garder au moins une ligne à remplir), donc le bouton
  /// devient réellement inerte plutôt que de rester actif sans effet
  /// (défaut G2, Lot G).
  final bool canRemove;
  final VoidCallback onRemove;
  final VoidCallback onChanged;
  const _LineRow({super.key, required this.line, this.canRemove = true,
      required this.onRemove, required this.onChanged});

  @override
  State<_LineRow> createState() => _LineRowState();
}

class _LineRowState extends State<_LineRow> {
  late TextEditingController _desCtrl, _qteCtrl, _puCtrl;
  final _desFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _desCtrl = TextEditingController(text: widget.line.designation);
    _qteCtrl = TextEditingController(text: widget.line.qte.toString());
    _puCtrl  = TextEditingController(text: widget.line.pu > 0 ? widget.line.pu.toStringAsFixed(0) : '');
  }

  @override
  void didUpdateWidget(_LineRow old) {
    super.didUpdateWidget(old);
    if (old.line.ref != widget.line.ref) setState(() {});
  }

  @override
  void dispose() { _desCtrl.dispose(); _qteCtrl.dispose(); _puCtrl.dispose(); _desFocus.dispose(); super.dispose(); }

  /// Désignation avec suggestions du catalogue (articles déjà facturés) :
  /// choisir une suggestion reprend aussi le dernier prix pratiqué.
  Widget _designation(LineItem line) => RawAutocomplete<ArticleCatalogue>(
    textEditingController: _desCtrl,
    focusNode: _desFocus,
    optionsBuilder: (v) {
      if (!mounted) return const [];
      final docs = context.read<AppState>().documents;
      return Catalogue.rechercher(Catalogue.depuis(docs), v.text)
          .where((a) => a.designation != v.text.trim());
    },
    displayStringForOption: (a) => a.designation,
    onSelected: (a) {
      line.designation = a.designation;
      line.pu = a.dernierPrix;
      _puCtrl.text = a.dernierPrix.toStringAsFixed(0);
      widget.onChanged();
    },
    fieldViewBuilder: (ctx, ctrl, focus, onSubmit) => _tf(ctrl, focusNode: focus,
        hint: 'Désignation du produit/service',
        onChanged: (v) { line.designation = v; widget.onChanged(); }),
    optionsViewBuilder: (ctx, onSelected, options) => Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380, maxHeight: 240),
          child: ListView(
            shrinkWrap: true, padding: EdgeInsets.zero,
            children: [
              for (final a in options)
                InkWell(
                  onTap: () => onSelected(a),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    child: Row(children: [
                      Expanded(child: Text(a.designation, overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1))),
                      const SizedBox(width: 10),
                      Text(Fmt.money(a.dernierPrix), style: GoogleFonts.dmSans(
                          fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.text2)),
                    ]),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _cell(Widget child) => Padding(padding: const EdgeInsets.only(bottom: 8), child: child);

  TextField _tf(TextEditingController ctrl, {String hint = '', bool numeric = false,
      FocusNode? focusNode, required ValueChanged<String> onChanged}) => TextField(
    controller: ctrl, onChanged: onChanged, focusNode: focusNode,
    keyboardType: numeric ? TextInputType.number : TextInputType.text,
    // 12 chiffres au plus : au-delà, une faute de frappe produisait un prix
    // que ni le total ni le montant en lettres ne savaient écrire.
    inputFormatters: numeric
        ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)]
        : null,
    style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1),
    decoration: InputDecoration(
      hintText: hint, hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
      filled: true, fillColor: AppColors.bg,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: AppColors.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: AppColors.border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: AppColors.primary)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), isDense: true,
    ),
  );

  /// Encadré gris affichant une valeur calculée (référence, total).
  Widget _readonlyBox(String text, {Alignment align = Alignment.center}) => Container(
    height: 36, alignment: align,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(6)),
    child: Text(text, style: GoogleFonts.dmSans(
        fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
  );

  @override
  Widget build(BuildContext context) {
    final line = widget.line;

    final designation = _designation(line);
    final qte = _tf(_qteCtrl, numeric: true,
        onChanged: (v) { line.qte = int.tryParse(v) ?? 1; widget.onChanged(); });
    final pu = _tf(_puCtrl, hint: '0', numeric: true,
        onChanged: (v) { line.pu = double.tryParse(v) ?? 0; widget.onChanged(); });

    // Téléphone : la désignation occupe sa propre ligne, quantité, prix
    // unitaire et total se partagent celle du dessous. Aligner les cinq
    // colonnes sur 288 px utiles obligerait à saisir en défilant
    // latéralement — la pire des manipulations au doigt.
    if (isPhone(context)) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('LIGNE ${line.ref}', style: AppTheme.label),
            const Spacer(),
            IconButton(
              tooltip: widget.canRemove
                  ? 'Retirer la ligne'
                  : 'La proforma doit garder au moins une ligne',
              icon: Icon(Icons.close, size: 18,
                  color: widget.canRemove ? AppColors.text3 : AppColors.border),
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              onPressed: widget.canRemove ? widget.onRemove : null,
            ),
          ]),
          const SizedBox(height: 6),
          designation,
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            SizedBox(width: 56, child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text('QTÉ', style: AppTheme.label), const SizedBox(height: 4), qte],
            )),
            const SizedBox(width: 8),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Text('P.U.', style: AppTheme.label), const SizedBox(height: 4), pu],
            )),
            const SizedBox(width: 8),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('MONTANT', style: AppTheme.label),
                const SizedBox(height: 4),
                _readonlyBox(Fmt.number(line.total), align: Alignment.centerRight),
              ],
            )),
          ]),
        ]),
      );
    }

    return _cell(Row(children: [
      SizedBox(width: 44, child: _readonlyBox(line.ref)),
      const SizedBox(width: 8),
      Expanded(child: designation),
      const SizedBox(width: 8),
      SizedBox(width: 50, child: qte),
      const SizedBox(width: 8),
      SizedBox(width: 96, child: pu),
      const SizedBox(width: 8),
      SizedBox(width: 96, child: _readonlyBox(Fmt.number(line.total), align: Alignment.centerRight)),
      const SizedBox(width: 8),
      Tooltip(
        message: widget.canRemove
            ? 'Retirer la ligne'
            : 'La proforma doit garder au moins une ligne',
        // `onTap: null` sur la dernière ligne : sans quoi le curseur `click`
        // et le tap restent actifs (le style grisé, seul, ne ferait que
        // MENTIR sur l'état réel du contrôle — exactement le défaut visé,
        // voir le commentaire de `canRemove`).
        child: GestureDetector(
          onTap: widget.canRemove ? widget.onRemove : null,
          child: Icon(Icons.close, size: 16,
              color: widget.canRemove ? AppColors.text3 : AppColors.border),
        ),
      ),
    ]));
  }
}
