import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/moteur_dictee.dart';
import '../core/theme.dart';

/// Dictée vocale. Avec [transcrire] (fournisseur d'IA qui transcrit la
/// voix, comme Groq ou OpenAI), la voix est enregistrée puis transcrite par
/// Whisper après « Arrêter » : c'est le plus fidèle. Sinon, reconnaissance
/// vocale DE L'APPAREIL (voir [MoteurDictee]). Le texte reconnu s'ajoute à
/// [controller], où il reste modifiable avant toute préparation par l'IA.
///
/// La reconnaissance peut s'arrêter d'elle-même après un silence (quelques
/// secondes sur Android) : tant que le manager n'a pas touché « Arrêter »,
/// l'écoute est relancée automatiquement, pour qu'une longue description se
/// dicte d'une traite.
class DicteeVocale extends StatefulWidget {
  final TextEditingController controller;
  /// Transcription par l'IA (`AssistantIa.transcrire`), ou `null`.
  final TranscrireAudio? transcrire;
  const DicteeVocale({super.key, required this.controller, this.transcrire});

  @override
  State<DicteeVocale> createState() => _DicteeVocaleState();
}

class _DicteeVocaleState extends State<DicteeVocale> {
  /// Dictée qui reçoit les rappels du moteur (une seule à la fois).
  static _DicteeVocaleState? _active;
  /// Moteur propre à cette dictée (transcription par l'IA), ou moteur de
  /// l'appareil, partagé.
  late final MoteurDictee _moteur =
      widget.transcrire != null && MoteurDicteeIa.disponible
          ? MoteurDicteeIa(widget.transcrire!)
          : MoteurDictee.instance;
  bool get _parIa => _moteur is MoteurDicteeIa;

  /// Le manager veut écouter (entre « Dicter » et « Arrêter »).
  bool _veut = false;
  bool _ecoute = false;
  bool _preparation = false;
  bool _transcription = false;
  String _partiel = '';
  String? _message;
  bool _messageErreur = false;
  /// Conseil du moteur (reconnaissance de secours…), et bouton vers les
  /// réglages vocaux de Windows.
  String? _conseil;
  bool _reglagesWindows = false;
  double _niveau = 0;
  /// Relances successives sans aucun mot reconnu : au-delà, on s'arrête
  /// plutôt que d'écouter le silence indéfiniment.
  int _relancesVides = 0;
  Timer? _relance;

  @override
  void dispose() {
    _relance?.cancel();
    if (_parIa) {
      _brancher(false);
      _moteur.liberer();
    } else if (_active == this) {
      _brancher(false);
      if (_veut || _ecoute) _moteur.annuler();
    }
    if (_active == this) _active = null;
    super.dispose();
  }

  void _brancher(bool oui) {
    final m = _moteur;
    m.surPartiel = oui ? _partielRecu : null;
    m.surPhrase = oui ? _phraseRecue : null;
    m.surNiveau = oui ? _niveauRecu : null;
    m.surFin = oui ? _finRecue : null;
    m.surErreur = oui ? _erreurRecue : null;
    m.surTranscription = oui ? _transcriptionRecue : null;
  }

  Future<void> _demarrer() async {
    _active = this;
    _brancher(true);
    setState(() {
      _message = null;
      _preparation = true;
    });
    _veut = true;
    _relancesVides = 0;
    await _ecouter();
  }

  Future<void> _ecouter() async {
    if (!_veut || !mounted) return;
    final echec = await _moteur.demarrer();
    if (!mounted) return;
    _conseil = _moteur.conseil;
    _reglagesWindows = _moteur.reglagesWindows;
    if (echec != null) {
      _arreterAvec(echec);
      return;
    }
    setState(() {
      _ecoute = true;
      _preparation = false;
    });
  }

  void _partielRecu(String texte) {
    if (mounted) setState(() => _partiel = texte);
  }

  void _phraseRecue(String texte) {
    if (!mounted) return;
    setState(() {
      _ajouter(texte);
      _relancesVides = 0;
      _partiel = '';
    });
  }

  void _transcriptionRecue(bool enCours) {
    if (mounted) setState(() => _transcription = enCours);
  }

  void _niveauRecu(double niveau) {
    if (mounted) setState(() => _niveau = niveau);
  }

  void _ajouter(String mots) {
    final c = widget.controller;
    final avant = c.text.trimRight();
    final texte = avant.isEmpty ? mots : '$avant $mots';
    c.value = TextEditingValue(
      text: texte,
      selection: TextSelection.collapsed(offset: texte.length),
    );
  }

