import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/models.dart';
import '../core/app_state.dart';
import '../core/comptabilite.dart';
import '../core/utils.dart';
import '../widgets/common.dart';
import '../widgets/responsive.dart';

class ClientsScreen extends StatefulWidget {
  const ClientsScreen({super.key});

  @override
  State<ClientsScreen> createState() => _ClientsScreenState();
}

class _ClientsScreenState extends State<ClientsScreen> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final clients = state.clients;
    // Chiffre d'affaires dérivé — voir `AppState.chiffreAffairesClient`.
    // Calculé une seule fois par client ici : il sert au tri ET à chaque
    // ligne du tableau, qui le recalculait auparavant pour son propre compte.
    final ca = {for (final c in clients) c.id: state.chiffreAffairesClient(c.id)};
    final filtered = clients.where((c) =>
      _search.isEmpty ||
      c.name.toLowerCase().contains(_search.toLowerCase()) ||
      c.contact.toLowerCase().contains(_search.toLowerCase()) ||
      c.email.toLowerCase().contains(_search.toLowerCase())
    ).toList()
      // Les plus gros clients en tête : c'est l'ordre qu'on cherche des yeux
      // dans un portefeuille. À CA égal — notamment tous ceux à 0, qui
      // n'ont encore rien réglé — le nom départage, pour que la liste reste
      // stable d'un affichage à l'autre.
      ..sort((a, b) {
        final parCa = (ca[b.id] ?? 0).compareTo(ca[a.id] ?? 0);
        return parCa != 0 ? parCa : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return SingleChildScrollView(
      padding: pagePadding(context),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
              title: 'Clients',
              subtitle: 'Gérez votre portefeuille clients et leur historique.',
              actions: [
                PrimaryBtn(label: 'Nouveau client', icon: Icons.add, onTap: () => showClientDialog(context)),
              ],
            ),
            const SizedBox(height: 24),

            // Compteur + recherche, au-dessus de la liste dans les deux modes.
            StackingRow(
              left: Text('${filtered.length} client${filtered.length > 1 ? 's' : ''}',
                  style: GoogleFonts.dmSans(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.text1)),
              right: SearchField(
                placeholder: 'Rechercher un client...',
                onChanged: (v) => setState(() => _search = v),
                maxWidth: isPhone(context) ? double.infinity : 280,
              ),
            ),
            const SizedBox(height: 12),

            // Téléphone : une carte par client. Le tableau ferait 1020 px de
            // large, illisible sans balayer l'écran.
            if (isPhone(context))
              if (filtered.isEmpty)
                const CardBox(padding: EdgeInsets.zero, child: EmptyHint('Aucun client trouvé'))
              else
                ...filtered.map((c) => _ClientCard(client: c, ca: ca[c.id] ?? 0))
            else
              CardBox(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  HScrollTable(
                    minWidth: 1020,
                    child: Column(children: [
                      Container(
                        color: AppColors.bg,
                        child: const Row(children: [
                          Expanded(flex: 4, child: ThCell('CLIENT')),
                          Expanded(flex: 3, child: ThCell('CONTACT')),
                          Expanded(flex: 4, child: ThCell('EMAIL')),
                          Expanded(flex: 3, child: ThCell('TÉLÉPHONE')),
                          Expanded(flex: 3, child: ThCell('CA TOTAL')),
                          SizedBox(width: 48),
                        ]),
                      ),
                      const Divider(height: 1, color: AppColors.border),
                      ...filtered.asMap().entries.map((e) => _ClientRow(
                        client: e.value,
                        ca: ca[e.value.id] ?? 0,
                        isLast: e.key == filtered.length - 1,
                      )),
                    ]),
                  ),
                  if (filtered.isEmpty) const EmptyHint('Aucun client trouvé'),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}

// ── Fiche client (lecture) ────────────────────────────────
/// Ce que l'application sait d'un client, rassemblé : ses coordonnées, ce
/// qu'il a déjà réglé, ce qu'il doit encore, ses documents et ses projets.
///
/// Ouverte au clic sur la ligne (bureau) ou sur la carte (téléphone). Avant,
/// cliquer ouvrait directement le formulaire de MODIFICATION : on ne pouvait
/// pas consulter un client sans se retrouver en train de l'éditer, et rien
/// dans l'application ne montrait son historique.
///
/// Aucun chiffre n'est stocké — CA et reste dû sont recalculés depuis les
/// engagements, comme partout ailleurs (voir `AppState.chiffreAffairesClient`).
void showClientDetail(BuildContext context, Client c) {
  showDialog<void>(
    context: context,
    builder: (ctx) {
      final state = ctx.watch<AppState>();

      // Le client peut disparaître pendant que la fiche est ouverte (une
      // suppression depuis la liste derrière) : on referme plutôt que
      // d'afficher un fantôme figé.
      final vivant = state.clients.where((x) => x.id == c.id);
      if (vivant.isEmpty) return const SizedBox.shrink();
      final client = vivant.first;

      final ca = state.chiffreAffairesClient(client.id);
      final entrants = state.engagements
          .where((e) => e.estEntrant && e.clientId == client.id && !e.annule);
      final resteDu = entrants.fold<double>(0, (s, e) => s + e.reste);
      final projets = state.projets.where((p) => p.clientId == client.id).toList();

      // Tous types confondus, du plus récent au plus ancien — même ordre que
      // la liste Documents.
      final documents = [
        for (final entree in state.documents.entries)
          for (final d in entree.value)
            if (d.clientId == client.id) (type: entree.key, doc: d),
      ]..sort((a, b) {
          final da = Comptabilite.parseJour(a.doc.date);
          final db = Comptabilite.parseJour(b.doc.date);
          if (da != null && db != null && da != db) return db.compareTo(da);
          return b.doc.id.compareTo(a.doc.id);
        });

      const typeLabels = {'proforma': 'Proforma', 'facture': 'Facture', 'bl': 'BL'};

      return AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(children: [
          AvatarCircle(initials: client.initials, color: client.color, size: 38),
          const SizedBox(width: 12),
          Expanded(child: Text(client.name, style: GoogleFonts.dmSans(
              fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1))),
        ]),
        content: SizedBox(
          width: dialogWidth(ctx, 460),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Les deux chiffres qui comptent, côte à côte : ce qui est
              // rentré, ce qui reste à rentrer.
              Row(children: [
                Expanded(child: _MiniStat(
                  label: 'CA ENCAISSÉ',
                  valeur: ca > 0 ? Fmt.money(ca) : '—',
                  couleur: AppColors.green,
                )),
                const SizedBox(width: 10),
                Expanded(child: _MiniStat(
                  label: 'RESTE DÛ',
                  valeur: resteDu > 0 ? Fmt.money(resteDu) : '—',
                  couleur: resteDu > 0 ? AppColors.orange : AppColors.text3,
                )),
              ]),
              const SizedBox(height: 16),

              Text('COORDONNÉES', style: AppTheme.label),
              const SizedBox(height: 8),
              _LigneInfo('Contact', client.contact),
              _LigneInfo('Email', client.email),
              _LigneInfo('Téléphone', client.phone),
              _LigneInfo('Adresse', client.address),

              const SizedBox(height: 8),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 12),

              Text('DOCUMENTS (${documents.length})', style: AppTheme.label),
              const SizedBox(height: 8),
              if (documents.isEmpty)
                Text('Aucun document émis pour ce client.',
                    style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3))
              else
                ...documents.take(6).map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    SizedBox(width: 62, child: Text(typeLabels[e.type] ?? e.type,
                        style: GoogleFonts.dmSans(fontSize: 11.5, color: AppColors.text3))),
                    Expanded(child: Text(e.doc.numero, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(fontSize: 12.5,
                            fontWeight: FontWeight.w600, color: AppColors.primary))),
                    const SizedBox(width: 8),
                    Text(e.doc.montant > 0 ? Fmt.money(e.doc.montant) : '—',
                        style: GoogleFonts.dmSans(fontSize: 12.5,
                            fontWeight: FontWeight.w600, color: AppColors.text1)),
                  ]),
                )),
              if (documents.length > 6)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                      '… et ${documents.length - 6} autres, dans l\'onglet Documents.',
                      style: GoogleFonts.dmSans(fontSize: 11.5, color: AppColors.text3)),
                ),

              const SizedBox(height: 12),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 12),

              Text('PROJETS (${projets.length})', style: AppTheme.label),
              const SizedBox(height: 8),
              if (projets.isEmpty)
                Text('Aucun projet rattaché à ce client.',
                    style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3))
              else
                ...projets.map((p) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    Expanded(child: Text(p.nom, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: p.annule ? AppColors.text3 : AppColors.text1))),
                    const SizedBox(width: 8),
                    Text(
                        p.annule
                            ? 'Annulé'
                            : '${Fmt.jour(p.debut)} → ${Fmt.jour(p.finPrevue)}',
                        style: GoogleFonts.dmSans(fontSize: 11.5, color: AppColors.text3)),
                  ]),
                )),
            ]),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              showClientDialog(context, existing: client);
            },
            icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.primary),
            label: Text('Modifier', style: GoogleFonts.dmSans(
                fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Fermer', style: GoogleFonts.dmSans(
                fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text2)),
          ),
        ],
      );
    },
  );
}

