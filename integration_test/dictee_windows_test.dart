import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Vérifie, dans l'application réelle, que la reconnaissance vocale de
/// l'appareil s'initialise et qu'une écoute démarre puis s'arrête sans
/// planter (le module Windows est en bêta). Lancer avec :
///   flutter test integration_test/dictee_windows_test.dart -d windows
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reconnaissance vocale : initialisation, écoute, arrêt', (tester) async {
    final stt = SpeechToText();
    final erreurs = <String>[];
    final statuts = <String>[];
    final ok = await stt.initialize(
      onError: (e) => erreurs.add(e.errorMsg),
      onStatus: statuts.add,
    );
    // ignore: avoid_print
    print('DICTEE initialisee=$ok');
    expect(ok, isTrue);
    final langues = await stt.locales();
    // ignore: avoid_print
    print('DICTEE langues=${langues.map((l) => l.localeId).join(',')}');
    await stt.listen(listenOptions: SpeechListenOptions(
        partialResults: true, listenMode: ListenMode.dictation));
    await tester.pump(const Duration(seconds: 2));
    // ignore: avoid_print
    print('DICTEE ecoute=${stt.isListening} statuts=$statuts erreurs=$erreurs');
    await stt.stop();
    await tester.pump(const Duration(milliseconds: 500));
    expect(erreurs, isEmpty);
  });
}