  /// Fin d'écoute imposée par le système (silence, limite de durée) : on
  /// relance tant que le manager n'a pas arrêté.
  void _finRecue() {
    if (!mounted) return;
    setState(() {
      _ecoute = false;
      _niveau = 0;
    });
    if (!_veut) return;
    _relancesVides++;
    if (_relancesVides > 12) {
      _arreterAvec('Écoute arrêtée : aucune parole détectée depuis un moment.', erreur: false);
      return;
    }
    _relance?.cancel();
    _relance = Timer(const Duration(milliseconds: 400), () {
      if (_veut && mounted && !_ecoute) _ecouter();
    });
  }

  void _erreurRecue(String message) {
    // Aussi après « Arrêter » : une transcription peut encore échouer.
    if (!mounted) return;
    _arreterAvec(message);
  }

  void _arreterAvec(String message, {bool erreur = true}) {
    _veut = false;
    _relance?.cancel();
    _moteur.annuler();
    if (!mounted) return;
    setState(() {
      _ecoute = false;
      _preparation = false;
      _niveau = 0;
      _partiel = '';
      _message = message;
      _messageErreur = erreur;
    });
  }

  Future<void> _arreter() async {
    _veut = false;
    _relance?.cancel();
    // `arreter` (et non `annuler`) : la dernière phrase en cours est encore
    // rendue comme phrase définitive, donc ajoutée au texte.
    await _moteur.arreter();
    if (mounted) {
      setState(() {
        _ecoute = false;
        _niveau = 0;
      });
    }
  }

  Future<void> _ouvrirReglages() async {
    await launchUrl(Uri.parse('ms-settings:privacy-speech')).catchError((_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final actif = _veut;
    final couleur = actif ? AppColors.red : AppColors.primary;
    final statut = _transcription
        ? 'Transcription de la dictée…'
        : _preparation
            ? 'Préparation du micro…'
            : actif
                ? (!_ecoute
                    ? 'Reprise de l\'écoute…'
                    : _parIa
                        ? 'J\'enregistre… parlez normalement, puis touchez Arrêter : '
                            'le texte apparaît ensuite.'
                        : 'J\'écoute… parlez normalement, puis touchez Arrêter.')
                : 'Touchez le micro et décrivez à voix haute.';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: couleur.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: couleur.withValues(alpha: 0.25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Semantics(
            button: true,
            label: actif ? 'Arrêter la dictée' : 'Commencer la dictée',
            child: Material(
              color: couleur,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _preparation || _transcription ? null : (actif ? _arreter : _demarrer),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 52, height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: actif && _ecoute
                        ? [BoxShadow(color: couleur.withValues(alpha: 0.35),
                            blurRadius: 4 + (_niveau.clamp(0, 10) * 1.6), spreadRadius: 1)]
                        : null,
                  ),
                  child: Icon(actif ? Icons.stop_rounded : Icons.mic_rounded, color: Colors.white, size: 26),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(actif ? 'Arrêter' : 'Dicter', style: GoogleFonts.dmSans(
                fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.text1)),
            const SizedBox(height: 2),
            Text(statut, style: GoogleFonts.dmSans(fontSize: 12, color: AppColors.text2, height: 1.35)),
          ])),
        ]),
        if (_partiel.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('« $_partiel »', style: GoogleFonts.dmSans(
              fontSize: 12.5, fontStyle: FontStyle.italic, color: AppColors.text3, height: 1.4)),
        ],
        if (_message != null) ...[
          const SizedBox(height: 10),
          Text(_message!, style: GoogleFonts.dmSans(
              fontSize: 12, height: 1.4,
              color: _messageErreur ? AppColors.red : AppColors.text2,
              fontWeight: _messageErreur ? FontWeight.w600 : FontWeight.w400)),
        ],
        if (_conseil != null && _message == null) ...[
          const SizedBox(height: 10),
          Text(_conseil!, style: GoogleFonts.dmSans(
              fontSize: 12, height: 1.4, color: AppColors.text2)),
        ],
        if (_reglagesWindows && (_conseil != null || _message != null)) ...[
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: _ouvrirReglages,
            icon: const Icon(Icons.settings_voice_outlined, size: 16),
            label: const Text('Ouvrir les réglages vocaux de Windows'),
          ),
        ],
      ]),
    );
  }
}