/// Une paire libellé / valeur de la fiche. Une valeur vide affiche « — »
/// plutôt que de faire disparaître la ligne : l'absence d'email est une
/// information en soi, et une fiche à géométrie variable se relit mal.
class _LigneInfo extends StatelessWidget {
  final String label;
  final String valeur;
  const _LigneInfo(this.label, this.valeur);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 92, child: Text(label,
            style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3))),
        Expanded(child: Text(valeur.trim().isEmpty ? '—' : valeur,
            style: GoogleFonts.dmSans(fontSize: 12.5,
                fontWeight: FontWeight.w500, color: AppColors.text1))),
      ]),
    );
  }
}

/// Encadré chiffré de la fiche. Volontairement plus sobre que `StatCard`,
/// dimensionnée pour une page : deux de ces cartes-là rempliraient à elles
/// seules la hauteur utile d'une boîte de dialogue.
class _MiniStat extends StatelessWidget {
  final String label, valeur;
  final Color couleur;
  const _MiniStat({required this.label, required this.valeur, required this.couleur});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: AppTheme.label),
        const SizedBox(height: 4),
        Text(valeur, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(fontSize: 14, fontWeight: FontWeight.w800, color: couleur)),
      ]),
    );
  }
}

// ── Dialogue Ajouter / Modifier un client ─────────────────
Future<void> showClientDialog(BuildContext context, {Client? existing}) async {
  final nameCtrl = TextEditingController(text: existing?.name ?? '');
  final contactCtrl = TextEditingController(text: existing?.contact ?? '');
  final emailCtrl = TextEditingController(text: existing?.email ?? '');
  final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
  final addressCtrl = TextEditingController(text: existing?.address ?? '');

  const colors = [AppColors.purple, AppColors.blue, AppColors.emerald, AppColors.orange, AppColors.red, AppColors.teal];

  String initialsFor(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    if (words.length == 1) return words[0].substring(0, words[0].length.clamp(0, 2)).toUpperCase();
    return (words[0][0] + words[1][0]).toUpperCase();
  }

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setState) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(existing == null ? 'Nouveau client' : 'Modifier le client',
          style: GoogleFonts.dmSans(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.text1)),
      content: SizedBox(
        width: dialogWidth(ctx, 420),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            _DialogField(label: 'NOM DE L\'ENTREPRISE *', ctrl: nameCtrl, hint: 'Ex : Acme Corp'),
            const SizedBox(height: 12),
            _DialogField(label: 'CONTACT', ctrl: contactCtrl, hint: 'Nom du contact'),
            const SizedBox(height: 12),
            _DialogField(label: 'EMAIL', ctrl: emailCtrl, hint: 'email@exemple.com'),
            const SizedBox(height: 12),
            _DialogField(label: 'TÉLÉPHONE', ctrl: phoneCtrl, hint: '+225 ...'),
            const SizedBox(height: 12),
            _DialogField(label: 'ADRESSE', ctrl: addressCtrl, hint: 'Adresse complète', maxLines: 2),
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text('Annuler', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
        ),
        PrimaryBtn(
          label: existing == null ? 'Ajouter' : 'Enregistrer',
          icon: existing == null ? Icons.add : Icons.save_outlined,
          onTap: () {
            final name = nameCtrl.text.trim();
            if (name.isEmpty) return;
            final state = context.read<AppState>();
            final client = Client(
              id: existing?.id ?? state.nextId(),
              initials: initialsFor(name),
              color: existing?.color ?? colors[state.clients.length % colors.length],
              name: name,
              contact: contactCtrl.text.trim(),
              email: emailCtrl.text.trim(),
              phone: phoneCtrl.text.trim(),
              address: addressCtrl.text.trim(),
            );
            if (existing == null) {
              state.addClient(client);
            } else {
              state.updateClient(client);
            }
            Navigator.of(ctx).pop();
          },
        ),
      ],
    )),
  );
  // Post-frame callback plutôt qu'un dispose immédiat — voir le commentaire
  // détaillé de `_ouvrirFormulaireProjet` (projets_screen.dart) : `pop()`
  // résout la promesse avant que la transition de sortie du dialogue ne soit
  // terminée, et une reconstruction de TextField encore en vol à ce moment-là
  // planterait sur un contrôleur déjà détruit.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    nameCtrl.dispose();
    contactCtrl.dispose();
    emailCtrl.dispose();
    phoneCtrl.dispose();
    addressCtrl.dispose();
  });
}

