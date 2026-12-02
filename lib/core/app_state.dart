import 'dart:convert';
import 'package:flutter/material.dart';
import 'models.dart';
import 'data.dart';
import 'theme.dart';
import 'comptabilite.dart';
import 'utils.dart';
import 'persistence.dart';
import 'migration.dart';
import 'avancement.dart';
import 'appareil.dart';
import 'profil.dart';
import 'sauvegarde_auto.dart';

/// Issue d'une demande de suppression de document (voir
/// `AppState.supprimerDocument`). L'UI a besoin de savoir POURQUOI un refus,
/// pas seulement qu'il a eu lieu : les deux motifs ci-dessous se réparent de
/// la même façon (dévalider la proforma), encore faut-il le dire.
enum SuppressionDocument {
  ok,
  introuvable,
  /// La proforma visée est validée : facture, BL et créance en dépendent.
  proformaValidee,
  /// La facture ou le BL visé a été généré par une proforma encore validée.
  genereParProforma,
}

class AppState extends ChangeNotifier {
  NavScreen _screen = NavScreen.dashboard;
  String _docType = 'proforma';
  bool _creating = false;

  late List<Client> clients;
  late Map<String, List<DocumentItem>> documents;
  late AppSettings settings;
  late List<Task> tasks;
  late List<Note> notes;
  late List<Engagement> engagements;
  late List<ActivityItem> activities;
  late List<Projet> projets;
  final Set<String> _dimePaidMonths = {};
  final Map<String, String> _dimePaidDates = {};

  /// Dernier mois vu par l'app — sert à détecter le passage au mois suivant.
  String _moisCourant = Comptabilite.monthKeyFromDate(DateTime.now());
  /// Les activités générées par l'app se numérotent au-dessus des ids métier.
  int _nextActivityId = 1000;
  /// Compteur UNIQUE pour tous les ids métier de l'application (engagements,
  /// règlements, clients, documents, projets, tâches, notes) — voir
  /// `nextId()`. Un simple entier croissant, jamais dérivé de l'horloge :
  /// `DateTime.now().millisecondsSinceEpoch` collisionne dès que plusieurs
  /// ids sont mintés dans la même milliseconde, ce qui arrive en pratique
  /// (résolution de l'horloge non garantie, boucles de saisie rapide) —
  /// défaut 2 de la revue Lot A. Valeur de secours ; `_seed()` et
  /// `loadFromJson` l'amènent tous deux au-dessus de tout id déjà en usage
  /// avant que quiconque puisse en réclamer un.
  int _nextId = 1;

  // ── Persistance ────────────────────────────────────────
  final Store _store;
  /// Vrai pendant le chargement/réinitialisation : bloque les écritures pour
  /// ne pas réécrire ce qu'on vient juste de lire.
  bool _restoring = false;

  /// Vrai si le dernier `init()` a refusé la sauvegarde sur disque parce
  /// qu'elle porte une version plus récente que celle que sait lire cette
  /// version de l'application (voir `SauvegardeVersionRefuseeException`).
  /// Le fichier sur disque n'a PAS été touché ; l'application continue sur
  /// son état de démarrage (données d'exemple) plutôt que de deviner. L'UI
  /// lit ce drapeau pour avertir le manager au lieu de le laisser croire,
  /// silencieusement, qu'il regarde ses vraies données.
  bool sauvegardeRefusee = false;
  /// La version trouvée dans le fichier refusé, pour le message affiché.
  dynamic versionSauvegardeRefusee;

  /// Vrai si la sauvegarde existait mais n'a pas pu être lue (JSON tronqué,
  /// structure inattendue). Comme pour [sauvegardeRefusee], l'application
  /// repart sur ses données d'exemple — et le dit.
  bool sauvegardeIllisible = false;

  /// Chemin de la copie intacte du fichier non chargé (voir
  /// `Store.mettreDeCote`), `null` si elle n'a pas pu être faite.
  String? copieSauvegardeMiseDeCote;

  /// Vrai tant que le manager n'a pas pris connaissance de l'alerte.
  bool get alerteSauvegarde =>
      (sauvegardeRefusee || sauvegardeIllisible) && !_alerteSauvegardeVue;
  bool _alerteSauvegardeVue = false;

  void ignorerAlerteSauvegarde() {
    _alerteSauvegardeVue = true;
    notifyListeners();
  }

  /// Vrai si la dernière écriture programmée par `_persist` a échoué (disque
  /// plein, verrou antivirus, droits refusés — défaut 1, revue finitions).
  ///
  /// `_persist` écrit maintenant de façon synchrone (lot G) : avaler
  /// l'erreur sans rien dire (l'ancien comportement, hérité de l'époque où
  /// l'écriture était fire-and-forget) laissait le manager croire, à tort,
  /// que tout était sauvegardé — `notifyListeners()` avait déjà confirmé la
  /// mutation avant que l'écriture n'échoue. L'UI lit ce drapeau pour
  /// afficher une bannière (voir `widgets/write_failure_banner.dart`) ; il
  /// s'efface tout seul dès qu'une écriture suivante réussit, pour qu'une
  /// panne transitoire ne laisse pas un avertissement alarmant affiché
  /// indéfiniment.
  bool get derniereEcritureEnEchec => _derniereEcritureEnEchec;
  bool _derniereEcritureEnEchec = false;

  AppState({Store? store, AppareilStore? appareilStore, Sauvegardes? sauvegardes,
      this.activationRequise = false, this.donneesDemo = true})
      : _store = store ?? const NoopStore(),
        _appareilStore = appareilStore ?? const NoopAppareilStore(),
        _sauvegardes = sauvegardes {
    _seed();
  }

  // ── Profil d'entreprise (personnalisation par l'administrateur) ──
  /// Vrai dans l'application installée : sans profil signé valide (ou
  /// avec une licence expirée), seul l'écran d'activation s'affiche. Faux
  /// pour la version web de démonstration et les tests.
  final bool activationRequise;
  /// Premier lancement sans fichier de données : faux = l'entreprise part
  /// d'un état vide, sans les données d'exemple.
  final bool donneesDemo;

  /// Profil signé en vigueur sur cet appareil, ou `null`.
  ProfilSigne? profilSigne;
  ProfilEntreprise? get profil => profilSigne?.profil;
  /// Raison pour laquelle le profil enregistré a été refusé au démarrage.
  String? profilErreur;

  /// La personnalisation est fixée par l'administrateur : les champs
  /// correspondants des Paramètres sont en lecture seule.
  bool get profilGere => profil != null;

  StatutLicence? get statutLicence => profil?.statut(DateTime.now());

  /// L'application ne doit pas s'ouvrir : activation à faire ou licence expirée.
  bool get accesBloque =>
      activationRequise && (profil == null || statutLicence == StatutLicence.expiree);

  /// Module inclus dans la licence. Sans profil (démonstration, tests) :
  /// tout est inclus.
  bool moduleActif(String module) => profil?.module(module) ?? true;

  /// Module dont dépend un écran, ou `null` pour les écrans de base.
  static String? moduleDeLEcran(NavScreen s) => switch (s) {
        NavScreen.projets || NavScreen.gantt => 'projets',
        NavScreen.assistant => 'assistant',
        NavScreen.rapports => 'rapports',
        _ => null,
      };

  bool ecranActif(NavScreen s) {
    final m = moduleDeLEcran(s);
    return m == null || moduleActif(m);
  }

  /// Importe un profil signé (contenu d'un `.klrprofil`). Retourne `null`
  /// si tout s'est bien passé, sinon le message à afficher.
  Future<String?> activerProfil(String brut) async {
    final ProfilSigne nouveau;
    try {
      nouveau = await ProfilSigne.lire(brut);
    } on ProfilInvalide catch (e) {
      return e.message;
    }
    final actuel = profil;
    if (actuel != null && actuel.id != nouveau.profil.id) {
      return "Ce profil est celui d'une autre entreprise (${nouveau.profil.marque}) : "
          'il ne peut pas remplacer celui de ${actuel.marque} sur cet appareil.';
    }
    if (actuel != null && nouveau.profil.emisLe.isBefore(actuel.emisLe)) {
      return 'Ce profil est plus ancien que celui déjà installé : rien n\'a été changé.';
    }
    if (nouveau.profil.statut(DateTime.now()) == StatutLicence.expiree) {
      return 'Ce profil a expiré : demandez un profil renouvelé à votre administrateur.';
    }
    profilSigne = nouveau;
    profilErreur = null;
    if (!majReglagesAppareil(appareil.copie()..profil = brut)) {
      return "Le profil est valide mais n'a pas pu être enregistré sur le disque.";
    }
    // L'identité du profil ne sert que de point de départ, sur un poste
    // vierge : ensuite c'est le manager qui la tient à jour (Paramètres), et
    // un renouvellement ne touche plus qu'aux modules, à la licence et à l'IA.
    if (actuel == null && !aDesDonnees) _appliquerIdentite(nouveau.profil);
    _imposerIa();
    _logActivity('donnees', actuel == null ? 'Licence installée' : 'Licence mise à jour',
        '${nouveau.profil.marque} — émise le ${Fmt.jour(nouveau.profil.emisLe.toLocal())}',
        AppColors.primary);
    if (!ecranActif(_screen)) _screen = NavScreen.dashboard;
    _emit();
    return null;
  }

