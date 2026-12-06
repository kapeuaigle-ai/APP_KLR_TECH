import 'dart:async';
import 'dart:io' show File, Platform;
import 'dart:typed_data';
import 'package:dictee_windows/dictee_windows.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show PlatformException;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'ia/client_ia.dart';

/// Reconnaissance vocale, derrière une même interface :
/// - [MoteurDicteeIa] : la voix est enregistrée, puis transcrite par le
///   fournisseur d'IA (Whisper) quand le manager touche « Arrêter ». C'est
///   le moteur le plus fidèle, utilisé dès que le fournisseur le permet ;
/// - sinon la reconnaissance DE L'APPAREIL ([instance]) : sous Windows, le
///   plugin `dictee_windows` (WinRT, SAPI en secours) ; ailleurs, le paquet
///   `speech_to_text`. Une seule instance pour toute l'application : la
///   dictée affichée branche ses rappels en commençant à écouter.
abstract class MoteurDictee {
  static MoteurDictee? _instance;
  static MoteurDictee get instance =>
      _instance ??= (!kIsWeb && Platform.isWindows) ? _MoteurWindows() : _MoteurSysteme();

  /// Texte provisoire de la phrase en cours (vide : plus rien en cours).
  void Function(String texte)? surPartiel;
  /// Phrase définitive, à ajouter au texte.
  void Function(String texte)? surPhrase;
  /// Volume de la voix, de 0 à environ 10.
  void Function(double niveau)? surNiveau;
  /// L'écoute s'est arrêtée d'elle-même (silence, limite du système) : à
  /// relancer si le manager n'a pas touché « Arrêter ».
  void Function()? surFin;
  /// Panne qui empêche de continuer, expliquée pour le manager.
  void Function(String message)? surErreur;
  /// Transcription en cours (vrai) ou terminée (faux), pour un moteur qui
  /// transcrit après l'enregistrement.
  void Function(bool enCours)? surTranscription;

  /// Après un démarrage : conseil à afficher sous le micro, sinon null.
  String? get conseil => null;
  /// Le conseil se règle dans les réglages vocaux de Windows.
  bool get reglagesWindows => false;

  /// Démarre une écoute. Renvoie null, ou le message qui explique l'échec.
  Future<String?> demarrer();
  /// Arrête l'écoute : la phrase en cours est encore rendue.
  Future<void> arreter();
  /// Abandonne l'écoute sans rien rendre.
  Future<void> annuler();
  /// Libère le moteur quand la dictée qui l'a créé disparaît.
  void liberer() {}
}

/// Signature de la transcription par l'IA (voir `AssistantIa.transcrire`).
typedef TranscrireAudio = Future<String> Function(List<int> audio, String nomFichier);

/// Enregistre la voix, puis la fait transcrire par le fournisseur d'IA.
/// Pas de texte en direct : tout arrive d'un bloc après « Arrêter », mais
/// fidèlement, quel que soit le débit ou l'accent.
class MoteurDicteeIa extends MoteurDictee {
  MoteurDicteeIa(this._transcrire);

  /// Enregistrement possible sur cet appareil (Windows et Android).
  static bool get disponible => !kIsWeb && (Platform.isWindows || Platform.isAndroid);

  /// Durée maximale d'un enregistrement : au-delà, il est transcrit et un
  /// nouveau commence (la dictée relance l'écoute).
  static const dureeMax = Duration(minutes: 10);

  final TranscrireAudio _transcrire;
  final AudioRecorder _enregistreur = AudioRecorder();
  StreamSubscription<Amplitude>? _niveaux;
  Timer? _limite;
  String? _chemin;
  String _extension = 'wav';
  bool _enregistre = false;

