import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/catalogue.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/core/persistence.dart';
import 'package:klr_tech_app/core/recherche.dart';
import 'package:klr_tech_app/core/relance.dart';
import 'package:klr_tech_app/core/sauvegarde_auto.dart';
import 'package:klr_tech_app/core/synthese.dart';

DocumentItem _doc(int id, String date, List<LineItem> lignes) => DocumentItem(
    id: id, numero: 'KLR-P0$id-01012026', date: date, clientId: null, client: 'Alpha',
    objet: 'Objet', montant: 0, statut: 'cours', lines: lignes);

class _Store implements Store {
  String? data;
  String? misDeCote;
  @override
  Future<String?> read() async => data;
  @override
  void write(String d) => data = d;
  @override
  Future<void> writeBackup(String d) async {}
  @override
  Future<String?> mettreDeCote(String d, String motif) async { misDeCote = d; return motif; }
}

void main() {
  test('catalogue : dernier prix par date, sans casse ni accents', () {
    final cat = Catalogue.depuis({
      'proforma': [
        _doc(1, '01/01/2026', [LineItem(ref: '01', designation: 'Caméra IP', qte: 1, pu: 40000)]),
        _doc(2, '01/03/2026', [LineItem(ref: '01', designation: 'camera ip ', qte: 2, pu: 45000)]),
      ],
      'facture': [],
    });
    expect(cat, hasLength(1));
    expect(cat.single.dernierPrix, 45000);
    expect(cat.single.occurrences, 2);
    expect(Catalogue.rechercher(cat, 'CAMÉ'), hasLength(1));
    expect(Catalogue.rechercher(cat, 'c'), isEmpty, reason: 'au moins 2 caractères');
  });

  test('recherche globale : plusieurs mots, toutes catégories', () {
    final s = AppState();
    final c = s.clients.first;
    final r = RechercheGlobale.chercher(texte: c.name.split(' ').first.toLowerCase(),
        clients: s.clients, documents: s.documents, projets: s.projets, engagements: s.engagements);
    expect(r.any((x) => x.categorie == CategorieRecherche.client && x.id == c.id), isTrue);
    expect(RechercheGlobale.chercher(texte: '  ', clients: s.clients, documents: s.documents,
        projets: s.projets, engagements: s.engagements), isEmpty);
  });

  group('relance', () {
    test('numéros WhatsApp', () {
      expect(Relance.numeroWhatsApp('07 08 71 45 57'), '2250708714557');
      expect(Relance.numeroWhatsApp('+225 07 08 71 45 57'), '2250708714557');
      expect(Relance.numeroWhatsApp('00 33 6 12 34 56 78'), '33612345678');
      expect(Relance.numeroWhatsApp('12'), isNull);
    });

    test('liens et message', () {
      final e = Engagement(id: 1, sens: 'entrant', tiers: 'Alpha', montant: 100000,
          echeance: DateTime(2026, 11, 1), documentNumero: 'KLR-F01-01112026');
      final m = Relance.messageType(e, entreprise: 'KLR TECH', now: DateTime(2026, 11, 24), contact: 'M. Koné');
      expect(m, contains('Bonjour M. Koné'));
      expect(m, contains('KLR-F01-01112026'));
      expect(m, contains('23 jours'));
      final wa = Relance.lienWhatsApp('2250708714557', 'Bonjour à vous');
      expect(wa.host, 'wa.me');
      expect(wa.queryParameters['text'], 'Bonjour à vous');
      final mail = Relance.lienEmail('a@b.ci', 'Sujet x', 'Corps y');
      expect(mail.toString(), contains('subject=Sujet%20x'));
      expect(mail.toString(), isNot(contains('+')));
    });
  });

  test('synthèse : doublon, dépense sans justificatif, proforma sans suite', () {
    final now = DateTime(2026, 11, 24);
    final engagements = [
      Engagement(id: 1, sens: 'sortant', tiers: 'Orange CI', montant: 50000, echeance: DateTime(2026, 11, 20), description: 'Internet'),
      Engagement(id: 2, sens: 'sortant', tiers: 'orange ci', montant: 50000, echeance: DateTime(2026, 11, 22), description: 'Internet'),
      Engagement(id: 3, sens: 'sortant', tiers: 'Inconnu', montant: 9000, echeance: DateTime(2026, 11, 22)),
    ];
    final a = SyntheseHebdo.detecterAnomalies(engagements: engagements, documents: {
      'proforma': [_doc(9, '01/09/2026', [])],
    }, now: now);
    expect(a.where((x) => x.titre.startsWith('Doublon')), hasLength(1));
    expect(a.where((x) => x.titre.startsWith('Dépense sans justificatif')), hasLength(1));
    expect(a.where((x) => x.titre.startsWith('Proforma sans suite')), hasLength(1));

    final s = AppState();
    final syn = SyntheseHebdo.calculer(engagements: s.engagements, documents: s.documents,
        projets: s.projets, avancement: (p) => s.avancementProjet(p.id, now: now), now: now);
    expect(syn.texte(now), contains('Semaine du'));
  });

  group('sauvegardes quotidiennes', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('klr_sauv'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('une par jour, rotation à 30, double dossier, liste', () async {
      final principal = '${tmp.path}${Platform.pathSeparator}a';
      final secondaire = '${tmp.path}${Platform.pathSeparator}b';
      final s = DossierSauvegardes(principal, garder: 30)..dossierSecondaire = secondaire;
      for (var i = 0; i < 35; i++) {
        s.quotidienne('{"jour":$i}', DateTime(2026, 1, 1).add(Duration(days: i)));
      }
      s.quotidienne('{"autre":1}', DateTime(2026, 2, 4)); // même jour : ignoré
      final l = await s.lister();
      expect(l.where((x) => !x.secondaire), hasLength(30));
      expect(l.where((x) => x.secondaire), hasLength(30));
      expect(l.first.date, DateTime(2026, 2, 4));
      expect(await s.lire(l.first), '{"jour":34}');
      expect(s.derniereErreur, isNull);
    });

    test('dossier secondaire inaccessible : erreur signalée, principal écrit', () async {
      final fichier = File('${tmp.path}${Platform.pathSeparator}pas_un_dossier')..writeAsStringSync('x');
      final s = DossierSauvegardes('${tmp.path}${Platform.pathSeparator}a')
        ..dossierSecondaire = '${fichier.path}${Platform.pathSeparator}sous';
      s.quotidienne('{}', DateTime(2026, 1, 1));
      expect(s.derniereErreur, contains('secondaire'));
      expect((await s.lister()).where((x) => !x.secondaire), hasLength(1));
    });
  });

  group('restaurer', () {
    test('données illisibles : rien ne change', () {
      final s = AppState(store: _Store());
      // `nextId` peut avancer d'un cran au rechargement (le compteur
      // persisté est compté comme déjà pris) : seul le contenu compte.
      String contenu() => jsonEncode(s.toJson()..remove('nextId'));
      final avant = contenu();
      expect(s.restaurer('{"version": 4, "clients": "x"}', origine: 't'), isFalse);
      expect(contenu(), avant);
    });

    test('données valides : remplacées, ancienne version mise de côté', () {
      final store = _Store();
      final source = AppState()..viderDonnees();
      final s = AppState(store: store);
      final avant = jsonEncode(s.toJson());
      expect(s.restaurer(jsonEncode(source.toJson()), origine: 'test'), isTrue);
      expect(s.clients, isEmpty);
      expect(store.misDeCote, avant);
      expect(s.activities.first.titre, 'Données remplacées');
    });
  });
}
