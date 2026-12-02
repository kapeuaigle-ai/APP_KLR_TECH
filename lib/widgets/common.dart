import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../core/theme.dart';
import 'responsive.dart';

// ── Status Badge ─────────────────────────────────────────
class StatusBadge extends StatelessWidget {
  final String status;
  final Map<String, BadgeCfg>? config;
  const StatusBadge({super.key, required this.status, this.config});

  static const _doc = {
    'cours':   BadgeCfg(AppColors.orange,   AppColors.orangeBg, 'En cours'),
    'validee': BadgeCfg(AppColors.green,    AppColors.greenBg,  'Validée'),
    'annulee': BadgeCfg(AppColors.text2,    AppColors.grayBg,   'Annulée'),
    'paye':    BadgeCfg(AppColors.green,    AppColors.greenBg,  'Payé'),
    'attente': BadgeCfg(AppColors.orange,   AppColors.orangeBg, 'En attente'),
    'retard':  BadgeCfg(AppColors.red,      AppColors.redBg,    'En retard'),
    'actif':   BadgeCfg(AppColors.green,    AppColors.greenBg,  'Actif'),
    'mission': BadgeCfg(AppColors.blue,     AppColors.blueBg,   'En mission'),
    'conge':   BadgeCfg(AppColors.orange,   AppColors.orangeBg, 'En congé'),
    'termine': BadgeCfg(AppColors.green,    AppColors.greenBg,  'Terminé'),
    'planifie':BadgeCfg(AppColors.blue,     AppColors.blueBg,   'Planifié'),
  };

  @override
  Widget build(BuildContext context) {
    final cfg = (config ?? _doc)[status] ?? const BadgeCfg(AppColors.text2, AppColors.grayBg, '—');
    // FittedBox : le libellé reste toujours sur une seule ligne,
    // quitte à se réduire légèrement dans une colonne étroite.
    return Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(color: cfg.bg, borderRadius: BorderRadius.circular(20)),
          child: Text(cfg.label, maxLines: 1, style: GoogleFonts.dmSans(
            fontSize: 11, fontWeight: FontWeight.w600, color: cfg.color,
          )),
        ),
      ),
    );
  }
}

class BadgeCfg {
  final Color color, bg;
  final String label;
  const BadgeCfg(this.color, this.bg, this.label);
}

// ── Avatar Circle ─────────────────────────────────────────
class AvatarCircle extends StatelessWidget {
  final String initials;
  final Color color;
  final double size;
  final double fontSize;
  const AvatarCircle({super.key, required this.initials, required this.color, this.size = 36, this.fontSize = 12});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size, height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(initials, style: GoogleFonts.dmSans(
        color: Colors.white, fontSize: fontSize, fontWeight: FontWeight.w700,
      )),
    );
  }
}

// ── Progress Bar ──────────────────────────────────────────
class ProgressBar extends StatelessWidget {
  final int value;
  final Color? color;
  final double height;
  const ProgressBar({super.key, required this.value, this.color, this.height = 5});

  @override
  Widget build(BuildContext context) {
    final c = color ?? (value >= 100 ? AppColors.green : value > 0 ? AppColors.blue : AppColors.grayBg);
    return Container(
      height: height,
      decoration: BoxDecoration(color: AppColors.grayBg, borderRadius: BorderRadius.circular(99)),
      child: FractionallySizedBox(
        widthFactor: value / 100,
        alignment: Alignment.centerLeft,
        child: Container(
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(99)),
        ),
      ),
    );
  }
}

