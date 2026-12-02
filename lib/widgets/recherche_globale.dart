import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../core/recherche.dart';
import '../core/theme.dart';
import 'responsive.dart';

/// Raccourci Ctrl+K (ou Cmd+K) vers la recherche globale.
class RaccourciRecherche extends StatelessWidget {
  final Widget child;
  const RaccourciRecherche({super.key, required this.child});

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => ouvrirRechercheGlobale(context),
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () => ouvrirRechercheGlobale(context),
        },
        child: Focus(autofocus: true, child: child),
      );
}

bool _ouverte = false;

/// Recherche dans les clients, documents, projets et engagements.
Future<void> ouvrirRechercheGlobale(BuildContext context) async {
  if (_ouverte) return;
  _ouverte = true;
  try {
    await showDialog<void>(
      context: context,
      builder: (ctx) => const _RechercheDialog(),
    );
  } finally {
    _ouverte = false;
  }
}

class _RechercheDialog extends StatefulWidget {
  const _RechercheDialog();
  @override
  State<_RechercheDialog> createState() => _RechercheDialogState();
}

class _RechercheDialogState extends State<_RechercheDialog> {
  final _ctrl = TextEditingController();
  List<ResultatRecherche> _res = const [];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _chercher(String q) {
    final s = context.read<AppState>();
    setState(() => _res = RechercheGlobale.chercher(
          texte: q, clients: s.clients, documents: s.documents,
          projets: s.moduleActif('projets') ? s.projets : const [], engagements: s.engagements,
        ));
  }

  void _ouvrir(ResultatRecherche r) {
    final s = context.read<AppState>();
    Navigator.of(context).pop();
    s.setCreating(false);
    switch (r.categorie) {
      case CategorieRecherche.client:
        s.navigate(NavScreen.clients);
      case CategorieRecherche.document:
        final numero = r.titre.split(' ').last;
        s.ouvrirDocuments(r.typeDocument ?? 'proforma', numero);
      case CategorieRecherche.projet:
        s.navigate(NavScreen.projets);
      case CategorieRecherche.engagement:
        s.navigate(NavScreen.suivi);
    }
  }

  static const _icones = {
    CategorieRecherche.client: Icons.person_outline_rounded,
    CategorieRecherche.document: Icons.description_outlined,
    CategorieRecherche.projet: Icons.dashboard_customize_outlined,
    CategorieRecherche.engagement: Icons.account_balance_wallet_outlined,
  };
  static const _titres = {
    CategorieRecherche.client: 'CLIENTS',
    CategorieRecherche.document: 'DOCUMENTS',
    CategorieRecherche.projet: 'PROJETS',
    CategorieRecherche.engagement: 'ENGAGEMENTS',
  };

  @override
  Widget build(BuildContext context) {
    final compact = isCompactDevice(context);
    // Aucun résultat ne mène à un écran réservé au bureau (clients,
    // documents, projets et suivi existent aussi sur téléphone).
    final enfants = <Widget>[];
    CategorieRecherche? courante;
    for (final r in _res) {
      if (r.categorie != courante) {
        courante = r.categorie;
        enfants.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(_titres[courante]!, style: AppTheme.label),
        ));
      }
      enfants.add(ListTile(
        dense: !compact,
        leading: Icon(_icones[r.categorie], size: 18, color: AppColors.text2),
        title: Text(r.titre, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.text1)),
        subtitle: r.detail.isEmpty ? null : Text(r.detail, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text3)),
        onTap: () => _ouvrir(r),
      ));
    }

    return Dialog(
      backgroundColor: Colors.white,
      alignment: compact ? Alignment.center : const Alignment(0, -0.6),
      insetPadding: EdgeInsets.symmetric(horizontal: compact ? 12 : 40, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              onChanged: _chercher,
              onSubmitted: (_) { if (_res.isNotEmpty) _ouvrir(_res.first); },
              style: GoogleFonts.dmSans(fontSize: 15, color: AppColors.text1),
              decoration: InputDecoration(
                hintText: 'Client, n° de document, projet, fournisseur…',
                hintStyle: GoogleFonts.dmSans(fontSize: 14, color: AppColors.text3),
                prefixIcon: const Icon(Icons.search, size: 20, color: AppColors.text3),
                filled: true, fillColor: AppColors.bg,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none),
              ),
            ),
          ),
          if (_ctrl.text.trim().isNotEmpty && _res.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              child: Text('Aucun résultat.', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3)),
            )
          else if (_res.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              child: Text(compact ? 'Tapez pour chercher dans toutes vos données.'
                  : 'Tapez pour chercher dans toutes vos données. Entrée ouvre le premier résultat.',
                  style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3)),
            )
          else
            Flexible(child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 8), children: enfants)),
        ]),
      ),
    );
  }
}
