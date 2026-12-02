import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../core/app_state.dart';
import '../core/ia/assistant_ia.dart';
import '../core/models.dart';
import '../core/synthese.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../widgets/common.dart';
import '../widgets/ia_widgets.dart';
import '../widgets/responsive.dart';

/// Assistant : création de proformas et de projets (texte, voix, image),
/// questions sur les données, synthèse du lundi, note dictée.
///
/// La synthèse se calcule sans IA (règles sur les données) : elle reste
/// disponible hors ligne et sans clé. Les deux autres onglets demandent
/// l'IA, et le disent.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});
  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return SingleChildScrollView(
      padding: pagePadding(context),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SectionHeader(
            title: 'Assistant',
            subtitle: 'Proformas et projets en texte, voix ou image, questions sur vos chiffres, synthèse, notes.',
          ),
          if (!state.iaPrete) ...[
            const SizedBox(height: 16),
            _InviteIa(state: state),
          ],
          const SizedBox(height: 20),
          AppTabBar(
            tabs: const ['Créer', 'Questions', 'Synthèse', 'Note dictée'],
            selected: _tab,
            onChanged: (i) => setState(() => _tab = i),
          ),
          const SizedBox(height: 20),
          // Les onglets gardent leur état (conversation en cours) quand on
          // passe de l'un à l'autre.
          IndexedStack(index: _tab, children: const [
            _CreerTab(), _QuestionsTab(), _SyntheseTab(), _NoteDicteeTab(),
          ]),
        ]),
      ),
    );
  }
}

class _InviteIa extends StatelessWidget {
  final AppState state;
  const _InviteIa({required this.state});
  @override
  Widget build(BuildContext context) => CardBox(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          const Icon(Icons.auto_awesome, size: 18, color: AppColors.purple),
          const SizedBox(width: 10),
          Expanded(child: Text(
            state.iaParAdministrateur && state.profil!.ia == null
                ? "L'IA n'est pas encore activée. La synthèse fonctionne déjà ; le reste "
                  'sera disponible dès que votre administrateur aura configuré le service '
                  "d'IA avec la clé API de votre compte."
                : "L'IA n'est pas encore activée. La synthèse fonctionne déjà ; les "
                  'questions et les notes dictées demandent un service d\'IA, à '
                  'choisir dans les paramètres.',
            style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2, height: 1.4))),
          if (!(state.iaParAdministrateur && state.profil!.ia == null)) ...[
            const SizedBox(width: 10),
            SecondaryBtn(label: state.iaParAdministrateur ? 'Autoriser' : 'Configurer',
                onTap: () => state.ouvrirParametres('IA')),
          ],
        ]),
      );
}

// ── Créer : proforma ou projet, en texte, voix ou image ─────
class _CreerTab extends StatelessWidget {
  const _CreerTab();

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _CarteCreation(
          cible: CibleIa.proforma,
          titre: 'Proforma, facture et BL',
          texte: "Décrivez, dictez ou photographiez la commande : l'IA prépare la "
              'proforma (client, lignes, prix de vos documents). Après relecture, '
              '« Enregistrer + facture et BL » génère aussi la facture et le bon de livraison.',
          icone: Icons.description_outlined,
        ),
        if (context.watch<AppState>().moduleActif('projets')) ...const [
        SizedBox(height: 16),
        _CarteCreation(
          cible: CibleIa.projet,
          titre: 'Projet',
          texte: "Décrivez, dictez ou photographiez le projet : l'IA prépare la fiche "
              "(nom, client, type, dates, jalons, mode d'avancement), que vous relisez avant de la créer.",
          icone: Icons.view_kanban_outlined,
        ),
        ],
      ]);
}

class _CarteCreation extends StatelessWidget {
  final CibleIa cible;
  final String titre;
  final String texte;
  final IconData icone;
  const _CarteCreation({required this.cible, required this.titre, required this.texte, required this.icone});

