import 'dart:math';
import 'package:flutter/material.dart';

/// Largeur en dessous de laquelle on bascule en mise en page téléphone.
/// Reprend le seuil déjà utilisé par [ResponsiveSplit] dans l'écran de
/// création : une seule valeur de référence dans tout le projet.
const double kPhoneBreakpoint = 700;

/// Vrai sur un écran étroit : téléphone en portrait, ou fenêtre de bureau
/// réduite.
///
/// Le choix se fait volontairement sur la **largeur** et non sur la
/// plateforme (`Platform.isAndroid`). Trois bénéfices : l'app Windows en
/// fenêtre étroite devient utilisable, une tablette ou un téléphone en
/// paysage garde la mise en page riche, et tout se vérifie dans un
/// navigateur redimensionné sans démarrer d'émulateur.
bool isPhone(BuildContext context) =>
    MediaQuery.sizeOf(context).width < kPhoneBreakpoint;

/// Plus petit côté en dessous duquel l'appareil est un **téléphone**, quelle
/// que soit son orientation.
///
/// À ne pas confondre avec [kPhoneBreakpoint], qui répond à une tout autre
/// question. Les deux sont nécessaires :
///
///   · [isPhone] — « ai-je la place ? » → gouverne la MISE EN PAGE (barre du
///     bas ou barre latérale, cartes ou tableaux, marges). Se mesure sur la
///     largeur courante, donc change quand on tourne l'appareil, et c'est
///     voulu : en paysage un téléphone a bel et bien la place d'un tableau.
///
///   · [isCompactDevice] — « sur quoi suis-je ? » → gouverne le JEU DE
///     FONCTIONS (quels écrans et quels onglets existent). Se mesure sur le
///     plus petit côté, qui ne change pas avec l'orientation : un téléphone
///     tourné reste un téléphone.
///
/// Sans cette seconde mesure, un Pixel 7 en paysage (914 px de large)
/// repassait en disposition bureau et retrouvait le tableau de bord, les
/// Activités, les Rapports et les onglets Comptabilité et Données — pourtant
/// retirés de la version mobile.
///
/// Le seuil est à 600 et non à [kPhoneBreakpoint] : le plus petit côté d'un
/// téléphone dépasse rarement 480 px, tandis qu'une fenêtre de bureau sur un
/// écran 1280x720 tombe déjà sous 700 px de haut — à 700, un poste de travail
/// tout à fait ordinaire aurait été pris pour un téléphone.
const double kCompactDeviceBreakpoint = 600;

/// Vrai sur un appareil de la taille d'un téléphone, portrait ou paysage.
/// Voir [kCompactDeviceBreakpoint] pour la différence avec [isPhone].
bool isCompactDevice(BuildContext context) =>
    MediaQuery.sizeOf(context).shortestSide < kCompactDeviceBreakpoint;

/// Marge intérieure d'un écran. Le bureau respire, le téléphone récupère
/// les 24 px de large que coûtait le padding de bureau.
EdgeInsets pagePadding(BuildContext context) => isPhone(context)
    ? const EdgeInsets.fromLTRB(16, 16, 16, 24)
    : const EdgeInsets.fromLTRB(28, 28, 28, 40);

/// Largeur utile pour le contenu d'un dialogue : la largeur souhaitée sur
/// grand écran, bornée par l'écran réel moins les marges qu'`AlertDialog`
/// s'octroie (40 px de chaque côté, plus une petite réserve).
///
/// Sans cette borne, un `SizedBox(width: 420)` déborde sur un écran de
/// 360 px et lève une exception de rendu en debug.
double dialogWidth(BuildContext context, double preferred) =>
    min(preferred, MediaQuery.sizeOf(context).width - 96);

/// Grille de cartes statistiques : répartit les cartes sur une ligne
/// quand la largeur le permet, sinon passe sur plusieurs rangées.
///
/// Le seuil par carte est plus bas sur téléphone. Avec les 230 px du bureau,
/// les 328 px utiles d'un écran de 360 ne tenaient qu'**une** colonne : les
/// quatre cartes du tableau de bord occupaient alors près de 1 100 px de
/// hauteur à elles seules, et il fallait défiler longtemps avant d'atteindre
/// le premier graphique. À deux colonnes, une carte reçoit ~156 px, largeur
/// suffisante pour un libellé court et un montant (celui-ci est déjà en
/// `FittedBox`, il se réduit au besoin plutôt que de déborder).
class StatGrid extends StatelessWidget {
  final List<Widget> cards;

