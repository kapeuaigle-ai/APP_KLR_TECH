import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/models.dart';
import '../core/app_state.dart';
import '../core/avancement.dart';
import 'logo_entreprise.dart';
import 'recherche_globale.dart';

// ─────────────────────────────────────────────────────────
//  Navigation téléphone
//
//  Le téléphone ne reçoit pas l'application de bureau en réduction : il en
//  reçoit le strict nécessaire. Le manager y consulte et saisit sur le
//  terrain — documents, projets, clients, engagements. Tout ce qui relève de
//  l'analyse ou de l'administration reste au bureau, sur grand écran :
//
//    · Tableau de bord — quatre cartes et deux graphiques qui ne font que
//      résumer ce que Projets et Suivi montrent déjà en détail ;
//    · Comptabilité (onglet de Suivi) — bilan mensuel, clôture, dîme
//      rattachée : de la lecture de tableaux, pas du travail au pouce ;
//    · Activités — journal de bord, consultation d'audit ;
//    · Rapports — exports et synthèses de période ;
//    · Données (onglet de Paramètres) — export, import, réinitialisation :
//      des opérations irréversibles qui n'ont rien à faire au bout du pouce.
//
//  Ces écrans ne sont pas supprimés du code : ils restent entiers sur
//  bureau. Seule la navigation téléphone les ignore, et `isPhoneUnreachable`
//  rabat l'état s'il pointe dessus (fenêtre Windows rétrécie, par exemple).
// ─────────────────────────────────────────────────────────

/// Écran d'accueil sur téléphone.
///
/// Le tableau de bord n'y est plus accessible : c'est Documents qui prend sa
/// place, l'écran par lequel commence la journée sur le terrain.
const NavScreen kPhoneHomeScreen = NavScreen.documents;

/// Les quatre destinations de la barre du bas, dans l'ordre.
///
/// Clients revient dans la barre depuis que le tableau de bord l'a quittée :
/// il reste quatre écrans du quotidien, donc autant les donner tous en un
/// seul geste plutôt que d'en cacher un derrière « Plus ».
const _bottomItems = <(NavScreen, String, IconData)>[
  (NavScreen.documents, 'Docs',    Icons.description_outlined),
  (NavScreen.projets,   'Projets', Icons.dashboard_customize_outlined),
  (NavScreen.clients,   'Clients', Icons.person_outline_rounded),
  (NavScreen.suivi,     'Suivi',   Icons.check_box_outlined),
];

/// Les destinations reléguées dans la feuille « Plus ».
const _moreItems = <(NavScreen, String, IconData)>[
  (NavScreen.assistant,  'Assistant',  Icons.auto_awesome_outlined),
  (NavScreen.gantt,      'Gantt',      Icons.bar_chart_rounded),
  (NavScreen.parametres, 'Paramètres', Icons.settings_outlined),
];

/// Écrans réservés au bureau : aucune entrée de navigation sur téléphone.
///
/// C'est le seul endroit à changer pour ouvrir ou fermer un écran au
/// téléphone. La coquille s'en sert pour rabattre l'état sur
/// [kPhoneHomeScreen] quand l'écran courant devient inaccessible.
bool isPhoneUnreachable(NavScreen screen) => switch (screen) {
  NavScreen.dashboard => true,
  NavScreen.activites => true,
  NavScreen.rapports  => true,
  _ => false,
};

/// Coquille téléphone : barre haute compacte, contenu, barre du bas.
class MobileShell extends StatelessWidget {
  final Widget child;
  const MobileShell({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    // Index de l'onglet actif, ou null si l'écran courant vit dans « Plus ».
    // Modules hors licence : leurs entrées disparaissent de la barre.
    final items = [for (final i in _bottomItems) if (state.ecranActif(i.$1)) i];
    final current = items.indexWhere((i) => i.$1 == state.screen);

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: const _MobileAppBar(),
      body: child,
      bottomNavigationBar: _BottomBar(
        items: items,
        currentIndex: current,
        onSelect: (i) => state.navigate(items[i].$1),
        onMore: () => _showMoreSheet(context, state),
      ),
    );
  }
}

