import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:klr_tech_app/core/app_state.dart';
import 'package:klr_tech_app/core/appareil.dart';
import 'package:klr_tech_app/core/models.dart';
import 'package:klr_tech_app/core/persistence.dart';
import 'package:klr_tech_app/core/profil.dart';
import 'package:klr_tech_app/core/theme.dart';
import 'package:klr_tech_app/main.dart';
import 'package:klr_tech_app/screens/parametres_screen.dart';
import 'package:klr_tech_app/widgets/sidebar.dart';
import 'support/test_fonts.dart';

class _Donnees implements Store {
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  void write(String d) => data = d;
  @override
  Future<void> writeBackup(String d) async {}
  @override
  Future<String?> mettreDeCote(String d, String motif) async => null;
}

class _Appareil implements AppareilStore {
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  void write(String d) => data = d;
}

ProfilEntreprise _profil({
  String id = 'acme',
  Set<String> modules = const {'projets', 'assistant', 'rapports', 'synchro'},
  DateTime? expiration,
  DateTime? emisLe,
  IaImposee? ia,
}) =>
    ProfilEntreprise(
      id: id, marque: 'ACME', raisonSociale: 'ACME Services SARL',
      adresse: 'Cocody', bp: '01 BP 1', rccm: 'CI-ABJ-1', regime: 'RSI',
      tel: '0102030405', email: 'contact@acme.test',
      prefixe: 'ACM', numeroDepart: '05', conditions: 'Paiement à 30 jours',
      modules: modules, expiration: expiration, ia: ia,
      emisLe: emisLe ?? DateTime.utc(2026, 11, 1),
    );

late String _graine;
late String _autreGraine;

Future<String> _signe(ProfilEntreprise p, [String? graine]) async =>
    (await ProfilSigne.signer(p, graine ?? _graine)).versFichier();