  /// Le poste contient déjà des données de travail.
  bool get aDesDonnees =>
      clients.isNotEmpty || documents.values.any((l) => l.isNotEmpty) || engagements.isNotEmpty;

  /// Recopie l'identité de départ du profil (champs renseignés seulement).
  void _appliquerIdentite(ProfilEntreprise p) {
    void si(String v, void Function(String) f) {
      if (v.trim().isNotEmpty) f(v);
    }
    final s = settings;
    s.marque = p.marque;
    si(p.raisonSociale, (v) => s.company = v);
    if (s.company.trim().isEmpty) s.company = p.marque;
    si(p.logo, (v) => s.logo = v);
    si(p.adresse, (v) => s.address = v);
    si(p.bp, (v) => s.bp = v);
    si(p.rccm, (v) => s.rccm = v);
    si(p.regime, (v) => s.regime = v);
    si(p.tel, (v) => s.tel = v);
    si(p.email, (v) => s.email = v);
    si(p.prefixe, (v) => s.prefix = v);
    si(p.numeroDepart, (v) => s.startNum = v);
    si(p.conditions, (v) => s.conditions = v);
    si(p.garantie, (v) => s.warranty = v);
    if (p.couleur != null) s.couleur = p.couleur!;
    if (p.couleurMenu != null) s.couleurMenu = p.couleurMenu!;
  }

  /// IA réglée par l'administrateur : appliquée en mémoire à chaque
  /// démarrage. Sans réglage dans le profil, l'IA reste indisponible tant
  /// que l'administrateur ne l'a pas configurée (voir [iaParAdministrateur]).
  void _imposerIa() {
    final ia = profil?.ia;
    if (ia == null) return;
    appareil
      ..iaAdresse = ia.adresse
      ..iaCle = ia.cle
      ..iaModele = ia.modele
      ..iaImageSepare = ia.imageSeparee
      ..iaImageAdresse = ia.imageAdresse
      ..iaImageCle = ia.imageCle
      ..iaImageModele = ia.imageModele;
  }

  /// Un profil est installé : l'IA se règle chez l'administrateur, jamais
  /// sur le poste (c'est la clé du client, mais c'est lui qui la configure).
  bool get iaParAdministrateur => profil != null;

  /// L'IA peut servir : réglée (par l'administrateur si un profil est
  /// installé) et autorisée par le manager.
  bool get iaPrete => appareil.iaPrete && (profil == null || profil!.ia != null);

  // ── Palette de l'entreprise ──
  /// Change quand la palette change : la racine de l'application se
  /// reconstruit alors entièrement (les couleurs ne sont pas `const`).
  int paletteVersion = 0;

  @override
  void notifyListeners() {
    if (AppColors.appliquerPalette(settings.couleur, settings.couleurMenu)) paletteVersion++;
    super.notifyListeners();
  }

  // ── Réglages propres à cet appareil (clé IA, dossier de sauvegarde) ──
  final AppareilStore _appareilStore;
  /// Jamais dans `toJson` : ni dans le fichier de données, ni dans les
  /// sauvegardes, ni dans un transfert vers un autre appareil.
  ReglagesAppareil appareil = ReglagesAppareil();

  /// Enregistre les réglages de l'appareil. Retourne false si le fichier
  /// n'a pas pu être écrit.
  bool majReglagesAppareil(ReglagesAppareil r) {
    appareil = r;
    _sauvegardes?.dossierSecondaire = r.dossierSauvegarde;
    var ok = true;
    try {
      _appareilStore.write(jsonEncode(r.toJson()));
    } catch (_) {
      ok = false;
    }
    notifyListeners();
    return ok;
  }

  // ── Sauvegardes quotidiennes ───────────────────────────
  final Sauvegardes? _sauvegardes;
  Sauvegardes? get sauvegardes => _sauvegardes;

  /// Écrit tout de suite la sauvegarde du jour (bouton « Sauvegarder
  /// maintenant »). Lève en cas d'échec du dossier principal.
  void sauvegarderMaintenant() {
    _sauvegardes?.maintenant(jsonEncode(toJson()), DateTime.now());
    notifyListeners();
  }

  /// Remplace TOUTES les données par [brut] (sauvegarde restaurée, ou
  /// données reçues d'un autre appareil). L'état courant est d'abord mis de
  /// côté ; si [brut] ne se charge pas, il est rétabli tel quel et rien
  /// n'est écrit. Retourne false dans ce cas.
  bool restaurer(String brut, {required String origine}) {
    final avant = jsonEncode(toJson());
    try {
      loadFromJson(jsonDecode(brut) as Map<String, dynamic>);
    } catch (_) {
      _restoring = false;
      loadFromJson(jsonDecode(avant) as Map<String, dynamic>);
      notifyListeners();
      return false;
    }
    _store.mettreDeCote(avant, 'avant-restauration').catchError((_) => null);
    _logActivity('donnees', 'Données remplacées', origine, AppColors.orange);
    verifierCloture();
    _emit();
    return true;
  }

  /// Résumé affiché avant un transfert, pour comparer les deux appareils.
  Map<String, dynamic> resumeDonnees() => {
        'entreprise': settings.company,
        'clients': clients.length,
        'documents': documents.values.fold<int>(0, (s, l) => s + l.length),
        'engagements': engagements.length,
        'projets': projets.length,
        'derniereActivite': activities.isEmpty
            ? ''
            : '${activities.first.titre} (${activities.first.time})',
      };

  /// État de départ (premier lancement) : données d'exemple, fil d'activité
  /// vide. Réutilisé tel quel par la réinitialisation.
  void _seed() {
    clients = List.from(SampleData.clients);
    // Un seul accès au getter : il reconstruit les trois listes à chaque
    // appel (voir son commentaire) — les relire séparément reconstruirait
    // tout deux fois de plus pour ne garder qu'un tiers du résultat.
    final docs = SampleData.documents;
    documents = {
      'proforma': List.from(docs['proforma']!),
      'facture': List.from(docs['facture']!),
      'bl': List.from(docs['bl']!),
    };
    settings = AppSettings(
      company: 'KLR TECH SARL',
      address: 'Abidjan Riviera 2 Lot 128 ilot 307',
      bp: '28 BP 994 Abidjan 28',
      rccm: 'CI-ABJ-03-2021-B1308160',
      regime: 'TEE',
      tel: '0708714557',
      email: 'klr.tech8@gmail.com',
      prefix: 'KLR',
      marque: 'KLR TECH',
      startNum: '01',
      conditions: '100% à la livraison\nDisponibilité immédiate\nGarantie 1 an',
    );
    tasks = SampleData.initialTasks;
    notes = SampleData.initialNotes;
    engagements = [
      ...SampleData.initialEngagements,
      ...SampleData.initialEngagementsSortants,
    ];
    activities = [];
    projets = [];
    _dimePaidMonths.clear();
    _dimePaidDates.clear();
    _moisCourant = Comptabilite.monthKeyFromDate(DateTime.now());
    _nextActivityId = 1000;
    _seedNextId();
  }

  /// Charge la sauvegarde si elle existe, puis rattrape les clôtures des mois
  /// écoulés depuis la dernière ouverture. À appeler une fois au démarrage.
  Future<void> init() async {
    appareil = lireReglagesAppareil(await _appareilStore.read());
    _sauvegardes?.dossierSecondaire = appareil.dossierSauvegarde;
    // Profil vérifié AVANT les données : `loadFromJson` l'impose aux
    // réglages chargés.
    if (appareil.profil.isNotEmpty) {
      try {
        profilSigne = await ProfilSigne.lire(appareil.profil);
      } on ProfilInvalide catch (e) {
        profilErreur = e.message;
      }
    }
    final raw = await _store.read();
    if (raw == null && !donneesDemo) {
      // Premier lancement chez une entreprise : rien de l'exemple, pas même
      // l'identité de démonstration.
      _etatVierge();
    }
    _imposerIa();
    if (raw != null) {
      try {
        loadFromJson(jsonDecode(raw) as Map<String, dynamic>);
      } on SauvegardeVersionRefuseeException catch (e) {
        // Fichier refusé (défaut 1) : ni migré, ni écrit — voir
        // `sauvegardeRefusee`. On garde le seed déjà en place, et on
        // surface la situation pour que l'UI avertisse le manager au lieu
        // de continuer en silence sur des données de démonstration.
        sauvegardeRefusee = true;
        versionSauvegardeRefusee = e.versionTrouvee;
        copieSauvegardeMiseDeCote =
            await _store.mettreDeCote(raw, 'version-${e.versionTrouvee}');
      } catch (_) {
        // Sauvegarde illisible. Deux pièges à désamorcer :
        //  · `loadFromJson` a pu s'interrompre en plein chargement, avec
        //    `_restoring` resté à vrai — toute la session se serait alors
        //    déroulée SANS AUCUNE écriture, en silence — et un état à moitié
        //    rempli. On repart d'un état de démarrage cohérent.
        //  · la première écriture va remplacer le fichier : il est d'abord
        //    mis de côté intact, pour qu'il reste récupérable.
        //  · chez une entreprise, ce départ est un poste VIERGE (avec
        //    l'identité de son profil), jamais les données ni l'identité de
        //    démonstration, qui se seraient mêlées à son travail.
        _restoring = false;
        if (donneesDemo) {
          _seed();
        } else {
          _etatVierge();
        }
        _imposerIa();
        sauvegardeIllisible = true;
        copieSauvegardeMiseDeCote = await _store.mettreDeCote(raw, 'illisible');
      }
    }
    verifierCloture();
  }

