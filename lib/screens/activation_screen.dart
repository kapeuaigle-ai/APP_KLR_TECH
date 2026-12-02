import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../core/app_state.dart';
import '../core/profil.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../widgets/common.dart';
import '../widgets/responsive.dart';

/// Demande le fichier `.klrprofil` et l'installe. Retourne `null` si le
/// profil est installé, le message d'erreur sinon, ou `''` si le manager a
/// annulé le choix du fichier.
Future<String?> importerProfil(BuildContext context) async {
  final state = context.read<AppState>();
  final FilePickerResult? res;
  try {
    // `FileType.any` : l'extension `.klrprofil` n'est pas connue des
    // sélecteurs Android, qui griseraient le fichier.
    res = await FilePicker.platform.pickFiles(
      withData: true,
      dialogTitle: 'Choisir le fichier de profil (.klrprofil)',
    );
  } catch (e) {
    return "Impossible d'ouvrir le sélecteur de fichiers : $e";
  }
  final octets = (res != null && res.files.isNotEmpty) ? res.files.first.bytes : null;
  if (octets == null) return '';
  if (octets.length > 2 * 1024 * 1024) return "Ce fichier est trop gros pour être un profil d'entreprise.";
  final String brut;
  try {
    brut = utf8.decode(octets);
  } catch (_) {
    return "Ce fichier n'est pas un profil d'entreprise.";
  }
  return state.activerProfil(brut);
}

/// Écran affiché tant que ce poste n'a pas de profil valide, ou quand la
/// licence a expiré. Les données restent intactes sur le disque.
class ActivationScreen extends StatefulWidget {
  const ActivationScreen({super.key});
  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  bool _enCours = false;
  String? _erreur;

  Future<void> _importer() async {
    setState(() { _enCours = true; _erreur = null; });
    final r = await importerProfil(context);
    if (!mounted) return;
    setState(() {
      _enCours = false;
      _erreur = (r == null || r.isEmpty) ? null : r;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final p = state.profil;
    final expire = p != null && state.statutLicence == StatutLicence.expiree;
    final texte = expire
        ? 'La licence de ${p.marque} a expiré le ${Fmt.jour(p.expiration!)}. '
            'Importez le profil renouvelé que vous a remis votre administrateur. '
            'Vos données sont conservées et réapparaîtront aussitôt.'
        : "Ce poste n'est pas encore activé. Importez le fichier de profil "
            "(.klrprofil) remis par votre administrateur : il contient votre "
            'licence et vos premiers réglages, que vous pourrez ensuite modifier.';
    final erreur = _erreur ?? (p == null ? state.profilErreur : null);
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(isPhone(context) ? 16 : 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Container(
              padding: EdgeInsets.all(isPhone(context) ? 22 : 36),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 24, offset: const Offset(0, 8))],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(expire ? Icons.event_busy_outlined : Icons.verified_user_outlined,
                    size: 44, color: expire ? AppColors.orange : AppColors.primary),
                const SizedBox(height: 14),
                Text(expire ? 'Licence expirée' : 'Activation du logiciel', textAlign: TextAlign.center,
                    style: GoogleFonts.dmSans(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.text1)),
                const SizedBox(height: 10),
                Text(texte, textAlign: TextAlign.center,
                    style: GoogleFonts.dmSans(fontSize: 13.5, color: AppColors.text2, height: 1.5)),
                if (erreur != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.redBg, borderRadius: BorderRadius.circular(8)),
                    child: Text(erreur, style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.red, height: 1.4)),
                  ),
                ],
                const SizedBox(height: 22),
                PrimaryBtn(
                  label: _enCours ? 'Vérification…' : 'Importer le fichier de profil',
                  icon: Icons.file_open_outlined,
                  onTap: _enCours ? null : _importer,
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bandeau des 30 derniers jours de licence.
class LicenceBanner extends StatelessWidget {
  const LicenceBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final p = state.profil;
    if (p == null || state.statutLicence != StatutLicence.bientotExpiree) return const SizedBox.shrink();
    return Material(
      color: AppColors.orangeBg,
      child: SafeArea(
        bottom: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(children: [
            const Icon(Icons.event_outlined, size: 17, color: AppColors.orange),
            const SizedBox(width: 10),
            Expanded(child: Text(
              'Licence valable jusqu\'au ${Fmt.jour(p.expiration!)}. Demandez à votre '
              'administrateur le profil renouvelé, puis importez-le dans Paramètres → Entreprise.',
              style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.text1),
            )),
          ]),
        ),
      ),
    );
  }
}
