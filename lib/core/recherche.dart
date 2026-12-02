import 'models.dart';
import 'catalogue.dart';
import 'utils.dart';

enum CategorieRecherche { client, document, projet, engagement }

/// Un résultat de la recherche globale (Ctrl+K).
class ResultatRecherche {
  final CategorieRecherche categorie;
  final String titre;
  final String detail;
  final int id;
  /// Type de document ('proforma' | 'facture' | 'bl') pour un document.
  final String? typeDocument;
  const ResultatRecherche({
    required this.categorie, required this.titre, required this.detail,
    required this.id, this.typeDocument,
  });
}

/// Recherche dans toutes les données, sans accents ni casse. Fonction pure :
/// l'écran se contente d'afficher et de naviguer.
class RechercheGlobale {
  static const _parCategorie = 6;

  static List<ResultatRecherche> chercher({
    required String texte,
    required List<Client> clients,
    required Map<String, List<DocumentItem>> documents,
    required List<Projet> projets,
    required List<Engagement> engagements,
  }) {
    final mots = Catalogue.normaliser(texte).split(' ').where((m) => m.isNotEmpty).toList();
    if (mots.isEmpty) return const [];
    bool trouve(List<String> champs) {
      final cible = Catalogue.normaliser(champs.join(' '));
      return mots.every(cible.contains);
    }

    final res = <ResultatRecherche>[];
    res.addAll(clients
        .where((c) => trouve([c.name, c.contact, c.email, c.phone]))
        .take(_parCategorie)
        .map((c) => ResultatRecherche(
              categorie: CategorieRecherche.client, id: c.id, titre: c.name,
              detail: [c.contact, c.phone, c.email].where((s) => s.isNotEmpty).join(' · '),
            )));

    const libelles = {'proforma': 'Proforma', 'facture': 'Facture', 'bl': 'BL'};
    final docs = <ResultatRecherche>[];
    for (final type in const ['proforma', 'facture', 'bl']) {
      for (final d in (documents[type] ?? const <DocumentItem>[]).reversed) {
        if (!trouve([d.numero, d.client, d.objet])) continue;
        docs.add(ResultatRecherche(
          categorie: CategorieRecherche.document, id: d.id, typeDocument: type,
          titre: '${libelles[type]} ${d.numero}',
          detail: '${d.client}${d.montant > 0 ? ' · ${Fmt.money(d.montant)}' : ''}',
        ));
      }
    }
    res.addAll(docs.take(_parCategorie));

    res.addAll(projets
        .where((p) => trouve([p.nom, p.client, p.type]))
        .take(_parCategorie)
        .map((p) => ResultatRecherche(
              categorie: CategorieRecherche.projet, id: p.id, titre: p.nom,
              detail: [p.client.isEmpty ? 'Projet interne' : p.client, if (p.annule) 'annulé'].join(' · '),
            )));

    res.addAll(engagements
        .where((e) => trouve([e.tiers, e.description, e.documentNumero ?? '']))
        .take(_parCategorie)
        .map((e) => ResultatRecherche(
              categorie: CategorieRecherche.engagement, id: e.id,
              titre: '${e.estEntrant ? 'Créance' : 'Dette'} — ${e.tiers}',
              detail: e.solde
                  ? '${Fmt.money(e.montant)} · soldé'
                  : 'reste ${Fmt.money(e.reste)} · échéance ${Fmt.jour(e.echeance)}',
            )));
    return res;
  }
}