class _DialogField extends StatelessWidget {
  final String label, hint;
  final TextEditingController ctrl;
  final int maxLines;
  const _DialogField({required this.label, required this.ctrl, required this.hint, this.maxLines = 1});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: AppTheme.label),
      const SizedBox(height: 6),
      TextField(
        controller: ctrl,
        maxLines: maxLines,
        style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
          filled: true, fillColor: AppColors.bg,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.primary)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          isDense: true,
        ),
      ),
    ]);
  }
}

// ── Actions d'un client, partagées ligne bureau / carte mobile ────
void _confirmDeleteClient(BuildContext context, Client c) {
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text('Supprimer le client ?', style: GoogleFonts.dmSans(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
      content: Text('« ${c.name} » sera retiré de votre portefeuille. Cette action est irréversible.',
          style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text('Annuler', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
        ),
        TextButton(
          onPressed: () {
            context.read<AppState>().deleteClient(c.id);
            Navigator.of(ctx).pop();
          },
          child: Text('Supprimer', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.red)),
        ),
      ],
    ),
  );
}

/// Menu « Modifier / Supprimer ». Même contenu au bureau et au doigt ; seule
/// la taille de la cible change.
Widget _clientActionMenu(BuildContext context, Client c, {bool large = false}) {
  return PopupMenuButton<String>(
    tooltip: 'Actions',
    icon: const Icon(Icons.more_horiz, size: 16, color: AppColors.text3),
    padding: EdgeInsets.all(large ? 8 : 6),
    // 40 px au doigt contre 28 à la souris : une cible tactile doit rester
    // atteignable sans viser.
    constraints: BoxConstraints(
      minWidth: large ? 40 : 28,
      minHeight: large ? 40 : 28,
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    color: Colors.white,
    onSelected: (action) {
      if (action == 'edit') {
        showClientDialog(context, existing: c);
      } else if (action == 'delete') {
        _confirmDeleteClient(context, c);
      }
    },
    itemBuilder: (ctx) => [
      PopupMenuItem(value: 'edit', child: Row(children: [
        const Icon(Icons.edit_outlined, size: 15, color: AppColors.text2),
        const SizedBox(width: 8),
        Text('Modifier', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1)),
      ])),
      PopupMenuItem(value: 'delete', child: Row(children: [
        const Icon(Icons.delete_outline, size: 15, color: AppColors.red),
        const SizedBox(width: 8),
        Text('Supprimer', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.red)),
      ])),
    ],
  );
}