  /// Prochain id métier, jamais réutilisé (voir `_nextId`).
  int nextId() => _nextId++;

  /// Amène `_nextId` au-dessus de tout id déjà présent dans l'état courant.
  ///
  /// [compteurPersiste] est le compteur déjà persisté (0 si aucun) : un
  /// fichier hérité peut avoir un compteur en avance sur le plus grand id
  /// visible (des enregistrements ont pu être supprimés depuis) — dans ce
  /// cas, c'est LUI qui fait foi, pas le maximum recalculé. Mais l'inverse
  /// compte plus : un fichier corrigé à la main ou fusionné dont les ids
  /// dépassent le compteur stocké ne doit JAMAIS faire redistribuer un id
  /// déjà pris — c'est ce recalcul par balayage qui le garantit,
  /// indépendamment de ce que dit le fichier.
  void _seedNextId([int compteurPersiste = 0]) {
    var maxId = compteurPersiste;
    void considerer(int id) {
      if (id > maxId) maxId = id;
    }
    for (final c in clients) {
      considerer(c.id);
    }
    for (final liste in documents.values) {
      for (final d in liste) {
        considerer(d.id);
      }
    }
    for (final e in engagements) {
      considerer(e.id);
      for (final r in e.reglements) {
        considerer(r.id);
      }
    }
    for (final p in projets) {
      considerer(p.id);
    }
    for (final t in tasks) {
      considerer(t.id);
    }
    for (final n in notes) {
      considerer(n.id);
    }
    // Les activités ont leur propre compteur (`_nextActivityId`, déjà
    // persisté correctement) — mais leurs ids partagent le même espace de
    // noms que tout le reste si jamais ils sont comparés ou affichés
    // ensemble ; on les inclut ici par prudence, même si `nextId()` ne leur
    // en distribue jamais.
    for (final a in activities) {
      considerer(a.id);
    }
    _nextId = maxId + 1;
  }

  /// Vide toutes les données métier — clients, documents, engagements,
  /// tâches, notes, activités.
  ///
  /// Les RÉGLAGES sont conservés (entreprise, numérotation, conditions,
  /// garantie, signature, accès) : ils relèvent de la configuration, pas des
  /// données. Le manager repart d'une application vierge sans avoir à tout
  /// reparamétrer ni à retrouver son mot de passe.
  /// Poste d'entreprise sans données : réglages vierges, complétés par
  /// l'identité de départ du profil s'il est déjà installé.
  void _etatVierge() {
    _clearData();
    settings = AppSettings.vierge();
    final p = profil;
    if (p != null) _appliquerIdentite(p);
    _seedNextId();
  }

  void _clearData() {
    clients = [];
    documents = {'proforma': [], 'facture': [], 'bl': []};
    tasks = [];
    notes = [];
    engagements = [];
    activities = [];
    projets = [];
    _dimePaidMonths.clear();
    _dimePaidDates.clear();
    _moisCourant = Comptabilite.monthKeyFromDate(DateTime.now());
    _nextActivityId = 1000;
  }

  /// Réinitialise l'application : plus aucune donnée de démonstration.
  ///
  /// L'état vide est ÉCRIT sur le disque (et non simplement effacé) : sans
  /// cela, le prochain démarrage ne trouverait pas de sauvegarde et
  /// réafficherait les données d'exemple semées au constructeur. `_persist`
  /// écrit désormais de façon SYNCHRONE (lot G) : plus besoin d'attendre
  /// quoi que ce soit après — reste `async` uniquement pour ne pas casser
  /// la signature `Future<void>` qu'utilisent déjà ses appelants (`await
  /// state.resetData()`).
  Future<void> resetData() async {
    _clearData();
    notifyListeners();
    _persist();
  }

  // ── Sérialisation ──────────────────────────────────────
  Map<String, dynamic> toJson() => {
    'clients': clients.map((c) => c.toJson()).toList(),
    'documents': {
      for (final k in documents.keys) k: documents[k]!.map((d) => d.toJson()).toList(),
    },
    'engagements': engagements.map((e) => e.toJson()).toList(),
    'activities': activities.map((a) => a.toJson()).toList(),
    'projets': projets.map((p) => p.toJson()).toList(),
    'tasks': tasks.map((t) => t.toJson()).toList(),
    'notes': notes.map((n) => n.toJson()).toList(),
    'settings': settings.toJson(),
    'dimePaidMonths': _dimePaidMonths.toList(),
    'dimePaidDates': _dimePaidDates,
    'moisCourant': _moisCourant,
    'nextActivityId': _nextActivityId,
    'nextId': _nextId,
    'version': kVersionSauvegarde,
  };

  void loadFromJson(Map<String, dynamic> brut) {
    // Routage par SEUIL, pas par égalité stricte (défaut 1, revue Lot A) :
    // une sauvegarde à la version v traverse chaque étape à partir de v, donc
    // < 2 traverse v1→v2→v3→v4, 2 traverse v2→v3→v4, etc. L'égalité stricte
    // prenait toute version inconnue (une v5 future, une chaîne "4", un champ
    // corrompu) pour un v1 brut, la détruisait, puis écrivait la destruction
    // sur le disque via `_persist()` plus bas.
    //
    // Absence de clé `version` = v1 : c'est réellement l'allure d'un vrai
    // fichier v1, jamais autre chose — le seul « inconnu » qu'il est sûr de
    // deviner. Toute AUTRE valeur qui n'est pas un entier reconnu (chaîne,
    // map, ou entier supérieur à la version courante) est REFUSÉE : on lève,
    // on ne migre rien, on n'écrit rien. Voir `SauvegardeVersionRefuseeException`.
    final versionOrigine = brut['version'];
    final int origine;
    if (versionOrigine == null) {
      origine = 1;
    } else if (versionOrigine is int) {
      if (versionOrigine > kVersionSauvegarde) {
        throw SauvegardeVersionRefuseeException(versionOrigine);
      }
      // Un entier aberrant (0, négatif) reste « en dessous de tout seuil
      // connu » — même traitement que l'absence de clé, chaîne complète.
      origine = versionOrigine < 1 ? 1 : versionOrigine;
    } else {
      // Un vrai fichier v1 n'a jamais cette clé du tout ; une valeur non
      // entière ne peut venir que d'une corruption. On ne la prend pas pour
      // du v1 sous prétexte qu'elle n'est « pas reconnue » — fail closed.
      throw SauvegardeVersionRefuseeException(versionOrigine);
    }

    final migration = origine != kVersionSauvegarde;
    // Le filet de sécurité (spec § 8) ne couvre que la conversion v1 → v2,
    // seule à restructurer des données au point de ne plus pouvoir les
    // reconstituer depuis la sauvegarde migrée (quatre mécanismes d'argent
    // fondus en Engagement + Reglement). v2 → v3 et v3 → v4 ne font que
    // recalculer/déplacer des champs à partir de données déjà présentes :
    // rien n'y est perdu, donc rien à sauvegarder à part.
    if (origine < 2) {
      // Filet de sécurité (spec § 8) : la sauvegarde v1 brute est conservée
      // avant toute réécriture, pour que la conversion reste réversible en
      // cas d'anomalie découverte tardivement. Fire-and-forget — et,
      // contrairement à `_persist` (lot G : devenu synchrone), reste
      // volontairement asynchrone : ce n'est pas la dernière mutation du
      // manager qui est en jeu ici, seulement une copie de secours de ce qui
      // vient d'être lu, best-effort, comme `writeBackup` le documente déjà.
      // Une erreur d'écriture ne doit jamais empêcher l'application de
      // démarrer.
      _store.writeBackup(jsonEncode(brut)).catchError((_) {});
    }
    // Chaînage à seuils : chaque étape ne s'exécute que si `origine` est
    // strictement en dessous de sa version cible. `j` garde la même
    // référence que `brut` si aucune étape ne s'exécute (v4 → round-trip
    // sans copie, condition du test « zéro écriture »).
    var j = brut;
    if (origine < 2) j = migrerV1versV2(j);
    if (origine < 3) j = migrerV2versV3(j);
    if (origine < 4) j = migrerV3versV4(j);
    // La migration marque les rapprochements incertains (§ 8.1 de la spec) :
    // on les retire du JSON — ils ne doivent pas être persistés — et on les
    // journalise pour que le manager puisse les vérifier.
    final ambigus = <String>[];
    for (final e in (j['engagements'] as List).cast<Map<String, dynamic>>()) {
      if (e.remove('fusionAmbigue') == true) {
        ambigus.add('${e['tiers']} · ${e['documentNumero']}');
      }
    }
    _restoring = true;
    clients = (j['clients'] as List).map((e) => Client.fromJson(e)).toList();
    final docs = (j['documents'] as Map).cast<String, dynamic>();
    documents = {
      'proforma': (docs['proforma'] as List? ?? []).map((e) => DocumentItem.fromJson(e)).toList(),
      'facture': (docs['facture'] as List? ?? []).map((e) => DocumentItem.fromJson(e)).toList(),
      'bl': (docs['bl'] as List? ?? []).map((e) => DocumentItem.fromJson(e)).toList(),
    };
    engagements = (j['engagements'] as List).map((e) => Engagement.fromJson(e)).toList();
    activities = (j['activities'] as List).map((e) => ActivityItem.fromJson(e)).toList();
    projets = (j['projets'] as List? ?? []).map((e) => Projet.fromJson(e)).toList();
    tasks = (j['tasks'] as List).map((e) => Task.fromJson(e)).toList();
    notes = (j['notes'] as List).map((e) => Note.fromJson(e)).toList();
    settings = AppSettings.fromJson((j['settings'] as Map).cast<String, dynamic>());
    _dimePaidMonths
      ..clear()
      ..addAll((j['dimePaidMonths'] as List).cast<String>());
    _dimePaidDates
      ..clear()
      ..addAll((j['dimePaidDates'] as Map).cast<String, String>());
    _moisCourant = j['moisCourant'] ?? _moisCourant;
    _nextActivityId = j['nextActivityId'] ?? _nextActivityId;
    // Recalculé par balayage, jamais simplement recopié : voir `_seedNextId`
    // — le compteur restauré ne suffit pas seul, une sauvegarde corrigée à
    // la main ou fusionnée peut porter des ids au-dessus de lui.
    final compteurPersiste = j['nextId'];
    _seedNextId(compteurPersiste is int ? compteurPersiste : 0);
    _restoring = false;

    for (final a in ambigus) {
      _logActivity(
        'comptabilite',
        'Rapprochement à vérifier',
        '$a — une créance saisie à la main a été rattachée à cette facture '
        'sur la seule concordance du client et du montant.',
        AppColors.orange,
      );
    }

    // La conversion v1 → v2 (et les activités de rapprochement ci-dessus) ne
    // doivent pas rester seulement en mémoire : `_logActivity` n'appelle pas
    // `_emit()`, donc sans cet appel explicite le fichier resterait en v1
    // jusqu'à la prochaine mutation, et la migration se répéterait à chaque
    // démarrage. Rien à écrire si la sauvegarde était déjà en v2.
    if (migration) _persist();
  }

