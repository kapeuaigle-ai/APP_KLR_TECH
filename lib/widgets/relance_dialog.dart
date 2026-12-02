import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../core/relance.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import 'common.dart';
import 'ia_widgets.dart';
import 'responsive.dart';

/// Relance d'une créance : message modifiable, puis WhatsApp, e-mail ou
/// copie. Le message type ne demande pas d'IA ; « Rédiger avec l'IA »
/// l'adapte au retard et à l'historique du client.
Future<void> ouvrirRelance(BuildContext context, Engagement e) async {
  final state = context.read<AppState>();
  final client = e.clientId == null ? null : state.clients.where((c) => c.id == e.clientId).firstOrNull;
  await showDialog<void>(
    context: context,
    builder: (ctx) => _RelanceDialog(engagement: e, client: client, state: state),
  );
}

class _RelanceDialog extends StatefulWidget {
  final Engagement engagement;
  final Client? client;
  final AppState state;
  const _RelanceDialog({required this.engagement, required this.client, required this.state});
  @override
  State<_RelanceDialog> createState() => _RelanceDialogState();
}

class _RelanceDialogState extends State<_RelanceDialog> {
  late final TextEditingController _msg;
  late final TextEditingController _tel;
  late final TextEditingController _email;
  bool _parIa = false;

  Engagement get e => widget.engagement;

  @override
  void initState() {
    super.initState();
    _msg = TextEditingController(text: Relance.messageType(e,
        entreprise: widget.state.settings.company, now: DateTime.now(),
        contact: widget.client?.contact));
    _tel = TextEditingController(text: widget.client?.phone ?? '');
    _email = TextEditingController(text: widget.client?.email ?? '');
  }

  @override
  void dispose() {
    _msg.dispose(); _tel.dispose(); _email.dispose();
    super.dispose();
  }

  Future<void> _rediger(String canal) async {
    final ia = assistantOuInviter(context);
    if (ia == null) return;
    final t = await avecAttente(context, 'Rédaction de la relance…', () => ia.redigerRelance(e, canal: canal));
    if (t != null && mounted) setState(() { _msg.text = t; _parIa = true; });
  }

  Future<void> _ouvrir(Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Aucune application n'a pu ouvrir ce lien. Copiez le message à la place."),
      ));
    }
  }

  Future<void> _whatsapp() async {
    final n = Relance.numeroWhatsApp(_tel.text);
    if (n == null) { _alerte('Numéro de téléphone invalide.'); return; }
    await _ouvrir(Relance.lienWhatsApp(n, _msg.text));
  }

  Future<void> _mail() async {
    if (!_email.text.contains('@')) { _alerte('Adresse e-mail invalide.'); return; }
    await _ouvrir(Relance.lienEmail(_email.text.trim(),
        Relance.sujet(e, widget.state.settings.company), _msg.text));
  }

  void _alerte(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  InputDecoration _deco(String hint) => InputDecoration(
        hintText: hint, isDense: true, filled: true, fillColor: AppColors.bg,
        hintStyle: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text3),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.border)),
      );

  @override
  Widget build(BuildContext context) {
    final jours = Relance.joursRetard(e, DateTime.now());
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text('Relancer ${e.tiers}', style: GoogleFonts.dmSans(
          fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.text1)),
      content: SizedBox(
        width: dialogWidth(context, 500),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Reste dû ${Fmt.money(e.reste)} · échéance ${Fmt.jour(e.echeance)}'
              '${jours > 0 ? ' (J+$jours)' : ''}',
              style: GoogleFonts.dmSans(fontSize: 12.5, color: AppColors.text2)),
          const SizedBox(height: 12),
          if (_parIa) ...[
            const BandeauIa('Message rédigé par l\'IA : relisez-le avant de l\'envoyer.'),
            const SizedBox(height: 10),
          ],
          TextField(controller: _msg, minLines: 6, maxLines: 12,
              style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text1, height: 1.4),
              decoration: _deco('Message')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            SecondaryBtn(label: 'Rédiger avec l\'IA (WhatsApp)', icon: Icons.auto_awesome, onTap: () => _rediger('whatsapp')),
            SecondaryBtn(label: 'Rédiger avec l\'IA (e-mail)', icon: Icons.auto_awesome, onTap: () => _rediger('email')),
          ]),
          const SizedBox(height: 16),
          FieldPair(
            left: TextField(controller: _tel, keyboardType: TextInputType.phone,
                style: GoogleFonts.dmSans(fontSize: 13), decoration: _deco('Téléphone (WhatsApp)')),
            right: TextField(controller: _email, keyboardType: TextInputType.emailAddress,
                style: GoogleFonts.dmSans(fontSize: 13), decoration: _deco('E-mail')),
          ),
        ])),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _msg.text));
            _alerte('Message copié.');
          },
          child: Text('Copier', style: GoogleFonts.dmSans(fontSize: 13, color: AppColors.text2)),
        ),
        SecondaryBtn(label: 'E-mail', icon: Icons.mail_outline, onTap: _mail),
        PrimaryBtn(label: 'WhatsApp', icon: Icons.chat_outlined, onTap: _whatsapp),
      ],
    );
  }
}