// ── Stat Card ─────────────────────────────────────────────
class StatCard extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final String? sub;
  final Widget? badge;
  final bool red;
  const StatCard({super.key, required this.label, required this.value, this.unit, this.sub, this.badge, this.red = false});

  @override
  Widget build(BuildContext context) {
    // Deux cartes par ligne sur téléphone (voir StatGrid) : 22 px de padding
    // n'en laisseraient que 112 pour le contenu d'une carte de 156.
    final phone = isPhone(context);
    return Container(
      padding: EdgeInsets.all(phone ? 14 : 22),
      decoration: BoxDecoration(
        color: red ? AppColors.primary : AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: red ? null : Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Titre + badge coloré sur la même ligne ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: Text(label, style: GoogleFonts.dmSans(
                fontSize: 10.5, fontWeight: FontWeight.w700,
                color: red ? Colors.white.withValues(alpha: 0.65) : AppColors.text3,
                letterSpacing: 0.8,
              ))),
              ?badge,
            ],
          ),
          SizedBox(height: phone ? 6 : 10),
          // ── Valeur principale en bas ─────────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, style: GoogleFonts.dmSans(
                  fontSize: 24, fontWeight: FontWeight.w800,
                  color: red ? Colors.white : AppColors.text1,
                  letterSpacing: -0.5,
                )),
              )),
              if (unit != null) ...[
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(unit!, style: GoogleFonts.dmSans(
                    fontSize: 12, fontWeight: FontWeight.w500,
                    color: red ? Colors.white.withValues(alpha: 0.65) : AppColors.text3,
                  )),
                ),
              ],
            ],
          ),
          if (sub != null) ...[
            const SizedBox(height: 8),
            Text(sub!, style: GoogleFonts.dmSans(fontSize: 12, color: red ? Colors.white.withValues(alpha: 0.65) : AppColors.text3)),
          ],
        ],
      ),
    );
  }
}

// ── Section Header ────────────────────────────────────────
/// En-tête d'écran : titre, sous-titre, et zéro à deux boutons d'action.
///
/// Sur téléphone les actions passent sous le titre et se partagent la
/// largeur. Les garder sur la même ligne laisserait environ 160 px au titre
/// une fois le bouton posé, ce qui tronque « Nouvelle Proforma » et compagnie.
class SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: AppTheme.h1),
        if (subtitle != null) ...[
          const SizedBox(height: 3),
          Text(subtitle!, style: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text3)),
        ],
      ],
    );

    if (actions.isEmpty) return texts;

    if (isPhone(context)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        texts,
        const SizedBox(height: 14),
        // Jusqu'à deux actions, chacune prend la moitié de la ligne : à
        // 360 px cela laisse ~160 px, assez pour un libellé.
        //
        // Au-delà, ce partage à parts égales devient nuisible — trois
        // actions ne recevaient plus que ~100 px et « Nouveau projet » se
        // rendait « Nouvea… » sur l'écran Projets. On laisse alors chaque
        // bouton prendre sa largeur naturelle et passer à la ligne : mieux
        // vaut deux rangées lisibles qu'une rangée tronquée.
        if (actions.length <= 2)
          Row(children: [
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: actions[i]),
            ],
          ])
        else
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: 10, runSpacing: 10, children: actions),
          ),
      ]);
    }

    return Row(children: [
      Expanded(child: texts),
      for (var i = 0; i < actions.length; i++) ...[
        if (i > 0) const SizedBox(width: 12),
        actions[i],
      ],
    ]);
  }
}

// ── Card Container ────────────────────────────────────────
class CardBox extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  const CardBox({super.key, required this.child, this.padding, this.radius = 12});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding ?? const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