  @override
  Widget build(BuildContext context) => CardBox(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icone, size: 20, color: AppColors.primary),
            const SizedBox(width: 10),
            Expanded(child: Text(titre, style: GoogleFonts.dmSans(
                fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1))),
          ]),
          const SizedBox(height: 6),
          Text(texte, style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2, height: 1.45)),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final m in ModeSaisieIa.values)
              SecondaryBtn(
                label: m.libelle,
                icon: m.icone,
                onTap: () => ouvrirCreationIa(context, cible, mode: m),
              ),
          ]),
        ]),
      );
}

// ── Questions ─────────────────────────────────────────────
class _QuestionsTab extends StatefulWidget {
  const _QuestionsTab();
  @override
  State<_QuestionsTab> createState() => _QuestionsTabState();
}

class _QuestionsTabState extends State<_QuestionsTab> {
  final _ctrl = TextEditingController();
  final _historique = <Map<String, dynamic>>[];
  final _bulles = <(bool, String)>[]; // (vient du manager, texte)
  bool _occupe = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _envoyer([String? texte]) async {
    final q = (texte ?? _ctrl.text).trim();
    if (q.isEmpty || _occupe) return;
    final ia = assistantOuInviter(context);
    if (ia == null) return;
    setState(() { _bulles.add((true, q)); _occupe = true; _ctrl.clear(); });
    // Copie : en cas d'erreur, la conversation reste dans son état d'avant.
    final travail = List<Map<String, dynamic>>.of(_historique);
    try {
      final rep = await ia.repondre(travail, q);
      _historique..clear()..addAll(travail);
      if (mounted) setState(() => _bulles.add((false, rep)));
    } catch (e) {
      if (mounted) {
        setState(() => _bulles.removeLast());
        afficherErreurIa(context, e);
        _ctrl.text = q;
      }
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final premierClient = state.clients.isEmpty ? null : state.clients.first.name;
    final annee = DateTime.now().year;
    final suggestions = [
      if (premierClient != null) "Combien $premierClient m'a payé en $annee ?",
      'Quels projets sont en retard ?',
      'Qui me doit de l\'argent en retard ?',
      'Quel est mon bénéfice du mois dernier ?',
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_bulles.isEmpty)
        CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Posez une question sur vos données', style: GoogleFonts.dmSans(
              fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1)),
          const SizedBox(height: 6),
          Text("L'assistant consulte vos clients, documents, engagements et projets "
              "en lecture seule : il ne modifie rien. Ses chiffres viennent des "
              'mêmes calculs que l\'application.',
              style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3, height: 1.45)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in suggestions)
              ActionChip(
                label: Text(s, style: GoogleFonts.dmSans(fontSize: 12.5)),
                onPressed: _occupe ? null : () => _envoyer(s),
                backgroundColor: AppColors.bg,
                side: const BorderSide(color: AppColors.border),
              ),
          ]),
        ]))
      else
        for (final (moi, texte) in _bulles)
          Align(
            alignment: moi ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              constraints: const BoxConstraints(maxWidth: 640),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: moi ? AppColors.primary : AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: moi ? null : Border.all(color: AppColors.border),
              ),
              child: SelectableText(texte, style: GoogleFonts.dmSans(
                  fontSize: 13.5, height: 1.45, color: moi ? Colors.white : AppColors.text1)),
            ),
          ),
      if (_occupe)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Text("L'assistant consulte vos données…", style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3)),
          ]),
        ),
      const SizedBox(height: 12),
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: TextField(
          controller: _ctrl,
          minLines: 1, maxLines: 4,
          enabled: !_occupe,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _envoyer(),
          style: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text1),
          decoration: InputDecoration(
            hintText: 'Votre question…',
            hintStyle: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text3),
            filled: true, fillColor: AppColors.surface,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.border)),
          ),
        )),
        const SizedBox(width: 8),
        IconButton.filled(
          tooltip: 'Envoyer',
          onPressed: _occupe ? null : () => _envoyer(),
          icon: const Icon(Icons.send_rounded, size: 18),
          style: IconButton.styleFrom(backgroundColor: AppColors.primary),
        ),
      ]),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: Text(astuceDictee, style: GoogleFonts.dmSans(fontSize: 11.5, color: AppColors.text3))),
        if (_bulles.isNotEmpty)
          TextButton(
            onPressed: _occupe ? null : () => setState(() { _bulles.clear(); _historique.clear(); }),
            child: Text('Nouvelle conversation', style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2)),
          ),
      ]),
    ]);
  }
}

