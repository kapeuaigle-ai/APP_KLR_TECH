import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:klr_tech_app/main.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/core/theme.dart';
import 'package:klr_tech_app/widgets/sidebar.dart';
import 'package:klr_tech_app/widgets/mobile_shell.dart';
import 'package:klr_tech_app/widgets/app_header.dart';
import 'package:klr_tech_app/widgets/responsive.dart';
import 'package:klr_tech_app/widgets/common.dart';
import 'package:klr_tech_app/widgets/document_preview.dart';
import 'support/test_fonts.dart';

/// Mise en page téléphone.
///
/// Le vrai enjeu de ces tests n'est pas d'affirmer que tel widget existe :
/// c'est de faire **échouer** le test sur une exception de rendu. Les
/// assertions Flutter (« RenderFlex overflowed », « borderRadius can only be
/// given on borders with uniform colors ») ne se déclenchent qu'en debug, donc
/// jamais dans l'APK release. Ce fichier est le seul filet qui les attrape.
void main() {
  setUpAll(loadTestFonts);

  /// Taille d'un téléphone d'entrée de gamme en portrait — le cas le plus
  /// serré qu'on veuille supporter. Un Pixel fait 412 px, un iPhone SE 375.
  const phone = Size(360, 800);

  /// Taille de bureau, pour vérifier qu'on n'a rien cassé au-dessus du seuil.
  const desktop = Size(1440, 900);

  /// Fenêtre de bureau ÉTROITE : au-dessus du seuil d'appareil compact (plus
  /// petit côté 650 >= 600, donc tous les écrans et onglets existent) mais
  /// sous le seuil de mise en page (largeur 650 < 700, donc barre du bas et
  /// cartes). C'est la fenêtre Windows qu'on a réduite — et le seul endroit
  /// où le rendu en cartes de l'onglet Comptabilité s'observe encore.
  const fenetreEtroite = Size(650, 900);

  /// Le même téléphone, tourné. 914 px de large : AU-DESSUS du seuil de mise
  /// en page, donc la barre latérale de bureau s'affiche — mais le plus petit
  /// côté vaut toujours 411, donc l'appareil reste un téléphone et garde le
  /// jeu de fonctions de la version mobile.
  const phoneLandscape = Size(914, 411);

  /// Tous les écrans de l'application : c'est la liste du balayage bureau
  /// (§ F2 plus bas).
  const screens = <(NavScreen, String)>[
    (NavScreen.dashboard,  'Tableau de bord'),
    (NavScreen.documents,  'Documents'),
    (NavScreen.clients,    'Clients'),
    (NavScreen.gantt,      'Gantt'),
    (NavScreen.suivi,      'Suivi'),
    (NavScreen.activites,  'Activités'),
    (NavScreen.rapports,   'Rapports'),
    (NavScreen.parametres, 'Paramètres'),
(NavScreen.assistant, 'Assistant'),
  ];

  /// Les écrans réellement atteignables sur téléphone : la version mobile
  /// est volontairement réduite au travail de terrain et laisse au bureau le
  /// tableau de bord, Activités et Rapports (§ `isPhoneUnreachable`). Les
  /// pomper à 360 px ne testerait qu'une redirection vers Documents.
  final screensPhone =
      screens.where((e) => !isPhoneUnreachable(e.$1)).toList();

  Future<AppState> pumpApp(WidgetTester tester, {
    required Size size,
    NavScreen screen = NavScreen.dashboard,
    /// État déjà peuplé, pour les écrans dont la mise en page dépend des
    /// données (Projets n'affiche ses sections que s'il existe un projet).
    AppState? state,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    state ??= AppState()..login('admin', 'admin');
    state.navigate(screen);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const KlrTechApp(),
      ),
    );
    await tester.pumpAndSettle();
    return state;
  }

  // ── Le prédicat lui-même ────────────────────────────────
  group('seuil de bascule', () {
    testWidgets('360 px est un téléphone, 1440 px ne l\'est pas', (tester) async {
      late bool phoneVerdict;
      Widget probe() => MediaQuery(
        data: const MediaQueryData(size: Size(360, 800)),
        child: Builder(builder: (c) {
          phoneVerdict = isPhone(c);
          return const SizedBox();
        }),
      );
      await tester.pumpWidget(probe());
      expect(phoneVerdict, isTrue);

      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(1440, 900)),
        child: Builder(builder: (c) {
          phoneVerdict = isPhone(c);
          return const SizedBox();
        }),
      ));
      expect(phoneVerdict, isFalse);
    });

    testWidgets('le padding de page se resserre sur téléphone', (tester) async {
      late EdgeInsets small, large;
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(360, 800)),
        child: Builder(builder: (c) { small = pagePadding(c); return const SizedBox(); }),
      ));
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(1440, 900)),
        child: Builder(builder: (c) { large = pagePadding(c); return const SizedBox(); }),
      ));
      expect(small.left, lessThan(large.left));
      expect(small.bottom, lessThan(large.bottom));
    });
  });

  // ── Coquille ────────────────────────────────────────────
  group('coquille', () {
    testWidgets('téléphone : barre du bas, pas de sidebar ni d\'en-tête bureau',
        (tester) async {
      await pumpApp(tester, size: phone);

      expect(find.byType(Sidebar), findsNothing);
      expect(find.byType(AppHeader), findsNothing);
      // Les cinq entrées de la barre du bas. Le tableau de bord n'y figure
      // plus — il est réservé au bureau — et Clients a repris la place ainsi
      // libérée.
      for (final label in ['Docs', 'Projets', 'Clients', 'Suivi', 'Plus']) {
        expect(find.text(label), findsWidgets, reason: 'entrée « $label » absente');
      }
      expect(find.text('Bord'), findsNothing,
          reason: 'le tableau de bord n\'a plus d\'entrée sur téléphone');
    });

    testWidgets('bureau : sidebar et en-tête conservés, pas de barre du bas',
        (tester) async {
      await pumpApp(tester, size: desktop);

      expect(find.byType(Sidebar), findsOneWidget);
      expect(find.byType(AppHeader), findsOneWidget);
      expect(find.text('Plus'), findsNothing);
    });

    testWidgets('la barre du bas navigue réellement', (tester) async {
      final state = await pumpApp(tester, size: phone);
      // L'état part sur le tableau de bord (défaut d'AppState) ; la coquille
      // téléphone le rabat sur l'accueil, Documents.
      expect(state.screen, kPhoneHomeScreen);

      await tester.tap(find.text('Projets').first);
      await tester.pumpAndSettle();
      expect(state.screen, NavScreen.projets);

      await tester.tap(find.text('Suivi').first);
      await tester.pumpAndSettle();
      expect(state.screen, NavScreen.suivi);
    });

    testWidgets('la feuille « Plus » ne contient que Gantt et Paramètres',
        (tester) async {
      final state = await pumpApp(tester, size: phone);

      await tester.tap(find.text('Plus'));
      await tester.pumpAndSettle();

      for (final label in ['Gantt', 'Paramètres']) {
        expect(find.text(label), findsWidgets, reason: '« $label » absent de Plus');
      }
      // Activités et Rapports sont sortis de la version mobile : ils ne
      // doivent réapparaître ni dans la barre, ni dans la feuille.
      for (final label in ['Activités', 'Rapports']) {
        expect(find.text(label), findsNothing,
            reason: '« $label » ne doit plus être atteignable sur téléphone');
      }

      await tester.tap(find.text('Gantt'));
      await tester.pumpAndSettle();
      expect(state.screen, NavScreen.gantt);
    });

    testWidgets('la barre du bas atteint bien Clients', (tester) async {
      final state = await pumpApp(tester, size: phone);

      await tester.tap(find.text('Clients').first);
      await tester.pumpAndSettle();
      expect(state.screen, NavScreen.clients);
    });
  });

  // ── Écrans réservés au bureau ───────────────────────────
  //
  // Le retrait n'est pas qu'une affaire d'entrées de menu : un état pointant
  // sur un écran de bureau (démarrage de l'app, ou fenêtre Windows qu'on
  // rétrécit en cours de consultation) doit être rabattu sur l'accueil,
  // sinon l'écran resterait affiché sans onglet actif pour en sortir.
  group('écrans réservés au bureau', () {
    for (final (screen, label) in screens.where((e) => isPhoneUnreachable(e.$1))) {
      testWidgets('$label est rabattu sur l\'accueil téléphone', (tester) async {
        final state = await pumpApp(tester, size: phone, screen: screen);
        await tester.pumpAndSettle();

        expect(state.screen, kPhoneHomeScreen);
        expect(tester.takeException(), isNull);
      });

      testWidgets('$label reste accessible sur bureau', (tester) async {
        final state = await pumpApp(tester, size: desktop, screen: screen);
        expect(state.screen, screen);
        expect(tester.takeException(), isNull);
      });
    }
  });

  // ── Téléphone en paysage ────────────────────────────────
  //
  // Le défaut que ce groupe verrouille : la version mobile était gouvernée
  // par la LARGEUR courante (< 700 px). Tourner un Pixel 7 porte sa largeur à
  // 914 px, donc l'app repassait en disposition bureau et retrouvait le
  // tableau de bord, les Activités, les Rapports, et les onglets Comptabilité
  // et Données — tous censés avoir quitté la version mobile.
  //
  // La mise en page, elle, suit toujours la largeur : en paysage un téléphone
  // a bel et bien la place de la barre latérale et des tableaux. Ce sont deux
  // questions distinctes, d'où les deux prédicats (§ `responsive.dart`).
  group('téléphone en paysage', () {
    testWidgets('la mise en page bureau s\'applique bien', (tester) async {
      await pumpApp(tester, size: phoneLandscape, screen: NavScreen.documents);
      expect(find.byType(Sidebar), findsOneWidget,
          reason: '914 px de large : la largeur suffit à la barre latérale');
      expect(tester.takeException(), isNull);
    });

    testWidgets('mais les écrans de bureau restent hors d\'atteinte',
        (tester) async {
      await pumpApp(tester, size: phoneLandscape, screen: NavScreen.documents);
      for (final label in ['Dashboard', 'Activités', 'Rapports']) {
        expect(find.text(label), findsNothing,
            reason: '« $label » reparaît dans la barre latérale une fois le '
                'téléphone tourné');
      }
      // Les écrans conservés, eux, doivent bien être là.
      for (final label in ['Documents', 'Clients', 'Projets', 'Suivi', 'Paramètres']) {
        expect(find.text(label), findsWidgets, reason: '« $label » absent');
      }
    });

    testWidgets('un état sur un écran de bureau est rabattu sur l\'accueil',
        (tester) async {
      // Cas réel : l'app démarre sur le tableau de bord (défaut d'AppState),
      // téléphone tenu à l'horizontale.
      final state = await pumpApp(tester, size: phoneLandscape, screen: NavScreen.dashboard);
      await tester.pumpAndSettle();

      expect(state.screen, kPhoneHomeScreen);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Suivi : Comptabilité reste absent', (tester) async {
      await pumpApp(tester, size: phoneLandscape, screen: NavScreen.suivi);
      expect(find.text('Comptabilité'), findsNothing);
      expect(find.text('Engagements'), findsWidgets);
    });

    testWidgets('Paramètres : Données reste absent', (tester) async {
      await pumpApp(tester, size: phoneLandscape, screen: NavScreen.parametres);
      expect(find.text('Données'), findsNothing);
      expect(find.text('Entreprise'), findsWidgets);
    });

    testWidgets('une vraie fenêtre de bureau basse garde tout', (tester) async {
      // Contre-épreuve, et la raison du seuil à 600 : un écran 1280x720 laisse
      // moins de 700 px de haut une fois la barre des tâches déduite. Il ne
      // doit surtout pas être pris pour un téléphone.
      await pumpApp(tester, size: const Size(1280, 660), screen: NavScreen.documents);
      for (final label in ['Dashboard', 'Activités', 'Rapports']) {
        expect(find.text(label), findsWidgets,
            reason: 'une fenêtre de bureau basse perd « $label »');
      }
      expect(tester.takeException(), isNull);
    });
  });

  // ── Onglets retirés du téléphone ────────────────────────
  group('onglets réservés au bureau', () {
    testWidgets('Suivi : Comptabilité absent sur téléphone, présent sur bureau',
        (tester) async {
      await pumpApp(tester, size: phone, screen: NavScreen.suivi);
      expect(find.text('Comptabilité'), findsNothing,
          reason: 'l\'onglet Comptabilité est réservé au bureau');
      // Les autres onglets du Suivi restent, eux, bien en place.
      for (final label in ['Engagements', 'Dîme', 'Tâches', 'Notes']) {
        expect(find.text(label), findsWidgets, reason: '« $label » a disparu du Suivi');
      }

      await pumpApp(tester, size: desktop, screen: NavScreen.suivi);
      expect(find.text('Comptabilité'), findsWidgets);
    });

    testWidgets('Paramètres : Données absent sur téléphone, présent sur bureau',
        (tester) async {
      await pumpApp(tester, size: phone, screen: NavScreen.parametres);
      expect(find.text('Données'), findsNothing,
          reason: 'l\'onglet Données est réservé au bureau');
      for (final label in ['Entreprise', 'Facturation', 'Sécurité']) {
        expect(find.text(label), findsWidgets, reason: '« $label » a disparu des Paramètres');
      }

      await pumpApp(tester, size: desktop, screen: NavScreen.parametres);
      expect(find.text('Données'), findsWidgets);
    });

    testWidgets('un onglet de bureau ouvert survit au rétrécissement de la fenêtre',
        (tester) async {
      // Le dernier onglet des Paramètres est sélectionné sur grand écran,
      // puis la fenêtre passe sous le seuil : la liste perd un élément sous
      // l'index mémorisé. Sans bornage, l'accès hors limites lève.
      await pumpApp(tester, size: desktop, screen: NavScreen.parametres);
      await tester.tap(find.text('Données'));
      await tester.pumpAndSettle();

      tester.view.physicalSize = phone;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Entreprise'), findsWidgets);
    });
  });

  // ── Boîtes de dialogue sur téléphone ────────────────────
  //
  // Les balayages d'écran ne construisent que l'arrière-plan : aucune boîte
  // n'était jamais ouverte à 360 px. C'est ce trou qui a laissé passer un
  // `DropdownButtonFormField` sans `isExpanded` dans le formulaire projet,
  // lequel réclamait la largeur intrinsèque de son plus long élément et
  // débordait de 17 px — visible seulement sur l'appareil.
  group('boîtes de dialogue à 360 x 800', () {
    /// Ouvre l'action principale de [screen] et vérifie que la boîte se rend
    /// sans exception.
    Future<void> ouvrirActionPrincipale(
      WidgetTester tester,
      NavScreen screen,
      String bouton,
    ) async {
      await pumpApp(tester, size: phone, screen: screen);

      await tester.tap(find.text(bouton).first);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull,
          reason: 'la boîte « $bouton » déborde sur un écran de 360 px');
    }

    testWidgets('Nouveau projet', (tester) async {
      await ouvrirActionPrincipale(tester, NavScreen.projets, 'Nouveau projet');
      expect(find.text('NOM DU PROJET *'), findsOneWidget);
    });

    testWidgets('Nouveau client', (tester) async {
      await ouvrirActionPrincipale(tester, NavScreen.clients, 'Nouveau client');
    });

    testWidgets('Nouvelle Créance', (tester) async {
      await ouvrirActionPrincipale(tester, NavScreen.suivi, 'Nouvelle Créance');
    });

    testWidgets('Nouvelle Dette', (tester) async {
      // Le formulaire change de sens selon le sélecteur : les deux versions
      // méritent d'être construites.
      await pumpApp(tester, size: phone, screen: NavScreen.suivi);
      await tester.tap(find.textContaining('Dettes (').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nouvelle Dette').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Nouvelle Dépense (fenêtre étroite)', (tester) async {
      // Cette boîte s'ouvre depuis l'onglet Comptabilité, absent des appareils
      // compacts : c'est en fenêtre de bureau réduite qu'elle se rend dans sa
      // disposition la plus serrée.
      await pumpApp(tester, size: fenetreEtroite, screen: NavScreen.suivi);
      await tester.tap(find.text('Comptabilité').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nouvelle Dépense').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Aide de l\'en-tête', (tester) async {
      // La boîte « À propos » fixait 380 px de contenu ; elle est bornée par
      // dialogWidth, ce que rien ne vérifiait sur téléphone.
      await pumpApp(tester, size: phone);
      // Ciblé par le tooltip, pas par l'icône : l'accueil téléphone est
      // désormais Documents, dont le champ de filtre porte lui aussi une
      // loupe — `byIcon(Icons.search)` en trouverait deux.
      await tester.tap(find.byTooltip('Rechercher'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  // ── En-tête d'écran : trois actions ─────────────────────
  //
  // Le partage à parts égales de SectionHeader convient à deux actions. À
  // trois, chacune ne recevait plus que ~100 px et « Nouveau projet » se
  // rendait « Nouvea… » sur l'écran Projets. Aucun débordement n'était levé
  // — l'ellipsis absorbe silencieusement — donc seul un test de largeur
  // attrape la régression.
  group('SectionHeader avec trois actions', () {
    Future<double> largeurDuBouton(WidgetTester tester, int nbActions) async {
      tester.view.physicalSize = phone;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Padding(
            // Le padding de page d'un téléphone : 16 px de chaque côté,
            // écrit en clair car le test fixe déjà la largeur à 360.
            padding: const EdgeInsets.all(16),
            child: SectionHeader(
              title: 'Projets',
              subtitle: 'Sous-titre.',
              actions: [
                for (var i = 0; i < nbActions - 1; i++)
                  SecondaryBtn(label: 'Autre $i', onTap: () {}),
                PrimaryBtn(label: 'Nouveau projet', icon: Icons.add, onTap: () {}),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return tester.getSize(find.byType(PrimaryBtn)).width;
    }

    testWidgets('« Nouveau projet » garde la place de son libellé',
        (tester) async {
      final large = await largeurDuBouton(tester, 3);
      expect(large, greaterThan(130),
          reason: 'à trois actions le bouton doit garder sa largeur naturelle, '
              'pas le tiers de la ligne');
      expect(tester.takeException(), isNull);
    });

    testWidgets('à deux actions le partage moitié-moitié est conservé',
        (tester) async {
      final large = await largeurDuBouton(tester, 2);
      // 328 px utiles moins 10 d'écart, divisés en deux.
      expect(large, closeTo(159, 6));
    });
  });

  // ── Projets accessible sur téléphone ────────────────────
  //
  // L'écran avait été réservé au bureau tant que le Kanban se manipulait au
  // glisser-déposer. Le tableau est passé en lecture seule (les colonnes se
  // déduisent de `Avancement.calculer`), donc le motif du retrait est tombé
  // et l'écran est revenu — c'est le plus utile en déplacement : avancement,
  // échéances dépassées, relance client.
  group('Projets accessible sur téléphone', () {
    testWidgets('la barre du bas y mène', (tester) async {
      final state = await pumpApp(tester, size: phone);
      await tester.tap(find.text('Projets').first);
      await tester.pumpAndSettle();

      expect(state.screen, NavScreen.projets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un état pointant sur Projets y reste', (tester) async {
      final state = await pumpApp(tester, size: phone, screen: NavScreen.projets);
      await tester.pumpAndSettle();

      expect(state.screen, NavScreen.projets,
          reason: 'plus aucun écran n\'est rabattu sur le tableau de bord');
    });

    testWidgets('sections verticales sur téléphone, colonnes sur bureau',
        (tester) async {
      // Il faut au moins un projet : sans aucun, l'écran affiche « Aucun
      // projet enregistré » et court-circuite les sections comme les
      // colonnes, des deux côtés du seuil.
      AppState avecUnProjet() => AppState()
        ..login('admin', 'admin')
        ..addProjet(Projet(
          id: 1, nom: 'Fourniture ACME',
          type: 'Fourniture de matériel', mode: ModeAvancement.quantites,
          clientId: 5, client: 'ACME',
          debut: DateTime(2026, 3, 1), finPrevue: DateTime(2026, 6, 30)));

      await pumpApp(tester, size: phone, screen: NavScreen.projets,
          state: avecUnProjet());

      // Les quatre statuts sont empilés : rien n'est caché latéralement.
      for (final s in ['aDemarrer', 'enCours', 'termineNonPaye', 'termine']) {
        expect(find.byKey(ValueKey('section-$s')), findsOneWidget,
            reason: 'section « $s » absente');
        expect(find.byKey(ValueKey('colonne-$s')), findsNothing,
            reason: 'la colonne de bureau ne doit pas subsister sur téléphone');
      }

      await pumpApp(tester, size: desktop, screen: NavScreen.projets,
          state: avecUnProjet());
      for (final s in ['aDemarrer', 'enCours', 'termineNonPaye', 'termine']) {
        expect(find.byKey(ValueKey('colonne-$s')), findsOneWidget);
        expect(find.byKey(ValueKey('section-$s')), findsNothing);
      }
    });

    testWidgets('sur bureau Projets reste accessible', (tester) async {
      final state = await pumpApp(tester, size: desktop, screen: NavScreen.projets);
      expect(state.screen, NavScreen.projets);
      expect(find.text('Projets'), findsWidgets);
    });
  });

  // ── Aucun débordement, écran par écran ──────────────────
  //
  // C'est le cœur du fichier. `pumpAndSettle` propage toute exception de
  // rendu levée pendant le build : si un Row déborde ou si un dialogue est
  // plus large que l'écran, le test échoue ici.
  group('aucun débordement sur 360 x 800', () {
    for (final (screen, label) in screensPhone) {
      testWidgets(label, (tester) async {
        await pumpApp(tester, size: phone, screen: screen);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Création de proforma', (tester) async {
      final state = await pumpApp(tester, size: phone);
      state.setCreating(true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('Connexion', (tester) async {
      tester.view.physicalSize = phone;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: AppState(), // non connecté : montre LoginScreen
          child: const KlrTechApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  // ── Balayage bureau (défaut F2, Lot F) ──────────────────
  //
  // Les tests « bureau » d'origine se contentaient de vérifier que la
  // sidebar et l'en-tête existent, sans jamais appeler `takeException()` :
  // c'est pour ça que F1 (StackingRow) et F3 (sidebar) sont passés inaperçus
  // à des largeurs de bureau tout à fait courantes. Ce groupe rejoue le même
  // balayage écran par écran que le groupe téléphone, mais à 1000, 1152,
  // 1280, 1366 et 1440 px — le minimum demandé plus les deux largeurs déjà
  // citées dans le défaut F1 lui-même.
  group('aucun débordement à des largeurs de bureau courantes', () {
    const largeursBureau = [1000.0, 1152.0, 1280.0, 1366.0, 1440.0];

    for (final largeur in largeursBureau) {
      final taille = Size(largeur, 900);
      for (final (screen, label) in screens) {
        testWidgets('${largeur.toInt()}px · $label', (tester) async {
          await pumpApp(tester, size: taille, screen: screen);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('${largeur.toInt()}px · Création de proforma', (tester) async {
        final state = await pumpApp(tester, size: taille);
        state.setCreating(true);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });

  // ── Régressions F1 et F3 : débordements structurels ─────
  //
  // Avec la police de substitution des tests (Roboto — § `test_fonts.dart`),
  // le balayage ci-dessus ne reproduit pas les débordements F1/F3 tels que
  // décrits (403 px à 1000 px de large pour F1, 1,5 px pour F3) : les
  // libellés réels sont trop courts pour déborder avec CES métriques-là. Les
  // deux défauts sont pourtant réels — `StackingRow` ne bornait pas `left`,
  // `_NavItem` ne bornait pas son libellé — et se reproduisent dès qu'on
  // pousse le contenu ou l'échelle de texte au-delà de ce que les libellés
  // actuels couvrent. Ces deux tests le prouvent directement, sans dépendre
  // de la police exacte.
  group('régressions F1 et F3', () {
    testWidgets('StackingRow (bureau) : un « left » plus long que l\'espace ne déborde pas',
        (tester) async {
      // MediaQuery en largeur « bureau » (> kPhoneBreakpoint) pour prendre la
      // branche desktop de StackingRow, mais l'espace réellement disponible
      // (SizedBox 340 px) est bien plus étroit qu'un texte de démonstration
      // volontairement long — exactement la situation de ParametresScreen
      // une fois la sidebar et le padding déduits d'une fenêtre resserrée.
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(1440, 900)),
        child: MaterialApp(home: Scaffold(body: Center(child: SizedBox(
          width: 340,
          child: StackingRow(
            left: Text(
              'Un intitulé de démonstration bien trop long pour tenir à côté '
              'du bouton sans qu\'il ne soit borné par un Expanded.',
              style: GoogleFonts.dmSans(fontSize: 13.5),
            ),
            right: Container(width: 120, height: 32, color: AppColors.primary),
          ),
        )))),
      ));
      expect(tester.takeException(), isNull);
    });

    testWidgets('sidebar : un texte agrandi (accessibilité, 180%) ne déborde pas',
        (tester) async {
      // Un utilisateur Windows qui grossit le texte système reste un usage
      // légitime — c'est un moyen déterministe de reproduire, indépendamment
      // de la police, l'écart de 1,5 px signalé sur `_NavItem` (sidebar.dart:130)
      // à 210 px. `Sidebar` est pompée seule plutôt que via l'app entière :
      // au-delà de 180 %, d'autres écrans développent leurs propres
      // débordements sous un texte deux fois plus grand que prévu — hors
      // périmètre de ce défaut précis, à traiter séparément.
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => AppState(),
        child: const MaterialApp(home: Scaffold(body: Sidebar())),
      ));
      expect(tester.takeException(), isNull);
    });
  });

  // ── Tableaux remplacés par des cartes ───────────────────
  //
  // Sans ces assertions, les tests de débordement ci-dessus passeraient même
  // si rien n'avait été converti : HScrollTable ne déborde pas, il défile.
  // Ce qu'on veut vérifier, c'est que le tableau a bien cédé la place.
  group('tableaux convertis en cartes', () {
    testWidgets('Clients : cartes sur téléphone, tableau sur bureau',
        (tester) async {
      await pumpApp(tester, size: phone, screen: NavScreen.clients);
      expect(find.byType(HScrollTable), findsNothing,
          reason: 'le tableau de 1020 px ne doit pas subsister sur téléphone');
      expect(find.byType(ListCard), findsWidgets);

      await pumpApp(tester, size: desktop, screen: NavScreen.clients);
      expect(find.byType(HScrollTable), findsOneWidget);
      expect(find.byType(ListCard), findsNothing);
    });

    testWidgets('Documents : cartes sur téléphone, tableau sur bureau',
        (tester) async {
      await pumpApp(tester, size: phone, screen: NavScreen.documents);
      expect(find.byType(HScrollTable), findsNothing);
      expect(find.byType(ListCard), findsWidgets);

      await pumpApp(tester, size: desktop, screen: NavScreen.documents);
      expect(find.byType(HScrollTable), findsOneWidget);
      expect(find.byType(ListCard), findsNothing);
    });

    testWidgets('Suivi / Engagements : cartes sur téléphone', (tester) async {
      await pumpApp(tester, size: phone, screen: NavScreen.suivi);
      expect(find.byType(HScrollTable), findsNothing);
      expect(find.byType(ListCard), findsWidgets);
    });

    testWidgets('Suivi / Comptabilité : les trois sections en cartes en fenêtre étroite',
        (tester) async {
      await pumpApp(tester, size: fenetreEtroite, screen: NavScreen.suivi);
      await tester.tap(find.text('Comptabilité'));
      await tester.pumpAndSettle();

      expect(find.byType(HScrollTable), findsNothing,
          reason: 'les trois tableaux (820/720/720) doivent céder la place');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Suivi / Dîme : cartes sur téléphone, tableau sur bureau (défaut F7, Lot F)',
        (tester) async {
      await pumpApp(tester, size: phone, screen: NavScreen.suivi);
      await tester.tap(find.text('Dîme'));
      await tester.pumpAndSettle();

      expect(find.byType(HScrollTable), findsNothing,
          reason: 'le tableau de 880 px forçait un défilement horizontal jusqu\'à « Marquer versée »');
      expect(find.byType(ListCard), findsWidgets);
      expect(find.byTooltip('Marquer versée'), findsWidgets);
      expect(tester.takeException(), isNull);

      await pumpApp(tester, size: desktop, screen: NavScreen.suivi);
      await tester.tap(find.text('Dîme'));
      await tester.pumpAndSettle();

      expect(find.byType(HScrollTable), findsOneWidget);
      expect(find.byType(ListCard), findsNothing);
    });

    testWidgets('Gantt garde son défilement horizontal', (tester) async {
      // Décision produit : une frise chronologique se lit en défilant, elle
      // ne se découpe pas en cartes. Le Gantt est désormais alimenté par les
      // vrais projets (Phase 2, tâche 8) : sans aucun projet enregistré, il
      // affiche un état vide sans HScrollTable — il faut donc en poser un
      // pour vérifier que le tableau défile plutôt que de se transformer en
      // cartes.
      tester.view.physicalSize = phone;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final state = AppState()..login('admin', 'admin');
      state.addProjet(Projet(
        id: 1, nom: 'Projet de test',
        type: 'Fourniture de matériel', mode: ModeAvancement.quantites, clientId: null,
        client: '', debut: DateTime(2026, 1, 1), finPrevue: DateTime(2026, 3, 1)));
      state.navigate(NavScreen.gantt);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(value: state, child: const KlrTechApp()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HScrollTable), findsOneWidget);
    });
  });

  // ── Création de proforma ────────────────────────────────
  group('création de proforma sur téléphone', () {
    testWidgets('formulaire seul, aperçu A4 derrière un bouton', (tester) async {
      final state = await pumpApp(tester, size: phone);
      state.setCreating(true);
      await tester.pumpAndSettle();

      // L'aperçu ne doit pas cohabiter avec le formulaire : il ferait 330 px
      // de large pour un texte composé en 8,5 pt.
      expect(find.byType(DocumentPreview), findsNothing);
      expect(find.text('Aperçu'), findsOneWidget);
      expect(find.text('Enregistrer'), findsOneWidget);
    });

    testWidgets('le bouton Aperçu ouvre l\'A4 zoomable en plein écran',
        (tester) async {
      final state = await pumpApp(tester, size: phone);
      state.setCreating(true);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Aperçu'));
      await tester.pumpAndSettle();

      expect(find.byType(DocumentPreview), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('les lignes d\'article ne défilent plus latéralement',
        (tester) async {
      final state = await pumpApp(tester, size: phone);
      state.setCreating(true);
      await tester.pumpAndSettle();

      // La grille de saisie à cinq colonnes obligeait à défiler pendant la
      // frappe : elle est empilée sur téléphone.
      expect(find.byType(HScrollTable), findsNothing);
      expect(find.text('QTÉ'), findsWidgets);
    });

    testWidgets('bureau : aperçu et formulaire côte à côte', (tester) async {
      final state = await pumpApp(tester, size: desktop);
      state.setCreating(true);
      await tester.pumpAndSettle();

      expect(find.byType(DocumentPreview), findsOneWidget);
      expect(find.text('Annuler'), findsOneWidget);
    });
  });

  // ── Onglets ─────────────────────────────────────────────
  group('barres d\'onglets défilantes', () {
    testWidgets('les quatre onglets du Suivi tiennent sans déborder',
        (tester) async {
      await pumpApp(tester, size: phone, screen: NavScreen.suivi);

      // Le premier onglet est visible ; les suivants sont accessibles par
      // défilement horizontal, sans exception de rendu.
      expect(find.text('Engagements'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('les onglets de Paramètres ne débordent pas', (tester) async {
      await pumpApp(tester, size: phone, screen: NavScreen.parametres);
      expect(find.text('Entreprise'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