  /// Écrit l'état courant sur le store — SYNCHRONE (lot G, défaut 1) : plus
  /// de file d'attente à chaîner, plus rien « en vol » quand cet appel rend
  /// la main.
  ///
  /// Avant ce correctif, `_persist` était fire-and-forget via `_writeChain`
  /// (écriture asynchrone chaînée), et rien ne garantissait qu'une écriture
  /// programmée juste avant la fermeture de la fenêtre avait le temps
  /// d'aboutir — un `AppExitFlusher` avait été ajouté pour ça, mais
  /// `didRequestAppExit` n'est jamais appelé sur Windows (`win32_window.cpp`
  /// ferme la fenêtre via `DefWindowProc`, sans passer par le message de
  /// plateforme que Flutter écoute). Plutôt que de patcher le runner natif
  /// pour bloquer la boucle de messages Win32 sur un aller-retour Dart
  /// asynchrone (risque réel d'interblocage), la file a été supprimée :
  /// `Store.write` est maintenant synchrone (~74 Ko, quelques millisecondes
  /// mesurées sur cette machine — voir le rapport du lot G), donc une
  /// mutation est sur le disque avant même que cette fonction ne rende la
  /// main. `AppExitFlusher` a été retiré avec la file qu'il existait pour
  /// drainer.
  ///
  /// Une écriture qui échoue (disque plein, verrou antivirus, droits
  /// refusés) met `derniereEcritureEnEchec` à vrai et le signale via
  /// `notifyListeners()` — c'est ce qui fait apparaître la bannière (voir
  /// `widgets/write_failure_banner.dart`). Une écriture qui réussit efface
  /// le drapeau s'il était levé, pour qu'une panne transitoire ne laisse pas
  /// un avertissement affiché après que tout est rentré dans l'ordre.
  void _persist() {
    if (_restoring) return;
    final data = jsonEncode(toJson());
    try {
      _store.write(data);
      // Première écriture réussie de la journée : sauvegarde quotidienne.
      // Son échec (clé USB débranchée) ne remet pas en cause l'écriture
      // principale — il est signalé dans Paramètres → Données.
      try {
        _sauvegardes?.quotidienne(data, DateTime.now());
      } catch (_) {}
      if (_derniereEcritureEnEchec) {
        _derniereEcritureEnEchec = false;
        notifyListeners();
      }
    } catch (_) {
      _derniereEcritureEnEchec = true;
      notifyListeners();
    }
  }

  /// Relance une écriture — utilisé par le bouton « Réessayer » de la
  /// bannière d'échec. Rejoue simplement l'état courant ; si la panne était
  /// transitoire (verrou levé, espace libéré), le drapeau s'efface tout
  /// seul via `_persist()`.
  void retryPersist() => _persist();

  /// Ne fait plus rien : `_persist` est désormais synchrone, donc il n'y a
  /// plus jamais d'écriture « en attente » à drainer — l'appel a déjà
  /// terminé quand `_persist()` rend la main. Conservée uniquement pour ne
  /// pas casser la signature `await state.flush()` utilisée par la
  /// suite de tests existante (`persistence_test.dart` et consorts) ;
  /// retirer chacun de ces appels pour un gain nul n'en valait pas la peine.
  Future<void> flush() => Future.value();

  /// Notifie l'UI ET persiste : à utiliser pour toute mutation de données.
  void _emit() {
    notifyListeners();
    _persist();
  }

  NavScreen get screen => _screen;
  String get docType => _docType;
  bool get creating => _creating;
  Set<String> get dimePaidMonths => _dimePaidMonths;
  Map<String, String> get dimePaidDates => _dimePaidDates;
  String get moisCourant => _moisCourant;

  // Navigation et bascules d'UI : état volatil, pas de persistance.
  void navigate(NavScreen s) {
    // Module absent de la licence : l'écran reste fermé, même par un lien.
    if (!ecranActif(s)) return;
    _screen = s;
    _creating = false;
    verifierCloture();
    notifyListeners();
  }

  void setDocType(String t) { _docType = t; notifyListeners(); }
  void setCreating(bool v) {
    _creating = v;
    if (!v) {
      _editingProforma = null; // sortie de l'écran : on quitte l'édition
      _modeleProforma = null;
    }
    notifyListeners();
  }

  /// Proforma en cours de modification, `null` en création. Volatil : c'est un
  /// état d'écran, pas une donnée.
  DocumentItem? _editingProforma;
  DocumentItem? get editingProforma => _editingProforma;

  /// Ouvre l'écran document sur une proforma existante, pour la modifier.
  ///
  /// Refusé pour une proforma déjà validée (défaut critique, revue Lot D) :
  /// sa facture, son BL et son engagement sont figés sur le contenu qu'elle
  /// avait à la validation — la rouvrir en édition permettrait de les
  /// désynchroniser silencieusement (client, montant... tout ce qu'elle
  /// porte). L'UI ne doit de toute façon jamais offrir « Modifier » pour un
  /// tel document (voir documents_list_screen.dart, qui explique pourquoi à
  /// la place) ; ce garde-fou est la dernière ligne de défense, pas la
  /// seule — voir aussi `saveOrUpdateProforma`.
  void startEditProforma(DocumentItem doc) {
    if (doc.statut == 'validee') return;
    _modeleProforma = null;
    _editingProforma = doc;
    _creating = true;
    notifyListeners();
  }

  /// Brouillon de NOUVELLE proforma prérempli (duplication d'une proforma,
  /// ou proposition de l'IA). Rien n'est enregistré tant que le manager n'a
  /// pas enregistré, imprimé ou téléchargé : un nouveau numéro est attribué
  /// à ce moment-là, comme pour toute création.
  DocumentItem? _modeleProforma;
  DocumentItem? get modeleProforma => _modeleProforma;