  @override
  Future<String?> demarrer() async {
    try {
      if (!await _enregistreur.hasPermission()) {
        return "L'accès au micro est refusé. Autorisez-le dans les réglages de l'appareil.";
      }
      // Sans perte (FLAC, sinon WAV) et à 16 kHz, la fréquence de travail de
      // Whisper : il reçoit la voix telle que le micro l'a captée, sans les
      // artefacts d'une compression (environ 1 Mo par minute en FLAC).
      // Sur Android, la source « reconnaissance vocale » évite les
      // traitements du mode appel (gain automatique, filtrage).
      final flac = await _enregistreur.isEncoderSupported(AudioEncoder.flac);
      final config = RecordConfig(
        encoder: flac ? AudioEncoder.flac : AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
        androidConfig: const AndroidRecordConfig(audioSource: AndroidAudioSource.voiceRecognition),
      );
      _extension = flac ? 'flac' : 'wav';
      final dossier = await getTemporaryDirectory();
      final chemin = '${dossier.path}${Platform.pathSeparator}'
          'dictee_${DateTime.now().millisecondsSinceEpoch}.$_extension';
      await _enregistreur.start(config, path: chemin);
      _chemin = chemin;
      _enregistre = true;
      _niveaux = _enregistreur
          .onAmplitudeChanged(const Duration(milliseconds: 150))
          .listen((a) => surNiveau?.call(((a.current + 50) / 5).clamp(0, 10).toDouble()));
      _limite = Timer(dureeMax, arreter);
      return null;
    } catch (_) {
      return "L'enregistrement n'a pas pu démarrer. Vérifiez que le micro est branché "
          "et qu'aucune autre application ne l'utilise.";
    }
  }

  Future<void> _couper() async {
    _limite?.cancel();
    await _niveaux?.cancel();
    _niveaux = null;
    _enregistre = false;
    surNiveau?.call(0);
  }

  @override
  Future<void> arreter() async {
    if (!_enregistre) return;
    await _couper();
    String? chemin;
    try {
      chemin = await _enregistreur.stop() ?? _chemin;
    } catch (_) {
      chemin = _chemin;
    }
    surTranscription?.call(true);
    try {
      if (chemin == null) throw const IaException("L'enregistrement est introuvable. Réessayez.");
      final Uint8List audio = await File(chemin).readAsBytes();
      final texte = await _transcrire(audio, 'dictee.$_extension');
      if (texte.isEmpty) {
        surErreur?.call('Aucune parole reconnue dans la dictée. Parlez plus près du micro, '
            'puis réessayez.');
      } else {
        surPhrase?.call(texte);
      }
    } on IaException catch (e) {
      surErreur?.call(e.message);
    } catch (_) {
      surErreur?.call('La transcription de la dictée a échoué. Réessayez, ou tapez le texte.');
    } finally {
      surTranscription?.call(false);
      if (chemin != null) {
        try {
          await File(chemin).delete();
        } catch (_) {}
      }
      surFin?.call();
    }
  }

  @override
  Future<void> annuler() async {
    if (!_enregistre) return;
    await _couper();
    try {
      await _enregistreur.cancel();
    } catch (_) {}
  }

  @override
  void liberer() {
    annuler().whenComplete(_enregistreur.dispose);
  }
}

const _indisponible = "La reconnaissance vocale n'est pas disponible sur cet appareil "
    '(micro absent ou refusé, ou module vocal non installé). Vous pouvez '
    'dicter avec le clavier du système, ou taper le texte.';

class _MoteurWindows extends MoteurDictee {
  bool _secours = false;
  bool _confidentialite = false;
  /// Dernier texte provisoire : rendu comme phrase si l'écoute se termine
  /// sans l'avoir confirmé.
  String _partiel = '';

  @override
  String? get conseil => _secours
      ? 'Reconnaissance de secours, peu précise. Pour une dictée fidèle, activez '
          '« Reconnaissance vocale en ligne » dans les réglages de Windows '
          '(Confidentialité et sécurité › Voix), puis relancez la dictée.'
      : null;

  @override
  bool get reglagesWindows => _secours || _confidentialite;

