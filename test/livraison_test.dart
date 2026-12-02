import 'package:flutter_test/flutter_test.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/persistence.dart';

// Préparation de la première livraison à un client (02/12/2026).

class _Store implements Store {
  _Store(this.data);
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  void write(String d) => data = d;
  @override
  Future<void> writeBackup(String d) async {}
  @override
  Future<String?> mettreDeCote(String d, String motif) async => 'copie-$motif.json';
}

void main() {
  group('sauvegarde illisible chez une entreprise', () {
    test("repart d'un poste vierge, jamais des données de démonstration",
        () async {
      final s = AppState(store: _Store('{"version": 4, "clients": ['),
          donneesDemo: false);
      await s.init();

      expect(s.sauvegardeIllisible, isTrue);
      expect(s.clients, isEmpty);
      expect(s.documents.values.every((l) => l.isEmpty), isTrue);
      expect(s.engagements, isEmpty);
      expect(s.settings.company, isNot(contains('KLR')));
      expect(s.settings.marque, isNot(contains('KLR')));
    });

    test('la version de démonstration garde ses données d\'exemple', () async {
      final s = AppState(store: _Store('{"version": 4, "clients": ['));
      await s.init();
      expect(s.sauvegardeIllisible, isTrue);
      expect(s.clients, isNotEmpty);
    });
  });
}