  void ouvrirProformaDepuisModele(DocumentItem modele) {
    _editingProforma = null;
    _modeleProforma = modele;
    _creating = true;
    notifyListeners();
  }

  /// Recherche à appliquer à l'ouverture de la liste des documents (résultat
  /// de la recherche globale). Lue une seule fois par l'écran.
  String? _rechercheDocuments;
  String? prendreRechercheDocuments() {
    final r = _rechercheDocuments;
    _rechercheDocuments = null;
    return r;
  }

  /// Onglet de Paramètres à ouvrir (ex. « IA » depuis une invitation à
  /// configurer l'IA). Lu une seule fois par l'écran.
  String? _ongletParametres;
  String? prendreOngletParametres() {
    final o = _ongletParametres;
    _ongletParametres = null;
    return o;
  }

  void ouvrirParametres(String onglet) {
    _ongletParametres = onglet;
    navigate(NavScreen.parametres);
  }

  void ouvrirDocuments(String type, String recherche) {
    _docType = type;
    _rechercheDocuments = recherche;
    navigate(NavScreen.documents);
  }

  // ── Activités ──────────────────────────────────────────
  void _logActivity(String type, String titre, String desc, Color color,
      {String? quand}) {
    activities.insert(0, ActivityItem(
      id: _nextActivityId++,
      type: type, titre: titre, desc: desc,
      auteur: settings.company, initiales: settings.prefix,
      time: quand ?? Fmt.jour(DateTime.now()),
      color: color,
    ));
  }

  // ── Clients ────────────────────────────────────────────
  void addClient(Client c) {
    clients.add(c);
    _logActivity('client', 'Nouveau client — ${c.name}',
        c.contact.isNotEmpty ? c.contact : c.email, AppColors.blue);
    _emit();
  }

  void updateClient(Client c) {
    final idx = clients.indexWhere((x) => x.id == c.id);
    if (idx >= 0) {
      clients[idx] = c;
      // Le nom dénormalisé des PROJETS suit le client : ce sont des fiches
      // vivantes (Kanban, Gantt), pas des pièces émises. Les documents et
      // les engagements gardent volontairement le nom sous lequel ils ont
      // été établis — voir `deleteClient`.
      for (final p in projets) {
        if (p.clientId == c.id) p.client = c.name;
      }
      _logActivity('client', 'Client modifié — ${c.name}', c.email, AppColors.blue);
      _emit();
    }
  }

  /// Supprime un client et délie tout ce qui le désignait : `clientId` est
  /// un `int?` (« null = aucun »), même convention que `projetId` — voir
  /// `deleteProjet`. Couvre les projets, les engagements ET les documents
  /// (`DocumentItem.clientId`, lot G défaut 2 — le champ était `final`
  /// jusqu'ici, ce commentaire promettait « tout ce qui le désignait » sans
  /// pouvoir tenir sur les documents). Le nom dénormalisé (`Projet.client`,
  /// `Engagement.tiers`, `DocumentItem.client`) reste partout : il enregistre
  /// qui était la contrepartie — une facture déjà émise doit continuer à dire
  /// à qui, même quand l'id ne pointe plus vers personne.
  void deleteClient(int id) {
    final match = clients.where((x) => x.id == id);
    final nom = match.isNotEmpty ? match.first.name : '—';
    clients.removeWhere((x) => x.id == id);
    for (final p in projets) {
      if (p.clientId == id) p.clientId = null;
    }
    for (final e in engagements) {
      if (e.clientId == id) e.clientId = null;
    }
    for (final liste in documents.values) {
      for (final d in liste) {
        if (d.clientId == id) d.clientId = null;
      }
    }
    _logActivity('client', 'Client supprimé — $nom', '', AppColors.text3);
    _emit();
  }

  /// Chiffre d'affaires d'un client : la somme des règlements
  /// (`Engagement.regle`) de ses engagements entrants, JAMAIS un total
  /// stocké — remplace l'ancien `Client.totalFacture`, écrit une seule fois
  /// par le seed de démonstration et jamais recalculé (défaut 3, revue Lot B).
  ///
  /// Source choisie : `Engagement.clientId`, pas `DocumentItem.clientId`.
  /// C'est l'engagement qui porte les règlements (`regle`), la seule vraie
  /// mesure d'argent reçu ; un document n'en porte aucun. `AppState.
  /// validateProforma` propage déjà `p.clientId` à l'engagement qu'il génère
  /// à la validation, donc toute facture réelle a un chemin jusqu'ici.
  ///
  /// Comme `Comptabilite._flux` — et par la même règle que la marge d'un
  /// projet (`Avancement.calculer`, défaut 2 de cette même revue) — un
  /// engagement annulé N'EST PAS écarté : ses règlements ont réellement eu
  /// lieu, une somme encaissée en base caisse le reste. Sans cette règle, ce
  /// chiffre contredirait ce que Comptabilité rapporte pour les mêmes
  /// engagements.
  ///
  /// Un engagement sans client rattaché (créance saisie à la main, ou
  /// `clientId: 0` hérité d'une proforma créée avant le correctif du défaut
  /// « clientId 0 ») ne matche l'id d'aucun client réel (`nextId()` démarre
  /// à 1) : il ne s'attribue simplement à personne, sans planter.
  double chiffreAffairesClient(int clientId) => engagements
      .where((e) => e.estEntrant && e.clientId == clientId)
      .fold(0.0, (s, e) => s + e.regle);

  // ── Engagements : dettes & créances ────────────────────
  void addEngagement(Engagement e) {
    engagements.insert(0, e);
    _emit();
  }

  /// Supprime un engagement — tiers, montant ET tout l'historique de
  /// règlements déjà passés partent avec lui. Contrairement à `annulerEngagement`
  /// (réversible, garde tout), ce geste est définitif : on journalise donc ce
  /// qu'il faut pour reconstituer ce qui a disparu (défaut 3, revue Lot C) —
  /// sens, tiers, montant attendu et ce qui avait déjà été réglé. La
  /// confirmation qui doit précéder cet appel (voir suivi_screen.dart) est la
  /// responsabilité de l'appelant, pas de `AppState`.
  void deleteEngagement(int id) {
    final e = _engagement(id);
    if (e == null) return;
    engagements.removeWhere((x) => x.id == id);
    _logActivity(
      'paiement',
      e.estEntrant ? 'Créance supprimée — ${e.tiers}' : 'Dette supprimée — ${e.tiers}',
      e.regle > 0
          ? 'Montant ${Fmt.money(e.montant)} · dont ${Fmt.money(e.regle)} déjà réglé'
          : 'Montant ${Fmt.money(e.montant)}, aucun règlement enregistré',
      AppColors.red,
    );
    _emit();
  }

  /// Vide toutes les données. Exposé pour les tests, qui ont besoin d'un état
  /// nu sans passer par le jeu de démonstration.
  void viderDonnees() {
    _clearData();
    notifyListeners();
  }

  Engagement? _engagement(int id) {
    final m = engagements.where((e) => e.id == id);
    return m.isEmpty ? null : m.first;
  }

  /// Enregistre un mouvement d'argent réel sur un engagement.
  ///
  /// C'est le SEUL geste qui fait entrer une somme en comptabilité, au mois de
  /// `date`. Un montant nul, un engagement annulé ou déjà soldé sont refusés
  /// en silence ; un montant supérieur au reste dû est écrêté.
  void ajouterReglement(int engagementId, double montant, DateTime date,
      {String moyen = 'especes'}) {
    final e = _engagement(engagementId);
    if (e == null || e.annule || montant <= 0 || e.reste <= 0) return;

    final effectif = montant > e.reste ? e.reste : montant;
    e.reglements.add(Reglement(
      id: nextId(), date: date, montant: effectif, moyen: moyen));

    _logActivity(
      'paiement',
      e.estEntrant
          ? 'Encaissement — ${Fmt.money(effectif)}'
          : 'Décaissement — ${Fmt.money(effectif)}',
      // La date du règlement, et non celle de la saisie : c'est elle qui
      // décide du mois d'imputation en comptabilité de caisse. L'horodatage
      // de l'activité, lui, est celui du jour où l'on saisit.
      e.solde
          ? '${e.tiers} — soldé le ${Fmt.jour(date)}'
          : '${e.tiers} — ${Fmt.money(effectif)} le ${Fmt.jour(date)}, reste ${Fmt.money(e.reste)}',
      e.estEntrant ? AppColors.green : AppColors.orange,
    );
    _emit();
  }

