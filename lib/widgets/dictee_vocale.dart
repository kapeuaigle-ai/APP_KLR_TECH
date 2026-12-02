import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../core/theme.dart';

/// Dictée par la reconnaissance vocale DE L'APPAREIL (Windows, Android,
/// navigateur) : rien ne part vers le fournisseur d'IA tant que le manager
/// n'a pas relu le texte et lancé la préparation. Le texte reconnu s'ajoute
/// à [controller], où il reste modifiable.
///
/// La reconnaissance s'arrête d'elle-même après un silence (quelques
/// secondes sur Android) : tant que le manager n'a pas touché « Arrêter »,
/// l'écoute est relancée automatiquement, pour qu'une longue description se
/// dicte d'une traite.
class DicteeVocale extends StatefulWidget {
  final TextEditingController controller;
  const DicteeVocale({super.key, required this.controller});

  @override
  State<DicteeVocale> createState() => _DicteeVocaleState();
}

class _DicteeVocaleState extends State<DicteeVocale> {
  // Une seule instance pour toute l'application : le module ne s'initialise
  // qu'une fois, et ses rappels restent ceux de cette première
  // initialisation. Ils sont donc renvoyés vers la dictée affichée.
  static final SpeechToText _stt = SpeechToText();
  static bool? _disponible;
  static String? _langue;
  static _DicteeVocaleState? _active;

  static void _surErreur(SpeechRecognitionError e) => _active?._erreurRecue(e);
  static void _surStatut(String s) => _active?._statutRecu(s);

  /// Le manager veut écouter (entre « Dicter » et « Arrêter »).
  bool _veut = false;
  bool _ecoute = false;
  bool _preparation = false;
  String _partiel = '';
  String? _message;
  bool _messageErreur = false;
  double _niveau = 0;
  /// Relances successives sans aucun mot reconnu : au-delà, on s'arrête
  /// plutôt que d'écouter le silence indéfiniment.
  int _relancesVides = 0;
  Timer? _relance;

  @override
  void dispose() {
    _relance?.cancel();
    if (_active == this) {
      _active = null;
      if (_veut || _ecoute) _stt.cancel();
    }
    super.dispose();
  }

  Future<void> _demarrer() async {
    _active = this;
    setState(() {
      _message = null;
      _preparation = true;
    });
    if (_disponible != true) {
      try {
        _disponible = await _stt.initialize(onError: _surErreur, onStatus: _surStatut);
      } catch (_) {
        _disponible = false;
      }
      if (_disponible == true) {
        try {
          final langues = await _stt.locales();
          _langue = langues
                  .where((l) => l.localeId.toLowerCase().replaceAll('-', '_').startsWith('fr_ci'))
                  .firstOrNull
                  ?.localeId ??
              langues
                  .where((l) => l.localeId.toLowerCase().replaceAll('-', '_').startsWith('fr'))
                  .firstOrNull
                  ?.localeId;
        } catch (_) {
          _langue = null;
        }
      }
    }
    if (!mounted) return;
    if (_disponible != true) {
      setState(() {
        _preparation = false;
        _message = "La reconnaissance vocale n'est pas disponible sur cet appareil "
            '(micro absent ou refusé, ou module vocal non installé). Vous pouvez '
            'dicter avec le clavier du système, ou taper le texte.';
        _messageErreur = true;
      });
      return;
    }
    _veut = true;
    _relancesVides = 0;
    await _ecouter();
  }

  Future<void> _ecouter() async {
    if (!_veut || !mounted) return;
    try {
      await _stt.listen(
        onResult: _resultat,
        onSoundLevelChange: (n) {
          if (mounted) setState(() => _niveau = n);
        },
        listenOptions: SpeechListenOptions(
          partialResults: true,
          listenMode: ListenMode.dictation,
          cancelOnError: false,
          autoPunctuation: true,
          listenFor: const Duration(minutes: 5),
          pauseFor: const Duration(seconds: 30),
          localeId: _langue,
        ),
      );
      if (mounted) {
        setState(() {
          _ecoute = true;
          _preparation = false;
        });
      }
    } catch (_) {
      _arreterAvec("L'écoute n'a pas pu démarrer. Vérifiez le micro, puis réessayez.");
    }
  }

  void _resultat(SpeechRecognitionResult r) {
    if (!mounted) return;
    final mots = r.recognizedWords.trim();
    setState(() {
      if (r.finalResult) {
        if (mots.isNotEmpty) {
          _ajouter(mots);
          _relancesVides = 0;
        }
        _partiel = '';
      } else {
        _partiel = mots;
      }
    });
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

  void _statutRecu(String statut) {
    if (!mounted) return;
    if (statut == SpeechToText.listeningStatus) {
      setState(() => _ecoute = true);
      return;
    }
    if (statut != SpeechToText.doneStatus && statut != SpeechToText.notListeningStatus) return;
    setState(() {
      _ecoute = false;
      _niveau = 0;
    });
    // Fin d'écoute imposée par le système (silence, limite de durée) :
    // on relance tant que le manager n'a pas arrêté.
    if (_veut) {
      _relancesVides++;
      if (_relancesVides > 12) {
        _arreterAvec('Écoute arrêtée : aucune parole détectée depuis un moment.', erreur: false);
        return;
      }
      _relance?.cancel();
      _relance = Timer(const Duration(milliseconds: 400), () {
        if (_veut && mounted && !_stt.isListening) _ecouter();
      });
    }
  }

  void _erreurRecue(SpeechRecognitionError e) {
    if (!mounted) return;
    final m = e.errorMsg;
    // Silence ou phrase non comprise : rien de grave, l'écoute reprend.
    const benignes = {'error_no_match', 'error_speech_timeout', 'error_busy', 'error_client'};
    if (benignes.contains(m)) return;
    _arreterAvec(switch (m) {
      'error_permission' || 'error_insufficient_permissions' =>
        "L'accès au micro est refusé. Autorisez-le dans les réglages de l'appareil.",
      'error_network' || 'error_network_timeout' || 'error_server' || 'error_server_disconnected' =>
        "La reconnaissance vocale de l'appareil a besoin d'internet ici. Vérifiez la connexion.",
      'error_audio' => "Le micro ne répond pas. Vérifiez qu'il est branché et libre.",
      'error_language_not_supported' || 'error_language_unavailable' =>
        "Le français n'est pas installé pour la reconnaissance vocale de cet appareil.",
      _ => 'La reconnaissance vocale s\'est interrompue ($m). Réessayez.',
    });
  }

  void _arreterAvec(String message, {bool erreur = true}) {
    _veut = false;
    _relance?.cancel();
    _stt.cancel();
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
    // `stop` (et non `cancel`) : la dernière phrase en cours est encore
    // rendue comme résultat final, donc ajoutée au texte.
    await _stt.stop();
    if (mounted) {
      setState(() {
        _ecoute = false;
        _niveau = 0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final actif = _veut;
    final couleur = actif ? AppColors.red : AppColors.primary;
    final statut = _preparation
        ? 'Préparation du micro…'
        : actif
            ? (_ecoute ? 'J\'écoute… parlez normalement, puis touchez Arrêter.' : 'Reprise de l\'écoute…')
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
                onTap: _preparation ? null : (actif ? _arreter : _demarrer),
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
      ]),
    );
  }
}
