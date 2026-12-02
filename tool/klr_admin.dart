// Outil de l'administrateur central : clés, profils d'entreprise signés.
//
//   dart run tool/klr_admin.dart cles <dossier>
//       Crée la paire de clés. La clé PRIVÉE (cle_privee_profils.json) ne doit
//       jamais quitter l'administrateur ni entrer dans le dépôt ; la clé
//       publique affichée va dans lib/core/profil.dart (kClePubliqueProfils).
//
//   dart run tool/klr_admin.dart modele <profil.json>
//       Écrit un profil à remplir.
//
//   dart run tool/klr_admin.dart signer <profil.json> <cle_privee.json> [sortie.klrprofil]
//       Vérifie le profil, intègre le logo (« logoFichier »), date l'émission
//       et écrit le fichier signé à envoyer à l'entreprise.
//
//   dart run tool/klr_admin.dart verifier <fichier.klrprofil>
//       Contrôle la signature avec la clé publique de l'application et
//       résume le contenu.
import 'dart:convert';
import 'dart:io';
import 'package:klr_tech_app/core/profil.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) return _usage();
  try {
    switch (args.first) {
      case 'cles' when args.length == 2:
        await _cles(args[1]);
      case 'modele' when args.length == 2:
        _modele(args[1]);
      case 'signer' when args.length == 3 || args.length == 4:
        await _signer(args[1], args[2], args.length == 4 ? args[3] : null);
      case 'verifier' when args.length == 2:
        await _verifier(args[1]);
      default:
        _usage();
    }
  } on ProfilInvalide catch (e) {
    _erreur(e.message);
  } on FormatException catch (e) {
    _erreur(e.message);
  } on FileSystemException catch (e) {
    _erreur('${e.message} : ${e.path}');
  }
}

void _usage() {
  stdout.writeln('Commandes : cles <dossier> | modele <profil.json> | '
      'signer <profil.json> <cle_privee.json> [sortie] | verifier <fichier.klrprofil>');
  exitCode = 64;
}

void _erreur(String m) {
  stderr.writeln('ERREUR : $m');
  exitCode = 1;
}

Future<void> _cles(String dossier) async {
  final f = File('$dossier${Platform.pathSeparator}cle_privee_profils.json');
  if (f.existsSync()) {
    return _erreur('${f.path} existe déjà : une nouvelle clé rendrait tous les profils '
        'déjà émis invalides. Supprimez-la vous-même si c\'est vraiment voulu.');
  }
  final (graine, publique) = await ProfilSigne.nouvellesCles();
  Directory(dossier).createSync(recursive: true);
  f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
    'avertissement': 'CLÉ PRIVÉE — ne jamais partager ni mettre dans le dépôt. '
        'Sa perte empêche d\'émettre de nouveaux profils ; sa fuite permet à '
        'n\'importe qui d\'en fabriquer.',
    'graine': graine,
    'publique': publique,
  }));
  stdout.writeln('Clé privée : ${f.path}');
  stdout.writeln('Clé publique (à mettre dans lib/core/profil.dart) : $publique');
}