  /// Retire un règlement : la somme ressort de la comptabilité. Journalisé
  /// comme toute autre mutation d'argent réel (défaut 3, revue Lot C) — sans
  /// quoi un mouvement encaissé pouvait disparaître sans laisser de trace
  /// dans le fil d'Activités, y compris quand la somme reste sur l'engagement
  /// lui-même (voir `deleteEngagement` pour le cas où l'engagement entier part).
  void supprimerReglement(int engagementId, int reglementId) {
    final e = _engagement(engagementId);
    if (e == null) return;
    final match = e.reglements.where((r) => r.id == reglementId);
    if (match.isEmpty) return;
    final r = match.first;
    e.reglements.removeWhere((x) => x.id == reglementId);
    _logActivity(
      'paiement',
      'Règlement supprimé — ${e.tiers}',
      '${Fmt.money(r.montant)} du ${Fmt.jour(r.date)} retiré de la comptabilité',
      AppColors.red,
    );
    _emit();
  }

  /// Annule un engagement : il sort des montants attendus, et n'accepte plus
  /// de règlement. Les règlements déjà passés restent en comptabilité — ils
  /// ont réellement eu lieu.
  void annulerEngagement(int id) {
    final e = _engagement(id);
    if (e == null) return;
    e.annule = true;
    _emit();
  }

  void reactiverEngagement(int id) {
    final e = _engagement(id);
    if (e == null) return;
    e.annule = false;
    _emit();
  }

  /// Rattache (ou détache, si `projetId` est nul) un engagement existant à un
  /// projet. C'est le seul moyen de lier un engagement créé avant que son
  /// projet n'existe — la création elle-même propose déjà le choix.
  void rattacherProjetEngagement(int id, int? projetId) {
    final e = _engagement(id);
    if (e == null) return;
    e.projetId = projetId;
    _emit();
  }

  // ── Projets ────────────────────────────────────────────
  void addProjet(Projet p) {
    projets.insert(0, p);
    _logActivity('projet', 'Projet créé — ${p.nom}',
        p.client.isEmpty ? 'Projet interne' : p.client, AppColors.primary);
    _emit();
  }

  void updateProjet(Projet p) {
    final i = projets.indexWhere((x) => x.id == p.id);
    if (i < 0) return;
    projets[i] = p;
    _emit();
  }

  /// Annule un projet : il reste avec tout son historique, mais sort du
  /// Kanban et du Gantt (§ 6.4/7 de la conception) — même logique que
  /// `annulerEngagement`, appliquée à un projet plutôt qu'à un engagement.
  void annulerProjet(int id) {
    final p = _projet(id);
    if (p == null) return;
    p.annule = true;
    _emit();
  }

  void reactiverProjet(int id) {
    final p = _projet(id);
    if (p == null) return;
    p.annule = false;
    _emit();
  }

  /// Repousse la fin prévue d'un projet — l'action « Reporter l'échéance »
  /// du Kanban, qui fait sortir un projet d'« En révision » vers « En
  /// cours ». Refuse silencieusement une date antérieure au début, comme le
  /// formulaire de création/édition : `Projet.periodeValide` encode déjà
  /// cette règle, pas de comparaison de dates dupliquée ici.
  void reporterEcheance(int id, DateTime nouvelleFin) {
    final p = _projet(id);
    if (p == null) return;
    final ancienneFin = p.finPrevue;
    p.finPrevue = nouvelleFin;
    if (!p.periodeValide) {
      p.finPrevue = ancienneFin;
      return;
    }
    _emit();
  }

  /// Supprime un projet et délie tout ce qui le désignait : un document ou un
  /// engagement pointant vers un projet disparu produirait un calcul faux.
  void deleteProjet(int id) {
    projets.removeWhere((p) => p.id == id);
    for (final liste in documents.values) {
      for (final d in liste) {
        if (d.projetId == id) d.projetId = null;
      }
    }
    for (final e in engagements) {
      if (e.projetId == id) e.projetId = null;
    }
    _emit();
  }

  List<DocumentItem> proformasDuProjet(int projetId) =>
      documents['proforma']!.where((d) => d.projetId == projetId).toList();

  List<Engagement> engagementsDuProjet(int projetId) =>
      engagements.where((e) => e.projetId == projetId).toList();

  /// Mode d'avancement d'un projet. Simple relais vers `Projet.mode` : le
  /// type n'est plus un registre qu'il faut résoudre, mais un champ direct
  /// du projet. Conservé comme méthode (et non inliné chez ses appelants,
  /// dans gantt_screen.dart et projets_screen.dart) parce que plusieurs
  /// écrans y passent encore par `AppState`, jamais par `Projet` directement.
  ModeAvancement modeDuProjet(Projet p) => p.mode;

  /// Types déjà utilisés par les projets enregistrés, du plus récent (tête de
  /// `projets`, qui est en LIFO — voir `addProjet`) au plus ancien, sans
  /// doublon. Alimente les suggestions de la boîte « Nouveau projet » : il
  /// n'existe plus de registre à consulter, seulement l'historique déjà
  /// tapé par le manager.
  List<String> suggestionsTypeProjet() {
    final vus = <String>{};
    final res = <String>[];
    for (final p in projets) {
      if (p.type.isEmpty || !vus.add(p.type)) continue;
      res.add(p.type);
    }
    return res;
  }

  Projet? _projet(int id) {
    final m = projets.where((p) => p.id == id);
    return m.isEmpty ? null : m.first;
  }

  void ajouterJalon(int projetId, Jalon j) {
    final p = _projet(projetId);
    if (p == null) return;
    // Même plancher que `modifierJalon` : un poids nul laisserait un projet
    // à un seul jalon bloqué à 0 % même une fois ce jalon coché.
    if (j.poids <= 0) j.poids = 1;
    p.jalons.add(j);
    _emit();
  }

  /// Marque un jalon comme réalisé à `date`, ou le démarque si `date` est nul.
  void marquerJalon(int projetId, int index, DateTime? date) {
    final p = _projet(projetId);
    if (p == null || index < 0 || index >= p.jalons.length) return;
    p.jalons[index].realisee = date;
    _emit();
  }

  /// Corrige un jalon existant : son nom, sa date prévue, son poids.
  ///
  /// Ne touche pas à `realisee` — cocher ou décocher reste le geste de
  /// `marquerJalon`. Un jalon mal nommé ou mal daté devait sinon être
  /// supprimé puis ressaisi, ce qui perdait au passage sa date de
  /// réalisation s'il était déjà coché.
  ///
  /// Un poids nul ou négatif est ramené à 1 : c'est le dénominateur de
  /// l'avancement par jalons (`Avancement._physique`), un projet dont tous
  /// les poids valent 0 n'aurait plus d'avancement calculable.
  void modifierJalon(int projetId, int index,
      {required String nom, required DateTime prevue, required double poids}) {
    final p = _projet(projetId);
    if (p == null || index < 0 || index >= p.jalons.length) return;
    final j = p.jalons[index];
    j.nom = nom;
    j.prevue = prevue;
    j.poids = poids > 0 ? poids : 1;
    _emit();
  }

  void supprimerJalon(int projetId, int index) {
    final p = _projet(projetId);
    if (p == null || index < 0 || index >= p.jalons.length) return;
    p.jalons.removeAt(index);
    _emit();
  }

  void setAvancementManuel(int projetId, double valeur) {
    final p = _projet(projetId);
    if (p == null) return;
    p.avancementManuel = valeur.clamp(0.0, 1.0);
    _emit();
  }

  /// Enregistre la quantité livrée d'une ligne de proforma.
  ///
  /// La proforma est la SOURCE DE VÉRITÉ du livré : la facture et le BL,
  /// figés à la validation, ne bougent pas. Le BL imprimé continue d'afficher
  /// les quantités commandées (§ 12 de la conception).
  void setQuantiteLivree(int proformaId, int indexLigne, int quantite) {
    final m = documents['proforma']!.where((d) => d.id == proformaId);
    if (m.isEmpty) return;
    final lignes = m.first.lines;
    if (indexLigne < 0 || indexLigne >= lignes.length) return;

    final l = lignes[indexLigne];
    l.qteLivree = quantite < 0 ? 0 : (quantite > l.qte ? l.qte : quantite);
    _emit();
  }

  Avancement avancementProjet(int projetId, {DateTime? now}) {
    final p = projets.firstWhere((x) => x.id == projetId);
    return Avancement.calculer(
      projet: p,
      mode: modeDuProjet(p),
      proformas: proformasDuProjet(projetId),
      engagements: engagementsDuProjet(projetId),
      now: now ?? DateTime.now(),
    );
  }