// ── Primary Button ────────────────────────────────────────
class PrimaryBtn extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  const PrimaryBtn({super.key, required this.label, required this.onTap, this.icon});

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        elevation: 0,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14), const SizedBox(width: 6)],
          // `Flexible` + ellipse : sans lui, un bouton étroit (§ barre
          // d'actions basse de DocumentCreateScreen, deux boutons à égalité
          // dans un `Row`) déborde plutôt que de céder la place quand
          // l'échelle de texte système grossit le libellé (accessibilité,
          // 200 % — lot G, sweep H). `Flexible`, pas `Expanded` : le bouton
          // doit garder sa taille naturelle (`mainAxisSize: min`) tant que
          // tout tient, et ne céder que si la place manque vraiment.
          Flexible(child: Text(label, style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}

// ── Secondary Button ──────────────────────────────────────
class SecondaryBtn extends StatelessWidget {
  final String label;
  // Nullable comme `PrimaryBtn.onTap` : un `SecondaryBtn` doit pouvoir se
  // désactiver (grisé, réellement inerte) exactement de la même façon quand
  // son geste ne peut rien changer dans l'état courant — voir
  // `signature_pad.dart` (« Effacer » sans trait dessiné, défaut G3, Lot G).
  final VoidCallback? onTap;
  final IconData? icon;
  const SecondaryBtn({super.key, required this.label, required this.onTap, this.icon});

  @override
  Widget build(BuildContext context) {
    // Icône et texte fixent leur propre couleur (nécessaire pour rester
    // lisibles sur ce fond clair), ce qui les soustrait au grisé automatique
    // que `OutlinedButton` applique d'ordinaire à son enfant quand
    // `onPressed` est nul. Sans ce calcul explicite, un `SecondaryBtn`
    // désactivé resterait interactif ET aurait l'air actif — précisément le
    // défaut visé (défaut G2/G3, Lot G) : un contrôle qui a l'air de
    // marcher mais ne fait rien.
    final disabled = onTap == null;
    final fg = disabled ? AppColors.text3 : AppColors.text2;
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.text1,
        side: BorderSide(color: disabled ? AppColors.bg : AppColors.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        elevation: 0,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 6)],
          // Même correctif que `PrimaryBtn` ci-dessus (lot G, sweep H) :
          // `Flexible` + ellipse plutôt qu'un débordement à 200 %.
          Flexible(child: Text(label, style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w500, color: fg),
              overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}

// ── Search Field ──────────────────────────────────────────
class SearchField extends StatelessWidget {
  final String placeholder;
  final ValueChanged<String> onChanged;
  final double maxWidth;
  /// Texte déjà saisi à l'ouverture (recherche globale qui mène ici).
  final String? initialValue;
  const SearchField({super.key, required this.placeholder, required this.onChanged,
      this.maxWidth = 340, this.initialValue});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      constraints: BoxConstraints(maxWidth: maxWidth),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          const Icon(Icons.search, size: 14, color: AppColors.text3),
          const SizedBox(width: 8),
          Expanded(
            child: TextFormField(
              initialValue: initialValue,
              onChanged: onChanged,
              style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1),
              decoration: InputDecoration(
                hintText: placeholder,
                hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Tab bar ───────────────────────────────────────────────
class AppTabBar extends StatelessWidget {
  final List<String> tabs;
  final int selected;
  final ValueChanged<int> onChanged;
  const AppTabBar({super.key, required this.tabs, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: tabs.asMap().entries.map((e) {
        final active = e.key == selected;
        return GestureDetector(
          onTap: () => onChanged(e.key),
          child: Container(
            // Onglets un peu plus serrés sur téléphone : les cinq onglets du
            // Suivi restent atteignables sans trop défiler.
            padding: EdgeInsets.symmetric(
              horizontal: isPhone(context) ? 14 : 20,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: active ? AppColors.primary : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: Text(e.value, style: GoogleFonts.dmSans(
              fontSize: 14,
              fontWeight: active ? FontWeight.w700 : FontWeight.w400,
              color: active ? AppColors.primary : AppColors.text2,
            )),
          ),
        );
      }).toList(),
    );

    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 2)),
      ),
      // Défilement horizontal : les cinq onglets du Suivi débordaient d'un
      // écran de 360 px et levaient une exception de rendu. Sur grand écran
      // la rangée tient d'elle-même et rien ne défile.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: row,
      ),
    );
  }
}

// ── Filter Chip ───────────────────────────────────────────
class AppFilterChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const AppFilterChip({super.key, required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    // À la souris, 7 px de padding vertical suffisent : on vise au pixel.
    // Au doigt, la pastille ne faisait que ~32 px de haut, sous les 48 px
    // recommandés — d'où des ratés sur les filtres de Documents, d'Activités
    // et sur « Annulés » de Projets, tous atteints en défilant.
    final v = isPhone(context) ? 13.0 : 7.0;
    return GestureDetector(
      onTap: onTap,
      // opaque : tout le rectangle est cliquable, pas seulement le texte.
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: v),
        decoration: BoxDecoration(
          color: active ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label, style: GoogleFonts.dmSans(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: active ? Colors.white : AppColors.text2,
        )),
      ),
    );
  }
}