// ── Carte client (téléphone) ──────────────────────────────
class _ClientCard extends StatelessWidget {
  final Client client;
  /// Chiffre d'affaires dérivé — voir `AppState.chiffreAffairesClient` —
  /// calculé une fois par le parent, jamais stocké sur `Client`.
  final double ca;
  const _ClientCard({required this.client, required this.ca});

  @override
  Widget build(BuildContext context) {
    final c = client;
    return ListCard(
      title: Row(children: [
        AvatarCircle(initials: c.initials, color: c.color, size: 32, fontSize: 11),
        const SizedBox(width: 10),
        Expanded(child: Text(c.name, style: GoogleFonts.dmSans(
          fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text1,
        ), overflow: TextOverflow.ellipsis)),
      ]),
      trailing: _clientActionMenu(context, c, large: true),
      fields: [
        if (c.contact.isNotEmpty) ('CONTACT', CardValue(c.contact)),
        if (c.email.isNotEmpty) ('EMAIL', CardValue(c.email)),
        if (c.phone.isNotEmpty) ('TÉLÉPHONE', CardValue(c.phone)),
        ('CA TOTAL', CardValue(ca > 0 ? Fmt.money(ca) : '—', bold: true)),
      ],
      // Consulter d'abord ; « Modifier » est dans la fiche et dans le menu.
      onTap: () => showClientDetail(context, c),
    );
  }
}

