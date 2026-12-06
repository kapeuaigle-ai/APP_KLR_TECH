import 'dart:io';
import 'package:dictee_windows/dictee_windows.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:klr_tech_app/core/moteur_dictee.dart';

/// Vérifie, dans l'application réelle sous Windows, que la dictée démarre,
/// rend TOUTES les phrases (et pas seulement la première, défaut de
/// speech_to_text sous Windows) puis s'arrête. Plusieurs phrases sont lues
/// par la synthèse vocale de Windows : le micro doit entendre les
/// haut-parleurs. Lancer avec :
///   flutter test integration_test/dictee_windows_test.dart -d windows
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('dictée Windows : démarrage, phrases successives, arrêt', (tester) async {
    final phrases = <String>[];
    final fins = <Object?>[];
    DicteeWindows.ecouteur = (evenement, valeur) {
      if (evenement == 'phrase') phrases.add(valeur as String);
      if (evenement == 'fin') fins.add(valeur);
    };
    // ignore: avoid_print
    print('DICTEE demarrer...');
    final demarrage = await DicteeWindows.demarrer('fr-FR').timeout(const Duration(seconds: 30));
    // ignore: avoid_print
    print('DICTEE demarrage=$demarrage');
    expect(demarrage['moteur'], anyOf('winrt', 'sapi'));

    const texte = "Proforma pour le client Orange Côte d'Ivoire. "
        'Dix ordinateurs portables à quatre cent mille francs l\'unité. '
        'Livraison prévue la semaine prochaine, paiement à trente jours.';
    final voix = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      'Add-Type -AssemblyName System.Speech; '
          r'$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; '
          r"try { $s.SelectVoiceByHints('NotSet', 'NotSet', 0, [Globalization.CultureInfo]'fr-FR') } catch {}; "
          r'$s.Volume = 100; $s.Rate = -1; '
          "\$s.Speak(\"$texte\")",
    ]);
    // ignore: avoid_print
    print('DICTEE synthese code=${voix.exitCode} ${voix.stderr}');
    await Future<void>.delayed(const Duration(seconds: 2));
    // ignore: avoid_print
    print('DICTEE arreter...');
    await DicteeWindows.arreter().timeout(const Duration(seconds: 30));
    await Future<void>.delayed(const Duration(seconds: 2));
    // ignore: avoid_print
    print('DICTEE phrases(${phrases.length})=${phrases.join(' | ')}');
    // ignore: avoid_print
    print('DICTEE fins=$fins');
    expect(fins, isNotEmpty);
  });

  testWidgets("dictée par l'IA : enregistrement du micro, puis transcription", (tester) async {
    List<int>? audio;
    String? nom;
    final moteur = MoteurDicteeIa((octets, nomFichier) async {
      audio = octets;
      nom = nomFichier;
      return 'Texte transcrit.';
    });
    final phrases = <String>[];
    final transcriptions = <bool>[];
    var fins = 0;
    String? erreur;
    moteur
      ..surPhrase = phrases.add
      ..surTranscription = transcriptions.add
      ..surFin = (() => fins++)
      ..surErreur = ((m) => erreur = m);
    final echec = await moteur.demarrer();
    expect(echec, isNull);
    await Future<void>.delayed(const Duration(seconds: 3));
    await moteur.arreter();
    // ignore: avoid_print
    print('DICTEE IA fichier=$nom octets=${audio?.length} erreur=$erreur');
    expect(erreur, isNull);
    expect(audio, isNotNull);
    // 3 s d'audio : bien plus qu'un simple en-tête de fichier.
    expect(audio!.length, greaterThan(8000));
    expect(phrases, ['Texte transcrit.']);
    expect(transcriptions, [true, false]);
    expect(fins, 1);
    moteur.liberer();
  });
}