void main() {
  setUpAll(() async {
    await loadTestFonts();
    final (g, pub) = await ProfilSigne.nouvellesCles();
    _graine = g;
    kClePubliqueProfils = pub;
    _autreGraine = (await ProfilSigne.nouvellesCles()).$1;
  });

  group('signature', () {
    test('profil signé relu à l\'identique', () async {
      final p = (await ProfilSigne.lire(await _signe(_profil()))).profil;
      expect((p.id, p.marque, p.prefixe, p.numeroDepart), ('acme', 'ACME', 'ACM', '05'));
      expect(p.modules, containsAll(['projets', 'assistant']));
    });

    test('profil modifié à la main : refusé', () async {
      final f = jsonDecode(await _signe(_profil())) as Map<String, dynamic>;
      f['donnees'] = (f['donnees'] as String).replaceFirst('"ACME"', '"PIRATE"');
      expect(() => ProfilSigne.lire(jsonEncode(f)), throwsA(isA<ProfilInvalide>()));
    });

    test("signé avec une autre clé que celle de l'administrateur : refusé", () async {
      expect(() async => ProfilSigne.lire(await _signe(_profil(), _autreGraine)),
          throwsA(isA<ProfilInvalide>().having((e) => e.message, 'message', contains('Signature invalide'))));
    });

    test("fichier quelconque : refusé avec un message clair", () {
      expect(() => ProfilSigne.lire('{"a":1}'), throwsA(isA<ProfilInvalide>()));
      expect(() => ProfilSigne.lire('pas du json'), throwsA(isA<ProfilInvalide>()));
    });

    test('champ obligatoire manquant ou module inconnu : refusés avant signature', () {
      final j = _profil().toJson()..remove('marque');
      expect(() => ProfilEntreprise.fromJson(j), throwsFormatException);
      expect(() => ProfilEntreprise.fromJson(_profil().toJson()..['modules'] = ['compta-x']),
          throwsFormatException);
    });
  });

  test('statut de licence', () {
    final jour = DateTime(2026, 12, 1);
    expect(_profil().statut(jour), StatutLicence.valide);
    expect(_profil(expiration: DateTime(2027, 6, 1)).statut(jour), StatutLicence.valide);
    expect(_profil(expiration: DateTime(2026, 12, 20)).statut(jour), StatutLicence.bientotExpiree);
    expect(_profil(expiration: DateTime(2026, 12, 1)).statut(jour), StatutLicence.bientotExpiree,
        reason: 'le dernier jour est inclus');
    expect(_profil(expiration: DateTime(2026, 11, 30)).statut(jour), StatutLicence.expiree);
  });

  group('application du profil', () {
    test('poste vierge : identité de départ reprise du profil, profil enregistré', () async {
      final donnees = _Donnees();
      final appareil = _Appareil();
      final s = AppState(store: donnees, appareilStore: appareil, activationRequise: true, donneesDemo: false);
      await s.init();
      expect(s.accesBloque, isTrue);
      expect(await s.activerProfil(await _signe(_profil())), isNull);
      expect(s.accesBloque, isFalse);
      expect(s.profilGere, isTrue);
      expect((s.settings.company, s.settings.nomAffiche, s.settings.prefix, s.settings.startNum),
          ('ACME Services SARL', 'ACME', 'ACM', '05'));
      expect(s.settings.warranty, kDefaultWarranty, reason: 'garantie vide = clause par défaut');
      expect(s.settings.address, 'Cocody');
      expect(jsonDecode(appareil.data!)['profil'], isNotEmpty);
      expect(jsonDecode(donnees.data!)['settings']['company'], 'ACME Services SARL');
    });

    test("le manager modifie son identité : conservée au redémarrage et au renouvellement", () async {
      final appareil = _Appareil();
      final donnees = _Donnees();
      final s = AppState(store: donnees, appareilStore: appareil, activationRequise: true, donneesDemo: false);
      await s.init();
      await s.activerProfil(await _signe(_profil()));
      s.updateSettings(s.settings
        ..company = 'ACME Nouvelle Raison'
        ..prefix = 'NEW');
      final apres = AppState(store: donnees, appareilStore: appareil, activationRequise: true, donneesDemo: false);
      await apres.init();
      expect((apres.settings.company, apres.settings.prefix), ('ACME Nouvelle Raison', 'NEW'));
      expect(await apres.activerProfil(await _signe(_profil(emisLe: DateTime.utc(2026, 12, 1)))), isNull);
      expect(apres.settings.company, 'ACME Nouvelle Raison', reason: 'un renouvellement ne touche pas à l\'identité');
    });

    test("poste qui a déjà ses données : l'identité existante est gardée", () async {
      final s = AppState(appareilStore: _Appareil());
      await s.init();
      final avant = s.settings.company;
      expect(await s.activerProfil(await _signe(_profil())), isNull);
      expect(s.settings.company, avant);
      expect(s.profil!.marque, 'ACME');
    });

    test('profil enregistré abîmé : accès bloqué, raison affichable', () async {
      final f = jsonDecode(await _signe(_profil())) as Map<String, dynamic>;
      f['donnees'] = (f['donnees'] as String).replaceFirst('ACM', 'XYZ');
      final appareil = _Appareil()..data = jsonEncode(ReglagesAppareil(profil: jsonEncode(f)).toJson());
      final s = AppState(appareilStore: appareil, activationRequise: true);
      await s.init();
      expect(s.profil, isNull);
      expect(s.accesBloque, isTrue);
      expect(s.profilErreur, contains('Signature invalide'));
    });

    test('autre entreprise, profil plus ancien ou expiré : refusés, rien ne change', () async {
      final s = AppState(appareilStore: _Appareil(), activationRequise: true);
      await s.init();
      expect(await s.activerProfil(await _signe(_profil(expiration: DateTime(2020, 1, 1)))),
          contains('expiré'));
      expect(await s.activerProfil(await _signe(_profil())), isNull);
      expect(await s.activerProfil(await _signe(_profil(id: 'autre'))), contains("autre entreprise"));
      expect(await s.activerProfil(await _signe(_profil(emisLe: DateTime.utc(2025, 1, 1)))),
          contains('plus ancien'));
      expect(s.profil!.id, 'acme');
      final maj = _profil(emisLe: DateTime.utc(2026, 12, 1), modules: const {});
      expect(await s.activerProfil(await _signe(maj)), isNull, reason: 'renouvellement accepté');
      expect(s.moduleActif('projets'), isFalse);
    });

    test('licence expirée en cours de route : accès bloqué', () async {
      final appareil = _Appareil()..data = jsonEncode(ReglagesAppareil(
          profil: await _signe(_profil(expiration: DateTime(2026, 1, 1)))).toJson());
      final s = AppState(appareilStore: appareil, activationRequise: true);
      await s.init();
      expect(s.profil, isNotNull);
      expect(s.statutLicence, StatutLicence.expiree);
      expect(s.accesBloque, isTrue);
    });

    test('modules hors licence : écrans fermés, même par navigation directe', () async {
      final s = AppState(appareilStore: _Appareil());
      await s.init();
      await s.activerProfil(await _signe(_profil(modules: const {'synchro'})));
      expect(s.ecranActif(NavScreen.projets), isFalse);
      expect(s.ecranActif(NavScreen.gantt), isFalse);
      expect(s.ecranActif(NavScreen.assistant), isFalse);
      expect(s.ecranActif(NavScreen.rapports), isFalse);
      expect(s.ecranActif(NavScreen.documents), isTrue);
      s.navigate(NavScreen.projets);
      expect(s.screen, isNot(NavScreen.projets));
    });

    test("profil sans IA : l'IA reste indisponible, même réglée sur le poste", () async {
      final s = AppState(appareilStore: _Appareil());
      await s.init();
      s.appareil = ReglagesAppareil(iaAdresse: 'https://x.test/v1', iaModele: 'm', iaConsentement: true);
      expect(s.iaPrete, isTrue, reason: 'sans profil (démonstration) : réglage du poste');
      await s.activerProfil(await _signe(_profil()));
      expect(s.iaParAdministrateur, isTrue);
      expect(s.iaPrete, isFalse);
    });

    test("IA imposée : appliquée à l'appareil", () async {
      final s = AppState(appareilStore: _Appareil());
      await s.init();
      await s.activerProfil(await _signe(_profil(ia: const IaImposee(
          adresse: 'https://ia.test/v1', modele: 'texte', imageAdresse: 'https://vision.test/v1',
          imageModele: 'vision'))));
      expect((s.appareil.iaAdresse, s.appareil.iaModele), ('https://ia.test/v1', 'texte'));
      expect(s.appareil.iaImageConfiguree, isTrue);
      expect(s.appareil.iaImageModele, 'vision');
      s.appareil.iaConsentement = true;
      expect(s.iaPrete, isTrue);
    });

    test('premier lancement installé : aucune donnée de démonstration', () async {
      final s = AppState(store: _Donnees(), donneesDemo: false);
      await s.init();
      expect(s.clients, isEmpty);
      expect(s.documents.values.every((l) => l.isEmpty), isTrue);
      expect(AppState().clients, isNotEmpty, reason: 'la démo (web, tests) garde ses exemples');
    });
  });

  group('personnalisation par le manager', () {
    tearDown(() => AppColors.appliquerPalette(kCouleurParDefaut, kCouleurMenuParDefaut));

    test('palette : appliquée aux couleurs de l\'application, sauvegardée', () {
      final s = AppState();
      final v = s.paletteVersion;
      s.updateSettings(s.settings
        ..couleur = 0xFF1D4ED8
        ..couleurMenu = 0xFF0F172A);
      expect(AppColors.primary, const Color(0xFF1D4ED8));
      expect(AppColors.sidebar, const Color(0xFF0F172A));
      expect(s.paletteVersion, v + 1);
      final relu = AppSettings.fromJson(s.settings.toJson());
      expect((relu.couleur, relu.couleurMenu), (0xFF1D4ED8, 0xFF0F172A));
    });

    test('titres des documents et pied de page personnalisés', () {
      final r = AppState().settings;
      expect(r.titreDocument('proforma'), 'FACTURE PROFORMA');
      expect(r.footerLine, r.footerAuto);
      r
        ..titreProforma = 'DEVIS'
        ..titreBl = '  '
        ..piedDePage = 'RIB : CI000 1234';
      expect(r.titreDocument('proforma'), 'DEVIS');
      expect(r.titreDocument('bl'), 'BON DE LIVRAISON', reason: 'vide = titre d\'origine');
      expect(r.footerLine, 'RIB : CI000 1234');
      final relu = AppSettings.fromJson(r.toJson());
      expect((relu.titreProforma, relu.piedDePage), ('DEVIS', 'RIB : CI000 1234'));
    });

    test('profil : identité facultative, couleur de départ en #RRGGBB', () async {
      final j = _profil().toJson()
        ..remove('raisonSociale')
        ..remove('prefixe')
        ..['couleur'] = '#1d4ed8';
      final p = ProfilEntreprise.fromJson(j);
      expect(p.couleur, 0xFF1D4ED8);
      expect(() => ProfilEntreprise.fromJson(_profil().toJson()..['couleur'] = 'bleu'), throwsFormatException);
      final s = AppState(appareilStore: _Appareil(), donneesDemo: false, store: _Donnees());
      await s.init();
      expect(await s.activerProfil(await _signe(p)), isNull);
      expect(s.settings.company, 'ACME', reason: 'sans raison sociale : la marque');
      expect(s.settings.couleur, 0xFF1D4ED8);
      expect(s.settings.prefix, 'DOC');
    });
  });

  group('écrans', () {
    Future<void> monter(WidgetTester tester, AppState s, Widget w, {Size taille = const Size(1440, 1000)}) async {
      tester.view.physicalSize = taille;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider.value(value: s, child: w));
      await tester.pumpAndSettle();
    }

    testWidgets("sans profil : l'application installée ouvre l'activation", (tester) async {
      final s = AppState(activationRequise: true);
      await monter(tester, s, const KlrTechApp());
      expect(find.text('Activation du logiciel'), findsOneWidget);
      expect(find.text('Importer le fichier de profil'), findsOneWidget);
      expect(find.text("Nom d'utilisateur"), findsNothing);
    });

    testWidgets("avec profil : marque de l'entreprise, modules filtrés, réglages modifiables", (tester) async {
      final s = AppState(activationRequise: true, donneesDemo: false);
      await tester.runAsync(() async {
        await s.init();
        await s.activerProfil(await _signe(_profil(modules: const {'synchro'})));
      });
      await monter(tester, s, const KlrTechApp());
      expect(find.text('ACME'), findsWidgets);
      expect(find.text('KLR TECH'), findsNothing);
      s.login('admin', 'admin');
      await tester.pumpAndSettle();
      // Barre latérale : modules hors licence absents.
      expect(find.descendant(of: find.byType(Sidebar), matching: find.text('Projets')), findsNothing);
      expect(find.descendant(of: find.byType(Sidebar), matching: find.text('Assistant')), findsNothing);
      expect(find.descendant(of: find.byType(Sidebar), matching: find.text('Documents')), findsOneWidget);

      await monter(tester, s, const MaterialApp(home: Scaffold(body: ParametresScreen())));
      expect(find.text('Licence ACME'), findsOneWidget);
      expect(find.text('IA'), findsNothing, reason: 'module assistant non inclus');
      expect(find.text('Apparence'), findsOneWidget);
      final nom = tester.widget<TextField>(find.byWidgetPredicate(
          (w) => w is TextField && w.controller?.text == 'ACME Services SARL'));
      expect(nom.readOnly, isFalse);
      expect(find.text('Enregistrer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Apparence : palettes et logo, sans débordement sur téléphone', (tester) async {
      final s = AppState()..ouvrirParametres('Apparence');
      await monter(tester, s, const MaterialApp(home: Scaffold(body: ParametresScreen())), taille: const Size(360, 800));
      expect(find.text('Palette de couleurs'), findsOneWidget);
      expect(find.text('Importer un logo'), findsOneWidget);
      await tester.ensureVisible(find.text('Bleu'));
      await tester.tap(find.text('Bleu'));
      await tester.pumpAndSettle();
      expect(s.settings.couleur, 0xFF1D4ED8);
      expect(tester.takeException(), isNull);
      AppColors.appliquerPalette(kCouleurParDefaut, kCouleurMenuParDefaut);
    });

    testWidgets('sans profil (démonstration) : réglages modifiables comme avant', (tester) async {
      final s = AppState();
      await monter(tester, s, const MaterialApp(home: Scaffold(body: ParametresScreen())));
      final nom = tester.widget<TextField>(find.byWidgetPredicate(
          (w) => w is TextField && w.controller?.text == s.settings.company));
      expect(nom.readOnly, isFalse);
      expect(find.text('Enregistrer'), findsOneWidget);
    });
  });
}