class _ClientRow extends StatefulWidget {
  final Client client;
  /// Chiffre d'affaires dérivé — voir `AppState.chiffreAffairesClient` —
  /// calculé une fois par le parent, jamais stocké sur `Client`.
  final double ca;
  final bool isLast;
  const _ClientRow({required this.client, required this.ca, required this.isLast});

  @override
  State<_ClientRow> createState() => _ClientRowState();
}

class _ClientRowState extends State<_ClientRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.client;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      // Toute la ligne ouvre la fiche du client — sauf la colonne du menu,
      // qui capte ses propres clics. `behavior: opaque` fait compter les
      // zones vides entre les colonnes comme cible, sinon seul le texte
      // serait cliquable et le clic « à côté » ne ferait rien.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showClientDetail(context, c),
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: _hovered ? const Color(0xFFFAFAFB) : AppColors.surface,
          border: widget.isLast ? null : const Border(bottom: BorderSide(color: AppColors.border)),
        ),
          child: Row(children: [
            Expanded(flex: 4, child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(children: [
                AvatarCircle(initials: c.initials, color: c.color, size: 36),
                const SizedBox(width: 12),
                Expanded(child: Text(c.name, style: GoogleFonts.dmSans(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.text1), overflow: TextOverflow.ellipsis)),
              ]),
            )),
            Expanded(flex: 3, child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(c.contact, style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2), overflow: TextOverflow.ellipsis),
            )),
            Expanded(flex: 4, child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(c.email, style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2), overflow: TextOverflow.ellipsis),
            )),
            Expanded(flex: 3, child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(c.phone, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
            )),
            Expanded(flex: 3, child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(widget.ca > 0 ? Fmt.money(widget.ca) : '—', maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
            )),
          SizedBox(width: 48, child: _clientActionMenu(context, c)),
          ]),
        ),
      ),
    );
  }
}