// ── Synthèse du lundi ─────────────────────────────────────
class _SyntheseTab extends StatefulWidget {
  const _SyntheseTab();
  @override
  State<_SyntheseTab> createState() => _SyntheseTabState();
}

class _SyntheseTabState extends State<_SyntheseTab> {
  String? _redaction;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final now = DateTime.now();
    final s = SyntheseHebdo.calculer(
      engagements: state.engagements, documents: state.documents,
      projets: state.projets, avancement: (p) => state.avancementProjet(p.id, now: now),
      now: now,
    );

    Widget section(String titre, String total, List<String> lignes, {Color? couleur}) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(titre, style: GoogleFonts.dmSans(
                  fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.text1))),
              Text(total, style: GoogleFonts.dmSans(
                  fontSize: 13.5, fontWeight: FontWeight.w800, color: couleur ?? AppColors.text1)),
            ]),
            if (lignes.isEmpty)
              Text('Rien à signaler.', style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3))
            else
              for (final l in lignes)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text('• $l', style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2)),
                ),
          ]),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      StatGrid(cards: [
        StatCard(label: 'ENCAISSÉ (7 J)', value: Fmt.number(s.encaisseSemaine), unit: 'FCFA'),
        StatCard(label: 'DÉCAISSÉ (7 J)', value: Fmt.number(s.decaisseSemaine), unit: 'FCFA'),
        StatCard(label: 'EN RETARD', value: Fmt.number(s.totalRetards), unit: 'FCFA', red: s.totalRetards > 0),
      ]),
      const SizedBox(height: 16),
      CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Semaine du ${Fmt.jour(s.debut)} au ${Fmt.jour(s.fin)}', style: GoogleFonts.dmSans(
            fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1)),
        const SizedBox(height: 4),
        Text('Calculée directement sur vos données, sans IA.',
            style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text3)),
        const SizedBox(height: 16),
        section('À encaisser dans les 7 jours', Fmt.money(s.totalAEncaisser),
            [for (final e in s.aEncaisser7j) '${e.tiers} — ${Fmt.money(e.montant)} le ${Fmt.jour(e.echeance)}']),
        section('Retards de paiement', Fmt.money(s.totalRetards),
            [for (final e in s.retards) '${e.tiers} — ${Fmt.money(e.montant)} (J+${e.joursRetard(now)})'],
            couleur: s.totalRetards > 0 ? AppColors.red : null),
        section('Dettes à payer d\'ici 7 jours', Fmt.money(s.totalDettes),
            [for (final e in s.dettesAPayer7j) '${e.tiers} — ${Fmt.money(e.reste)} le ${Fmt.jour(e.echeance)}']),
        section('Projets en retard de livraison', '${s.projetsEnRetard.length}', s.projetsEnRetard),
        section('Points à vérifier', '${s.anomalies.length}',
            [for (final a in s.anomalies) '${a.titre} : ${a.detail}'],
            couleur: s.anomalies.isEmpty ? null : AppColors.orange),
      ])),
      const SizedBox(height: 16),
      if (_redaction != null) ...[
        BandeauIa(_redaction!),
        const SizedBox(height: 10),
      ],
      Align(
        alignment: Alignment.centerLeft,
        child: SecondaryBtn(
          label: _redaction == null ? 'Résumer avec l\'IA' : 'Résumer à nouveau',
          icon: Icons.auto_awesome,
          onTap: () async {
            final ia = assistantOuInviter(context);
            if (ia == null) return;
            final t = await avecAttente(context, 'Rédaction de la synthèse…', () => ia.redigerSynthese(s));
            if (t != null && mounted) setState(() => _redaction = t);
          },
        ),
      ),
    ]);
  }
}

// ── Note dictée → tâches et notes ─────────────────────────
class _NoteDicteeTab extends StatefulWidget {
  const _NoteDicteeTab();
  @override
  State<_NoteDicteeTab> createState() => _NoteDicteeTabState();
}