  /// Largeur minimale d'une carte sur grand écran. Sur téléphone, c'est
  /// [phoneMinCardWidth] qui s'applique.
  final double minCardWidth;
  final double phoneMinCardWidth;
  final double spacing;

  const StatGrid({
    super.key,
    required this.cards,
    this.minCardWidth = 230,
    this.phoneMinCardWidth = 150,
    this.spacing = 16,
  });

  @override
  Widget build(BuildContext context) {
    final seuil = isPhone(context) ? phoneMinCardWidth : minCardWidth;
    // Espacement resserré sur téléphone : 16 px entre deux cartes de 156
    // représentent une part démesurée de la largeur.
    final gap = isPhone(context) ? 10.0 : spacing;

    return LayoutBuilder(builder: (context, constraints) {
      final w = constraints.maxWidth;
      final cols = ((w + gap) / (seuil + gap)).floor().clamp(1, cards.length);
      final itemW = (w - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: cards.map((c) => SizedBox(width: itemW, child: c)).toList(),
      );
    });
  }
}

/// Barre « contenu à gauche, action à droite » qui s'empile sur téléphone.
///
/// Sur grand écran, `left` et `right` partagent une ligne, séparés par un
/// `Spacer`. Sous le seuil, `right` passe en dessous et prend toute la
/// largeur : un bouton d'action pleine largeur se vise mieux au pouce, et
/// surtout les deux réunis dépassent souvent 360 px.
class StackingRow extends StatelessWidget {
  final Widget left;
  final Widget right;
  final double spacing;
  const StackingRow({
    super.key,
    required this.left,
    required this.right,
    this.spacing = 12,
  });

  @override
  Widget build(BuildContext context) {
    if (isPhone(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft, child: left),
        SizedBox(height: spacing),
        SizedBox(width: double.infinity, child: right),
      ]);
    }
    // `left` doit réclamer TOUT l'espace restant (comme `SectionHeader`),
    // pas juste sa part d'un `Spacer` à égalité : sans `Expanded`, `left`
    // reçoit une largeur non bornée et un contenu large (ex. le sous-titre
    // de ParametresScreen) déborde plutôt que de s'enrouler — reproduit à
    // 1000-1440 px (défaut F1, Lot F). `right` garde sa taille naturelle et
    // se retrouve poussé à l'extrémité droite, exactement comme avant.
    return Row(children: [
      Expanded(child: left),
      SizedBox(width: spacing),
      right,
    ]);
  }
}

/// Deux champs de formulaire côte à côte, empilés sur téléphone.
///
/// À 360 px, deux champs partageant la ligne reçoivent ~156 px chacun : une
/// valeur un peu longue (un numéro RCCM, une adresse) est alors tronquée
/// pendant la saisie, et l'utilisateur ne voit plus ce qu'il tape. Empilés,
/// chacun dispose de toute la largeur.
class FieldPair extends StatelessWidget {
  final Widget left;
  final Widget right;
  final double spacing;
  const FieldPair({
    super.key,
    required this.left,
    required this.right,
    this.spacing = 14,
  });

  @override
  Widget build(BuildContext context) {
    if (isPhone(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        left,
        SizedBox(height: spacing),
        right,
      ]);
    }
    return Row(children: [
      Expanded(child: left),
      SizedBox(width: spacing),
      Expanded(child: right),
    ]);
  }
}

/// Deux panneaux : contenu principal extensible + panneau latéral de largeur
/// fixe. Passe en colonne quand l'écran est trop étroit.
class ResponsiveSplit extends StatelessWidget {
  final Widget main;
  final Widget side;
  final double sideWidth;
  final double breakpoint;
  final double spacing;
  const ResponsiveSplit({
    super.key, required this.main, required this.side,
    this.sideWidth = 320, this.breakpoint = 760, this.spacing = 16,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth >= breakpoint) {
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: main),
          SizedBox(width: spacing),
          SizedBox(width: sideWidth, child: side),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        main,
        SizedBox(height: spacing),
        side,
      ]);
    });
  }
}

/// Enveloppe un tableau large : ajoute un défilement horizontal quand la
/// largeur disponible est inférieure à [minWidth].
class HScrollTable extends StatelessWidget {
  final double minWidth;
  final Widget child;
  const HScrollTable({super.key, required this.minWidth, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth >= minWidth) return child;
      return ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: true),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: max(minWidth, constraints.maxWidth), child: child),
        ),
      );
    });
  }
}