  @override
  Future<String?> demarrer() async {
    DicteeWindows.ecouteur = _evenement;
    _partiel = '';
    _confidentialite = false;
    try {
      final r = await DicteeWindows.demarrer('fr-FR');
      _secours = r['moteur'] == 'sapi';
      return null;
    } on PlatformException catch (e) {
      _secours = false;
      if (e.code == 'confidentialite') {
        _confidentialite = true;
        return 'Windows bloque la reconnaissance vocale : activez « Reconnaissance vocale '
            'en ligne » dans ses réglages (Confidentialité et sécurité › Voix).';
      }
      return _indisponible;
    } catch (_) {
      _secours = false;
      return _indisponible;
    }
  }

  void _evenement(String evenement, Object? valeur) {
    switch (evenement) {
      case 'partiel':
        _partiel = (valeur as String? ?? '').trim();
        surPartiel?.call(_partiel);
      case 'phrase':
        final texte = (valeur as String? ?? '').trim();
        _partiel = '';
        surPartiel?.call('');
        if (texte.isNotEmpty) surPhrase?.call(texte);
      case 'niveau':
        surNiveau?.call((valeur as num? ?? 0).toDouble());
      case 'fin':
        if (_partiel.isNotEmpty) {
          final reste = _partiel;
          _partiel = '';
          surPartiel?.call('');
          surPhrase?.call(reste);
        }
        switch (valeur) {
          case 'reseau':
            surErreur?.call('La reconnaissance vocale en ligne de Windows a besoin '
                "d'internet. Vérifiez la connexion, puis réessayez.");
          case 'micro':
            surErreur?.call("Le micro ne répond pas. Vérifiez qu'il est branché, et que "
                "Windows autorise les applications de bureau à l'utiliser.");
          default:
            surFin?.call();
        }
    }
  }

  @override
  Future<void> arreter() async {
    try {
      await DicteeWindows.arreter();
    } catch (_) {}
  }

  @override
  Future<void> annuler() async {
    _partiel = '';
    try {
      await DicteeWindows.annuler();
    } catch (_) {}
  }
}

class _MoteurSysteme extends MoteurDictee {
  // Le module ne s'initialise qu'une fois : ses rappels restent ceux de
  // cette première initialisation, d'où le renvoi vers ceux du moteur.
  final SpeechToText _stt = SpeechToText();
  bool? _disponible;
  String? _langue;

  @override
  Future<String?> demarrer() async {
    if (_disponible != true) {
      try {
        _disponible = await _stt.initialize(onError: _erreur, onStatus: _statut);
      } catch (_) {
        _disponible = false;
      }
      if (_disponible == true) {
        try {
          final langues = await _stt.locales();
          String? commencePar(String prefixe) => langues
              .where((l) => l.localeId.toLowerCase().replaceAll('-', '_').startsWith(prefixe))
              .firstOrNull
              ?.localeId;
          _langue = commencePar('fr_ci') ?? commencePar('fr');
        } catch (_) {
          _langue = null;
        }
      }
    }
    if (_disponible != true) return _indisponible;
    try {
      await _stt.listen(
        onResult: _resultat,
        onSoundLevelChange: (n) => surNiveau?.call(n),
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
      return null;
    } catch (_) {
      return "L'écoute n'a pas pu démarrer. Vérifiez le micro, puis réessayez.";
    }
  }

  void _resultat(SpeechRecognitionResult r) {
    final mots = r.recognizedWords.trim();
    if (r.finalResult) {
      surPartiel?.call('');
      if (mots.isNotEmpty) surPhrase?.call(mots);
    } else {
      surPartiel?.call(mots);
    }
  }

  void _statut(String statut) {
    if (statut == SpeechToText.doneStatus || statut == SpeechToText.notListeningStatus) {
      surFin?.call();
    }
  }

  void _erreur(SpeechRecognitionError e) {
    final m = e.errorMsg;
    // Silence ou phrase non comprise : rien de grave, l'écoute reprend.
    const benignes = {'error_no_match', 'error_speech_timeout', 'error_busy', 'error_client'};
    if (benignes.contains(m)) return;
    surErreur?.call(switch (m) {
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

  @override
  Future<void> arreter() => _stt.stop();

  @override
  Future<void> annuler() => _stt.cancel();
}