// ── Carte de liste (téléphone) ────────────────────────────
/// Équivalent tactile d'une ligne de tableau.
///
/// Sur téléphone, les tableaux de l'application (jusqu'à 1020 px de large)
/// obligeraient à balayer l'écran latéralement pour lire une seule ligne.
/// Chaque ligne devient donc une carte : l'identifiant en tête, les champs
/// utiles en paires libellé/valeur, et le même menu d'actions que la ligne
/// de bureau.
///
/// Le motif d'accent respecte la contrainte Flutter connue du projet : une
/// `Border.all` uniforme plus `clipBehavior`, et la bande de couleur en
/// premier enfant — jamais un `Border(left: ...)` coloré avec un
/// `borderRadius`, qui lève « A borderRadius can only be given on borders
/// with uniform colors ».
class ListCard extends StatelessWidget {
  /// Ligne de titre (numéro de document, nom de client…).
  final Widget title;

  /// Deuxième ligne facultative, sous le titre.
  final Widget? subtitle;

  /// Paires libellé / valeur affichées sous le titre.
  final List<(String, Widget)> fields;

  /// Menu ou bouton d'action, posé en haut à droite.
  final Widget? trailing;

  /// Bande de couleur à gauche. Sert à distinguer un statut d'un coup d'œil.
  final Color? accent;

  /// Fond de la carte. Par défaut la surface blanche.
  final Color? background;

  final VoidCallback? onTap;

  const ListCard({
    super.key,
    required this.title,
    this.subtitle,
    this.fields = const [],
    this.trailing,
    this.accent,
    this.background,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            title,
            if (subtitle != null) ...[const SizedBox(height: 2), subtitle!],
          ])),
          ?trailing,
        ]),
        if (fields.isNotEmpty) ...[
          const SizedBox(height: 10),
          ...fields.map((f) => Padding(
            padding: const EdgeInsets.only(bottom: 4, right: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 96, child: Text(f.$1, style: GoogleFonts.dmSans(
                fontSize: 11, fontWeight: FontWeight.w600,
                color: AppColors.text3, letterSpacing: 0.5,
              ))),
              Expanded(child: f.$2),
            ]),
          )),
        ],
      ]),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: background ?? AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: InkWell(
        onTap: onTap,
        child: accent == null
            ? body
            : IntrinsicHeight(child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(width: 3, color: accent),
                  Expanded(child: body),
                ],
              )),
      ),
    );
  }
}

/// Valeur de champ d'une [ListCard], au style homogène.
class CardValue extends StatelessWidget {
  final String text;
  final bool bold;
  final Color? color;
  const CardValue(this.text, {super.key, this.bold = false, this.color});

  @override
  Widget build(BuildContext context) => Text(
    text.isEmpty ? '—' : text,
    style: GoogleFonts.dmSans(
      fontSize: 13,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      color: color ?? (bold ? AppColors.text1 : AppColors.text2),
    ),
  );
}

/// Message d'absence de données, partagé par les tableaux et les listes de
/// cartes.
class EmptyHint extends StatelessWidget {
  final String message;
  const EmptyHint(this.message, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(30),
    child: Center(child: Text(message, textAlign: TextAlign.center,
        style: GoogleFonts.dmSans(fontSize: 14, color: AppColors.text3))),
  );
}

// ── Élément de menu compact ────────────────────────────────
/// Entrée de `PopupMenuButton`, à la densité du reste de l'app plutôt qu'à
/// la hauteur de 48 px et au padding de 16 px du Material par défaut — ce qui
/// rend chaque menu d'actions visuellement lourd à côté des tableaux et
/// cartes déjà compacts de l'écran.
///
/// Présentation seule : `value`, l'icône et le libellé restent ceux voulus
/// par l'appelant, donc ce qu'un menu propose et déclenche ne change pas.
PopupMenuItem<T> compactMenuItem<T>({
  required T value,
  required IconData icon,
  required String label,
  Color iconColor = AppColors.text3,
  Color textColor = AppColors.text1,
}) => PopupMenuItem<T>(
  value: value,
  height: 34,
  padding: const EdgeInsets.symmetric(horizontal: 12),
  child: Row(children: [
    Icon(icon, size: 14, color: iconColor),
    const SizedBox(width: 8),
    Text(label, style: GoogleFonts.dmSans(fontSize: 12.5, color: textColor)),
  ]),
);

// ── Table header cell ─────────────────────────────────────
class ThCell extends StatelessWidget {
  final String label;
  const ThCell(this.label, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
      child: Text(label, style: GoogleFonts.dmSans(
        fontSize: 11, fontWeight: FontWeight.w600,
        color: AppColors.text3, letterSpacing: 0.8,
      )),
    );
  }
}