  // ── Clôture mensuelle ──────────────────────────────────
  /// Archive dans Activités le bilan de chaque mois écoulé, puis bascule la
  /// Comptabilité sur le mois suivant.
  ///
  /// Appelée au démarrage (après chargement) et à chaque navigation. Avec la
  /// persistance, `_moisCourant` est restauré depuis la sauvegarde : les mois
  /// passés pendant que l'app était fermée sont donc rattrapés au lancement.
  /// `maintenant` n'est là que pour les tests.
  void verifierCloture({DateTime? maintenant}) {
    final now = maintenant ?? DateTime.now();
    final aClore = Comptabilite.moisAClore(_moisCourant, now);
    if (aClore.isEmpty) return;

    final rows = Comptabilite.bilanMensuel(
        engagements, _dimePaidMonths, _dimePaidDates);

    // Du plus ancien au plus récent, mais insérées en tête : on parcourt à
    // l'envers pour que le mois le plus récent finisse en haut du fil.
    for (final k in aClore.reversed) {
      final r = Comptabilite.ligneMois(k, rows);
      if (r == null) continue; // mois sans aucun mouvement : rien à archiver
      _logActivity(
        'comptabilite',
        'Comptabilité clôturée — ${r.label}',
        'Revenu ${Fmt.money(r.revenu)} · Dépenses ${Fmt.money(r.depenses)} · '
        'Bénéfice ${Fmt.money(r.benefice)} · Dîme ${Fmt.money(r.dime)}',
        AppColors.emerald,
        quand: Fmt.jour(now),
      );
    }

    _moisCourant = Comptabilite.monthKeyFromDate(now);
    _emit();
  }

  // ── Tâches ─────────────────────────────────────────────
  void toggleTask(int id) {
    final t = tasks.firstWhere((x) => x.id == id);
    t.done = !t.done;
    _emit();
  }

  void deleteTask(int id) {
    tasks.removeWhere((x) => x.id == id);
    _emit();
  }

  void addTask(Task t) {
    tasks.add(t);
    _emit();
  }

  // ── Notes ──────────────────────────────────────────────
  void saveNote(Note n) {
    final idx = notes.indexWhere((x) => x.id == n.id);
    if (idx >= 0) {
      notes[idx] = n;
    } else {
      notes.add(n);
    }
    _emit();
  }

  void deleteNote(int id) {
    notes.removeWhere((x) => x.id == id);
    _emit();
  }

  // ── Paramètres ─────────────────────────────────────────
  void updateSettings(AppSettings s) {
    settings = s;
    _emit();
  }

  // ── Connexion ──────────────────────────────────────────
  /// État volatil : jamais persisté, l'app redemande donc les accès à chaque
  /// démarrage.
  bool _authenticated = false;
  bool get authenticated => _authenticated;

  /// Vérifie les accès saisis. Retourne false si l'identifiant ou le mot de
  /// passe ne correspond pas (message unique côté écran : ne pas indiquer
  /// lequel des deux est faux).
  bool login(String username, String password) {
    final ok = username.trim().toLowerCase() == settings.username.toLowerCase() &&
        settings.checkPassword(password);
    if (ok) {
      _authenticated = true;
      notifyListeners();
    }
    return ok;
  }

  void logout() {
    _authenticated = false;
    _screen = NavScreen.dashboard;
    _creating = false;
    notifyListeners();
  }

  /// Change l'identifiant et/ou le mot de passe. Retourne false si le mot de
  /// passe actuel est faux — dans ce cas rien n'est modifié.
  bool changeCredentials({
    required String currentPassword,
    String? newUsername,
    String? newPassword,
  }) {
    if (!settings.checkPassword(currentPassword)) return false;
    if (newUsername != null && newUsername.trim().isNotEmpty) {
      settings.username = newUsername.trim();
    }
    if (newPassword != null && newPassword.isNotEmpty) {
      settings.setPassword(newPassword);
    }
    _emit();
    return true;
  }

  // ── Documents ──────────────────────────────────────────
  /// Ajoute un document brut, quel que soit son type. Aucun écran ne
  /// l'appelle : la création/édition d'une proforma passe par
  /// `saveOrUpdateProforma` (qui, en plus, met à jour un id existant plutôt
  /// que de dupliquer), et la facture/le BL générés à la validation sont
  /// écrits directement dans leurs listes par `validateProforma`. Conservé
  /// (lot G, défaut 4 — candidat au code mort) parce que c'est le seul
  /// moyen direct de semer un document 'facture' ou 'bl' isolément dans un
  /// test, sans repasser par tout le circuit de validation d'une proforma ;
  /// `saveOrUpdateProforma` ne cible que la liste 'proforma'. Une bonne
  /// partie de la suite de tests en dépend.
  void addDocument(String type, DocumentItem doc) {
    documents[type]?.add(doc);
    if (type == 'proforma') {
      _logActivity('document', 'Proforma ${doc.numero} créée',
          '${doc.client} — ${Fmt.money(doc.montant)}', AppColors.primary);
    }
    _emit();
  }

  /// Enregistre une proforma générée depuis l'écran de création, ou met à jour
  /// celle déjà enregistrée dans la même session (même id) sans la dupliquer ni
  /// re-journaliser. C'est ce geste qui « consomme » le numéro du jour : générer
  /// le PDF (télécharger/imprimer) ou cliquer Enregistrer passe par ici.
  ///
  /// Une mise à jour visant une proforma DÉJÀ validée est refusée en silence
  /// (défaut critique, revue Lot D) : sa facture, son BL et son engagement ont
  /// été générés depuis son contenu à ce moment-là et restent figés dessus —
  /// la réécrire ici (client, lignes, montant...) les désynchroniserait sans
  /// qu'aucun des trois documents affichés au manager ne le signale. L'UI ne
  /// doit jamais atteindre ce cas (voir `startEditProforma`), mais l'invariant
  /// ne doit pas dépendre uniquement d'elle.
  void saveOrUpdateProforma(DocumentItem doc) {
    final list = documents['proforma']!;
    final idx = list.indexWhere((d) => d.id == doc.id);
    if (idx >= 0) {
      if (list[idx].statut == 'validee') return; // verrouillée : voir ci-dessus
      list[idx] = doc; // même document : on rafraîchit son contenu
    } else {
      list.add(doc);
      _logActivity('document', 'Proforma ${doc.numero} créée',
          '${doc.client} — ${Fmt.money(doc.montant)}', AppColors.primary);
    }
    _emit();
  }

  /// Supprime définitivement un document de sa liste.
  ///
  /// Refusé pour tout document qu'une validation encore en vigueur relie à
  /// d'autres : une proforma 'validee' (sa facture, son BL et sa créance en
  /// dépendent), et symétriquement la facture ou le BL générés par une telle
  /// proforma — les effacer isolément laisserait la proforma affirmer qu'ils
  /// existent, et la créance sans pièce justificative. `devaliderProforma`
  /// est la seule voie qui défait l'ensemble proprement ; une fois dévalidée,
  /// la proforma se supprime comme n'importe quel brouillon.
  ///
  /// La confirmation qui doit précéder cet appel est la responsabilité de
  /// l'appelant, pas de `AppState` — même partage que `deleteEngagement`.
  SuppressionDocument supprimerDocument(String type, int id) {
    final liste = documents[type];
    if (liste == null) return SuppressionDocument.introuvable;
    final m = liste.where((d) => d.id == id);
    if (m.isEmpty) return SuppressionDocument.introuvable;
    final doc = m.first;

    if (type == 'proforma') {
      if (doc.statut == 'validee') return SuppressionDocument.proformaValidee;
    } else if (_proformaSourceDe(type, doc) != null) {
      return SuppressionDocument.genereParProforma;
    }

    liste.removeWhere((d) => d.id == id);
    const labels = {'proforma': 'Proforma', 'facture': 'Facture', 'bl': 'Bon de livraison'};
    _logActivity(
      'document',
      // Formulation neutre : « supprimé » s'accorderait mal avec « Facture »
      // et « Proforma » si le type entrait dans le titre.
      'Document supprimé — ${doc.numero}',
      '${labels[type] ?? type} · ${doc.client}'
      '${doc.montant > 0 ? ' — ${Fmt.money(doc.montant)}' : ''}',
      AppColors.red,
    );
    _emit();
    return SuppressionDocument.ok;
  }

  /// La proforma VALIDÉE dont [doc] (une facture ou un BL) est issu, `null`
  /// sinon. Même appariement que `_docsGeneres`, pris dans l'autre sens :
  /// numéro décliné P→F/B, ou numéro identique pour les proformas validées
  /// avant la refonte de la numérotation.
  DocumentItem? _proformaSourceDe(String type, DocumentItem doc) {
    for (final p in documents['proforma']!) {
      if (p.statut != 'validee') continue;
      if (DocNumero.retype(p.numero, type) == doc.numero || p.numero == doc.numero) {
        return p;
      }
    }
    return null;
  }

  /// Change le statut d'un document brut — utilisé par les boutons rapides
  /// « CHANGER LE STATUT » d'une proforma.
  ///
  /// Sortir une proforma DÉJÀ validée de 'validee' par cette voie générique
  /// est refusé (compounding du défaut critique, revue Lot D) : sa facture,
  /// son BL et son engagement resteraient émis alors que la proforma
  /// redeviendrait 'cours'/'annulee' sans eux — des documents orphelins, et
  /// le verrou du projet (`_projetVerrouille` côté écran) se relèverait avec.
  /// Seule `devaliderProforma` sait défaire une validation proprement ; toute
  /// AUTRE transition (cours <-> annulee, ou vers validee — qui passe par
  /// `validateProforma`, pas par ici) reste inchangée.
  void setDocumentStatus(String type, int id, String statut) {
    final doc = documents[type]?.where((d) => d.id == id);
    if (doc == null || doc.isEmpty) return;
    final d = doc.first;
    if (type == 'proforma' && d.statut == 'validee' && statut != 'validee') return;
    d.statut = statut;
    _emit();
  }

