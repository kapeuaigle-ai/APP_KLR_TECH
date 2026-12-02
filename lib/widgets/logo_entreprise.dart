import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../core/theme.dart';

/// Logo de l'entreprise cliente, fixé par son profil (`AppSettings.logo`,
/// image en base64). Sans logo, ou s'il est illisible : ses initiales dans
/// un carré de la couleur principale — l'application ne porte aucune marque
/// en dur.
class LogoEntreprise extends StatelessWidget {
  final String logo;
  final String nom;
  final double height;

  const LogoEntreprise({super.key, required this.logo, required this.nom, required this.height});

  // Décodé une fois par contenu : le logo s'affiche dans la barre latérale,
  // chaque page d'aperçu, etc.
  static final _cache = <String, Uint8List?>{};

  static Uint8List? octets(String logo) {
    if (logo.isEmpty) return null;
    return _cache.putIfAbsent(logo, () {
      if (_cache.length > 4) _cache.clear();
      try {
        return base64Decode(logo);
      } catch (_) {
        return null;
      }
    });
  }

  /// Une ou deux initiales tirées du nom (« KLR TECH » → « KT »).
  static String initiales(String nom) {
    final mots = nom.trim().split(RegExp(r'\s+')).where((m) => m.isNotEmpty).toList();
    if (mots.isEmpty) return '?';
    final i = mots.take(2).map((m) => m.characters.first.toUpperCase()).join();
    return i;
  }

  @override
  Widget build(BuildContext context) {
    final o = octets(logo);
    if (o != null) {
      return Image.memory(o, height: height, width: height, fit: BoxFit.contain,
          filterQuality: FilterQuality.medium, semanticLabel: nom,
          errorBuilder: (_, _, _) => _initiales());
    }
    return _initiales();
  }

  Widget _initiales() => Semantics(
        label: nom,
        child: Container(
          width: height, height: height,
          decoration: BoxDecoration(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(height * 0.22),
          ),
          alignment: Alignment.center,
          child: ExcludeSemantics(child: Text(initiales(nom), style: GoogleFonts.dmSans(
            color: Colors.white, fontSize: height * 0.4, fontWeight: FontWeight.w800,
          ))),
        ),
      );
}