// ── Barre haute ───────────────────────────────────────────
class _MobileAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _MobileAppBar();

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      backgroundColor: AppColors.surface,
      surfaceTintColor: AppColors.surface,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: const Border(bottom: BorderSide(color: AppColors.border)),
      titleSpacing: 16,
      title: Row(children: [
        LogoEntreprise(logo: context.watch<AppState>().settings.logo,
            nom: context.watch<AppState>().settings.nomAffiche, height: 26),
        const SizedBox(width: 10),
        Flexible(child: Text(context.watch<AppState>().settings.nomAffiche, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(
          fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1,
          letterSpacing: 0.3,
        ))),
      ]),
      actions: [
        IconButton(
          tooltip: 'Rechercher',
          icon: const Icon(Icons.search, size: 21, color: AppColors.text2),
          onPressed: () => ouvrirRechercheGlobale(context),
        ),
        _NotificationsAction(),
        IconButton(
          tooltip: 'Se déconnecter',
          icon: const Icon(Icons.logout_rounded, size: 19, color: AppColors.text2),
          onPressed: () => context.read<AppState>().logout(),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

/// Cloche de notifications : mêmes alertes que l'en-tête de bureau (même
/// dérivation, `Avancement.alertesPaiement` — § `app_header.dart`), mais
/// dans une feuille basse plutôt qu'un menu contextuel (plus lisible et
/// plus facile à viser au pouce).
class _NotificationsAction extends StatelessWidget {
  const _NotificationsAction();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final now = DateTime.now();
    final alertes = Avancement.alertesPaiement(state.engagements, now: now).take(5).toList();

    return Stack(clipBehavior: Clip.none, children: [
      IconButton(
        tooltip: 'Notifications',
        icon: const Icon(Icons.notifications_outlined, size: 21, color: AppColors.text2),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          backgroundColor: Colors.white,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
          ),
          builder: (ctx) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const _SheetGrip(),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Row(children: [
                  Text('Notifications', style: GoogleFonts.dmSans(
                    fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
                ]),
              ),
              const Divider(height: 1, color: AppColors.border),
              if (alertes.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: Text('Aucune alerte de paiement',
                      style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3))),
                )
              else
                ...alertes.map((al) {
                  final jours = al.joursRetard(now);
                  final couleur = jours >= 7 ? AppColors.red : AppColors.orange;
                  return ListTile(
                    leading: Icon(jours >= 7 ? Icons.error_outline_rounded : Icons.warning_amber_rounded,
                        size: 20, color: couleur),
                    title: Text(al.tiers, style: GoogleFonts.dmSans(
                      fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text1)),
                    subtitle: Text('Échéance dépassée — ${al.documentNumero ?? 'engagement'} (J+$jours)',
                        style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3)),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      context.read<AppState>().navigate(NavScreen.suivi);
                    },
                  );
                }),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      ),
      if (alertes.isNotEmpty)
        Positioned(
          right: 10, top: 10,
          child: IgnorePointer(
            child: Container(
              width: 7, height: 7,
              decoration: BoxDecoration(
                color: AppColors.primary,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.surface, width: 1.5),
              ),
            ),
          ),
        ),
    ]);
  }
}

// ── Feuille « Plus » ──────────────────────────────────────
void _showMoreSheet(BuildContext context, AppState state) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const _SheetGrip(),
        ..._moreItems.where((i) => state.ecranActif(i.$1)).map((item) {
          final (screen, label, icon) = item;
          final active = state.screen == screen;
          return ListTile(
            leading: Icon(icon, size: 21,
                color: active ? AppColors.primary : AppColors.text2),
            title: Text(label, style: GoogleFonts.dmSans(
              fontSize: 14.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? AppColors.primary : AppColors.text1,
            )),
            trailing: active
                ? Icon(Icons.check, size: 18, color: AppColors.primary)
                : null,
            onTap: () {
              Navigator.of(ctx).pop();
              state.navigate(screen);
            },
          );
        }),
        const SizedBox(height: 8),
      ]),
    ),
  );
}

/// Petite poignée grise en haut des feuilles basses : indique qu'on peut
/// les faire glisser pour les refermer.
class _SheetGrip extends StatelessWidget {
  const _SheetGrip();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      width: 36, height: 4,
      decoration: BoxDecoration(
        color: AppColors.border,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

// ── Barre du bas ──────────────────────────────────────────
class _BottomBar extends StatelessWidget {
  final List<(NavScreen, String, IconData)> items;
  /// Index de l'onglet actif, ou -1 quand l'écran courant vit dans « Plus »
  /// (auquel cas c'est « Plus » qui est mis en avant).
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onMore;

  const _BottomBar({
    required this.items,
    required this.currentIndex,
    required this.onSelect,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final onMoreScreen = currentIndex < 0;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(child: _BarButton(
                label: items[i].$2,
                icon: items[i].$3,
                active: i == currentIndex,
                onTap: () => onSelect(i),
              )),
            Expanded(child: _BarButton(
              label: 'Plus',
              icon: Icons.more_horiz_rounded,
              active: onMoreScreen,
              onTap: onMore,
            )),
          ]),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  const _BarButton({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.primary : AppColors.text3;
    return InkWell(
      onTap: onTap,
      // Toute la hauteur de 58 px est cliquable : bien au-delà des 48 px
      // recommandés pour une cible tactile.
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 21, color: color),
          const SizedBox(height: 3),
          Text(label, style: GoogleFonts.dmSans(
            fontSize: 10.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: color,
          )),
        ],
      ),
    );
  }
}