  /// Valide une proforma : elle devient une offre acceptée, et la facture
  /// et le bon de livraison associés sont générés automatiquement avec le
  /// même numéro et les mêmes informations. Retourne true si la facture et
  /// le BL ont été créés (false s'ils existaient déjà).
  bool validateProforma(int id) {
    final matches = documents['proforma']!.where((d) => d.id == id);
    if (matches.isEmpty) return false;
    final p = matches.first;
    p.statut = 'validee';

    // Facture et BL appariés à la proforma : même compteur + date, lettre P→F/B.
    final factureNum = DocNumero.retype(p.numero, 'facture');
    final blNum = DocNumero.retype(p.numero, 'bl');
    // Anti-doublon sur les deux générations de numérotation : les proformas
    // validées avant la refonte ont produit une facture au numéro identique
    // (p.numero), les nouvelles une facture au numéro décliné (factureNum).
    final alreadyGenerated = documents['facture']!
        .any((d) => d.numero == factureNum || d.numero == p.numero);
    if (!alreadyGenerated) {
      // Trois ids distincts du compteur partagé (défaut 2, revue Lot A) : les
      // minter depuis l'horloge (`DateTime.now().millisecondsSinceEpoch`)
      // collisionnait dès que plusieurs proformas étaient validées dans la
      // même milliseconde — reproduit en validant 500 proformas en boucle,
      // seulement 498 ids distincts obtenus. Deux engagements partageant un
      // id, `deleteEngagement`/`ajouterReglement` ne pouvaient plus les
      // distinguer et agissaient sur les deux à la fois.
      // Montant de la facture ET de l'engagement : volontairement LA MÊME
      // expression. Les faire diverger (l'un recopiant `p.montant`, l'autre
      // resommant les lignes) est exactement comment le bug TTC/HT est né —
      // la facture affichait un montant, la créance en attendait un autre, et
      // l'écart disparaissait sans trace au premier règlement complet. Ne pas
      // les re-séparer.
      final montantHt = p.lines.fold(0.0, (s, l) => s + l.total);
      documents['facture']!.add(DocumentItem(
        id: nextId(), numero: factureNum, date: p.date,
        dateAffichee: p.dateAffichee,
        clientId: p.clientId, client: p.client, clientAddr: p.clientAddr,
        objet: p.objet, montant: montantHt, statut: 'cours',
        projetId: p.projetId,
        // Copie profonde : chaque document possède ses lignes. Le partage
        // d'instances ne survivrait pas à un rechargement depuis le disque.
        lines: p.lines.map((l) => l.copie()).toList(),
      ));
      // Le BL ne porte aucun montant.
      documents['bl']!.add(DocumentItem(
        id: nextId(), numero: blNum, date: p.date,
        dateAffichee: p.dateAffichee,
        clientId: p.clientId, client: p.client, clientAddr: p.clientAddr,
        objet: p.objet, montant: 0, statut: 'cours',
        projetId: p.projetId,
        lines: p.lines.map((l) => l.copie()).toList(),
      ));
      // La facture EST une créance sur le client : l'engagement naît du même
      // geste, pour qu'aucune saisie manuelle ne puisse le dédoubler.
      engagements.insert(0, Engagement(
        id: nextId(),
        sens: 'entrant',
        projetId: p.projetId,
        documentNumero: factureNum,
        clientId: p.clientId,
        tiers: p.client,
        description: p.objet,
        montant: montantHt,
        echeance: Comptabilite.parseJour(p.date) ?? DateTime.now(),
      ));
      _logActivity('facture', 'Proforma ${p.numero} validée',
          'Facture et BL générés — ${p.client}', AppColors.primary);
    }
    _emit();
    return !alreadyGenerated;
  }

  /// Retrouve la facture, le BL et l'engagement générés par la validation
  /// d'une proforma — même logique d'appariement que `validateProforma` (dont
  /// l'anti-doublon `alreadyGenerated`) : numéro décliné P→F/B, ou, pour une
  /// proforma validée avant la refonte de la numérotation, le numéro identique
  /// à la proforma elle-même. `null` sur chaque champ que la recherche ne
  /// retrouve pas (sauvegarde corrompue à la main, par exemple) — l'appelant
  /// doit s'en accommoder plutôt que planter.
  ({DocumentItem? facture, DocumentItem? bl, Engagement? engagement}) _docsGeneres(
      DocumentItem p) {
    final factureNum = DocNumero.retype(p.numero, 'facture');
    final blNum = DocNumero.retype(p.numero, 'bl');
    DocumentItem? facture;
    for (final d in documents['facture']!) {
      if (d.numero == factureNum || d.numero == p.numero) { facture = d; break; }
    }
    DocumentItem? bl;
    for (final d in documents['bl']!) {
      if (d.numero == blNum || d.numero == p.numero) { bl = d; break; }
    }
    Engagement? engagement;
    if (facture != null) {
      final m = engagements.where((e) => e.documentNumero == facture!.numero);
      if (m.isNotEmpty) engagement = m.first;
    }
    return (facture: facture, bl: bl, engagement: engagement);
  }

  /// Expose `_docsGeneres` à l'UI, pour que la confirmation de dévalidation
  /// nomme concrètement ce qui va disparaître — même schéma que
  /// `deleteProjet`/`_confirmerSuppressionProjet` dans projets_screen.dart.
  ({DocumentItem? facture, DocumentItem? bl, Engagement? engagement})
      docsGeneresPourProforma(DocumentItem p) => _docsGeneres(p);

  /// Vrai si la proforma [id] peut être dévalidée : elle est bien 'validee',
  /// et l'engagement qu'elle a généré (s'il est retrouvé) ne porte encore
  /// aucun règlement. Dès qu'un règlement existe, l'argent a réellement
  /// bougé — ce geste ne peut plus être défait sans mentir sur la
  /// comptabilité, voir `devaliderProforma`.
  bool peutDevaliderProforma(int id) {
    final m = documents['proforma']!.where((d) => d.id == id);
    if (m.isEmpty || m.first.statut != 'validee') return false;
    final gen = _docsGeneres(m.first);
    return gen.engagement == null || gen.engagement!.reglements.isEmpty;
  }

  /// Défait la validation d'une proforma : retire la facture, le BL et
  /// l'engagement qu'elle avait générés, et la ramène à 'cours' — l'échappatoire
  /// pour un manager qui a validé avec une erreur (client, lignes...) plutôt
  /// que de le laisser sans recours (défaut critique, revue Lot D).
  ///
  /// Refusé (sans rien changer) si la proforma n'est pas validée, ou si son
  /// engagement porte déjà un règlement : de l'argent a réellement bougé, ce
  /// geste ne peut plus être défait — la correction se fait ailleurs (avoir,
  /// ajustement en comptabilité), jamais en réécrivant l'historique.
  ///
  /// Le numéro de la proforma ne change pas ici : une revalidation ultérieure
  /// (`validateProforma`) redérive donc EXACTEMENT le même numéro de facture
  /// et de BL (P→F/B est une fonction pure du numéro de la proforma), sans
  /// consommer de nouveau numéro auprès de `DocNumero.next` — celui-ci ne sert
  /// qu'à la création d'une proforma, jamais à sa validation.
  bool devaliderProforma(int id) {
    final m = documents['proforma']!.where((d) => d.id == id);
    if (m.isEmpty) return false;
    final p = m.first;
    if (p.statut != 'validee') return false;
    final gen = _docsGeneres(p);
    if (gen.engagement != null && gen.engagement!.reglements.isNotEmpty) return false;

    if (gen.facture != null) {
      documents['facture']!.removeWhere((d) => d.id == gen.facture!.id);
    }
    if (gen.bl != null) documents['bl']!.removeWhere((d) => d.id == gen.bl!.id);
    if (gen.engagement != null) {
      engagements.removeWhere((e) => e.id == gen.engagement!.id);
    }
    p.statut = 'cours';

    _logActivity('facture', 'Proforma ${p.numero} dévalidée',
        'Facture, BL et créance retirés — ${p.client}', AppColors.orange);
    _emit();
    return true;
  }

  // ── Comptabilité : versement de la dîme ────────────────
  void setDimePaid(String monthKey, bool paid, {String? date}) {
    if (paid) {
      _dimePaidMonths.add(monthKey);
      if (date != null) _dimePaidDates[monthKey] = date;
    } else {
      _dimePaidMonths.remove(monthKey);
      _dimePaidDates.remove(monthKey);
    }
    _emit();
  }
}