class _NoteDicteeTabState extends State<_NoteDicteeTab> {
  final _ctrl = TextEditingController();
  List<TacheProposee> _taches = [];
  List<NoteProposee> _notes = [];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _structurer() async {
    if (_ctrl.text.trim().isEmpty) return;
    final ia = assistantOuInviter(context);
    if (ia == null) return;
    final r = await avecAttente(context, 'Analyse de la note…', () => ia.structurerNote(_ctrl.text.trim()));
    if (r == null || !mounted) return;
    setState(() { _taches = r.$1; _notes = r.$2; });
    if (r.$1.isEmpty && r.$2.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("L'IA n'a rien trouvé à extraire de cette note.")));
    }
  }

  void _ajouter() {
    final state = context.read<AppState>();
    var n = 0;
    for (final t in _taches.where((t) => t.retenue)) {
      state.addTask(Task(id: state.nextId(), texte: t.titre, titre: 'Note dictée', priorite: t.priorite));
      n++;
    }
    for (final note in _notes.where((x) => x.retenue)) {
      state.saveNote(Note(
        id: state.nextId(), titre: note.titre.isEmpty ? 'Note dictée' : note.titre,
        contenu: note.contenu, color: AppColors.purple, date: Fmt.jour(DateTime.now()),
      ));
      n++;
    }
    setState(() { _taches = []; _notes = []; _ctrl.clear(); });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('$n élément${n > 1 ? 's ajoutés' : ' ajouté'} dans Suivi (Tâches et Notes).'),
      backgroundColor: AppColors.green,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final aProposer = _taches.isNotEmpty || _notes.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Dictez ce que vous avez à retenir', style: GoogleFonts.dmSans(
            fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1)),
        const SizedBox(height: 4),
        Text('L\'IA en tire des tâches et des notes ; vous choisissez lesquelles garder.',
            style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3)),
        const SizedBox(height: 12),
        TextField(
          controller: _ctrl, minLines: 4, maxLines: 10,
          style: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text1, height: 1.4),
          decoration: InputDecoration(
            hintText: 'Ex : chez Alpha ils veulent 2 caméras de plus côté parking, rappeler '
                'Koné demain pour le devis, le câble réseau est presque fini au dépôt',
            hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
            filled: true, fillColor: AppColors.bg,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: AppColors.border)),
          ),
        ),
        const SizedBox(height: 6),
        Text(astuceDictee, style: GoogleFonts.dmSans(fontSize: 11.5, color: AppColors.text3)),
        const SizedBox(height: 12),
        Align(alignment: Alignment.centerRight,
            child: PrimaryBtn(label: 'Transformer en tâches et notes', icon: Icons.auto_awesome, onTap: _structurer)),
      ])),
      if (aProposer) ...[
        const SizedBox(height: 16),
        CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const BandeauIa('Proposé par l\'IA : décochez ce qui ne convient pas avant d\'ajouter.'),
          const SizedBox(height: 12),
          if (_taches.isNotEmpty) Text('TÂCHES', style: AppTheme.label),
          for (final t in _taches)
            CheckboxListTile(
              value: t.retenue, dense: true, contentPadding: EdgeInsets.zero,
              onChanged: (v) => setState(() => t.retenue = v ?? false),
              title: Text(t.titre, style: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text1)),
              subtitle: Text('Priorité ${t.priorite}', style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text3)),
            ),
          if (_notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('NOTES', style: AppTheme.label),
          ],
          for (final n in _notes)
            CheckboxListTile(
              value: n.retenue, dense: true, contentPadding: EdgeInsets.zero,
              onChanged: (v) => setState(() => n.retenue = v ?? false),
              title: Text(n.titre.isEmpty ? 'Note' : n.titre, style: GoogleFonts.dmSans(
                  fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.text1)),
              subtitle: Text(n.contenu, style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2)),
            ),
          const SizedBox(height: 10),
          Align(alignment: Alignment.centerRight, child: PrimaryBtn(
            label: 'Ajouter la sélection', icon: Icons.check,
            onTap: (_taches.any((t) => t.retenue) || _notes.any((n) => n.retenue)) ? _ajouter : null,
          )),
        ])),
      ],
    ]);
  }
}
