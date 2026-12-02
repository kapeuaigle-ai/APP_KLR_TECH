import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../core/app_state.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/logo_entreprise.dart';

/// Palettes proposées : (nom, couleur principale, fond du menu).
const kPalettes = <(String, int, int)>[
  ('Rouge', 0xFFC62828, 0xFF181D2C),
  ('Bleu', 0xFF1D4ED8, 0xFF0F172A),
  ('Vert', 0xFF15803D, 0xFF132019),
  ('Orange', 0xFFEA580C, 0xFF1C1917),
  ('Violet', 0xFF7C3AED, 0xFF1C1830),
  ('Turquoise', 0xFF0E7490, 0xFF0F1F26),
  ('Rose', 0xFFBE185D, 0xFF201520),
  ('Ardoise', 0xFF334155, 0xFF0F172A),
];

/// Couleur assez foncée pour porter du texte blanc (boutons, menu).
bool couleurLisible(int argb, {double seuil = 0.45}) => Color(argb).computeLuminance() <= seuil;

/// « #RRGGBB » → ARGB opaque, ou `null`.
int? lireCouleur(String texte) {
  final t = texte.trim().replaceFirst('#', '');
  if (t.length != 6) return null;
  final n = int.tryParse(t, radix: 16);
  return n == null ? null : 0xFF000000 | n;
}

String hexCouleur(int argb) => '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Paramètres → Apparence : logo et palette de l'entreprise.
class ApparenceTab extends StatelessWidget {
  const ApparenceTab({super.key});

  @override
  Widget build(BuildContext context) => const Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _LogoCard(),
        SizedBox(height: 16),
        _PaletteCard(),
      ]);
}

void _message(BuildContext context, String texte, {bool erreur = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(texte, style: const TextStyle(fontSize: 13)),
    backgroundColor: erreur ? AppColors.red : AppColors.green,
  ));
}

TextStyle get _titre => GoogleFonts.dmSans(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text1);
TextStyle get _aide => GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text3, height: 1.5);

class _LogoCard extends StatelessWidget {
  const _LogoCard();

  Future<void> _importer(BuildContext context) async {
    final state = context.read<AppState>();
    final FilePickerResult? res;
    try {
      res = await FilePicker.platform.pickFiles(type: FileType.image, withData: true,
          dialogTitle: 'Choisir le logo de l\'entreprise');
    } catch (e) {
      if (context.mounted) _message(context, "Impossible d'ouvrir le sélecteur de fichiers : $e", erreur: true);
      return;
    }
    final o = (res != null && res.files.isNotEmpty) ? res.files.first.bytes : null;
    if (o == null || !context.mounted) return;
    final png = o.length > 4 && o[0] == 0x89 && o[1] == 0x50 && o[2] == 0x4E && o[3] == 0x47;
    final jpg = o.length > 3 && o[0] == 0xFF && o[1] == 0xD8 && o[2] == 0xFF;
    if (!png && !jpg) {
      _message(context, 'Le logo doit être une image PNG ou JPG.', erreur: true);
      return;
    }
    if (o.length > 512 * 1024) {
      _message(context, 'Logo trop lourd (plus de 512 Ko) : utilisez une version plus légère.', erreur: true);
      return;
    }
    state.updateSettings(state.settings..logo = base64Encode(o));
    _message(context, 'Logo enregistré : il apparaît dans le menu et sur les documents.');
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final s = state.settings;
    return CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Logo', style: _titre),
      const SizedBox(height: 4),
      Text('Affiché dans le menu, à la connexion et en tête des proformas, factures et BL. '
          'PNG ou JPG, de préférence carré, sur fond transparent ou blanc.', style: _aide),
      const SizedBox(height: 16),
      Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.border)),
          child: LogoEntreprise(logo: s.logo, nom: s.nomAffiche, height: 64),
        ),
        SecondaryBtn(label: s.logo.isEmpty ? 'Importer un logo' : 'Changer', icon: Icons.image_outlined,
            onTap: () => _importer(context)),
        if (s.logo.isNotEmpty)
          TextButton.icon(
            onPressed: () => state.updateSettings(s..logo = ''),
            icon: const Icon(Icons.delete_outline, size: 16, color: AppColors.red),
            label: Text('Retirer', style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.red)),
          ),
      ]),
      if (s.logo.isEmpty) ...[
        const SizedBox(height: 10),
        Text('Sans logo, les initiales « ${LogoEntreprise.initiales(s.nomAffiche)} » sont affichées.', style: _aide),
      ],
    ]));
  }
}

