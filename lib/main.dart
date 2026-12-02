import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'core/theme.dart';
import 'core/version.dart';
import 'core/models.dart';
import 'core/app_state.dart';
import 'core/persistence.dart';
import 'core/appareil.dart';
import 'core/sauvegarde_auto.dart';
import 'core/edition_klr.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'widgets/sidebar.dart';
import 'widgets/app_header.dart';
import 'widgets/mobile_shell.dart';
import 'widgets/responsive.dart';
import 'widgets/write_failure_banner.dart';
import 'screens/login_screen.dart';
import 'screens/activation_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/documents_list_screen.dart';
import 'screens/document_create_screen.dart';
import 'screens/clients_screen.dart';
import 'screens/projets_screen.dart';
import 'screens/gantt_screen.dart';
import 'screens/suivi_screen.dart';
import 'screens/activites_screen.dart';
import 'screens/rapports_screen.dart';
import 'screens/parametres_screen.dart';
import 'screens/assistant_screen.dart';
import 'widgets/recherche_globale.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // DM Sans est embarquée dans les assets (voir `google_fonts/` dans
  // pubspec.yaml) : aucune requête vers fonts.googleapis.com ne doit être
  // tentée. Sans ce verrou, `google_fonts` télécharge la police au premier
  // lancement — l'application dépendait donc d'internet pour ressembler à
  // elle-même sur un poste neuf, et se rabattait en silence sur une police
  // système hors ligne.
  GoogleFonts.config.allowRuntimeFetching = false;
  await initializeDateFormatting('fr_FR', null);
  // Charge la sauvegarde disque avant d'afficher l'UI (fichier local, OS).
  // Sauvegardes quotidiennes : pas sur le web, où rien n'est écrit sur disque.
  Sauvegardes? sauvegardes;
  if (!kIsWeb) {
    try {
      sauvegardes = await DossierSauvegardes.ouvrir();
    } catch (_) {}
  }
  final state = AppState(
    store: defaultStore(),
    appareilStore: defaultAppareilStore(),
    sauvegardes: sauvegardes,
    // Édition KLR TECH (voir `core/edition_klr.dart`) : ni activation ni
    // profil, et un premier lancement part de l'identité KLR, comme la 1.0.0.
    activationRequise: false,
    donneesDemo: true,
  );
  await state.init();
  await appliquerIdentiteKlr(state);
  // Passage au mois suivant pendant que l'application reste ouverte (poste
  // allumé la nuit du 30 au 1er, téléphone repris après une mise en veille) :
  // la clôture n'était vérifiée qu'au démarrage et à la navigation, donc la
  // Comptabilité restait sur le mois écoulé. `verifierCloture` ne fait rien
  // tant que le mois n'a pas changé.
  Timer.periodic(const Duration(minutes: 1), (_) => state.verifierCloture());
  // Pas de hook de fermeture à brancher ici : `AppState._persist` écrit
  // désormais de façon SYNCHRONE (lot G, défaut 1) — une mutation est sur le
  // disque avant même que l'appel qui l'a déclenchée ne rende la main, donc
  // il n'y a plus jamais rien « en vol » à sauver quand la fenêtre se ferme.
  // Un `AppExitFlusher` existait ici pour ça ; il a été retiré avec la file
  // d'écriture qu'il existait pour drainer — voir `AppState._persist`.
  runApp(
    ChangeNotifierProvider.value(
      value: state,
      child: const KlrTechApp(),
    ),
  );
}

class KlrTechApp extends StatelessWidget {
  const KlrTechApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Thème recalculé quand l'entreprise change de palette.
    context.select<AppState, int>((s) => s.paletteVersion);
    return MaterialApp(
      title: kNomLogiciel,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      // Porte d'entrée : tant que le manager n'est pas connecté, l'app n'est
      // pas montée. La connexion est redemandée à chaque démarrage.
      //
      // La bannière d'échec d'écriture (défaut 1, revue finitions) est
      // montée ici, au-dessus de `AppShell` — un seul endroit couvre à la
      // fois la coquille de bureau et la coquille téléphone (`_PhoneShell`),
      // sans dupliquer le branchement dans les deux.
      //
      // L'alerte de sauvegarde non chargée est montée au-dessus des DEUX
      // branches : elle doit se lire dès la page de connexion.
      // Palette changée : toute l'application est remontée, les couleurs de
      // l'entreprise n'étant pas des constantes.
      home: Consumer<AppState>(
        builder: (context, state, _) => KeyedSubtree(key: ValueKey(state.paletteVersion), child: Column(children: [
          const SauvegardeAlerteBanner(),
          if (state.authenticated && !state.accesBloque) ...[
            const WriteFailureBanner(),
            const LicenceBanner(),
          ],
          Expanded(
            child: state.accesBloque
                ? const ActivationScreen()
                : state.authenticated ? const AppShell() : const LoginScreen(),
          ),
        ])),
      ),
    );
  }
}