void _modele(String chemin) {
  final f = File(chemin);
  if (f.existsSync()) return _erreur('$chemin existe déjà.');
  f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
    'id': 'identifiant-entreprise',
    'marque': 'NOM COURT',
    'raisonSociale': 'NOM COMPLET SARL',
    'adresse': '', 'bp': '', 'rccm': '', 'regime': '', 'tel': '', 'email': '',
    'logoFichier': 'chemin/vers/logo.png (ou vide)',
    'prefixe': 'ABC',
    'numeroDepart': '01',
    'conditions': '100% à la livraison',
    'garantie': '',
    'couleur': '',
    'couleurMenu': '',
    'modules': kModules.keys.toList(),
    'ia': {
      'adresse': 'https://api.openai.com/v1',
      'cle': 'CLÉ API DU CLIENT',
      'modele': 'nom-du-modele',
      'imageAdresse': '',
      'imageCle': '',
      'imageModele': '',
    },
    'expiration': null,
    'postes': 1,
  }));
  stdout.writeln('Modèle écrit : $chemin');
  stdout.writeln('Modules possibles : ${kModules.entries.map((e) => '${e.key} (${e.value})').join(', ')}');
  stdout.writeln('Identité (nom, adresse, préfixe, conditions, couleurs #RRGGBB, logo) : '
      'valeurs de DÉPART, que le manager pourra modifier. Seuls « marque » et « id » sont obligatoires.');
  stdout.writeln('« ia » : réglage imposé (clé API du compte du client) ; null = IA indisponible '
      "tant qu'elle n'est pas configurée. « image… » : fournisseur réservé aux images (facultatif).");
  stdout.writeln('« expiration » : null = sans limite, ou "AAAA-MM-JJ".');
}

Future<void> _signer(String source, String cle, String? sortie) async {
  final j = jsonDecode(File(source).readAsStringSync()) as Map<String, dynamic>;
  final logoFichier = (j.remove('logoFichier') as String? ?? '').trim();
  if (logoFichier.isNotEmpty) {
    final base = File(source).parent.path;
    final f = File(logoFichier).isAbsolute ? File(logoFichier) : File('$base${Platform.pathSeparator}$logoFichier');
    final octets = f.readAsBytesSync();
    final png = octets.length > 4 && octets[0] == 0x89 && octets[1] == 0x50;
    final jpg = octets.length > 3 && octets[0] == 0xFF && octets[1] == 0xD8;
    if (!png && !jpg) throw const FormatException('Le logo doit être un PNG ou un JPG.');
    if (octets.length > 512 * 1024) {
      throw const FormatException('Logo trop lourd (plus de 512 Ko) : réduisez-le.');
    }
    j['logo'] = base64Encode(octets);
  }
  j['emisLe'] = DateTime.now().toUtc().toIso8601String();
  final profil = ProfilEntreprise.fromJson(j);
  if ((profil.ia?.cle ?? '').isNotEmpty || (profil.ia?.imageCle ?? '').isNotEmpty) {
    stdout.writeln('Rappel : la clé d\'IA reste lisible dans le fichier signé (la signature '
        'empêche de la modifier, pas de la lire) : n\'envoyez ce fichier qu\'à ce client.');
  }
  final graine = (jsonDecode(File(cle).readAsStringSync()) as Map)['graine'] as String;
  final signe = await ProfilSigne.signer(profil, graine);
  final destination = sortie ?? '${source.replaceAll(RegExp(r'\.json$'), '')}.klrprofil';
  File(destination).writeAsStringSync(signe.versFichier());
  stdout.writeln('Profil signé : $destination');
  _resume(profil);
}

Future<void> _verifier(String chemin) async {
  final p = await ProfilSigne.lire(File(chemin).readAsStringSync());
  stdout.writeln('Signature valide.');
  _resume(p.profil);
}

void _resume(ProfilEntreprise p) {
  stdout.writeln('  Entreprise : ${p.marque} — ${p.raisonSociale} (${p.id})');
  stdout.writeln('  Numérotation : ${p.prefixe}-P${p.numeroDepart.padLeft(2, '0')}-JJMMAAAA');
  stdout.writeln('  Modules : ${p.modules.isEmpty ? 'aucun' : p.modules.join(', ')}');
  stdout.writeln('  IA : ${p.ia == null ? 'non configurée (indisponible)' : '${p.ia!.modele} (${p.ia!.adresse})'}');
  stdout.writeln('  Logo : ${p.logo.isEmpty ? 'initiales' : '${(p.logo.length * 3 / 4 / 1024).round()} Ko'}');
  stdout.writeln('  Licence : ${p.expiration == null ? 'sans limite' : 'jusqu\'au ${p.expiration!.toIso8601String().substring(0, 10)}'}, ${p.postes} poste(s)');
}