class _PaletteCard extends StatefulWidget {
  const _PaletteCard();
  @override
  State<_PaletteCard> createState() => _PaletteCardState();
}

class _PaletteCardState extends State<_PaletteCard> {
  late final TextEditingController _principale, _menu;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>().settings;
    _principale = TextEditingController(text: hexCouleur(s.couleur));
    _menu = TextEditingController(text: hexCouleur(s.couleurMenu));
  }

  @override
  void dispose() {
    _principale.dispose();
    _menu.dispose();
    super.dispose();
  }

  /// Toute l'application se reconstruit avec la nouvelle palette ; on
  /// demande à revenir sur cet onglet.
  void _appliquer(int principale, int menu) {
    if (!couleurLisible(principale)) {
      _message(context, 'Couleur principale trop claire : le texte blanc des boutons serait illisible.', erreur: true);
      return;
    }
    if (!couleurLisible(menu, seuil: 0.2)) {
      _message(context, 'Fond du menu trop clair : le texte blanc du menu serait illisible.', erreur: true);
      return;
    }
    final state = context.read<AppState>();
    state.ouvrirParametres('Apparence');
    state.updateSettings(state.settings
      ..couleur = principale
      ..couleurMenu = menu);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().settings;
    return CardBox(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Palette de couleurs', style: _titre),
      const SizedBox(height: 4),
      Text("Couleur principale (boutons, accents, en-têtes des documents) et fond du menu.", style: _aide),
      const SizedBox(height: 16),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final (nom, p, m) in kPalettes)
          _Pastille(nom: nom, principale: p, menu: m,
              active: s.couleur == p && s.couleurMenu == m, onTap: () => _appliquer(p, m)),
      ]),
      const SizedBox(height: 20),
      Text('PERSONNALISÉE', style: AppTheme.label),
      const SizedBox(height: 8),
      Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
        SizedBox(width: 170, child: _ChampCouleur(label: 'Couleur principale', ctrl: _principale)),
        SizedBox(width: 170, child: _ChampCouleur(label: 'Fond du menu', ctrl: _menu)),
        PrimaryBtn(label: 'Appliquer', icon: Icons.palette_outlined, onTap: () {
          final p = lireCouleur(_principale.text), m = lireCouleur(_menu.text);
          if (p == null || m == null) {
            _message(context, 'Saisissez les couleurs au format #RRGGBB (ex. #1D4ED8).', erreur: true);
            return;
          }
          _appliquer(p, m);
        }),
      ]),
    ]));
  }
}

class _Pastille extends StatelessWidget {
  final String nom;
  final int principale, menu;
  final bool active;
  final VoidCallback onTap;
  const _Pastille({required this.nom, required this.principale, required this.menu, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: nom,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 92,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: active ? Color(principale) : AppColors.border, width: active ? 2 : 1),
            ),
            child: Column(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(height: 30, child: Row(children: [
                  Expanded(child: Container(color: Color(menu))),
                  Expanded(flex: 2, child: Container(color: Color(principale))),
                ])),
              ),
              const SizedBox(height: 6),
              Text(nom, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(
                  fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: AppColors.text1)),
            ]),
          ),
        ),
      );
}

class _ChampCouleur extends StatelessWidget {
  final String label;
  final TextEditingController ctrl;
  const _ChampCouleur({required this.label, required this.ctrl});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text2)),
        const SizedBox(height: 6),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: ctrl,
          builder: (context, v, _) {
            final c = lireCouleur(v.text);
            return TextField(
              controller: ctrl,
              style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1),
              decoration: InputDecoration(
                isDense: true,
                filled: true, fillColor: AppColors.bg,
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Container(width: 16, height: 16, decoration: BoxDecoration(
                      color: c == null ? Colors.transparent : Color(c),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: AppColors.border))),
                ),
                prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppColors.border)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: AppColors.primary)),
              ),
            );
          },
        ),
      ]);
}
