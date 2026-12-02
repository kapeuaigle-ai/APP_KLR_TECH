import '../auth.dart';

/// Clause de garantie par défaut, affichée en bas de la dernière page des
/// documents. Éditable dans les Paramètres (`AppSettings.warranty`) ; sert
/// aussi de valeur de repli pour les anciennes sauvegardes et la pagination.
const kDefaultWarranty =
    'Tout produit, sauf mention contraire, bénéficie d\'une période de garantie '
    'contre tout vice de fabrication (retour atelier sans frais de réparation ou '
    'échange standard dans la limite des stocks disponibles) soumise à '
    'l\'expertise constructeur, à compter de la date de facturation et à '
    'condition qu\'il soit tenu en bon état et que les étiquettes de code '
    'ne soient pas retirées ou déchirées.';

/// Palette et titres d'origine.
const kCouleurParDefaut = 0xFFC62828;
const kCouleurMenuParDefaut = 0xFF181D2C;
const kTitreProforma = 'FACTURE PROFORMA';
const kTitreFacture = 'FACTURE';
const kTitreBl = 'BON DE LIVRAISON';

// ── App Settings ─────────────────────────────────────────
class AppSettings {
  String company;
  String address;
  String bp;
  String rccm;
  String regime;
  String tel;
  String email;
  String prefix;
  String startNum;
  String conditions;
  /// Signature électronique du manager, image PNG encodée en base64.
  /// Vide = aucune signature : la case du document reste alors vierge.
  String signature;
  /// Légende libre affichée sous la signature (ex. « La Direction »).
  String signatureLabel;
  /// Clause de garantie affichée en bas de la dernière page. Personnalisable.
  String warranty;
  /// Nom court affiché dans l'application et en tête des documents (fixé
  /// par le profil d'entreprise). Vide = raison sociale.
  String marque;
  /// Logo de l'entreprise (PNG/JPG en base64, fixé par le profil). Vide =
  /// initiales de la marque.
  String logo;
  /// Palette : couleur principale (boutons, accents, documents) et fond du
  /// menu, en ARGB.
  int couleur;
  int couleurMenu;
  /// Titres imprimés en tête des documents (« DEVIS » au lieu de « FACTURE
  /// PROFORMA », par exemple).
  String titreProforma;
  String titreFacture;
  String titreBl;
  /// Pied de page des documents (coordonnées bancaires, NCC…). Vide = ligne
  /// légale composée automatiquement (voir [footerLine]).
  String piedDePage;

  // ── Accès à l'application ──────────────────────────────
  /// Identifiant de connexion du manager.
  String username;
  /// Sel du mot de passe. Vide tant que le mot de passe par défaut est en place.
  String passwordSalt;
  /// Empreinte SHA-256 salée. Le mot de passe en clair n'est jamais conservé.
  String passwordHash;

  AppSettings({
    required this.company, required this.address, required this.bp,
    required this.rccm, required this.regime, required this.tel,
    required this.email, required this.prefix,
    required this.startNum, required this.conditions,
    this.signature = '', this.signatureLabel = '',
    this.warranty = kDefaultWarranty,
    this.marque = '', this.logo = '',
    this.couleur = kCouleurParDefaut, this.couleurMenu = kCouleurMenuParDefaut,
    this.titreProforma = kTitreProforma, this.titreFacture = kTitreFacture,
    this.titreBl = kTitreBl, this.piedDePage = '',
    this.username = kDefaultUsername,
    this.passwordSalt = '', this.passwordHash = '',
  });

  /// Vrai tant que le manager n'a pas défini son propre mot de passe : l'app
  /// accepte alors l'accès d'usine et affiche une alerte dans les Paramètres.
  /// Réglages d'une entreprise qui démarre : tout à remplir.
  factory AppSettings.vierge() => AppSettings(
        company: '', address: '', bp: '', rccm: '', regime: '', tel: '', email: '',
        prefix: 'DOC', startNum: '01', conditions: '',
      );

  /// Nom affiché : la marque, sinon la raison sociale.
  String get nomAffiche => marque.trim().isNotEmpty ? marque.trim() : company.trim();

  bool get usesDefaultPassword => passwordHash.isEmpty;

  /// Vérifie un mot de passe saisi. Tant qu'aucun mot de passe n'a été défini,
  /// seul l'accès par défaut est accepté.
  bool checkPassword(String password) => usesDefaultPassword
      ? secureEquals(password, kDefaultPassword)
      : secureEquals(hashPassword(password, passwordSalt), passwordHash);

  /// Définit un nouveau mot de passe : nouveau sel, nouvelle empreinte.
  void setPassword(String password) {
    passwordSalt = newSalt();
    passwordHash = hashPassword(password, passwordSalt);
  }

  /// Ligne légale affichée en pied de page des documents.
  String get footerLine => piedDePage.trim().isNotEmpty ? piedDePage.trim() : footerAuto;

  /// Pied de page composé à partir des informations de l'entreprise.
  String get footerAuto =>
      '$company $address - $bp - RCCM: $rccm '
      'Régime d\'imposition $regime - Tel: $tel - Email: $email';

  /// Titre imprimé en tête d'un document de ce type.
  String titreDocument(String type) {
    final t = switch (type) {
      'proforma' => titreProforma,
      'facture' => titreFacture,
      _ => titreBl,
    };
    if (t.trim().isNotEmpty) return t.trim();
    return switch (type) { 'proforma' => kTitreProforma, 'facture' => kTitreFacture, _ => kTitreBl };
  }

  Map<String, dynamic> toJson() => {
    'company': company, 'address': address, 'bp': bp, 'rccm': rccm,
    'regime': regime, 'tel': tel, 'email': email, 'prefix': prefix,
    'startNum': startNum, 'conditions': conditions,
    'signature': signature, 'signatureLabel': signatureLabel,
    'warranty': warranty,
    'marque': marque, 'logo': logo,
    'couleur': couleur, 'couleurMenu': couleurMenu,
    'titreProforma': titreProforma, 'titreFacture': titreFacture, 'titreBl': titreBl,
    'piedDePage': piedDePage,
    'username': username,
    'passwordSalt': passwordSalt, 'passwordHash': passwordHash,
  };

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
    company: j['company'], address: j['address'], bp: j['bp'], rccm: j['rccm'],
    regime: j['regime'], tel: j['tel'], email: j['email'], prefix: j['prefix'],
    startNum: j['startNum'], conditions: j['conditions'],
    // Rétro-compatible : les sauvegardes antérieures n'ont pas ces clés.
    signature: j['signature'] ?? '', signatureLabel: j['signatureLabel'] ?? '',
    warranty: j['warranty'] ?? kDefaultWarranty,
    marque: j['marque'] ?? '', logo: j['logo'] ?? '',
    couleur: j['couleur'] ?? kCouleurParDefaut, couleurMenu: j['couleurMenu'] ?? kCouleurMenuParDefaut,
    titreProforma: j['titreProforma'] ?? kTitreProforma, titreFacture: j['titreFacture'] ?? kTitreFacture,
    titreBl: j['titreBl'] ?? kTitreBl, piedDePage: j['piedDePage'] ?? '',
    // Sauvegarde antérieure à la connexion : on repart de l'accès par défaut.
    username: j['username'] ?? kDefaultUsername,
    passwordSalt: j['passwordSalt'] ?? '', passwordHash: j['passwordHash'] ?? '',
  );
}