class AppShell extends StatelessWidget {
  const AppShell({super.key});

  @override
  Widget build(BuildContext context) {
    // Écran réservé au bureau alors qu'on est sur un téléphone : on rabat
    // l'état sur l'accueil mobile. Le contrôle est ici, au-dessus des deux
    // coquilles, parce qu'un téléphone en PAYSAGE prend la branche bureau
    // ci-dessous (sa largeur dépasse le seuil) — le placer dans _PhoneShell
    // ne l'aurait couvert qu'en portrait.
    if (isCompactDevice(context) && isPhoneUnreachable(context.watch<AppState>().screen)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final state = context.read<AppState>();
        if (isPhoneUnreachable(state.screen)) state.navigate(kPhoneHomeScreen);
      });
      return const Scaffold(backgroundColor: AppColors.bg, body: SizedBox.shrink());
    }

    // Sous 700 px : barre de navigation basse, pas de sidebar. Le choix se
    // fait sur la largeur, donc la fenêtre de bureau réduite en bénéficie
    // aussi. Voir isPhone dans widgets/responsive.dart.
    if (isPhone(context)) return const RaccourciRecherche(child: _PhoneShell());

    return RaccourciRecherche(child: Scaffold(
      backgroundColor: AppColors.bg,
      body: LayoutBuilder(builder: (context, constraints) {
        // Sidebar compacte (icônes seules) sur écran étroit
        final compact = constraints.maxWidth < 900;
        return Row(
          children: [
            Sidebar(compact: compact),
            Expanded(
              child: Column(
                children: [
                  const AppHeader(),
                  const Expanded(child: _ContentArea()),
                ],
              ),
            ),
          ],
        );
      }),
    ));
  }
}

/// Coquille téléphone : barre du bas au lieu de la barre latérale.
///
/// Elle n'a plus à écarter les écrans réservés au bureau — `AppShell` rabat
/// l'état en amont, pour couvrir aussi le téléphone en paysage.
class _PhoneShell extends StatelessWidget {
  const _PhoneShell();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    // La création de document est un parcours de saisie, pas une
    // destination : elle prend tout l'écran, sans barre du bas. Son propre
    // en-tête porte déjà le retour, Annuler et Enregistrer.
    if (state.creating || state.screen == NavScreen.documentCreate) {
      // Même construction que `_ContentArea` sur bureau : sans `existing`,
      // « Modifier » ouvrait sur téléphone un formulaire VIERGE sous un
      // nouveau numéro, et l'enregistrer créait un doublon au lieu de
      // corriger la proforma.
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(child: DocumentCreateScreen(
          key: ObjectKey(state.editingProforma ?? state.modeleProforma ?? 'nouveau'),
          existing: state.editingProforma,
          modele: state.modeleProforma,
        )),
      );
    }

    return const MobileShell(child: _ContentArea());
  }
}

class _ContentArea extends StatelessWidget {
  const _ContentArea();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    // Écran document : création, ou modification d'une proforma existante.
    if (state.creating) {
      return DocumentCreateScreen(
        // La clé force un état neuf quand on passe d'un document à un autre
        // (ou d'un brouillon dupliqué / proposé par l'IA à un autre).
        key: ObjectKey(state.editingProforma ?? state.modeleProforma ?? 'nouveau'),
        existing: state.editingProforma,
        modele: state.modeleProforma,
      );
    }

    return switch (state.screen) {
      NavScreen.dashboard      => const DashboardScreen(),
      NavScreen.documents      => const DocumentsListScreen(),
      NavScreen.clients        => const ClientsScreen(),
      NavScreen.projets        => const ProjetsScreen(),
      NavScreen.gantt          => const GanttScreen(),
      NavScreen.suivi          => const SuiviScreen(),
      NavScreen.activites      => const ActivitesScreen(),
      NavScreen.rapports       => const RapportsScreen(),
      NavScreen.parametres     => const ParametresScreen(),
      NavScreen.documentCreate => const DocumentCreateScreen(),
      NavScreen.assistant      => const AssistantScreen(),
    };
  }
}
