import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/synchro.dart';

// Pas de testWidgets dans ce fichier : le binding de test des widgets
// intercepte les requêtes HTTP réelles, nécessaires ici (serveur local).
void main() {
  test('transfert PC ↔ téléphone sur la boucle locale', () async {
    final pc = AppState();
    final tel = AppState()..viderDonnees();
    final srv = ServeurSynchro(
      lireDonnees: () => jsonEncode(pc.toJson()),
      recevoirDonnees: (b) => pc.restaurer(b, origine: 'tel'),
      resume: pc.resumeDonnees,
    );
    await srv.demarrer(port: 0);
    addTearDown(srv.arreter);
    final client = ClientSynchro(adresse: '127.0.0.1:${srv.port}', code: srv.code);

    final info = await client.info();
    expect(info['clients'], pc.clients.length);

    expect(tel.restaurer(await client.recuperer(), origine: 'pc'), isTrue);
    expect(tel.clients.length, pc.clients.length);

    tel.viderDonnees();
    await client.envoyer(jsonEncode(tel.toJson()));
    expect(pc.clients, isEmpty);
  });

  test('mauvais code refusé, cinq échecs arrêtent le serveur', () async {
    final pc = AppState();
    final srv = ServeurSynchro(
      lireDonnees: () => '{}', recevoirDonnees: (_) => false, resume: pc.resumeDonnees);
    await srv.demarrer(port: 0);
    addTearDown(srv.arreter);
    final faux = ClientSynchro(adresse: '127.0.0.1:${srv.port}', code: '000000');
    for (var i = 0; i < 5; i++) {
      await expectLater(faux.info(), throwsA(isA<SynchroException>()));
    }
    expect(srv.actif, isFalse);
  });
}
